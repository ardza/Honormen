extends RefCounted
## Build planner: decides WHAT to build next (dynamic needs first, then a
## goal-driven build order), WHERE (spiral search around an anchor with walking
## gaps, validated by Economy.can_place) and keeps construction sites staffed.
## Also repairs / extinguishes damaged buildings and, late on, raises a short
## palisade with a gate in front of the base.
##
## Destroyed buildings are rebuilt for free: every goal is "have N of X".

## The static build order. `n` = how many must exist; a goal waits until its
## conditions hold (workers, army = military squads, time in seconds).
const BUILD_ORDER := [
	{id = &"barracks", n = 1, workers = 6},
	{id = &"archery_range", n = 1, army = 2},
	{id = &"blacksmith", n = 1, workers = 10},
	{id = &"watchtower", n = 1, army = 3},
	{id = &"stable", n = 1, army = 4},
	{id = &"supply_depot", n = 1, army = 5},
	{id = &"market", n = 1, workers = 12},
	{id = &"watchtower", n = 2},
	{id = &"siege_workshop", n = 1, army = 6},
	{id = &"chapel", n = 1},
	{id = &"watchtower", n = 3},
	{id = &"barracks", n = 2, time = 600.0},
	{id = &"watchtower", n = 4},
	{id = &"archery_range", n = 2, time = 780.0},
	{id = &"watchtower", n = 6},
]
const SEARCH_BUDGET := 2400        # is_buildable() calls per site search
const STALL_ROTATE := 45.0         # swap builders when a site makes no progress
const STALL_ABANDON := 150.0       # give the site up (unreachable?)

var ai
var bb
var current_goal: Dictionary = {}
var _next_try: float = 0.0
var _bad_cells: Dictionary = {}    # Vector2i -> time until the cell may be tried again
var _skip: Dictionary = {}         # goal key -> time until retried
var _sites: Dictionary = {}        # building instance id -> {progress, t, abandoned}
var _abandoned: Dictionary = {}    # building instance id -> true
var _wall_state: int = 0           # 0 not started, 1 done / given up
var _wall_tries: int = 0
var _next_wall: float = 600.0
var _next_repair: float = 0.0
var placed_log: Array = []         # [{id, pos}] every successful request (tests / debug)


func _init(p_ai, p_bb) -> void:
	ai = p_ai
	bb = p_bb


func tick() -> void:
	if bb.keep == null:
		bb.need_build = {}
		bb.reserve = {}
		return
	_track_sites()
	_staff_sites()
	if bb.time >= _next_repair:
		_next_repair = bb.time + 4.0
		_repair()
	_plan()
	if bb.profile.walls and _wall_state == 0 and bb.time >= _next_wall:
		_try_walls()


# ---------------------------------------------------------------- planning --

func open_sites() -> int:
	var n := 0
	for b in bb.buildings:
		if not Game.is_valid_entity(b):
			continue
		if not b.is_constructed and not b.def.get("is_wall", false) \
				and not _abandoned.has(b.get_instance_id()):
			n += 1
	return n


func _plan() -> void:
	current_goal = _next_goal()
	if current_goal.is_empty():
		bb.need_build = {}
		bb.reserve = {}
		return
	var id: StringName = current_goal.id
	var cost: Dictionary = Defs.cost_of(id)
	bb.need_build = cost
	bb.reserve = cost if current_goal.get("reserve", true) else {}
	if bb.time < _next_try or open_sites() >= int(bb.profile.max_sites):
		return
	var unlock: Dictionary = Game.economy.is_unlocked(id, bb.team)
	if not unlock.get("ok", false):
		_skip[current_goal.key] = bb.time + 10.0
		return
	if not bb.ts.can_afford(cost):
		return
	var sites: Array = _find_sites(id, current_goal.anchor, float(current_goal.get("min_r", 8.0)),
			float(current_goal.get("max_r", 44.0)), current_goal.get("prefer", Vector3.ZERO),
			int(current_goal.get("margin", 1)))
	if sites.is_empty():
		_skip[current_goal.key] = bb.time + 15.0
		_next_try = bb.time + 2.0
		return
	var n_builders := 1 if float(Defs.building(id).get("build_time", 20.0)) < 20.0 else 2
	for site in sites:
		var check: Dictionary = Game.economy.can_place(id, bb.team, site.pos, 0)
		if not check.get("ok", false):
			_bad_cells[site.cell] = bb.time + 60.0
			continue
		var pos: Vector3 = check.get("pos", site.pos)
		var builders: Array = ai.economy_mgr.take_builders(n_builders, pos)
		var b = Game.economy.request_build(id, bb.team, pos, 0, builders)
		if b == null:
			_bad_cells[site.cell] = bb.time + 30.0
			_next_try = bb.time + 3.0
			return
		for w in builders:
			ai.economy_mgr.assign_site(w, b, &"build")
		_sites[b.get_instance_id()] = {progress = 0.0, t = bb.time}
		bb.buildings.append(b)
		if not bb.by_def.has(id):
			bb.by_def[id] = []
		bb.by_def[id].append(b)
		placed_log.append({id = id, pos = pos})
		if current_goal.get("tag", &"") == &"forward_depot":
			bb.forward_depot = b
		elif current_goal.get("tag", &"") == &"tower_request":
			bb.tower_requests.pop_front()
		bb.note("build %s" % id)
		_next_try = bb.time + 1.0
		return
	_next_try = bb.time + 4.0


