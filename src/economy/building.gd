class_name Building
extends Node3D
## A placed structure: construction, damage / fire / collapse, production and research
## queues, garrison, gates, tower fire, farm fields and supply stock.
## Groups: "buildings", "selectable", "team_<id>".
##
## Buildings never run _process/_physics_process themselves. Economy ticks the ones
## that need it (Economy.TICK seconds apart); idle wall segments cost nothing.
##
## Beyond the shared entity contract this class adds:
##   gate_locked, blocked_cells, is_visible_to_player(), get_blocker_kind(),
##   distance_to_footprint(pos), contribute_build(squad, work), douse(amount),
##   get_fire_intensity(), get_builder_count(), get_supply_max(), get_supply_fraction(),
##   farm_claim/farm_release/get_farm_slot_pos, get_muzzle_position(), get_height(),
##   signal fired(target).

const Models := preload("res://src/economy/models.gd")
const Mats := preload("res://src/economy/eco_materials.gd")
const Fx := preload("res://src/economy/fx.gd")

const MAX_QUEUE := 5
const FOUNDATION_HP := 0.1
const DAMAGE_MULT := {
	&"wood": {&"slash": 0.25, &"pierce": 0.25, &"blunt": 0.6, &"siege": 1.0, &"fire": 1.5},
	&"stone": {&"slash": 0.05, &"pierce": 0.05, &"blunt": 0.25, &"siege": 1.0, &"fire": 0.0},
}
const TRADE_GOODS: Array[StringName] = [&"food", &"wood", &"stone", &"iron"]

## Emitted whenever the building (or its garrison) looses a projectile.
signal fired(target)

var entity_kind: StringName = &"building"
var def_id: StringName
var def: Dictionary
var team: int = 0
var hp: float = 1.0
var max_hp: float = 1.0
var is_constructed: bool = false
var build_progress: float = 0.0      # 0..1
var cells: Array = []                # Array[Vector2i] occupied (footprint)
var rot_steps: int = 0               # quarter turns
var is_open: bool = false            # gates
var rally_point = null               # Vector3 or null
var supply_stock: float = 0.0        # depots / keep

var gate_locked: bool = false        # gates: barred shut by the player
var blocked_cells: Array = []        # subset of `cells` that blocks movement (farm fields stay walkable)
var eco = null                       # owning Economy

var _alive := true
var _material: StringName = &"wood"
var _size := Vector2i.ONE            # rotated footprint
var _rect_min := Vector2.ZERO
var _rect_max := Vector2.ZERO
var _ring: Array = []                # cells around the footprint
var _height := 2.0
var _revealed := true

var _queue: Array = []               # [{id, kind, progress, time, cost}]
var _garrison: Array = []
var _garrison_cd: Dictionary = {}
var _atk_cd := 0.0
var _aura_t := 0.0
var _gate_t := 0.0
var _builders: Dictionary = {}       # squad instance id -> last economy frame
var _farm_workers: Dictionary = {}   # squad instance id -> {slot, frame}
var _growth := 0.2
var _growth_shown := -1.0
var _stock_level := -1

var _fire := 0.0
var _fire_fuel := 0.0
var _fire_t := 0.0
var _heat := 0.0
var _heat_time := 0.0
var _scorch := 0.0
var _fire_node: Node3D = null
var _igniter_team := -1
var _last_attacker_team := -1
var _last_attack_signal := -100.0
var _last_damage_signal := -100.0
var _pending_damage := 0.0
var _damage_stage := 0

var _model: Node3D
var _mesh_inst: MeshInstance3D
var _scaffold_inst: MeshInstance3D
var _foundation_inst: MeshInstance3D
var _parts: Dictionary = {}
var _ring_inst: MeshInstance3D
var _gate_tween: Tween
var _wall_mask := -1


# ------------------------------------------------------------- footprint --

static func rotated_size(p_def_id: StringName, p_rot_steps: int) -> Vector2i:
	var s: Vector2i = Defs.building(p_def_id).get("size", Vector2i.ONE)
	return Vector2i(s.y, s.x) if posmod(p_rot_steps, 2) == 1 else s


## {cells: Array[Vector2i], pos: Vector3 (snapped centre, y untouched), origin: Vector2i, size: Vector2i}
static func footprint(p_def_id: StringName, pos: Vector3, p_rot_steps: int = 0) -> Dictionary:
	var s := rotated_size(p_def_id, p_rot_steps)
	var ox := int(round(pos.x / World.CELL - s.x * 0.5))
	var oz := int(round(pos.z / World.CELL - s.y * 0.5))
	var out: Array = []
	for z in s.y:
		for x in s.x:
			out.append(Vector2i(ox + x, oz + z))
	return {cells = out, origin = Vector2i(ox, oz), size = s,
		pos = Vector3((ox + s.x * 0.5) * World.CELL, pos.y, (oz + s.y * 0.5) * World.CELL)}


func setup(p_def_id: StringName, p_team: int, pos: Vector3, p_rot_steps: int = 0, prebuilt: bool = false) -> void:
	def_id = p_def_id
	def = Defs.building(def_id)
	team = p_team
	rot_steps = posmod(p_rot_steps, 4)
	_material = def.get("material", &"wood")
	var fp := footprint(def_id, pos, rot_steps)
	cells = fp.cells
	_size = fp.size
	var c: Vector3 = fp.pos
	if Game.world:
		c = Game.world.snap_to_ground(c)
	global_position = c
	_rect_min = Vector2(fp.origin.x, fp.origin.y) * World.CELL
	_rect_max = Vector2(fp.origin.x + _size.x, fp.origin.y + _size.y) * World.CELL
	for z in range(-1, _size.y + 1):
		for x in range(-1, _size.x + 1):
			if x < 0 or z < 0 or x >= _size.x or z >= _size.y:
				_ring.append(fp.origin + Vector2i(x, z))
	max_hp = def.get("hp", 100.0)
	hp = max_hp if prebuilt else max_hp * FOUNDATION_HP
	is_constructed = false
	build_progress = 0.0
	add_to_group("buildings")
	add_to_group("selectable")
	add_to_group("team_%d" % team)
	_build_visuals()
	_compute_blocked_cells()
	if is_gate():
		is_open = false


