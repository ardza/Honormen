class_name SkirmishRules
extends Node
## Match rules: spawns the starting bases and decides victory.
##
## Modes (config.mode):
##   &"skirmish"  Every team starts with a keep, five peasants and a small guard.
##                A team is defeated when its keep is destroyed; the last team
##                standing wins. The human loses the moment their keep falls.
##                With config.sandbox = true nothing is spawned at all (tests).
##                Unless config.holdings = false a MatchDirector (`director`) adds
##                holdings to capture, brigands, edicts, timed events and a second
##                way to win: domination (hold most holdings for two minutes).
##   &"siege"     "Hold the Keep". The defender (Game.player_team) starts in a
##                palisaded, garrisoned position with extra stores. Every other
##                team is an attacker with no economy: it owns a war camp (supply
##                depot) at its start position and a forward siege camp, both kept
##                stocked by the rules, and receives escalating reinforcement
##                waves (rams from the 2nd wave, mangonels later). The defender
##                wins by surviving the countdown and loses if the keep falls.
##                Burning the siege camp starves the assault.
##
## Public API:
##   setup(config)
##   get_scores() -> {team_id: {military, economy, technology, total}}
##   get_objective_text() -> String        one line for the HUD
##   get_time_left() -> float              seconds; -1 when the match is untimed
##   get_mode() -> StringName
##   get_wave_info() -> {index, next_in}   siege only ({} otherwise)
##   get_defender() -> int                 siege defender team, -1 in skirmish
##   director                              MatchDirector or null (siege, sandbox, holdings off)
##   declare_victory(team, reason)         ends the match for `team` (domination)
##   get_report() -> String                holdings / timeline line for --report

const DirectorScript := preload("res://src/modes/match_director.gd")

const START_PEASANTS := 5
const SIEGE_MINUTES := {&"easy": 12.0, &"normal": 15.0, &"hard": 18.0}
const SIEGE_WAVE_GAP := {&"easy": 95.0, &"normal": 80.0, &"hard": 70.0}
const SIEGE_STRENGTH := {&"easy": 0.75, &"normal": 1.0, &"hard": 1.3}
const SIEGE_BONUS := {&"food": 600.0, &"wood": 600.0, &"stone": 300.0, &"iron": 150.0, &"gold": 200.0}
const SIEGE_FIRST_WAVE := 45.0
const SIEGE_MAX_ATTACKERS := 36    # living attacker squads per team (performance cap)
const WALL_RING := 11              # palisade ring half-size in cells

var mode: StringName = &"skirmish"
var difficulty: StringName = &"normal"
var defender: int = -1
var wave_index: int = 0
var director = null

var _time: float = 0.0             # own clock: pauses with the tree
var _time_limit: float = -1.0
var _next_wave: float = -1.0
var _next_check: float = 1.0
var _next_restock: float = 0.0
var _ended: bool = false
var _had_keep: Dictionary = {}     # team id -> true once it owned a keep
var _camps: Array = []             # attacker depots the rules keep stocked
var _evaluate_queued: bool = false


func setup(config: Dictionary) -> void:
	mode = config.get("mode", &"skirmish")
	difficulty = config.get("difficulty", &"normal")
	if config.get("sandbox", false):
		# Empty field: no bases, no waves, nobody can be defeated.
		mode = &"skirmish"
	elif mode == &"siege":
		_setup_siege(config)
	else:
		mode = &"skirmish"
		for t in Game.teams:
			_spawn_base(t, config.get("start_resources", &"standard") != &"low")
		if config.get("holdings", true) and Game.units != null and Game.economy != null:
			director = DirectorScript.new()
			director.name = "Director"
			add_child(director)
			director.setup(self, config)
	Events.building_destroyed.connect(_on_building_destroyed)


# ---------------------------------------------------------------- queries --

func get_mode() -> StringName:
	return mode


func get_defender() -> int:
	return defender


func get_time_left() -> float:
	if _time_limit < 0.0:
		return -1.0
	return maxf(0.0, _time_limit - _time)


func get_wave_info() -> Dictionary:
	if mode != &"siege":
		return {}
	return {index = wave_index, next_in = maxf(0.0, _next_wave - _time)}