func _goal(id: StringName, key: String, anchor: Vector3, extra: Dictionary = {}) -> Dictionary:
	var g := {id = id, key = key, anchor = anchor}
	g.merge(extra)
	return g


func _skipped(key: String) -> bool:
	return float(_skip.get(key, 0.0)) > bb.time


## The most urgent thing to build, or {} when nothing is wanted right now.
func _next_goal() -> Dictionary:
	var back: Vector3 = -bb.front_dir
	# 1. housing before the cap bites (counting cottages already going up)
	var ts: TeamState = bb.ts
	var pending_pop := 0
	for h in bb.by_def.get(&"house", []):
		if not h.is_constructed and not _abandoned.has(h.get_instance_id()):
			pending_pop += int(h.def.get("provides_pop", 0))
	var margin: int = 4 + int(bb.phase) * 4
	if ts.pop_cap + pending_pop < Defs.MAX_POP and ts.pop_cap + pending_pop - ts.pop <= margin \
			and not _skipped("house"):
		return _goal(&"house", "house", bb.home + back * 12.0, {prefer = back, reserve = true, min_r = 0.0})
	# 2. forward supply depot wanted by the military
	if bb.forward_depot_pos != null and bb.forward_depot == null and not _skipped("fdepot"):
		return _goal(&"supply_depot", "fdepot", bb.forward_depot_pos,
				{min_r = 0.0, max_r = 18.0, tag = &"forward_depot", reserve = false})
	# 3. towers where raids keep coming from
	if not bb.tower_requests.is_empty() and bb.count_of(&"watchtower") < int(bb.profile.max_towers) \
			and not _skipped("tower_req"):
		return _goal(&"watchtower", "tower_req", bb.tower_requests[0],
				{min_r = 0.0, max_r = 14.0, tag = &"tower_request", reserve = false})
	# 4. food: farmsteads once the berries are gone
	if bb.count_of(&"farm") < bb.farms_wanted and not _skipped("farm"):
		return _goal(&"farm", "farm", bb.home + back * 16.0, {prefer = back, min_r = 0.0})
	# 5. drop-off camps near forest / deposits
	for req in bb.camp_requests:
		var key := "camp_%s" % req.id
		if not _skipped(key):
			return _goal(req.id, key, req.pos, {min_r = 0.0, max_r = 16.0, margin = 0, reserve = false})
	# 6. the build order
	var army: int = bb.military.size()
	var workers: int = bb.workers.size()
	for step in BUILD_ORDER:
		var id: StringName = step.id
		if bb.count_of(id) >= int(step.n):
			continue
		if id == &"watchtower" and int(step.n) > int(bb.profile.max_towers):
			continue
		var key := "%s_%d" % [id, step.n]
		if _skipped(key):
			continue
		if workers < int(step.get("workers", 0)) or army < int(step.get("army", 0)) \
				or bb.time < float(step.get("time", 0.0)):
			return {}            # wait: the order is strict
		return _goal(id, key, _anchor_for(id), {prefer = _prefer_for(id), min_r = _min_r_for(id)})
	return {}