func _compute_blocked_cells() -> void:
	blocked_cells = cells.duplicate()
	if def.has("produces") and def.has("worker_slots"):
		# Farm: only the farmhouse row blocks; the field stays walkable (but reserved).
		blocked_cells = []
		var d := float(def.get("size", Vector2i.ONE).y) * World.CELL
		for c: Vector2i in cells:
			var wp := Vector3((c.x + 0.5) * World.CELL, 0, (c.y + 0.5) * World.CELL) - Vector3(global_position.x, 0, global_position.z)
			var lp := _model.basis.inverse() * wp
			if lp.z < -d * 0.5 + World.CELL:
				blocked_cells.append(c)


# ------------------------------------------------------- entity contract --

func is_alive() -> bool:
	return _alive

func get_center() -> Vector3:
	return global_position

func get_radius() -> float:
	return maxf(_size.x, _size.y) * World.CELL * 0.5

func get_display_name() -> String:
	return def.get("name", "Building")

func get_health_fraction() -> float:
	return clampf(hp / max_hp, 0.0, 1.0)

func get_height() -> float:
	return _height

func is_wall() -> bool:
	return def.get("is_wall", false)

func is_gate() -> bool:
	return def.get("is_gate", false)

func is_flammable() -> bool:
	return _material == &"wood"

func get_material() -> StringName:
	return _material

## Damage multiplier of this building's material against a damage type.
func get_damage_mult(dmg_type: StringName) -> float:
	return DAMAGE_MULT.get(_material, DAMAGE_MULT[&"wood"]).get(dmg_type, 1.0)

## Shortest ground distance from pos to the footprint rectangle (0 inside).
func distance_to_footprint(pos: Vector3) -> float:
	var dx := maxf(maxf(_rect_min.x - pos.x, pos.x - _rect_max.x), 0.0)
	var dz := maxf(maxf(_rect_min.y - pos.z, pos.z - _rect_max.y), 0.0)
	return sqrt(dx * dx + dz * dz)

## World blocker kind this building currently registers.
func get_blocker_kind() -> StringName:
	if is_gate():
		return &"gate_open" if is_open else &"gate_closed"
	return &"wall" if is_wall() else &"building"

## Fog of war: enemy buildings appear once explored by the player and stay shown.
func is_visible_to_player() -> bool:
	return _revealed

func get_muzzle_position() -> Vector3:
	return global_position + Vector3(0, _height * 0.8, 0)


func take_damage(amount: float, dmg_type: StringName, source = null, _hit_pos = null) -> void:
	if not _alive or amount <= 0.0:
		return
	var src_team := -1
	if source != null and is_instance_valid(source) and "team" in source:
		src_team = source.team
	if dmg_type == &"fire" and is_flammable():
		if src_team >= 0:
			_igniter_team = src_team
		ignite(clampf(amount / 40.0, 0.25, 1.0))
	var dmg := amount * get_damage_mult(dmg_type)
	if dmg <= 0.0:
		return
	if src_team >= 0:
		_last_attacker_team = src_team
	_apply_damage(dmg, source, true)


func _apply_damage(dmg: float, source, direct: bool) -> void:
	hp -= dmg
	var now: float = eco.sim_time if eco else 0.0
	_pending_damage += dmg
	if now - _last_damage_signal >= 0.25:
		_last_damage_signal = now
		Events.building_damaged.emit(self, _pending_damage)
		_pending_damage = 0.0
	if direct and now - _last_attack_signal >= 1.0:
		_last_attack_signal = now
		Events.entity_attacked.emit(self, source if source != null and is_instance_valid(source) else null)
	if hp <= 0.0:
		hp = 0.0
		_destroy(false)
	else:
		_update_damage_visual()


## Called by builders: `work` is worker-seconds. Completes at build_progress 1.
func add_build_progress(work: float) -> void:
	if not _alive or is_constructed or work <= 0.0:
		return
	var frac := minf(work / maxf(0.1, float(def.get("build_time", 10.0))), 1.0 - build_progress)
	build_progress += frac
	hp = minf(max_hp, hp + frac * (1.0 - FOUNDATION_HP) * max_hp)
	if build_progress >= 0.9999:
		_finish_construction(false)
	else:
		_update_reveal()


## Build work from a specific worker: several builders are faster, with diminishing returns.
func contribute_build(squad, work: float) -> void:
	if eco:
		_builders[squad.get_instance_id()] = eco.frame
	var n := get_builder_count()
	add_build_progress(work * pow(float(maxi(1, n)), -0.3))


func get_builder_count() -> int:
	if eco == null:
		return _builders.size()
	var n := 0
	for id in _builders.keys():
		if eco.frame - int(_builders[id]) > 20:
			_builders.erase(id)
		else:
			n += 1
	return n


func _finish_construction(silent: bool) -> void:
	if is_constructed:
		return
	is_constructed = true
	build_progress = 1.0
	if silent:
		hp = max_hp
	_builders.clear()
	var smax := get_supply_max()
	if smax > 0.0:
		supply_stock = smax if def.get("supply_source", false) else smax * 0.3
	if _scaffold_inst:
		_scaffold_inst.queue_free()
		_scaffold_inst = null
	if _foundation_inst:
		_foundation_inst.queue_free()
		_foundation_inst = null
	_update_reveal()
	_show_parts(true)
	_update_stock_visual()
	_update_damage_visual()
	if eco:
		eco._on_building_completed(self, silent)
	Events.building_completed.emit(self)


## Restore hp (repair). Costs a little wood/stone. Returns hp actually restored.
func repair(amount: float) -> float:
	if not _alive or not is_constructed or amount <= 0.0 or hp >= max_hp:
		return 0.0
	var restore := minf(amount, max_hp - hp)
	var ts: TeamState = Game.team(team)
	if ts:
		var cost := get_repair_cost(restore)
		if not cost.is_empty():
			if not ts.can_afford(cost):
				return 0.0
			ts.spend(cost)
	hp += restore
	if hp >= max_hp - 0.01:
		hp = max_hp
		_scorch = 0.0
	_update_damage_visual()
	return restore


## Wood/stone needed to restore `hp_amount` hit points (30% of build cost for a full rebuild).
func get_repair_cost(hp_amount: float) -> Dictionary:
	var out := {}
	var cost: Dictionary = def.get("cost", {})
	for k in [&"wood", &"stone"]:
		var v := float(cost.get(k, cost.get(String(k), 0.0)))
		if v > 0.0:
			out[k] = v * 0.3 * hp_amount / max_hp
	return out


