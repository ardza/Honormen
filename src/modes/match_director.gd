class_name MatchDirector
extends Node
## Gives a skirmish something to fight over and a pulse. Created by SkirmishRules
## (skirmish mode only, never in a sandbox, off with config.holdings = false).
##
##   Holdings    ControlPoint entities: one village on each house's doorstep
##               (unguarded) plus contested ones (a shrine at the centre, a sawmill
##               and a mine works on the flanks) held by brigand camps. Owners are
##               paid every INCOME_PERIOD seconds.
##   Brigands    team Game.BANDIT_TEAM. Every squad carries LOOT gold for whoever
##               kills it; clearing a camp pays its reward on top.
##   Domination  holding `need` of the holdings for DOMINATION_TIME wins the match.
##   Edicts      one optional bounty at a time for the player's house, with a real
##               reward (see BOUNTY_CHAIN / BOUNTY_POOL).
##   Events      every ~2 minutes: a brigand pay wagon to rob, a brigand raid on a
##               holding, a free company that joins whoever holds a holding, a
##               market fair that doubles holding income.
##
## Public API:
##   setup(rules, config)
##   get_points() -> Array[ControlPoint], count_owned(team) -> int, get_point_near(pos, radius)
##   get_income_rate(team) -> {resource: per second}
##   get_domination() -> {team, left, need, total}        team -1 when nobody dominates
##   get_bounty(team) -> {id, title, desc, reward, progress, goal, time_left, ...} or {}
##   get_event() -> {id, title, text, pos, time_left} or {}, get_next_event_in() -> float
##   get_guard_strength(point) -> float                   brigands standing on a holding
##   get_timeline() -> {first_capture, first_blood, first_clash, first_building_lost, ...}
##   force_event(id), force_bounty(team, id), step(dt)    scripting / tests
##   auto_run (tests set false and drive step() directly)

const PointScript := preload("res://src/modes/control_point.gd")

const INCOME_PERIOD := 2.0
const DOMINATION_TIME := 120.0
const LOOT := {&"gold": 40.0}
const CAMP_REWARD := {&"gold": 100.0}
const WAGON_REWARD := {&"gold": 180.0, &"food": 120.0}
const FIRST_EVENT := 100.0
const EVENT_GAP := 110.0
const EVENT_ORDER: Array[StringName] = [&"wagon", &"raid", &"mercenaries", &"fair"]
const MERC_TIME := 75.0
const FAIR_TIME := 90.0
const WAGON_TIME := 150.0
const BOUNTY_GAP := 10.0
const FIRST_BOUNTY := 4.0

## type: &"captures" | &"bandits_killed" | &"squads_killed" | &"razed" | &"mustered" (count `goal`)
##       &"hold" (own `n` holdings for `goal` seconds in a row)
const BOUNTY_CHAIN := [
	{id = &"claim", title = "Raise your banner", desc = "Capture a holding", type = &"captures", goal = 1,
		reward = {wood = 120, food = 80}, time = 300.0},
	{id = &"scour", title = "Scour the brigands", desc = "Destroy a brigand squad", type = &"bandits_killed", goal = 1,
		reward = {gold = 120}, time = 300.0},
	{id = &"hold2", title = "Lord of the marches", desc = "Hold 2 holdings for 60 s", type = &"hold", n = 2, goal = 60,
		reward = {food = 150, wood = 150}, time = 300.0},
]
const BOUNTY_POOL := [
	{id = &"slay", title = "Break their line", desc = "Destroy 3 enemy squads", type = &"squads_killed", goal = 3,
		reward = {iron = 100, gold = 100}, time = 240.0},
	{id = &"raze", title = "Fire and sword", desc = "Raze an enemy building", type = &"razed", goal = 1,
		reward = {gold = 150, stone = 100}, time = 240.0},
	{id = &"hold3", title = "Master of the land", desc = "Hold 3 holdings for 90 s", type = &"hold", n = 3, goal = 90,
		reward = {gold = 250}, time = 300.0},
	{id = &"muster", title = "Call the banners", desc = "Muster 3 fighting squads", type = &"mustered", goal = 3,
		reward = {food = 200}, time = 200.0},
	{id = &"hunt", title = "Brigand hunt", desc = "Destroy 2 brigand squads", type = &"bandits_killed", goal = 2,
		reward = {gold = 140}, time = 240.0},
]

var auto_run: bool = true
var bounties_for_ai: bool = false  # edicts are for the human player; AI-vs-AI soaks stay symmetric
var time: float = 0.0
var points: Array = []
var income_mult: float = 1.0