func get_objective_text() -> String:
	if mode == &"siege":
		var left := int(ceil(get_time_left()))
		@warning_ignore("integer_division")
		var clock := "%d:%02d" % [left / 60, left % 60]
		if Game.player_team == defender:
			return "Hold the keep — %s remaining (wave %d)" % [clock, wave_index]
		return "Take the keep before time runs out — %s" % clock
	var alive := 0
	for t in Game.teams:
		if not t.defeated and t.id != Game.player_team:
			alive += 1
	var text := "Destroy the enemy keep" if alive <= 1 else "Destroy the enemy keeps (%d houses remain)" % alive
	if director != null and int(director.get_domination().need) > 0:
		text += ", or hold %d of %d holdings" % [int(director.get_domination().need), director.get_points().size()]
	return text


func get_report() -> String:
	return director.get_report() if director != null else ""


func declare_victory(team_id: int, reason: String) -> void:
	_finish(team_id, reason)


## Score breakdown per team for the end screen.
func get_scores() -> Dictionary:
	var out := {}
	for t in Game.teams:
		var army := 0.0
		var workers := 0
		if Game.units != null:
			for s in Game.units.get_squads(t.id):
				if not Game.is_valid_entity(s):
					continue
				if s.def.get("category", &"") == &"worker":
					workers += 1
				else:
					army += _cost_value(s.def.get("cost", {})) * clampf(s.get_health_fraction(), 0.0, 1.0)
		var estate := 0.0
		if Game.economy != null:
			for b in Game.economy.get_buildings(t.id):
				if Game.is_valid_entity(b) and b.is_constructed:
					estate += _cost_value(b.def.get("cost", {}))
		var st: Dictionary = t.stats
		var military := int(float(st.get("kills", 0)) * 10.0 + float(st.get("buildings_razed", 0)) * 40.0 + army / 5.0)
		var economy := int(float(st.get("gathered", 0.0)) / 10.0 + float(st.get("buildings_built", 0)) * 20.0
				+ estate / 10.0 + workers * 10.0)
		var technology: int = t.techs.size() * 100
		out[t.id] = {military = military, economy = economy, technology = technology,
			total = military + economy + technology}
	return out


func _cost_value(cost: Dictionary) -> float:
	var v := 0.0
	for k in cost:
		v += float(cost[k])
	return v


# --------------------------------------------------------- starting bases --

func _start_pos(team_id: int) -> Vector3:
	var sp: Array = Game.world.map_data.get("start_positions", [])
	if team_id >= 0 and team_id < sp.size():
		return sp[team_id]
	# More teams than the map knows: spread the extras on a circle.
	var size: Vector2 = Game.world.map_size
	var a := TAU * float(team_id) / maxf(1.0, float(Game.teams.size())) + 0.6
	return Game.world.snap_to_ground(Vector3(size.x * 0.5 + cos(a) * size.x * 0.34, 0.0,
			size.y * 0.5 + sin(a) * size.y * 0.34))


func _toward_centre(pos: Vector3) -> Vector3:
	var size: Vector2 = Game.world.map_size
	var d := Vector3(size.x * 0.5, 0.0, size.y * 0.5) - pos
	d.y = 0.0
	return d.normalized() if d.length() > 1.0 else Vector3(1, 0, 0)


func _walkable(pos: Vector3) -> Vector3:
	return Game.world.find_nearest_walkable(Game.world.clamp_to_map(pos, 3.0), 20.0)


func _spawn(def_id: StringName, team_id: int, pos: Vector3, opts: Dictionary = {}):
	return Game.units.spawn_squad(def_id, team_id, _walkable(pos), opts)


## Keep, peasants in a loose arc behind it and a guard on the side facing the map.
func _spawn_base(t: TeamState, with_archers: bool) -> void:
	var pos := _start_pos(t.id)
	var keep = Game.economy.place_building(&"keep", t.id, pos, 0, true)
	if keep != null:
		_had_keep[t.id] = true
	var fwd := _toward_centre(pos)
	var right := fwd.cross(Vector3.UP)
	for i in START_PEASANTS:
		var side := (float(i) - (START_PEASANTS - 1) * 0.5) * 3.0
		_spawn(&"peasant", t.id, pos - fwd * 10.0 + right * side)
	_spawn(&"levy_spearmen", t.id, pos + fwd * 13.0 - right * 5.0, {facing = fwd})
	if with_archers:
		_spawn(&"archers", t.id, pos + fwd * 11.0 + right * 6.0, {facing = fwd})
		# A second spear levy: enough to march on the nearest holding in the first minute.
		if mode == &"skirmish":
			_spawn(&"levy_spearmen", t.id, pos + fwd * 16.0 + right * 14.0, {facing = fwd})