## Demolish immediately (player command); 75% refund when unfinished, salvage otherwise.
func demolish() -> void:
	if not _alive:
		return
	var ts: TeamState = Game.team(team)
	if ts:
		ts.refund(def.get("cost", {}), 0.75 if not is_constructed else 0.25 * get_health_fraction())
		for q in _queue:
			ts.refund(q.cost)
	_queue.clear()
	_destroy(true)


## Nearest walkable ground point beside the footprint, as seen from `from`.
func get_approach_point(from: Vector3) -> Vector3:
	var w = Game.world
	if w == null:
		return global_position
	var cands: Array = []
	for c: Vector2i in _ring:
		if w.is_walkable(c):
			var p: Vector3 = w.cell_to_world(c)
			cands.append([Vector2(p.x - from.x, p.z - from.z).length_squared(), p])
	if cands.is_empty():
		var edge := Vector3(clampf(from.x, _rect_min.x - 1.0, _rect_max.x + 1.0), from.y, clampf(from.z, _rect_min.y - 1.0, _rect_max.y + 1.0))
		return w.find_nearest_walkable(edge, 12.0)
	cands.sort_custom(func(a, b): return a[0] < b[0])
	for i in mini(3, cands.size()):
		if w.is_reachable(from, cands[i][1], team):
			return cands[i][1]
	return cands[0][1]


# ------------------------------------------------- production / research --

## Spends resources and pop. Returns false (and emits Events.alert) on failure.
func queue_production(unit_id: StringName) -> bool:
	var chk := can_train(unit_id)
	if not chk.ok:
		_alert(chk.alert, chk.reason)
		return false
	var u: Dictionary = Defs.unit(unit_id)
	var cost: Dictionary = u.get("cost", {})
	if not Game.team(team).spend(cost):
		return false
	_queue.append({id = unit_id, kind = &"train", progress = 0.0, time = maxf(0.1, float(u.get("train_time", 10.0))), cost = cost})
	if eco:
		eco._recalc_pop(team)
	Events.production_queued.emit(self, unit_id)
	return true


func queue_research(tech_id: StringName) -> bool:
	var chk := can_research(tech_id)
	if not chk.ok:
		_alert(chk.alert, chk.reason)
		return false
	var t: Dictionary = Defs.tech(tech_id)
	var cost: Dictionary = t.get("cost", {})
	if not Game.team(team).spend(cost):
		return false
	_queue.append({id = tech_id, kind = &"research", progress = 0.0, time = maxf(0.1, float(t.get("time", 30.0))), cost = cost})
	if eco:
		eco._set_researching(team, tech_id, self)
	Events.production_queued.emit(self, tech_id)
	return true


## {ok, reason, alert} — can this building train `unit_id` right now?
func can_train(unit_id: StringName) -> Dictionary:
	var u: Dictionary = Defs.unit(unit_id)
	if u.is_empty() or not (unit_id in def.get("trains", [])):
		return {ok = false, reason = "Cannot be trained here", alert = &"info"}
	if not _alive or not is_constructed:
		return {ok = false, reason = "Under construction", alert = &"info"}
	var ts: TeamState = Game.team(team)
	if ts == null:
		return {ok = false, reason = "No owner", alert = &"info"}
	for req in u.get("requires", []):
		if eco and eco.count_buildings(team, req) <= 0:
			return {ok = false, reason = "Requires %s" % Defs.building(req).get("name", String(req)), alert = &"info"}
	if u.get("unique", false) and eco and eco.has_unit_or_queued(team, unit_id):
		return {ok = false, reason = "Only one %s may take the field" % u.get("name", "of these"), alert = &"info"}
	if _queue.size() >= MAX_QUEUE:
		return {ok = false, reason = "Queue full", alert = &"info"}
	if eco:
		eco._recalc_pop(team)
	if ts.pop + int(u.get("pop", 0)) > ts.pop_cap:
		return {ok = false, reason = "Population limit", alert = &"pop_cap"}
	var missing := ts.missing_for(u.get("cost", {}))
	if missing != &"":
		return {ok = false, reason = "Not enough %s" % Defs.RESOURCE_NAMES.get(missing, String(missing)), alert = &"not_enough"}
	return {ok = true, reason = "", alert = &""}


func can_research(tech_id: StringName) -> Dictionary:
	var t: Dictionary = Defs.tech(tech_id)
	if t.is_empty() or not (tech_id in def.get("researches", [])):
		return {ok = false, reason = "Cannot be researched here", alert = &"info"}
	if not _alive or not is_constructed:
		return {ok = false, reason = "Under construction", alert = &"info"}
	var ts: TeamState = Game.team(team)
	if ts == null:
		return {ok = false, reason = "No owner", alert = &"info"}
	if ts.has_tech(tech_id):
		return {ok = false, reason = "Already researched", alert = &"info"}
	if eco and eco.is_researching(team, tech_id):
		return {ok = false, reason = "Research in progress", alert = &"info"}
	for req in t.get("requires", []):
		if not ts.has_tech(req):
			return {ok = false, reason = "Requires %s" % Defs.tech(req).get("name", String(req)), alert = &"info"}
	if _queue.size() >= MAX_QUEUE:
		return {ok = false, reason = "Queue full", alert = &"info"}
	var missing := ts.missing_for(t.get("cost", {}))
	if missing != &"":
		return {ok = false, reason = "Not enough %s" % Defs.RESOURCE_NAMES.get(missing, String(missing)), alert = &"not_enough"}
	return {ok = true, reason = "", alert = &""}


## Cancels a queue entry with full refund.
func cancel_queue(index: int) -> void:
	if index < 0 or index >= _queue.size():
		return
	var q: Dictionary = _queue[index]
	_queue.remove_at(index)
	var ts: TeamState = Game.team(team)
	if ts:
		ts.refund(q.cost)
	if q.kind == &"research" and eco:
		eco._set_researching(team, q.id, null)
	if eco:
		eco._recalc_pop(team)


## [{id, kind: &"train"|&"research", progress: 0..1, name, time}]
func get_queue() -> Array:
	var out := []
	for q in _queue:
		out.append({id = q.id, kind = q.kind, progress = q.progress, time = q.time,
			name = Defs.any(q.id).get("name", String(q.id))})
	return out