var _rules = null
var _rng := RandomNumberGenerator.new()
var _camps: Array = []             # [{point, pos, squads: Array, reward: Dictionary, cleared: bool}]
var _last_hit: Dictionary = {}     # victim squad instance id -> team of the last killer
var _counters: Dictionary = {}     # team -> {captures, bandits_killed, squads_killed, mustered}
var _timeline: Dictionary = {}
var _next_income := INCOME_PERIOD
var _next_think := 0.5
var _next_leash := 3.0

var _dom_team := -1
var _dom_left := 0.0
var _dom_need := 0
var _dom_marks: Array = []

var _bounties: Dictionary = {}     # team -> {active: Dictionary or {}, next_at, chain_i, pool_i, done}
var _event: Dictionary = {}
var _next_event_at := FIRST_EVENT
var _event_i := 0


func setup(rules, config: Dictionary) -> void:
	_rules = rules
	_rng.seed = int(config.get("map_seed", 0)) * 7919 + 17
	_place_points()
	_dom_need = 0 if points.size() < 3 else maxi(2, int(ceil(points.size() * 0.75)))
	for t in Game.teams:
		_counters[t.id] = {captures = 0, bandits_killed = 0, squads_killed = 0, mustered = 0}
	_bounties[Game.player_team] = {active = {}, next_at = FIRST_BOUNTY, chain_i = 0, pool_i = 0, done = 0}
	Events.control_point_captured.connect(_on_point_captured)
	Events.soldier_killed.connect(_on_soldier_killed)
	Events.squad_destroyed.connect(_on_squad_destroyed)
	Events.building_destroyed.connect(_on_building_destroyed)
	Events.production_finished.connect(_on_production_finished)


# ----------------------------------------------------------------- queries --

func get_points() -> Array:
	return points


func count_owned(team: int) -> int:
	var n := 0
	for p in points:
		if p.team == team:
			n += 1
	return n


func get_point_near(pos: Vector3, radius: float = 14.0):
	var best = null
	var best_d := radius
	for p in points:
		var d: float = p.get_center().distance_to(pos)
		if d <= best_d:
			best_d = d
			best = p
	return best


func get_income_rate(team: int) -> Dictionary:
	var out := {}
	for p in points:
		if p.team != team:
			continue
		var inc: Dictionary = p.get_income()
		for r in inc:
			out[r] = float(out.get(r, 0.0)) + float(inc[r]) * income_mult
	return out


func get_domination() -> Dictionary:
	return {team = _dom_team, left = _dom_left, need = _dom_need, total = points.size()}


func get_bounty(team: int) -> Dictionary:
	var st = _bounties.get(team)
	if st == null or (st.active as Dictionary).is_empty():
		return {}
	var b: Dictionary = (st.active as Dictionary).duplicate()
	b.progress = _bounty_progress(team, st.active)
	b.time_left = maxf(0.0, float(st.active.ends_at) - time) if float(st.active.ends_at) > 0.0 else -1.0
	return b


func get_bounties_done(team: int) -> int:
	var st = _bounties.get(team)
	return int(st.done) if st != null else 0


func get_event() -> Dictionary:
	if _event.is_empty():
		return {}
	var e := _event.duplicate()
	e.time_left = maxf(0.0, float(_event.ends_at) - time)
	return e


func get_next_event_in() -> float:
	return maxf(0.0, _next_event_at - time)


## Strength of the brigands standing on a holding (map knowledge: camps are landmarks).
func get_guard_strength(point) -> float:
	if Game.units == null or point == null:
		return 0.0
	return float(Game.units.get_army_strength(Game.BANDIT_TEAM, point.get_center(), 26.0))


func get_timeline() -> Dictionary:
	return _timeline


func get_report() -> String:
	var owners: PackedStringArray = []
	for p in points:
		owners.append("%s:%d" % [p.kind, p.team])
	var marks: PackedStringArray = []
	for k in _timeline:
		marks.append("%s=%ds" % [k, int(_timeline[k])])
	return "holdings [%s]  domination team %d left %d  event %s (next in %ds)  brigand squads %d\ntimeline: %s" % [
		" ".join(owners), _dom_team, int(_dom_left), _event.get("id", "-"), int(get_next_event_in()),
		Game.units.get_squads(Game.BANDIT_TEAM).size() if Game.units != null else 0, " ".join(marks)]


func _mark(key: String) -> void:
	if not _timeline.has(key):
		_timeline[key] = Game.match_time if Game.match_time > 0.0 else time


# ----------------------------------------------------------- map placement --