# ------------------------------------------------------------------ siege --

func _setup_siege(config: Dictionary) -> void:
	defender = Game.player_team
	if Game.team(defender) == null and not Game.teams.is_empty():
		defender = Game.teams[0].id
	_time_limit = float(SIEGE_MINUTES.get(difficulty, 15.0)) * 60.0
	_next_wave = SIEGE_FIRST_WAVE
	var dpos := _start_pos(defender)
	for t in Game.teams:
		if t.id == defender:
			_spawn_base(t, true)
			for r in SIEGE_BONUS:
				t.resources[r] = float(t.resources.get(r, 0.0)) + float(SIEGE_BONUS[r])
			_fortify(t, dpos)
		else:
			for r in t.resources:
				t.resources[r] = 0.0
			_spawn_war_camp(t, dpos)
	Events.resources_changed.emit(defender)
	if config.get("start_resources", &"standard") == &"high":
		_spawn(&"men_at_arms", defender, dpos - _toward_centre(dpos) * 12.0)


func _spawn_war_camp(t: TeamState, defender_pos: Vector3) -> void:
	var pos := _start_pos(t.id)
	var eco = Game.economy
	var camp = eco.place_building(&"supply_depot", t.id, pos, 0, true)
	if camp != null:
		_camps.append(camp)
	# Forward siege camp on the road to the keep, outside bowshot.
	var to_att := pos - defender_pos
	to_att.y = 0.0
	var dist := to_att.length()
	if dist > 150.0:
		var fpos := _walkable(defender_pos + to_att.normalized() * clampf(dist * 0.4, 70.0, 95.0))
		var check: Dictionary = eco.can_place(&"supply_depot", t.id, fpos, 0)
		if check.get("ok", true):
			var fwd_camp = eco.place_building(&"supply_depot", t.id, check.get("pos", fpos), 0, true)
			if fwd_camp != null:
				_camps.append(fwd_camp)
	var fwd := -to_att.normalized() if dist > 1.0 else Vector3(1, 0, 0)
	_spawn(&"levy_spearmen", t.id, pos + fwd * 8.0, {facing = fwd})
	_spawn(&"archers", t.id, pos + fwd * 4.0 + fwd.cross(Vector3.UP) * 8.0, {facing = fwd})