## Pop reserved by units waiting in this queue.
func get_queued_pop() -> int:
	var n := 0
	for q in _queue:
		if q.kind == &"train":
			n += int(Defs.unit(q.id).get("pop", 0))
	return n


func count_queued(id: StringName) -> int:
	var n := 0
	for q in _queue:
		if q.id == id:
			n += 1
	return n


func set_rally_point(pos: Vector3) -> void:
	rally_point = pos


func _tick_queue(dt: float) -> void:
	var q: Dictionary = _queue[0]
	q.progress = minf(1.0, q.progress + dt / q.time)
	if q.progress < 1.0:
		return
	_queue.remove_at(0)
	if q.kind == &"research":
		if eco:
			eco._set_researching(team, q.id, null)
		var ts: TeamState = Game.team(team)
		if ts:
			ts.grant_tech(q.id)
		Events.production_finished.emit(self, q.id, null)
		_alert(&"research_done", "%s researched" % Defs.tech(q.id).get("name", String(q.id)))
	else:
		_spawn_unit(q.id)


func _spawn_unit(unit_id: StringName) -> void:
	if Game.units == null:
		return
	var front := global_position + _model.basis * Vector3(0, 0, (float(def.get("size", Vector2i.ONE).y) * 0.5 + 2.0) * World.CELL)
	var toward: Vector3 = rally_point if rally_point != null else front
	var exit := get_approach_point(toward)
	var rp: Vector3
	if rally_point != null:
		rp = rally_point
	else:
		var out := exit - global_position
		out.y = 0.0
		rp = exit + (out.normalized() * 3.0 if out.length() > 0.1 else Vector3(0, 0, 3))
		if Game.world:
			rp = Game.world.find_nearest_walkable(Game.world.clamp_to_map(rp), 8.0)
	var squad = Game.units.spawn_squad(unit_id, team, exit, {rally = rp})
	var ts: TeamState = Game.team(team)
	if ts:
		ts.stats.squads_trained += 1
	if squad != null:
		var handled := false
		if rally_point != null and eco and squad.def.get("category", &"") == &"worker":
			handled = eco.assign_worker_at(squad, rp)
		if not handled:
			squad.order(&"move", {pos = rp})
	if eco:
		eco._recalc_pop(team)
	Events.production_finished.emit(self, unit_id, squad)
	_alert(&"unit_trained", "%s ready" % Defs.unit(unit_id).get("name", String(unit_id)))


## Everything this building can do right now, for menus and the AI:
## [{id, kind: &"train"|&"research"|&"special", name, desc, icon, cost: Dictionary,
##   enabled: bool, reason: String}]
## specials: &"toggle_gate", &"demolish", &"release_garrison", &"buy_<res>", &"sell_<res>"
func get_actions() -> Array:
	var out := []
	if not _alive:
		return out
	for uid: StringName in def.get("trains", []):
		var u: Dictionary = Defs.unit(uid)
		var chk := can_train(uid)
		out.append({id = uid, kind = &"train", name = u.get("name", String(uid)), desc = u.get("desc", ""),
			icon = u.get("icon", &""), cost = u.get("cost", {}), enabled = chk.ok, reason = chk.reason})
	for tid: StringName in def.get("researches", []):
		var t: Dictionary = Defs.tech(tid)
		var chk2 := can_research(tid)
		out.append({id = tid, kind = &"research", name = t.get("name", String(tid)), desc = t.get("desc", ""),
			icon = t.get("icon", &""), cost = t.get("cost", {}), enabled = chk2.ok, reason = chk2.reason})
	if def.get("trade", false):
		var rates: Dictionary = eco.get_trade_rates(team).get("resources", {}) if eco else {}
		var ts: TeamState = Game.team(team)
		for res in TRADE_GOODS:
			var r: Dictionary = rates.get(res, {sell = 40.0, buy = 100.0})
			var rname: String = Defs.RESOURCE_NAMES.get(res, String(res))
			var buy_cost := {&"gold": ceilf(r.buy)}
			var can_buy: bool = is_constructed and ts != null and ts.can_afford(buy_cost)
			out.append({id = StringName("buy_%s" % res), kind = &"special", name = "Buy %s" % rname,
				desc = "Buy %d %s for %d gold." % [Economy.TRADE_LOT, rname, int(ceilf(r.buy))], icon = &"coin", cost = buy_cost,
				enabled = can_buy, reason = "" if can_buy else ("Under construction" if not is_constructed else "Not enough Gold")})
			var sell_cost := {res: float(Economy.TRADE_LOT)}
			var can_sell: bool = is_constructed and ts != null and ts.can_afford(sell_cost)
			out.append({id = StringName("sell_%s" % res), kind = &"special", name = "Sell %s" % rname,
				desc = "Sell %d %s for %d gold." % [Economy.TRADE_LOT, rname, int(floorf(r.sell))], icon = &"coin", cost = sell_cost,
				enabled = can_sell, reason = "" if can_sell else ("Under construction" if not is_constructed else "Not enough %s" % rname)})
	if is_gate():
		out.append({id = &"toggle_gate", kind = &"special", name = "Unbar Gate" if gate_locked else "Bar Gate",
			desc = "Let the gate open for friends again." if gate_locked else "Lock the gate shut for everyone.",
			icon = &"gate", cost = {}, enabled = is_constructed, reason = "" if is_constructed else "Under construction"})
	if int(def.get("garrison", 0)) > 0:
		var has := not get_garrison().is_empty()
		out.append({id = &"release_garrison", kind = &"special", name = "Release Garrison", desc = "Order the troops inside to come out.",
			icon = &"door", cost = {}, enabled = has, reason = "" if has else "No garrison"})
	var is_keep: bool = def.get("unique", false) and def.has("supply_source")
	out.append({id = &"demolish", kind = &"special", name = "Demolish",
		desc = "Tear the building down for salvage." if is_constructed else "Abandon the works; most materials are recovered.",
		icon = &"hammer", cost = {}, enabled = not is_keep, reason = "The keep cannot be demolished" if is_keep else ""})
	return out