func _place_points() -> void:
	var world = Game.world
	if world == null:
		return
	var size: Vector2 = world.map_size
	var centre := Vector3(size.x * 0.5, 0.0, size.y * 0.5)
	var starts: Array = []
	for t in Game.teams:
		starts.append(_rules._start_pos(t.id))
	if starts.is_empty():
		return
	var origin: Vector3 = world.find_nearest_walkable(starts[0] + _flat_dir(starts[0], centre) * 14.0, 20.0)
	var wanted: Array = []       # [{kind, pos, home_of}]
	for i in Game.teams.size():
		var s: Vector3 = starts[i]
		var fwd := _flat_dir(s, centre)
		var side := fwd.cross(Vector3.UP)
		wanted.append({kind = &"village", pos = s + fwd * 44.0 + side * 30.0, home_of = Game.teams[i].id})
	wanted.append({kind = &"shrine", pos = centre, home_of = -1})
	if starts.size() == 2:
		var axis := _flat_dir(starts[0], starts[1])
		var perp := axis.cross(Vector3.UP)
		var reach := minf(size.x, size.y) * 0.30
		wanted.append({kind = &"sawmill", pos = centre + perp * reach, home_of = -1})
		wanted.append({kind = &"mine", pos = centre - perp * reach, home_of = -1})
	else:
		# One contested holding between each pair of neighbouring houses.
		var order := range(starts.size())
		order.sort_custom(func(a, b): return _angle(starts[a], centre) < _angle(starts[b], centre))
		for k in order.size():
			var a: Vector3 = starts[order[k]]
			var b: Vector3 = starts[order[(k + 1) % order.size()]]
			wanted.append({kind = &"sawmill" if k % 2 == 0 else &"mine", pos = ((a + b) * 0.5).lerp(centre, 0.25), home_of = -1})
	for w in wanted:
		var site = _find_site(w.pos, starts, origin)
		if site == null:
			continue
		var p = PointScript.new()
		add_child(p)
		p.setup(w.kind, site, points.size(), int(w.home_of))
		points.append(p)
		if int(w.home_of) < 0:
			_spawn_camp(p, 2 if w.kind == &"shrine" else 1)


static func _flat_dir(from: Vector3, to: Vector3) -> Vector3:
	var d := to - from
	d.y = 0.0
	return d.normalized() if d.length() > 0.5 else Vector3(1, 0, 0)


static func _angle(p: Vector3, c: Vector3) -> float:
	return atan2(p.z - c.z, p.x - c.x)


## Nearest flat, buildable 5x5 patch to `want` that is clear of bases, deposits and
## other holdings and can be walked to. null when the map offers none.
func _find_site(want: Vector3, starts: Array, origin: Vector3):
	var world = Game.world
	var c0: Vector2i = world.world_to_cell(world.clamp_to_map(want, 16.0))
	var nodes: Array = Game.economy.get_resource_nodes() if Game.economy != null else []
	var cands: Array = []
	for dz in range(-16, 17):
		for dx in range(-16, 17):
			cands.append(Vector2i(dx, dz))
	cands.sort_custom(func(a, b): return a.length_squared() < b.length_squared())
	var tries := 0
	for off: Vector2i in cands:
		var c: Vector2i = c0 + off
		if not _patch_ok(c):
			continue
		var pos: Vector3 = world.cell_to_world(c)
		if world.get_slope(pos) > 0.22:
			continue
		var clear := true
		for s: Vector3 in starts:
			if s.distance_to(pos) < 40.0:
				clear = false
		for p in points:
			if p.get_center().distance_to(pos) < 44.0:
				clear = false
		for n in nodes:
			if Game.is_valid_entity(n) and n.get_center().distance_to(pos) < 9.0:
				clear = false
		if not clear:
			continue
		tries += 1
		if world.is_reachable(origin, world.find_nearest_walkable(pos + Vector3(0, 0, 5.0), 10.0)):
			return pos
		if tries >= 6:
			break
	return null


func _patch_ok(c: Vector2i) -> bool:
	var world = Game.world
	for dz in range(-2, 3):
		for dx in range(-2, 3):
			var cell := c + Vector2i(dx, dz)
			if not world.in_bounds(cell) or not world.is_buildable(cell):
				return false
	return true


# ---------------------------------------------------------------- brigands --

func _spawn_bandits(def_id: StringName, pos: Vector3, count: int, facing: Vector3 = Vector3.ZERO):
	if Game.units == null or Game.world == null:
		return null
	var spot: Vector3 = Game.world.find_nearest_walkable(Game.world.clamp_to_map(pos, 4.0), 20.0)
	var opts := {count = count}
	if facing != Vector3.ZERO:
		opts.facing = facing
	var s = Game.units.spawn_squad(def_id, Game.BANDIT_TEAM, spot, opts)
	if s != null:
		s.set_stance(&"defensive")
	return s