## Defender's prepared position: palisade ring with two gates, corner towers,
## barracks, archery range, two cottages and a garrison.
func _fortify(t: TeamState, pos: Vector3) -> void:
	var eco = Game.economy
	var world = Game.world
	var c: Vector2i = world.world_to_cell(pos)
	var cell_m: float = world.cell_to_world(Vector2i(1, 0)).x - world.cell_to_world(Vector2i(0, 0)).x
	if cell_m <= 0.0:
		cell_m = 2.0
	var r := WALL_RING
	var fwd := _toward_centre(pos)
	# Gates on the two sides the keep's road would use: facing the map and the side.
	var gate_cells := {}
	var gate_sides: Array[Vector2i] = []
	gate_sides.append(Vector2i(int(signf(fwd.x)) if absf(fwd.x) >= absf(fwd.z) else 0,
			int(signf(fwd.z)) if absf(fwd.z) > absf(fwd.x) else 0))
	gate_sides.append(Vector2i(-gate_sides[0].y, gate_sides[0].x))
	for side in gate_sides:
		if side == Vector2i.ZERO:
			continue
		var along := Vector2i(absi(side.y), absi(side.x))      # direction the wall runs
		var a: Vector2i = c + side * r - along
		var b: Vector2i = c + side * r
		var gpos: Vector3 = (world.cell_to_world(a) + world.cell_to_world(b)) * 0.5
		var rot := 0 if along.x != 0 else 1
		if eco.has_method("snap_placement"):
			gpos = eco.snap_placement(&"palisade_gate", gpos, rot)
		var gate = eco.place_building(&"palisade_gate", t.id, gpos, rot, true)
		gate_cells[a] = true
		gate_cells[b] = true
		if gate != null:
			for gc in gate.cells:
				gate_cells[gc] = true
	for i in range(-r, r + 1):
		for cell in [Vector2i(c.x + i, c.y - r), Vector2i(c.x + i, c.y + r),
				Vector2i(c.x - r, c.y + i), Vector2i(c.x + r, c.y + i)]:
			if gate_cells.has(cell):
				continue
			gate_cells[cell] = true          # also dedupes the corners
			if world.is_buildable(cell):
				eco.place_building(&"palisade", t.id, world.cell_to_world(cell), 0, true)
	var inner := float(r - 2) * cell_m
	for corner in [Vector3(1, 0, 1), Vector3(1, 0, -1), Vector3(-1, 0, 1), Vector3(-1, 0, -1)]:
		_place_checked(&"watchtower", t.id, pos + corner * inner)
	var right := fwd.cross(Vector3.UP)
	var ax := Vector3(1, 0, 0) if absf(right.x) >= absf(right.z) else Vector3(0, 0, 1)
	_place_checked(&"barracks", t.id, pos + ax * 13.0)
	_place_checked(&"archery_range", t.id, pos - ax * 13.0)
	var back := Vector3(-gate_sides[0].x, 0, -gate_sides[0].y)
	_place_checked(&"house", t.id, pos + back * 13.0 + ax * 4.0)
	_place_checked(&"house", t.id, pos + back * 13.0 - ax * 4.0)
	var front := -back
	_spawn(&"levy_spearmen", t.id, pos + front * 15.0 + ax * 6.0, {facing = front})
	_spawn(&"archers", t.id, pos + front * 12.0 - ax * 8.0, {facing = front})
	_spawn(&"men_at_arms", t.id, pos + front * 9.0 + ax * 9.0, {facing = front})


func _place_checked(def_id: StringName, team_id: int, pos: Vector3):
	var eco = Game.economy
	if eco.has_method("snap_placement"):
		pos = eco.snap_placement(def_id, pos, 0)
	return eco.place_building(def_id, team_id, pos, 0, true)


func _attackers() -> Array:
	var out := []
	for t in Game.teams:
		if t.id != defender and not t.defeated:
			out.append(t)
	return out


## Wave n (0-based): a growing budget spent on a pool that widens over time,
## plus scripted engines so the walls can always be answered.
func wave_composition(n: int) -> Array[StringName]:
	var out: Array[StringName] = []
	var pool: Array[StringName] = [&"levy_spearmen", &"archers"]
	if n >= 2:
		pool.append(&"men_at_arms")
		pool.append(&"hobelars")
	if n >= 4:
		pool.append(&"crossbowmen")
		pool.append(&"knights")
	var budget: float = (260.0 + 150.0 * n) * float(SIEGE_STRENGTH.get(difficulty, 1.0))
	var i := n            # rotate through the pool so waves differ
	while budget > 0.0 and out.size() < 9:
		var id: StringName = pool[i % pool.size()]
		out.append(id)
		budget -= _cost_value(Defs.cost_of(id))
		i += 1
	if n >= 1:
		out.append(&"battering_ram")
	if n >= 5:
		out.append(&"battering_ram")
	if n >= 4 and n % 2 == 0:
		out.append(&"mangonel")
	if n == 6:
		out.append(&"lord")
	return out


func _spawn_wave() -> void:
	var gap: float = float(SIEGE_WAVE_GAP.get(difficulty, 80.0))
	_next_wave = _time + maxf(45.0, gap - wave_index * 2.0)
	var units := wave_composition(wave_index)
	wave_index += 1
	var dpos := _start_pos(defender)
	var keep = Game.economy.get_keep(defender)
	if Game.is_valid_entity(keep):
		dpos = keep.get_center()
	for t in _attackers():
		var living: int = Game.units.get_squads(t.id).size()
		var pos := _start_pos(t.id)
		var fwd := dpos - pos
		fwd.y = 0.0
		fwd = fwd.normalized() if fwd.length() > 1.0 else Vector3(1, 0, 0)
		var right := fwd.cross(Vector3.UP)
		var k := 0
		for id in units:
			if living + k >= SIEGE_MAX_ATTACKERS:
				break
			if id == &"lord" and _has_unit(t.id, &"lord"):
				continue
			@warning_ignore("integer_division")
			var spot := pos + fwd * (6.0 + 7.0 * float(k / 4)) + right * ((k % 4) - 1.5) * 8.0
			var s = _spawn(id, t.id, spot, {facing = fwd})
			k += 1
			# Without a commander the wave still marches; an AICommander takes over on its next tick.
			if s != null and not t.is_ai:
				s.order(&"attack_move", {pos = dpos})
			elif s != null and Game.ais.is_empty():
				s.order(&"attack_move", {pos = dpos})
	if Game.player_team == defender:
		Events.alert.emit(&"info", "Wave %d marches on the keep" % wave_index, _start_pos(_attackers()[0].id) \
				if not _attackers().is_empty() else dpos)