func _anchor_for(id: StringName) -> Vector3:
	match id:
		&"watchtower":
			# Fan the towers across the side facing the enemy.
			var n: int = bb.count_of(&"watchtower")
			var angle := [0.0, 0.7, -0.7, 1.4, -1.4, 2.4][n % 6] as float
			return bb.home + bb.front_dir.rotated(Vector3.UP, angle) * 22.0
		&"supply_depot", &"chapel":
			return bb.rally - bb.front_dir * 6.0
		&"barracks", &"archery_range", &"stable", &"siege_workshop":
			return bb.home + bb.front_dir * 14.0
	return bb.home


func _prefer_for(id: StringName) -> Vector3:
	match id:
		&"barracks", &"archery_range", &"stable", &"siege_workshop":
			return bb.front_dir
		&"market", &"blacksmith":
			return -bb.front_dir
	return Vector3.ZERO


func _min_r_for(id: StringName) -> float:
	return 0.0 if id in [&"watchtower", &"supply_depot", &"chapel"] else 8.0


# --------------------------------------------------------------- placement --

## Candidate sites for a footprint, best first: [{pos, cell}]. Walks square rings
## of grid cells out from the anchor; a cell qualifies when the footprint plus a
## `margin` ring is buildable and it keeps a walking gap to every own building.
func _find_sites(id: StringName, anchor: Vector3, min_r: float, max_r: float,
		prefer: Vector3, margin: int) -> Array:
	var world = Game.world
	var def: Dictionary = Defs.building(id)
	var size: Vector2i = def.get("size", Vector2i.ONE)
	var cell_m: float = world.cell_to_world(Vector2i(1, 0)).x - world.cell_to_world(Vector2i(0, 0)).x
	if cell_m <= 0.0:
		cell_m = 2.0
	var my_radius: float = maxf(size.x, size.y) * cell_m * 0.5
	var gap := 2.0 if def.get("category", &"") == &"defense" else 3.5
	var centre_off := Vector3((size.x - 1) * cell_m * 0.5, 0.0, (size.y - 1) * cell_m * 0.5)
	var ac: Vector2i = world.world_to_cell(anchor)
	var found := []
	var budget := SEARCH_BUDGET
	var first_ring := -1
	var r0 := int(floor(min_r / cell_m))
	var r1 := int(ceil(max_r / cell_m))
	for ring in range(r0, r1 + 1):
		if budget <= 0 or (first_ring >= 0 and ring > first_ring + 3) or found.size() >= 10:
			break
		for c in _ring_cells(ac, ring):
			if budget <= 0:
				break
			var origin: Vector2i = c - Vector2i(size.x / 2, size.y / 2)
			if float(_bad_cells.get(origin, 0.0)) > bb.time:
				continue
			var ok := true
			for dx in range(-margin, size.x + margin):
				for dz in range(-margin, size.y + margin):
					budget -= 1
					if not world.is_buildable(origin + Vector2i(dx, dz)):
						ok = false
						break
				if not ok:
					break
			if not ok:
				continue
			var pos: Vector3 = world.cell_to_world(origin) + centre_off
			for b in bb.buildings:
				if b.get_center().distance_to(pos) < b.get_radius() + my_radius + gap:
					ok = false
					break
			if not ok:
				continue
			var score: float = pos.distance_to(anchor)
			if prefer != Vector3.ZERO:
				score -= prefer.dot((pos - anchor).normalized()) * 4.0
			found.append({pos = pos, cell = origin, score = score})
			if first_ring < 0:
				first_ring = ring
	found.sort_custom(func(a, b): return a.score < b.score)
	if found.size() > 4:
		found.resize(4)
	return found


## Cells on the square ring at Chebyshev distance `ring`, every second cell.
func _ring_cells(c: Vector2i, ring: int) -> Array:
	if ring == 0:
		return [c]
	var out := []
	var step := 2 if ring > 1 else 1
	for i in range(-ring, ring, step):
		out.append(c + Vector2i(i, -ring))
		out.append(c + Vector2i(ring, i))
		out.append(c + Vector2i(-i, ring))
		out.append(c + Vector2i(-ring, -i))
	return out


# ------------------------------------------------------ sites and upkeep --