func _spawn_camp(point, strength: int) -> void:
	var pos: Vector3 = point.get_capture_pos()
	var squads: Array = []
	var easy: bool = Game.config.get("difficulty", &"normal") == &"easy"
	var s = _spawn_bandits(&"levy_spearmen", pos + Vector3(2, 0, 3), 6 if easy else 8)
	if s != null:
		squads.append(s)
	if strength >= 2:
		var a = _spawn_bandits(&"archers", pos + Vector3(-6, 0, 6), 6 if easy else 8)
		if a != null:
			squads.append(a)
		var m = _spawn_bandits(&"levy_spearmen", pos + Vector3(9, 0, -2), 8 if easy else 10)
		if m != null:
			squads.append(m)
	var reward := CAMP_REWARD.duplicate()
	if strength >= 2:
		reward[&"gold"] = float(reward[&"gold"]) * 2.0
	_camps.append({point = point, pos = pos, squads = squads, reward = reward, cleared = squads.is_empty()})


func _camp_of(squad) -> Dictionary:
	for c in _camps:
		if squad in (c.squads as Array):
			return c
	return {}


func _tick_leash() -> void:
	for c in _camps:
		var arr: Array = c.squads
		for i in range(arr.size() - 1, -1, -1):
			var s = arr[i]
			if not Game.is_valid_entity(s):
				arr.remove_at(i)
				continue
			if not s.is_in_combat() and not s.is_routing and s.get_center().distance_to(c.pos) > 20.0:
				s.order(&"move", {pos = c.pos})


func _on_soldier_killed(squad, _pos: Vector3, killer) -> void:
	if squad == null or not is_instance_valid(squad):
		return
	_mark("first_blood")
	var kt := -1
	if killer != null and is_instance_valid(killer) and "team" in killer:
		kt = int(killer.team)
	if kt >= 0:
		_last_hit[squad.get_instance_id()] = kt
		if squad.team != Game.BANDIT_TEAM and kt != Game.BANDIT_TEAM and kt != squad.team:
			_mark("first_clash")


func _on_squad_destroyed(squad) -> void:
	if squad == null or not is_instance_valid(squad):
		return
	var id: int = squad.get_instance_id()
	var killer: int = int(_last_hit.get(id, -1))
	_last_hit.erase(id)
	var kts := Game.team(killer) if killer >= 0 else null
	if squad.team != Game.BANDIT_TEAM:
		if kts != null and killer != squad.team and squad.def.get("category", &"") != &"worker":
			_counters[killer].squads_killed += 1
		return
	if not _event.is_empty() and _event.get("wagon") == squad:
		_end_wagon(killer)
		return
	if squad.has_meta(&"no_loot"):
		return
	var camp := _camp_of(squad)
	if not camp.is_empty():
		(camp.squads as Array).erase(squad)
	if kts == null:
		return
	_counters[killer].bandits_killed += 1
	_pay(kts, LOOT)
	if not camp.is_empty() and (camp.squads as Array).is_empty() and not bool(camp.cleared):
		camp.cleared = true
		_pay(kts, camp.reward)
		_mark("first_camp_cleared")
		if killer == Game.player_team:
			var where: String = camp.point.get_display_name() if camp.point != null else "camp"
			Events.alert.emit(&"holding_won", "Brigands driven from the %s: +%s" % [where, _reward_text(camp.reward)],
					squad.get_center())


func _pay(ts: TeamState, reward: Dictionary) -> void:
	for r in reward:
		ts.add(StringName(r), float(reward[r]))


static func _reward_text(reward: Dictionary) -> String:
	var parts: PackedStringArray = []
	for r in Defs.RESOURCES:
		var v: float = float(reward.get(r, reward.get(String(r), 0)))
		if v > 0.0:
			parts.append("%d %s" % [int(v), String(Defs.RESOURCE_NAMES[r]).to_lower()])
	return ", ".join(parts)


# ------------------------------------------------------------------- tick --

func _physics_process(delta: float) -> void:
	if auto_run:
		step(delta)


func step(delta: float) -> void:
	if not Game.in_match or Game.winner != -1:
		return
	time += delta
	if time >= _next_income:
		_next_income += INCOME_PERIOD
		_pay_income()
	if time >= _next_think:
		_next_think = time + 0.5
		_tick_domination(0.5)
		_tick_bounties()
		_tick_events()
	if time >= _next_leash:
		_next_leash = time + 3.0
		_tick_leash()