## Executes an action id from get_actions(). Returns success.
func do_action(action_id: StringName) -> bool:
	if not _alive:
		return false
	if action_id in def.get("trains", []):
		return queue_production(action_id)
	if action_id in def.get("researches", []):
		return queue_research(action_id)
	match action_id:
		&"toggle_gate":
			if not is_gate() or not is_constructed:
				return false
			toggle_gate()
			return true
		&"demolish":
			if def.get("unique", false) and def.has("supply_source"):
				return false
			demolish()
			return true
		&"release_garrison":
			if get_garrison().is_empty():
				return false
			release_garrison()
			return true
	var s := String(action_id)
	if def.get("trade", false) and is_constructed and eco:
		if s.begins_with("buy_"):
			return eco.trade(team, &"buy", StringName(s.trim_prefix("buy_")))
		if s.begins_with("sell_"):
			return eco.trade(team, &"sell", StringName(s.trim_prefix("sell_")))
	return false


func _alert(kind: StringName, text: String) -> void:
	if kind != &"" and team == Game.player_team:
		Events.alert.emit(kind, text, global_position)


# ------------------------------------------------------------------ fire --

func ignite(intensity: float = 1.0) -> void:
	if not _alive or not is_flammable():
		return
	if _fire > 0.0:
		_fire = clampf(maxf(_fire, intensity), 0.0, 1.0)
		return
	_fire = clampf(intensity, 0.15, 1.0)
	_fire_fuel = 28.0 + sqrt(max_hp) * 1.2
	_heat = 0.0
	Events.fire_started.emit(global_position)
	_attach_fire()
	if eco:
		eco._set_burning(self, true)


func is_burning() -> bool:
	return _fire > 0.0

func get_fire_intensity() -> float:
	return _fire

## Workers beating out the flames. Extinguishes at 0.
func douse(amount: float) -> void:
	if _fire <= 0.0:
		return
	_fire -= amount
	if _fire <= 0.0:
		_extinguish()


func _extinguish() -> void:
	var was := _fire_node != null or _fire != 0.0
	_fire = 0.0
	_fire_fuel = 0.0
	if _fire_node and is_instance_valid(_fire_node):
		_fire_node.queue_free()
	_fire_node = null
	if eco:
		eco._set_burning(self, false)
	if was:
		Events.fire_extinguished.emit(global_position)


func _attach_fire() -> void:
	var size := clampf(get_radius() * 0.6, 0.6, 3.5)
	var handle = null
	if Game.vfx != null and Game.vfx.has_method("attach_fire"):
		handle = Game.vfx.attach_fire(self, size, Vector3(0, _height * 0.4, 0))
	if handle == null or not is_instance_valid(handle):
		handle = Fx.make_fire(Vector3(_size.x * 0.7, _height * 0.6, _size.y * 0.7))
		add_child(handle)
	_fire_node = handle


## Heat from a neighbouring fire; ignites at 1.
func add_heat(amount: float) -> void:
	if not _alive or _fire > 0.0 or not is_flammable():
		return
	var now: float = eco.sim_time if eco else 0.0
	_heat = maxf(0.0, _heat - (now - _heat_time) * 0.03) + amount
	_heat_time = now
	if _heat >= 1.0:
		ignite(0.3)


func _tick_fire(dt: float) -> void:
	_fire = minf(1.0, _fire + 0.035 * dt)
	_fire_fuel -= dt
	_scorch = minf(1.0, _scorch + dt * 0.04)
	if _mesh_inst:
		_mesh_inst.set_instance_shader_parameter(&"scorch", _scorch)
	_fire_t += dt
	if eco:
		var near: Dictionary = eco.buildings_near_cells(cells, 2, self)
		for nb in near:
			if nb._igniter_team < 0:
				nb._igniter_team = _igniter_team
			var dist: int = near[nb]
			nb.add_heat(_fire * dt * 0.13 / float(dist * dist))
	if _fire_t >= 4.0:
		_fire_t = 0.0
		if _fire > 0.5 and Game.world:
			Game.world.ignite_area(global_position, get_radius() + 1.5)
	if _igniter_team >= 0:
		_last_attacker_team = _igniter_team
	_apply_damage((2.0 + max_hp * 0.006) * _fire * dt, null, false)
	if _alive and _fire_fuel <= 0.0:
		_extinguish()


# ----------------------------------------------------------------- gates --

## Bars / unbars the gate. A barred gate stays shut for everyone.
func toggle_gate() -> void:
	if not is_gate():
		return
	gate_locked = not gate_locked
	if gate_locked:
		_set_gate_open(false)
	else:
		_tick_gate(10.0)


func _tick_gate(dt: float) -> void:
	if gate_locked or Game.units == null:
		return
	var friend_near := false
	for s in Game.units.query_squads(global_position, 7.0, team):
		if not (eco and eco.is_garrisoned(s)):
			friend_near = true
			break
	var enemy_near: bool = not Game.units.query_enemies(global_position, 5.0, team).is_empty()
	if friend_near and not enemy_near:
		_gate_t = 1.0
		_set_gate_open(true)
	else:
		_gate_t -= dt
		if _gate_t <= 0.0 or enemy_near:
			_set_gate_open(false)


func _set_gate_open(open: bool) -> void:
	if is_open == open:
		return
	is_open = open
	if Game.world:
		Game.world.set_cells_blocked(blocked_cells, true, get_blocker_kind(), team)
	_animate_gate()


func _animate_gate() -> void:
	if _gate_tween and _gate_tween.is_valid():
		_gate_tween.kill()
	if _parts.is_empty() or not is_inside_tree():
		return
	_gate_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE)
	if _parts.has(&"leaf_l"):
		_gate_tween.tween_property(_parts[&"leaf_l"], "rotation:y", -1.75 if is_open else 0.0, 0.7)
		_gate_tween.tween_property(_parts[&"leaf_r"], "rotation:y", PI + 1.75 if is_open else PI, 0.7)
	elif _parts.has(&"portcullis"):
		_gate_tween.tween_property(_parts[&"portcullis"], "position:y", 2.3 if is_open else 0.0, 0.9)


# -------------------------------------------------------------- garrison --

## Called by a squad that reached this building on a &"garrison" order. Returns false if full/not allowed.
func garrison_squad(squad) -> bool:
	if not _alive or not is_constructed or not Game.is_valid_entity(squad) or squad.team != team:
		return false
	var g := get_garrison()
	if squad in g:
		return true
	if g.size() >= int(def.get("garrison", 0)):
		return false
	_garrison.append(squad)
	if eco:
		eco._set_garrisoned(squad, true)
	if squad.has_method("set_garrisoned"):
		squad.set_garrisoned(self)
	return true