func _has_unit(team_id: int, def_id: StringName) -> bool:
	for s in Game.units.get_squads(team_id):
		if s.def_id == def_id:
			return true
	return false


func _restock_camps() -> void:
	for camp in _camps:
		if Game.is_valid_entity(camp):
			camp.supply_stock = float(camp.def.get("supply_stock", 300.0))


# ------------------------------------------------------- victory / defeat --

func _physics_process(delta: float) -> void:
	if _ended or not Game.in_match:
		return
	if Game.winner != -1:
		_ended = true
		return
	_time += delta
	if mode == &"siege":
		if _time >= _time_limit:
			_finish(defender, "The keep held. The siege is broken.")
			return
		if _time >= _next_wave:
			_spawn_wave()
		if _time >= _next_restock:
			_next_restock = _time + 10.0
			_restock_camps()
	if _time >= _next_check:
		_next_check = _time + 1.0
		_check_keeps()


## Safety net for keeps lost without a building_destroyed signal (demolished…).
func _check_keeps() -> void:
	if Game.economy == null:
		return
	for t in Game.teams:
		if t.defeated or not _had_keep.has(t.id):
			continue
		if not Game.is_valid_entity(Game.economy.get_keep(t.id)):
			_defeat(t, _start_pos(t.id))


func _on_building_destroyed(building) -> void:
	if _ended or building == null or not is_instance_valid(building) or building.def_id != &"keep":
		return
	var t := Game.team(building.team)
	if t == null or t.defeated:
		return
	# Still seated in another keep? (not possible with unique keeps, but be safe)
	for k in Game.economy.get_buildings_of(t.id, &"keep", true):
		if k != building and Game.is_valid_entity(k):
			return
	_defeat(t, building.get_center())


func _defeat(t: TeamState, pos: Vector3) -> void:
	if t.defeated or _ended:
		return
	t.defeated = true
	Events.alert.emit(&"info", "%s has fallen" % t.name, pos)
	# Decide on the next idle frame so keeps lost in the same tick count as a tie.
	if not _evaluate_queued:
		_evaluate_queued = true
		_evaluate.call_deferred()


func _evaluate() -> void:
	_evaluate_queued = false
	if _ended or not Game.in_match:
		return
	var alive: Array[TeamState] = []
	for t in Game.teams:
		if not t.defeated:
			alive.append(t)
	if mode == &"siege":
		var d := Game.team(defender)
		if d != null and d.defeated:
			var victor := _best_of(alive)
			_finish(victor, "The keep has fallen.")
		return
	var human := Game.team(Game.player_team)
	if alive.is_empty():
		_finish(-1, "Every house has fallen. No one is left to claim the field.")
	elif human != null and human.defeated and not human.is_ai:
		_finish(_best_of(alive), "Your keep has fallen.")
	elif alive.size() == 1:
		_finish(alive[0].id, "%s stands alone." % alive[0].name)


## Highest-scoring team among `teams` (-1 if none).
func _best_of(teams: Array[TeamState]) -> int:
	var scores := get_scores()
	var best := -1
	var best_score := -1
	for t in teams:
		var s: int = int(scores.get(t.id, {}).get("total", 0))
		if s > best_score:
			best_score = s
			best = t.id
	return best


func _finish(winner_team: int, reason: String) -> void:
	if _ended:
		return
	_ended = true
	if winner_team < 0:
		# Draw: Game.end_match treats -1 as "undecided", so announce it directly.
		Events.match_ended.emit(-1, reason)
		return
	Game.end_match(winner_team, reason)