func _pay_income() -> void:
	for p in points:
		var ts := Game.team(p.team) if p.team >= 0 else null
		if ts == null or ts.defeated:
			continue
		var inc: Dictionary = p.get_income()
		for r in inc:
			ts.add(r, float(inc[r]) * INCOME_PERIOD * income_mult)


func _on_point_captured(point, old_team: int, new_team: int) -> void:
	if not (point in points):
		return
	var pos: Vector3 = point.get_center()
	if new_team >= 0:
		_mark("first_capture")
		var ts := Game.team(new_team)
		if ts != null:
			ts.stats.holdings_taken = int(ts.stats.get("holdings_taken", 0)) + 1
		if _counters.has(new_team):
			_counters[new_team].captures += 1
		if new_team == Game.player_team:
			Events.alert.emit(&"holding_won", "%s taken: %s" % [point.get_display_name(), point.get_income_text()], pos)
	if old_team == Game.player_team and old_team != new_team:
		Events.alert.emit(&"holding_lost", "We have lost the %s!" % point.get_display_name(), pos)


func _on_building_destroyed(building) -> void:
	if building != null and is_instance_valid(building) and not building.def.get("is_wall", false):
		_mark("first_building_lost")


func _on_production_finished(building, def_id: StringName, _squad) -> void:
	if building == null or not is_instance_valid(building) or not _counters.has(building.team):
		return
	var cat: StringName = Defs.unit(def_id).get("category", &"")
	if cat != &"worker" and cat != &"support" and cat != &"":
		_counters[building.team].mustered += 1


## Banner (and a silent alert so D-pad down / the minimap can jump there) for `team`
## only; team -1 = everyone.
func _announce(team: int, title: String, text: String, kind: StringName, pos: Vector3 = Vector3.ZERO) -> void:
	if team != -1 and team != Game.player_team:
		return
	Events.announcement.emit(title, text, kind, pos)
	if pos != Vector3.ZERO:
		Events.alert.emit(&"info", "", pos)


# -------------------------------------------------------------- domination --

func _tick_domination(dt: float) -> void:
	if _dom_need <= 0:
		return
	var leader := -1
	for t in Game.teams:
		if not t.defeated and count_owned(t.id) >= _dom_need:
			leader = t.id
			break
	if leader != _dom_team:
		var was := _dom_team
		_dom_team = leader
		_dom_left = DOMINATION_TIME
		_dom_marks = [60, 30, 10]
		if leader >= 0:
			_mark("first_domination")
			var mine := leader == Game.player_team
			_announce(-1, "Domination", ("You hold the land. Keep %d holdings for %s to win." if mine
					else UITheme.team_name(leader) + " holds %d holdings and wins in %s. Take one back!") % [_dom_need,
					UITheme.format_time(DOMINATION_TIME)], &"good" if mine else &"warn", _contest_pos(leader))
		elif was >= 0:
			_announce(-1, "Domination broken", "%s no longer holds the land." % UITheme.team_name(was),
					&"warn" if was == Game.player_team else &"good")
		Events.domination_changed.emit(_dom_team, _dom_left)
		return
	if _dom_team < 0:
		return
	_dom_left -= dt
	if not _dom_marks.is_empty() and _dom_left <= float(_dom_marks[0]):
		var m: int = _dom_marks.pop_front()
		if _dom_team != Game.player_team:
			_announce(-1, "Domination", "%s wins in %d seconds!" % [UITheme.team_name(_dom_team), m], &"warn",
					_contest_pos(_dom_team))
	if _dom_left <= 0.0:
		_mark("domination_win")
		var winner := _dom_team
		_dom_team = -1
		if _rules != null and _rules.has_method("declare_victory"):
			_rules.declare_victory(winner, "%s holds the land." % UITheme.team_name(winner))


## Where to send the player about a domination: a holding of the leader's (to retake).
func _contest_pos(leader: int) -> Vector3:
	var keep = Game.economy.get_keep(Game.player_team) if Game.economy != null else null
	var from: Vector3 = keep.get_center() if Game.is_valid_entity(keep) else Vector3.ZERO
	var best := Vector3.ZERO
	var best_d := INF
	for p in points:
		if p.team != leader or leader == Game.player_team:
			continue
		var d: float = p.get_center().distance_to(from)
		if d < best_d:
			best_d = d
			best = p.get_center()
	return best


# ------------------------------------------------------------------ edicts --

func _counter(team: int, key: StringName) -> float:
	if key == &"razed":
		var ts := Game.team(team)
		return float(ts.stats.get("buildings_razed", 0)) if ts != null else 0.0
	return float((_counters.get(team, {}) as Dictionary).get(key, 0))


func _bounty_progress(team: int, b: Dictionary) -> float:
	if b.type == &"hold":
		return float(b.get("held", 0.0))
	return _counter(team, b.type) - float(b.get("base", 0.0))