func get_garrison() -> Array:
	var i := _garrison.size() - 1
	while i >= 0:
		if not Game.is_valid_entity(_garrison[i]):
			_garrison.remove_at(i)
		i -= 1
	return _garrison.duplicate()


func release_garrison() -> void:
	_eject_garrison(0.0)


func _eject_garrison(damage_per_soldier: float) -> void:
	var g := get_garrison()
	_garrison.clear()
	_garrison_cd.clear()
	for squad in g:
		if eco:
			eco._set_garrisoned(squad, false)
		if squad.has_method("set_garrisoned"):
			squad.set_garrisoned(null)
		var exit := get_approach_point(squad.get_center() if rally_point == null else rally_point)
		if damage_per_soldier > 0.0:
			var n: int = squad.get_soldier_count() if squad.has_method("get_soldier_count") else 1
			squad.take_damage(damage_per_soldier * n, &"blunt", null, global_position)
		if Game.is_valid_entity(squad):
			squad.order(&"move", {pos = exit})


# --------------------------------------------------------------- farming --

## Reserve (or refresh) a field slot for a worker. Returns slot index or -1 when full.
func farm_claim(squad) -> int:
	var slots := int(def.get("worker_slots", 0))
	if slots <= 0 or not _alive or not is_constructed:
		return -1
	var id: int = squad.get_instance_id()
	var frame: int = eco.frame if eco else 0
	if _farm_workers.has(id):
		_farm_workers[id].frame = frame
		return _farm_workers[id].slot
	_prune_farm_workers()
	if _farm_workers.size() >= slots:
		return -1
	var used := {}
	for k in _farm_workers:
		used[_farm_workers[k].slot] = true
	for s in slots:
		if not used.has(s):
			_farm_workers[id] = {slot = s, frame = frame}
			return s
	return -1


func farm_release(squad) -> void:
	_farm_workers.erase(squad.get_instance_id())


func farm_has_free_slot() -> bool:
	if not _alive or not is_constructed:
		return false
	_prune_farm_workers()
	return _farm_workers.size() < int(def.get("worker_slots", 0))


func _prune_farm_workers() -> void:
	if eco == null:
		return
	for k in _farm_workers.keys():
		if eco.frame - int(_farm_workers[k].frame) > 20:
			_farm_workers.erase(k)


## World position in the field for a slot; `alt` picks the far end of the furrow.
func get_farm_slot_pos(slot: int, alt: bool = false) -> Vector3:
	var s: Vector2i = def.get("size", Vector2i.ONE)
	var w := s.x * World.CELL
	var d := s.y * World.CELL
	var slots := maxi(1, int(def.get("worker_slots", 1)))
	var x := -w * 0.5 + 0.8 + (w - 1.6) * (float(slot) / float(maxi(1, slots - 1)) if slots > 1 else 0.5)
	var z := (d * 0.5 - 0.9) if alt else (-d * 0.5 + World.CELL + 0.9)
	var p := global_position + _model.basis * Vector3(x, 0, z)
	return Game.world.snap_to_ground(p) if Game.world else p


## Field work advances the crop (visual only; income is paid by the worker logic).
func farm_work(dt: float) -> void:
	_growth += dt / 45.0
	if _growth >= 1.0:
		_growth = 0.12
	if absf(_growth - _growth_shown) > 0.04:
		_update_crops()


## Workers currently assigned (farms).
func get_worker_count() -> int:
	_prune_farm_workers()
	return _farm_workers.size()


# ---------------------------------------------------------------- supply --

func get_supply_max() -> float:
	return float(def.get("supply_stock", 0.0)) if float(def.get("supply_radius", 0.0)) > 0.0 else 0.0

func get_supply_fraction() -> float:
	var m := get_supply_max()
	return clampf(supply_stock / m, 0.0, 1.0) if m > 0.0 else 0.0

## Adds (or with a negative amount removes) stock; returns the amount actually moved.
func add_supply(amount: float) -> float:
	var before := supply_stock
	supply_stock = clampf(supply_stock + amount, 0.0, get_supply_max())
	_update_stock_visual()
	return supply_stock - before


func set_supply_overlay(on: bool) -> void:
	var radius := float(def.get("supply_radius", 0.0))
	if radius <= 0.0:
		return
	if on and _ring_inst == null:
		_ring_inst = MeshInstance3D.new()
		var k := Models.Kit.new(1)
		var seg := 72
		for i in seg:
			if i % 3 == 2:
				continue
			var a0 := TAU * i / seg
			var a1 := TAU * (i + 1) / seg
			k.quad(Vector3(cos(a0), 0, sin(a0)) * (radius - 0.35), Vector3(cos(a0), 0, sin(a0)) * radius,
				Vector3(cos(a1), 0, sin(a1)) * radius, Vector3(cos(a1), 0, sin(a1)) * (radius - 0.35), Color.WHITE)
		_ring_inst.mesh = k.commit()
		var c := Game.team_color(team).lightened(0.35)
		c.a = 0.4
		_ring_inst.material_override = Mats.ring(c)
		_ring_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_ring_inst.position.y = 0.12
		add_child(_ring_inst)
	if _ring_inst:
		_ring_inst.visible = on and is_constructed


# ------------------------------------------------------------------ tick --

## True while Economy must tick this building.
func wants_tick() -> bool:
	if not _alive:
		return false
	if _fire > 0.0:
		return true
	if is_wall() and not is_gate():
		return false
	return true


## Called by Economy every Economy.TICK seconds (never per frame).
func tick(dt: float) -> void:
	if not _alive:
		return
	if _fire > 0.0:
		_tick_fire(dt)
		if not _alive:
			return
	if not is_constructed:
		return
	if not _queue.is_empty():
		_tick_queue(dt)
	if def.has("attack"):
		_tick_defence(dt)
	if is_gate():
		_tick_gate(dt)
	if def.has("aura"):
		_aura_t -= dt
		if _aura_t <= 0.0:
			_aura_t = 1.0
			_tick_aura()
	if def.get("supply_source", false) and supply_stock < get_supply_max():
		add_supply(Economy.KEEP_SUPPLY_REGEN * dt)