func _track_sites() -> void:
	var live := {}
	for b in bb.buildings:
		if b.is_constructed or b.def.get("is_wall", false):
			continue
		var id: int = b.get_instance_id()
		live[id] = true
		if _abandoned.has(id):
			continue
		var rec = _sites.get(id)
		if rec == null:
			_sites[id] = {progress = float(b.build_progress), t = bb.time}
			continue
		if float(b.build_progress) > float(rec.progress) + 0.001:
			rec.progress = float(b.build_progress)
			rec.t = bb.time
			rec.erase("rotated")
		elif bb.time - float(rec.t) > STALL_ABANDON:
			# Nobody can reach it: tear it down (partial refund) and never use the spot again.
			_abandoned[id] = true
			ai.economy_mgr.release_target(b)
			_bad_cells[Game.world.world_to_cell(b.get_center())] = bb.time + 600.0
			bb.note("abandon %s site" % b.def_id)
			if b.has_method("demolish"):
				b.demolish()
		elif bb.time - float(rec.t) > STALL_ROTATE and not rec.has("rotated"):
			rec.rotated = true
			ai.economy_mgr.release_target(b)
	for id in _sites.keys():
		if not live.has(id):
			_sites.erase(id)
	for id in _abandoned.keys():
		if not live.has(id):
			_abandoned.erase(id)


func _staff_sites() -> void:
	var eco = ai.economy_mgr
	var max_builders: int = maxi(2, bb.workers.size() / 3)
	var busy: int = eco.count_job(&"build")
	var walls_staffed := 0
	for b in bb.buildings:
		if busy >= max_builders:
			return
		if b.is_constructed or _abandoned.has(b.get_instance_id()):
			continue
		var want := 1 if float(b.def.get("build_time", 20.0)) < 20.0 else 2
		if b.def.get("is_wall", false):
			# One peasant works down a wall line piece by piece.
			if walls_staffed >= 1 or eco.count_on(b) > 0:
				walls_staffed += 1
				continue
			walls_staffed += 1
			want = 1
		var have: int = eco.count_on(b)
		if have >= want:
			continue
		for w in eco.take_builders(want - have, b.get_center()):
			eco.assign_site(w, b, &"build")
			busy += 1


func _repair() -> void:
	var eco = ai.economy_mgr
	var repairing: int = eco.count_job(&"repair")
	for b in bb.buildings:
		if repairing >= 3:
			return
		if not b.is_constructed:
			continue
		var burning: bool = b.is_burning()
		if not burning and b.get_health_fraction() >= 0.75:
			continue
		if eco.count_on(b) > 0:
			continue
		# Not while the enemy is still standing on it.
		if not bb.visible_enemies_near(b.get_center(), 22.0).is_empty():
			continue
		var n := 2 if (burning or b.def_id == &"keep") else 1
		for w in eco.take_builders(n, b.get_center()):
			eco.assign_site(w, b, &"repair")
			repairing += 1


## Late nicety: a short palisade with a gate across the approach from the enemy.
## It is a free-standing screen (never a closed ring), so it cannot trap the army.
func _try_walls() -> void:
	_next_wall = bb.time + 60.0
	if bb.time < 600.0 or bb.count_built(&"watchtower") < 1 or bb.ts.get_res(&"wood") < 320.0 \
			or bb.under_attack or open_sites() > 0:
		return
	_wall_tries += 1
	if _wall_tries > 3:
		_wall_state = 1
		return
	var eco = Game.economy
	var along_z: bool = absf(bb.front_dir.x) > absf(bb.front_dir.z)
	var axis := Vector3(0, 0, 1) if along_z else Vector3(1, 0, 0)
	var facing := Vector3(signf(bb.front_dir.x), 0, 0) if along_z else Vector3(0, 0, signf(bb.front_dir.z))
	var centre: Vector3 = bb.home + facing * 30.0
	var rot := 1 if along_z else 0
	var check: Dictionary = eco.can_place(&"palisade_gate", bb.team, centre, rot)
	if not check.get("ok", false):
		return
	var builders: Array = ai.economy_mgr.take_builders(1, centre)
	var gate = eco.request_build(&"palisade_gate", bb.team, check.get("pos", centre), rot, builders)
	if gate == null:
		return
	for w in builders:
		ai.economy_mgr.assign_site(w, gate, &"build")
	var gate_pos: Vector3 = gate.get_center()
	var segments := 0
	for side in [-1.0, 1.0]:
		var from: Vector3 = gate_pos + axis * side * 3.0
		var to: Vector3 = gate_pos + axis * side * 15.0
		var line: Array = eco.request_wall_line(&"palisade", bb.team, from, to, [])
		segments += line.size()
	_wall_state = 1
	bb.note("palisade raised (%d stakes)" % segments)