func _start_bounty(team: int, template: Dictionary) -> void:
	var st: Dictionary = _bounties[team]
	var b := template.duplicate(true)
	b.started = time
	b.ends_at = time + float(b.get("time", 0.0)) if float(b.get("time", 0.0)) > 0.0 else 0.0
	b.held = 0.0
	if b.type != &"hold":
		b.base = _counter(team, b.type)
	st.active = b
	Events.bounty_started.emit(team, b)
	_announce(team, "Edict: %s" % b.title, "%s. Reward: %s." % [b.desc, _reward_text(b.reward)], &"edict", _bounty_pos(team, b))


## A place worth looking at for the edict (nearest unowned holding), or ZERO.
func _bounty_pos(team: int, b: Dictionary) -> Vector3:
	if b.type != &"captures" and b.type != &"bandits_killed" and b.type != &"hold":
		return Vector3.ZERO
	var keep = Game.economy.get_keep(team) if Game.economy != null else null
	if not Game.is_valid_entity(keep):
		return Vector3.ZERO
	var best := Vector3.ZERO
	var best_d := INF
	for p in points:
		if p.team == team:
			continue
		var guarded: bool = get_guard_strength(p) > 0.0
		if b.type == &"bandits_killed" and not guarded:
			continue
		if b.type == &"captures" and guarded:
			continue
		var d: float = p.get_center().distance_to(keep.get_center())
		if d < best_d:
			best_d = d
			best = p.get_center()
	return best


func _next_template(team: int) -> Dictionary:
	var st: Dictionary = _bounties[team]
	while int(st.chain_i) < BOUNTY_CHAIN.size():
		var t: Dictionary = BOUNTY_CHAIN[int(st.chain_i)]
		st.chain_i = int(st.chain_i) + 1
		if _bounty_possible(team, t):
			return t
	for k in BOUNTY_POOL.size():
		var t: Dictionary = BOUNTY_POOL[(int(st.pool_i) + k) % BOUNTY_POOL.size()]
		if _bounty_possible(team, t):
			st.pool_i = int(st.pool_i) + k + 1
			return t
	return {}


func _bounty_possible(team: int, t: Dictionary) -> bool:
	match t.type:
		&"captures":
			return count_owned(team) < points.size()
		&"bandits_killed":
			return Game.units != null and Game.units.get_squads(Game.BANDIT_TEAM).size() >= int(t.goal)
		&"hold":
			return points.size() >= int(t.n)
	return true


func _tick_bounties() -> void:
	for team in _bounties:
		var st: Dictionary = _bounties[team]
		var ts := Game.team(team)
		if ts == null or ts.defeated or (ts.is_ai and not bounties_for_ai):
			continue
		var b: Dictionary = st.active
		if b.is_empty():
			if time >= float(st.next_at):
				var t := _next_template(team)
				if t.is_empty():
					st.next_at = time + 30.0
				else:
					_start_bounty(team, t)
			continue
		if b.type == &"hold":
			b.held = float(b.held) + 0.5 if count_owned(team) >= int(b.n) else 0.0
		if _bounty_progress(team, b) >= float(b.goal):
			_pay(ts, b.reward)
			ts.stats.edicts = int(ts.stats.get("edicts", 0)) + 1
			st.done = int(st.done) + 1
			st.active = {}
			st.next_at = time + BOUNTY_GAP
			Events.bounty_completed.emit(team, b)
			_announce(team, "Edict fulfilled", "%s: +%s" % [b.title, _reward_text(b.reward)], &"good")
		elif float(b.ends_at) > 0.0 and time >= float(b.ends_at):
			st.active = {}
			st.next_at = time + BOUNTY_GAP
			Events.bounty_expired.emit(team, b)


## Starts the edict with this id for `team` right away (tests / scripting).
func force_bounty(team: int, id: StringName) -> bool:
	if not _bounties.has(team):
		_bounties[team] = {active = {}, next_at = 0.0, chain_i = BOUNTY_CHAIN.size(), pool_i = 0, done = 0}
	for t in BOUNTY_CHAIN + BOUNTY_POOL:
		if t.id == id:
			_start_bounty(team, t)
			return true
	return false


# ------------------------------------------------------------------ events --

func _tick_events() -> void:
	if not _event.is_empty():
		_tick_active_event()
		return
	if time < _next_event_at or points.is_empty():
		return
	# Try each kind once, starting with the next in rotation, until one can run.
	for k in EVENT_ORDER.size():
		var id: StringName = EVENT_ORDER[(_event_i + k) % EVENT_ORDER.size()]
		if _start_event(id):
			_event_i += k + 1
			return
	_next_event_at = time + 30.0