func _tick_defence(dt: float) -> void:
	_atk_cd -= dt
	for id in _garrison_cd:
		_garrison_cd[id] -= dt
	if _atk_cd > 0.0 or Game.units == null:
		return
	var atk: Dictionary = def.attack
	var rng := float(atk.get("range", 20.0))
	var target = _find_target(rng)
	if target == null:
		_atk_cd = 0.4
		return
	_atk_cd = float(atk.get("cooldown", 2.0))
	var muzzle := get_muzzle_position()
	var spec := {damage = atk.get("damage", 10.0), type = atk.get("type", &"pierce"),
		projectile = atk.get("projectile", &"arrow"), accuracy = atk.get("accuracy", 0.8)}
	Game.units.fire_projectile(muzzle, target, spec, team, self)
	fired.emit(target)
	# Garrisoned missile troops add their own volleys.
	for squad in get_garrison():
		var r: Dictionary = squad.def.get("ranged", {})
		if r.is_empty():
			continue
		var sid: int = squad.get_instance_id()
		if float(_garrison_cd.get(sid, 0.0)) > 0.0:
			continue
		if "ammo" in squad and int(squad.ammo) <= 0 and int(r.get("ammo", 0)) > 0:
			continue
		_garrison_cd[sid] = float(r.get("cooldown", 3.0))
		var n: int = squad.get_soldier_count() if squad.has_method("get_soldier_count") else 1
		var shots := clampi(int(ceil(n / 3.0)), 1, 4)
		var gspec := {damage = r.get("damage", 8.0), type = r.get("type", &"pierce"), projectile = r.get("projectile", &"arrow"),
			accuracy = r.get("accuracy", 0.7), armor_pierce = r.get("armor_pierce", 0.0)}
		for i in shots:
			Game.units.fire_projectile(muzzle + Vector3(randf_range(-0.6, 0.6), 0, randf_range(-0.6, 0.6)), target, gspec, team, self)
			fired.emit(target)


func _find_target(rng: float):
	var best = null
	var best_d := INF
	for s in Game.units.query_enemies(global_position, rng, team):
		if not Game.is_valid_entity(s) or (eco and eco.is_garrisoned(s)):
			continue
		var p: Vector3 = s.get_center()
		var d := global_position.distance_squared_to(p)
		if d >= best_d:
			continue
		if Game.world and not Game.world.is_visible_to(team, p):
			continue
		best = s
		best_d = d
	return best


func _tick_aura() -> void:
	if Game.units == null:
		return
	var aura: Dictionary = def.aura
	for s in Game.units.query_squads(global_position, float(aura.get("radius", 20.0)), team):
		if not Game.is_valid_entity(s):
			continue
		var n: int = s.get_soldier_count() if s.has_method("get_soldier_count") else 1
		if s.has_method("heal"):
			s.heal(float(aura.get("heal", 0.0)) * n)
		if s.has_method("add_morale"):
			s.add_morale(float(aura.get("morale", 0.0)) * 0.1)


# ------------------------------------------------------------ destruction --

func _destroy(demolished: bool) -> void:
	if not _alive:
		return
	_alive = false
	hp = 0.0
	var was_burning := _fire > 0.0
	_fire = 0.0
	if _fire_node and is_instance_valid(_fire_node):
		_fire_node.queue_free()
	_fire_node = null
	_eject_garrison(0.0 if demolished else 10.0)
	var ts: TeamState = Game.team(team)
	for q in _queue:
		if q.kind == &"research" and eco:
			eco._set_researching(team, q.id, null)
	_queue.clear()
	if not demolished:
		if ts:
			ts.stats.buildings_lost += 1
		var at: TeamState = Game.team(_last_attacker_team) if _last_attacker_team >= 0 and _last_attacker_team != team else null
		if at:
			at.stats.buildings_razed += 1
	if eco:
		eco._on_building_destroyed(self)
	elif Game.world:
		Game.world.set_cells_blocked(blocked_cells, false, get_blocker_kind(), team)
	remove_from_group("buildings")
	remove_from_group("selectable")
	remove_from_group("team_%d" % team)
	if was_burning:
		Events.fire_extinguished.emit(global_position)
	Events.structure_collapsed.emit(global_position, get_radius())
	Events.building_destroyed.emit(self)
	if not demolished and _size.x * _size.y >= 4 and is_constructed and Game.units:
		for s in Game.units.query_squads(global_position, get_radius() + 1.5):
			if Game.is_valid_entity(s) and not (eco and eco.is_garrisoned(s)):
				s.take_damage(12.0 + _size.x * _size.y * 2.0, &"blunt", null, global_position)
	_play_collapse()


func _play_collapse() -> void:
	if _ring_inst:
		_ring_inst.visible = false
	if _scaffold_inst:
		_scaffold_inst.visible = false
	if not is_inside_tree():
		queue_free()
		return
	var stone := _material == &"stone"
	var tw := create_tween()
	if _revealed and not Game.headless:
		var rubble := MeshInstance3D.new()
		rubble.mesh = Models.rubble_mesh(_size, stone)
		rubble.material_override = Mats.building()
		rubble.set_instance_shader_parameter(&"scorch", 0.35 if not stone else 0.1)
		rubble.scale = Vector3(1, 0.05, 1)
		add_child(rubble)
		var debris_mesh := Models.debris_mesh(stone)
		var count := clampi(3 + _size.x * _size.y * 2, 4, 14)
		tw.set_parallel(true)
		tw.tween_property(_model, "scale:y", 0.04, 0.85).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_property(_model, "rotation:z", randf_range(-0.22, 0.22), 0.85)
		tw.tween_property(_model, "position:y", -0.3, 0.85).set_ease(Tween.EASE_IN)
		tw.tween_property(rubble, "scale:y", 1.0, 0.5).set_delay(0.45)
		for i in count:
			var d := MeshInstance3D.new()
			d.mesh = debris_mesh
			d.material_override = Mats.building()
			d.set_instance_shader_parameter(&"scorch", _scorch)
			d.position = Vector3(randf_range(-0.4, 0.4) * _size.x, randf_range(0.3, 0.8) * _height, randf_range(-0.4, 0.4) * _size.y)
			d.rotation = Vector3(randf() * TAU, randf() * TAU, randf() * TAU)
			add_child(d)
			var ang := randf() * TAU
			var dist := get_radius() * randf_range(0.5, 1.3) + 0.6
			var land := Vector3(cos(ang) * dist, 0.1, sin(ang) * dist)
			var t := randf_range(0.55, 1.0)
			tw.tween_property(d, "position:x", land.x, t)
			tw.tween_property(d, "position:z", land.z, t)
			tw.tween_property(d, "position:y", d.position.y + randf_range(0.5, 1.6), t * 0.4).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
			tw.tween_property(d, "position:y", 0.1, t * 0.6).set_delay(t * 0.4).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
			tw.tween_property(d, "rotation:x", d.rotation.x + randf_range(-5, 5), t)
			tw.tween_property(d, "scale", Vector3.ONE * 0.01, 1.5).set_delay(6.0 + randf() * 3.0)
		tw.set_parallel(false)
		tw.tween_callback(_model.hide).set_delay(1.0)
		tw.tween_interval(22.0)
		tw.tween_property(rubble, "position:y", -0.8, 4.0)
	else:
		_model.hide()
		tw.tween_interval(0.5)
	tw.tween_callback(queue_free)


