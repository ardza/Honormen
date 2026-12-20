extends RefCounted
## Supply lines. Once a second every fighting squad is checked against its team's stocked
## supply sources (keep + depots): inside a reachable radius it is fed and re-armed from
## the source's stock; outside it slowly starves.

const PERIOD := 1.0
const DRAIN_TIME := 240.0        # seconds from full supply to empty when cut off
const RESTORE_RATE := 0.08       # supply fraction regained per second in range
const STOCK_PER_SUPPLY := 10.0   # stock per pop to refill supply 0 -> 1
const STOCK_PER_AMMO := 1.0      # stock per unit of ammunition
const UPKEEP := 0.03             # stock per pop per second just for being fed
const LOW := 0.3
const REACH_CACHE := 4.0

var eco
var _t := 0.0
var _info: Dictionary = {}       # squad instance id -> {low, supplied, reach_t, reach_src, reach_ok}
var _alert_t: Dictionary = {}


func _init(p_eco) -> void:
	eco = p_eco


func forget(squad) -> void:
	_info.erase(squad.get_instance_id())


func is_supplied(squad) -> bool:
	return _info.get(squad.get_instance_id(), {}).get("supplied", false)


static func is_exempt(squad) -> bool:
	var cat: StringName = squad.def.get("category", &"")
	return cat == &"worker" or cat == &"support" or squad.def.has("cargo")


func supply_at(team: int, pos: Vector3) -> float:
	var best := 0.0
	for b in eco.get_supply_sources(team):
		if b.supply_stock <= 0.0:
			continue
		var r := float(b.def.get("supply_radius", 0.0))
		if b.get_center().distance_squared_to(pos) <= r * r:
			best = maxf(best, clampf(b.get_supply_fraction(), 0.05, 1.0))
	return best


func tick(dt: float) -> void:
	_t += dt
	if _t < PERIOD or Game.units == null:
		return
	var step := _t
	_t = 0.0
	for ts in Game.teams:
		_tick_team(ts.id, step)


func _tick_team(team: int, dt: float) -> void:
	var sources: Array = []
	for b in eco.get_supply_sources(team):
		if b.supply_stock > 0.0:
			sources.append(b)
	for squad in Game.units.get_squads(team):
		if is_exempt(squad) or not ("supply" in squad):
			continue
		var id: int = squad.get_instance_id()
		var info: Dictionary = _info.get(id, {})
		if info.is_empty():
			_info[id] = info
		if eco.is_garrisoned(squad):
			info.supplied = true
			squad.supply = minf(1.0, float(squad.supply) + RESTORE_RATE * dt)
			continue
		var src = _pick_source(squad, sources, info)
		info.supplied = src != null
		if src != null:
			_resupply(squad, src, dt)
		else:
			squad.supply = maxf(0.0, float(squad.supply) - dt / DRAIN_TIME)
		var s := float(squad.supply)
		if s < LOW and not info.get("low", false):
			info.low = true
			Events.supply_low.emit(squad)
			if team == Game.player_team and eco.sim_time - float(_alert_t.get(team, -100.0)) > 20.0:
				_alert_t[team] = eco.sim_time
				Events.alert.emit(&"supply_low", "%s are running out of supplies" % squad.get_display_name(), squad.get_center())
		elif s > LOW + 0.1:
			info.low = false


func _pick_source(squad, sources: Array, info: Dictionary):
	var pos: Vector3 = squad.get_center()
	var best = null
	var best_d := INF
	for b in sources:
		if b.supply_stock <= 0.0:
			continue
		var r := float(b.def.get("supply_radius", 0.0))
		var d: float = b.get_center().distance_squared_to(pos)
		if d > r * r or d >= best_d:
			continue
		if not _reachable(squad, b, info):
			continue
		best = b
		best_d = d
	return best


func _reachable(squad, b, info: Dictionary) -> bool:
	if Game.world == null:
		return true
	if info.get("reach_src") == b and eco.sim_time - float(info.get("reach_t", -100.0)) < REACH_CACHE:
		return info.get("reach_ok", true)
	var ok: bool = Game.world.is_reachable(squad.get_center(), b.get_approach_point(squad.get_center()), squad.team)
	info.reach_src = b
	info.reach_t = eco.sim_time
	info.reach_ok = ok
	return ok


func _resupply(squad, src, dt: float) -> void:
	var pop := maxf(1.0, float(squad.def.get("pop", 1)))
	var stock: float = src.supply_stock
	var spent := minf(stock, UPKEEP * pop * dt)
	stock -= spent
	# food and fodder
	var need := 1.0 - float(squad.supply)
	var give := minf(need, RESTORE_RATE * dt)
	if give > 0.0:
		give = minf(give, stock / (STOCK_PER_SUPPLY * pop))
		stock -= give * STOCK_PER_SUPPLY * pop
		spent += give * STOCK_PER_SUPPLY * pop
	# arrows, bolts and shot (costlier)
	var ammo_give := 0
	var max_ammo: int = squad.get_max_ammo() if squad.has_method("get_max_ammo") else 0
	if max_ammo > 0 and "ammo" in squad and int(squad.ammo) < max_ammo:
		ammo_give = mini(max_ammo - int(squad.ammo), maxi(1, int(ceil(max_ammo * 0.12 * dt))))
		ammo_give = mini(ammo_give, int(floor(stock / STOCK_PER_AMMO)))
		stock -= ammo_give * STOCK_PER_AMMO
		spent += ammo_give * STOCK_PER_AMMO
	if give > 0.0 or ammo_give > 0:
		if squad.has_method("resupply"):
			squad.resupply(ammo_give, give)
		else:
			squad.supply = minf(1.0, float(squad.supply) + give)
	if spent > 0.0:
		src.add_supply(-spent)