func force_event(id: StringName) -> bool:
	if not _event.is_empty():
		_finish_event(&"replaced")
	return _start_event(id)


func _start_event(id: StringName) -> bool:
	var ok := false
	match id:
		&"wagon":
			ok = _start_wagon()
		&"raid":
			ok = _start_raid()
		&"mercenaries":
			ok = _start_mercenaries()
		&"fair":
			ok = _start_fair()
	if ok:
		_mark("first_event")
		Events.match_event_started.emit(_event)
	return ok


func _finish_event(outcome: StringName) -> void:
	var e := _event
	_event = {}
	_next_event_at = time + EVENT_GAP + _rng.randf_range(-15.0, 15.0)
	if e.get("id") == &"fair":
		income_mult = 1.0
	Events.match_event_ended.emit(e, outcome)


func _tick_active_event() -> void:
	match _event.id:
		&"wagon":
			var wagon = _event.wagon
			if not Game.is_valid_entity(wagon):
				_finish_event(&"lost")      # destroyed without the signal reaching us
				return
			_event.pos = wagon.get_center()
			var dest: Vector3 = _event.dest
			var escort = _event.get("escort")
			if Game.is_valid_entity(escort) and not escort.is_in_combat() \
					and escort.get_center().distance_to(wagon.get_center()) > 9.0:
				escort.order(&"move", {pos = wagon.get_center()})
			if wagon.get_center().distance_to(dest) < 9.0 or time >= float(_event.ends_at):
				_event.erase("wagon")
				wagon.set_meta(&"no_loot", true)
				wagon.destroy()
				_announce(-1, "The pay wagon got away", "The brigands keep their silver.", &"event")
				_finish_event(&"escaped")
			elif wagon.is_idle():
				wagon.order(&"move", {pos = dest})
		&"mercenaries":
			if time >= float(_event.ends_at):
				_end_mercenaries()
		_:
			if time >= float(_event.ends_at):
				if _event.id == &"fair":
					_announce(-1, "The fair is over", "Holdings pay their usual dues again.", &"event")
				_finish_event(&"over")


func _contested_points() -> Array:
	var out := []
	for p in points:
		if p.home_of < 0:
			out.append(p)
	return out


## Brigand pay wagon: crosses the map between two contested holdings. Kill it for the chest.
func _start_wagon() -> bool:
	var cps := _contested_points()
	if cps.size() < 2:
		return false
	var a = cps[_rng.randi() % cps.size()]
	var b = a
	var far := -1.0
	for p in cps:
		var d: float = p.get_center().distance_to(a.get_center())
		if d > far:
			far = d
			b = p
	var from: Vector3 = a.get_capture_pos() + _flat_dir(a.get_center(), b.get_center()) * 8.0
	var dest: Vector3 = b.get_capture_pos()
	if Game.units == null or not Game.world.is_reachable(Game.world.find_nearest_walkable(from, 20.0), dest):
		return false
	var wagon = Game.units.spawn_squad(&"supply_cart", Game.BANDIT_TEAM, Game.world.find_nearest_walkable(from, 20.0), {})
	if wagon == null:
		return false
	wagon.order(&"move", {pos = dest})
	var escort = _spawn_bandits(&"levy_spearmen", from + Vector3(3, 0, 3), 8)
	_event = {id = &"wagon", title = "Brigand pay wagon", text = "Destroy the brigand pay wagon",
		pos = from, dest = dest, wagon = wagon, escort = escort, ends_at = time + WAGON_TIME}
	if escort != null:
		# The escort settles at the destination holding once the wagon is gone.
		var joined := false
		for c in _camps:
			if c.point == b:
				(c.squads as Array).append(escort)
				joined = true
		if not joined:
			_camps.append({point = b, pos = dest, squads = [escort], reward = {}, cleared = true})
	_announce(-1, "Brigand pay wagon", "A wagon of stolen silver is leaving the %s for the %s. Destroy it: %s." % [
			a.get_display_name(), b.get_display_name(), _reward_text(WAGON_REWARD)], &"event", from)
	return true


func _end_wagon(killer: int) -> void:
	var ts := Game.team(killer) if killer >= 0 else null
	var pos: Vector3 = _event.get("pos", Vector3.ZERO)
	if ts != null:
		_pay(ts, WAGON_REWARD)
		var mine := killer == Game.player_team
		_announce(-1, "Pay wagon seized", ("Your men carry off the chest: +%s." % _reward_text(WAGON_REWARD)) if mine
				else "%s took the brigands' silver." % ts.name, &"good" if mine else &"warn", pos)
	_finish_event(&"seized")