# --------------------------------------------------------------- visuals --

func _build_visuals() -> void:
	_model = Node3D.new()
	_model.name = "Model"
	add_child(_model)
	var wall_piece := is_wall() and not is_gate()
	if not wall_piece:
		_model.rotation.y = -rot_steps * PI * 0.5
	_mesh_inst = MeshInstance3D.new()
	_mesh_inst.material_override = Mats.building()
	_model.add_child(_mesh_inst)
	var tc := Game.team_color(team)
	if wall_piece:
		set_wall_mask(0)
	else:
		var m := Models.building_mesh(def_id, tc)
		_mesh_inst.mesh = m.mesh
		_height = maxf(1.0, m.height)
		var base_size: Vector2i = def.get("size", Vector2i.ONE)
		_scaffold_inst = MeshInstance3D.new()
		_scaffold_inst.mesh = Models.scaffold_mesh(base_size, _height)
		_scaffold_inst.material_override = Mats.scaffold()
		_model.add_child(_scaffold_inst)
		_foundation_inst = MeshInstance3D.new()
		_foundation_inst.mesh = Models.foundation_mesh(base_size)
		_foundation_inst.material_override = Mats.scaffold()
		_model.add_child(_foundation_inst)
		_build_parts(tc)
	_update_reveal()
	_show_parts(false)


func _add_part(key: StringName, mesh: ArrayMesh, pos: Vector3, yaw: float = 0.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = Mats.building()
	mi.position = pos
	mi.rotation.y = yaw
	_model.add_child(mi)
	_parts[key] = mi
	return mi


func _build_parts(tc: Color) -> void:
	var s: Vector2i = def.get("size", Vector2i.ONE)
	var w := s.x * World.CELL
	var d := s.y * World.CELL
	if is_gate():
		if _material == &"stone":
			_add_part(&"portcullis", Models.part_mesh(&"portcullis"), Vector3.ZERO)
		else:
			var hx := w * 0.5 - 0.5
			_add_part(&"leaf_l", Models.part_mesh(&"palisade_leaf"), Vector3(-hx, 0, 0))
			_add_part(&"leaf_r", Models.part_mesh(&"palisade_leaf"), Vector3(hx, 0, 0), PI)
	if def.has("produces") and def.has("worker_slots"):
		_add_part(&"crops", Models.part_mesh(&"crops"), Vector3(0, 0, -d * 0.5 + 2.1))
	if get_supply_max() > 0.0 and not def.get("supply_source", false):
		for i in 4:
			_add_part(StringName("stock_%d" % i), Models.part_mesh(StringName("stock_%d" % i), tc), Vector3.ZERO)
	if def_id == &"blacksmith":
		var smoke := Fx.make_smoke(1.0)
		smoke.position = Vector3(1.25, 4.2, -d * 0.5 + 0.95)
		_model.add_child(smoke)
		_parts[&"smoke"] = smoke


func _show_parts(on: bool) -> void:
	for key in _parts:
		_parts[key].visible = on
	if on:
		_update_crops()
		_stock_level = -1
		_update_stock_visual()


func _update_reveal() -> void:
	if _mesh_inst == null:
		return
	var y := 1000.0 if is_constructed else lerpf(0.22, _height + 0.4, build_progress)
	_mesh_inst.set_instance_shader_parameter(&"reveal_y", y)


func _update_damage_visual() -> void:
	var frac := get_health_fraction()
	var stage := 0
	if is_constructed:
		stage = 2 if frac <= 0.33 else (1 if frac <= 0.66 else 0)
	if stage == _damage_stage and _mesh_inst != null:
		return
	_damage_stage = stage
	if _mesh_inst == null:
		return
	_mesh_inst.set_instance_shader_parameter(&"damage", [0.0, 0.28, 0.75][stage])
	_mesh_inst.set_instance_shader_parameter(&"scorch", _scorch)
	# Battered timber buildings sag; stone just loses its crown.
	var lean: float = [0.0, 0.02, 0.06][stage] if _material == &"wood" and not is_wall() else 0.0
	_mesh_inst.rotation.z = lean
	_mesh_inst.rotation.x = -lean * 0.6


func _update_crops() -> void:
	if not _parts.has(&"crops"):
		return
	_growth_shown = _growth
	_parts[&"crops"].scale = Vector3(1, clampf(_growth, 0.05, 1.0), 1)


func _update_stock_visual() -> void:
	if not _parts.has(&"stock_0"):
		return
	var f := get_supply_fraction()
	var level := 0
	for th in [0.02, 0.28, 0.55, 0.8]:
		if f >= th:
			level += 1
	if level == _stock_level:
		return
	_stock_level = level
	for i in 4:
		_parts[StringName("stock_%d" % i)].visible = is_constructed and i < level


## Auto-connecting wall segments: swap to the piece matching the neighbour mask.
func set_wall_mask(mask: int) -> void:
	if mask == _wall_mask or _mesh_inst == null:
		return
	_wall_mask = mask
	var m := Models.wall_mesh(def_id, mask, Game.team_color(team))
	_mesh_inst.mesh = m.mesh
	_height = maxf(1.0, m.height)
	_update_reveal()


func _set_revealed(on: bool) -> void:
	_revealed = on
	visible = on