## Brigand warbands fall on one holding of every house that owns any.
func _start_raid() -> bool:
	var world = Game.world
	var struck := 0
	var player_target = null
	for t in Game.teams:
		if t.defeated:
			continue
		var keep = Game.economy.get_keep(t.id)
		if not Game.is_valid_entity(keep):
			continue
		var target = null
		var best := -1.0
		for p in points:
			if p.team != t.id:
				continue
			var d: float = p.get_center().distance_to(keep.get_center()) + (60.0 if p.home_of < 0 else 0.0)
			if d > best:
				best = d
				target = p
		if target == null:
			continue
		var away := _flat_dir(keep.get_center(), target.get_center())
		var from: Vector3 = world.find_nearest_walkable(world.clamp_to_map(target.get_center() + away * 70.0, 6.0), 24.0)
		var goal: Vector3 = target.get_capture_pos()
		if from.distance_to(goal) < 35.0 or not world.is_reachable(from, goal):
			continue
		var n := clampi(1 + int(time / 270.0), 1, 3)
		if Game.config.get("difficulty", &"normal") == &"easy" and t.id == Game.player_team:
			n = maxi(1, n - 1)
		var squads: Array = []
		var kinds: Array[StringName] = [&"levy_spearmen", &"archers", &"levy_spearmen"]
		for i in n:
			var s = _spawn_bandits(kinds[i], from + Vector3(i * 5.0 - 5.0, 0, 0), 10, -away)
			if s != null:
				s.set_stance(&"aggressive")
				s.order(&"attack_move", {pos = goal})
				squads.append(s)
		if squads.is_empty():
			continue
		_camps.append({point = target, pos = goal, squads = squads, reward = {&"gold": 60.0}, cleared = false})
		struck += 1
		if t.id == Game.player_team:
			player_target = target
	if struck == 0:
		return false
	var pos: Vector3 = player_target.get_center() if player_target != null else Vector3.ZERO
	_event = {id = &"raid", title = "Brigand raid", pos = pos, ends_at = time + 60.0,
		text = ("Brigands march on your %s" % player_target.get_display_name()) if player_target != null
				else "Brigands are raiding the houses"}
	if player_target != null:
		_announce(Game.player_team, "Brigand raid", "A warband is marching on your %s. Hold it or lose its income." %
				player_target.get_display_name(), &"warn", pos)
	return true


## A free company swears to whoever holds the chosen holding when the timer runs out.
func _start_mercenaries() -> bool:
	var cps := _contested_points()
	if cps.is_empty():
		return false
	var p = cps[0]
	for c in cps:
		if c.kind == &"shrine":
			p = c
	_event = {id = &"mercenaries", title = "Free company", text = "Hold the %s to hire the free company" % p.get_display_name(),
		pos = p.get_center(), point = p, ends_at = time + MERC_TIME}
	_announce(-1, "Free company for hire", "Sellswords will join whoever holds the %s in %s." % [p.get_display_name(),
			UITheme.format_time(MERC_TIME)], &"event", p.get_center())
	return true


func _end_mercenaries() -> void:
	var p = _event.point
	var holder: int = p.team
	var ts := Game.team(holder) if holder >= 0 else null
	if ts == null or Game.units == null:
		_announce(-1, "The free company rides on", "Nobody held the %s." % p.get_display_name(), &"event")
		_finish_event(&"nobody")
		return
	var def_id: StringName = &"men_at_arms" if time < 480.0 else &"knights"
	var spot: Vector3 = Game.world.find_nearest_walkable(p.get_capture_pos() + Vector3(4, 0, 4), 12.0)
	Game.units.spawn_squad(def_id, holder, spot, {veterancy = 1})
	var mine := holder == Game.player_team
	_announce(-1, "The free company has sworn", ("Veteran %s join your banner at the %s." if mine
			else "Veteran %s now fight for " + ts.name + " at the %s.") % [Defs.unit(def_id).get("name", "soldiers"),
			p.get_display_name()], &"good" if mine else &"warn", p.get_center())
	_finish_event(&"hired")


func _start_fair() -> bool:
	var owned := 0
	for p in points:
		if p.team >= 0:
			owned += 1
	if owned == 0:
		return false
	income_mult = 2.0
	_event = {id = &"fair", title = "Market fair", text = "Market fair: holdings pay double", pos = Vector3.ZERO,
		ends_at = time + FAIR_TIME}
	_announce(-1, "Market fair", "Merchants crowd the roads: every holding pays double for %s." %
			UITheme.format_time(FAIR_TIME), &"event")
	return true
