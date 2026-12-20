extends "res://tests/test_case.gd"
## Fake-backend harness for the AI tests (no test_ methods here on purpose).
##
## The other subsystems are stubs in this worktree (buildings never complete,
## nothing can be trained, squads never fight), so the AI is exercised against
## small in-memory fakes that implement the documented contract methods the AI
## uses: FakeWorld, FakeEconomy (+ FakeBuilding, FakeNode) and FakeUnits
## (+ FakeSquad). They are assigned to Game.world / Game.economy / Game.units and
## advanced with run(seconds), which also steps the AICommander(s) directly, so
## minutes of game time simulate in milliseconds and deterministically.

const AIScript := preload("res://src/ai/ai_commander.gd")
const MilitaryScript := preload("res://src/ai/ai_military.gd")


# ------------------------------------------------------------------ world --

class FakeWorld extends RefCounted:
	const CELL := 2.0
	var map_size := Vector2(256, 256)
	var grid_size := Vector2i(128, 128)
	var map_data := {}
	var unbuildable := {}          # Vector2i -> true (terrain) / building (occupied)
	var trees: Array[Vector3] = []
	var fog := false               # true: a team sees only within 40 m of its own things
	var reachable := true          # false: enemy bases are walled off
	var buildable_queries := 0

	func _init() -> void:
		map_data = {
			start_positions = [Vector3(40, 0, 40), Vector3(216, 0, 216), Vector3(216, 0, 40), Vector3(40, 0, 216)],
			resource_sites = [],
			points_of_interest = [{kind = &"centre", pos = Vector3(128, 0, 128)},
				{kind = &"hill", pos = Vector3(90, 0, 160)}],
		}

	func get_height(_x: float, _z: float) -> float:
		return 0.0

	func snap_to_ground(pos: Vector3) -> Vector3:
		return Vector3(pos.x, 0.0, pos.z)

	func clamp_to_map(pos: Vector3, margin: float = 1.0) -> Vector3:
		return Vector3(clampf(pos.x, margin, map_size.x - margin), pos.y, clampf(pos.z, margin, map_size.y - margin))

	func get_terrain_type(_pos: Vector3) -> StringName:
		return &"grass"

	func world_to_cell(pos: Vector3) -> Vector2i:
		return Vector2i(int(floor(pos.x / CELL)), int(floor(pos.z / CELL)))

	func cell_to_world(cell: Vector2i) -> Vector3:
		return Vector3((cell.x + 0.5) * CELL, 0.0, (cell.y + 0.5) * CELL)

	func in_bounds(cell: Vector2i) -> bool:
		return cell.x >= 0 and cell.y >= 0 and cell.x < grid_size.x and cell.y < grid_size.y

	func is_walkable(cell: Vector2i) -> bool:
		return in_bounds(cell) and not unbuildable.has(cell)

	func is_buildable(cell: Vector2i) -> bool:
		buildable_queries += 1
		return in_bounds(cell) and not unbuildable.has(cell)

	func find_path(from: Vector3, to: Vector3, _opts: Dictionary = {}) -> PackedVector3Array:
		var out := PackedVector3Array()
		var dist := from.distance_to(to)
		var limit := dist if reachable else dist * 0.7
		var d := 10.0
		while d < limit:
			out.append(from.lerp(to, d / dist))
			d += 10.0
		out.append(from.lerp(to, limit / maxf(dist, 0.001)))
		return out

	func find_nearest_walkable(pos: Vector3, _max_radius: float = 20.0) -> Vector3:
		return snap_to_ground(pos)

	func is_reachable(_from: Vector3, _to: Vector3, _team: int = -1) -> bool:
		return reachable

	func find_nearest_tree(pos: Vector3, max_dist: float = 40.0) -> int:
		var best := -1
		var best_d := max_dist
		for i in trees.size():
			var d := trees[i].distance_to(pos)
			if d <= best_d:
				best_d = d
				best = i
		return best

	func is_tree_alive(tree_id: int) -> bool:
		return tree_id >= 0 and tree_id < trees.size()

	func get_tree_pos(tree_id: int) -> Vector3:
		return trees[tree_id]

	func is_visible_to(team: int, pos: Vector3) -> bool:
		if not fog:
			return true
		for s in Game.units.get_squads(team):
			if s.get_center().distance_to(pos) <= 40.0:
				return true
		for b in Game.economy.get_buildings(team):
			if b.get_center().distance_to(pos) <= 40.0:
				return true
		return false

	func is_explored(team: int, pos: Vector3) -> bool:
		return is_visible_to(team, pos)


# -------------------------------------------------------------- entities --

class FakeNode extends RefCounted:
	var entity_kind: StringName = &"resource"
	var kind: StringName
	var resource: StringName
	var amount: float
	var team: int = -1
	var pos: Vector3

	func _init(p_kind: StringName, p_pos: Vector3, p_amount: float = -1.0) -> void:
		kind = p_kind
		var d: Dictionary = Defs.resource_nodes[kind]
		resource = d.resource
		amount = p_amount if p_amount > 0.0 else float(d.amount)
		pos = p_pos

	func is_alive() -> bool:
		return amount > 0.0

	func get_center() -> Vector3:
		return pos

	func get_radius() -> float:
		return 2.0


class FakeBuilding extends RefCounted:
	var entity_kind: StringName = &"building"
	var def_id: StringName
	var def: Dictionary
	var team: int
	var pos: Vector3
	var hp: float
	var max_hp: float
	var is_constructed := false
	var build_progress := 0.0
	var cells: Array = []
	var rot_steps := 0
	var rally_point = null
	var supply_stock := 0.0
	var burning := false
	var alive := true
	var queue: Array = []          # [{id, kind, progress}]
	var eco                        # FakeEconomy (weak by convention)
	var garrisoned: Array = []

	func is_alive() -> bool:
		return alive

	func get_center() -> Vector3:
		return pos

	func get_radius() -> float:
		var s: Vector2i = def.get("size", Vector2i.ONE)
		return maxf(s.x, s.y) * 1.0

	func get_display_name() -> String:
		return def.get("name", "Building")

	func get_health_fraction() -> float:
		return hp / max_hp

	func is_burning() -> bool:
		return burning

	func get_queue() -> Array:
		return queue

	func set_rally_point(p: Vector3) -> void:
		rally_point = p

	func get_worker_count() -> int:
		var n := 0
		for id in eco.jobs:
			if eco.jobs[id].get("target") == self and eco.jobs[id].kind == &"food":
				n += 1
		return n

	func get_garrison() -> Array:
		return garrisoned

	func release_garrison() -> void:
		garrisoned.clear()

	func garrison_squad(squad) -> bool:
		garrisoned.append(squad)
		return true

	func demolish() -> void:
		eco.destroy_building(self)

	func _queued_pop() -> int:
		var n := 0
		for b in eco.buildings:
			for q in b.queue:
				if q.kind == &"train":
					n += int(Defs.unit(q.id).get("pop", 1))
		return n

	func _train_reason(unit_id: StringName) -> String:
		var u: Dictionary = Defs.unit(unit_id)
		for req in u.get("requires", []):
			if eco.get_buildings_of(team, req).is_empty():
				return "requires %s" % req
		if u.get("unique", false):
			for s in Game.units.get_squads(team):
				if s.def_id == unit_id:
					return "unique"
			for q in queue:
				if q.id == unit_id:
					return "unique"
		var ts := Game.team(team)
		if not ts.can_afford(u.get("cost", {})):
			return "not enough resources"
		if eco.count_pop(team) + _queued_pop() + int(u.get("pop", 1)) > ts.pop_cap:
			return "population cap"
		return ""

	func get_actions() -> Array:
		var out := []
		if not is_constructed:
			return out
		for u in def.get("trains", []):
			var reason := _train_reason(u)
			out.append({id = u, kind = &"train", cost = Defs.cost_of(u), enabled = reason == "", reason = reason})
		for t in def.get("researches", []):
			var ok: bool = not Game.team(team).has_tech(t) and Game.team(team).can_afford(Defs.cost_of(t))
			out.append({id = t, kind = &"research", cost = Defs.cost_of(t), enabled = ok, reason = ""})
		if def.get("trade", false):
			for r in [&"food", &"wood", &"stone", &"iron"]:
				out.append({id = StringName("buy_" + String(r)), kind = &"special", enabled = Game.team(team).get_res(&"gold") >= 100.0})
				out.append({id = StringName("sell_" + String(r)), kind = &"special", enabled = Game.team(team).get_res(r) >= 100.0})
		return out

	func queue_production(unit_id: StringName) -> bool:
		eco.production_requests += 1
		if not is_constructed or not (unit_id in def.get("trains", [])):
			eco.rejected_production.append("%s: not available" % unit_id)
			return false
		var reason := _train_reason(unit_id)
		if reason != "":
			eco.rejected_production.append("%s: %s" % [unit_id, reason])
			return false
		Game.team(team).spend(Defs.cost_of(unit_id))
		queue.append({id = unit_id, kind = &"train", progress = 0.0})
		return true

	func queue_research(tech_id: StringName) -> bool:
		if not is_constructed or not (tech_id in def.get("researches", [])) or Game.team(team).has_tech(tech_id):
			return false
		if not Game.team(team).spend(Defs.cost_of(tech_id)):
			return false
		queue.append({id = tech_id, kind = &"research", progress = 0.0})
		return true

	func do_action(action_id: StringName) -> bool:
		var a := String(action_id)
		var ts := Game.team(team)
		if a.begins_with("buy_"):
			if ts.get_res(&"gold") < 100.0:
				return false
			ts.add(&"gold", -100.0)
			ts.add(StringName(a.trim_prefix("buy_")), 100.0)
			eco.trades.append(action_id)
			return true
		if a.begins_with("sell_"):
			var r := StringName(a.trim_prefix("sell_"))
			if ts.get_res(r) < 100.0:
				return false
			ts.add(r, -100.0)
			ts.add(&"gold", 40.0)
			eco.trades.append(action_id)
			return true
		return false


class FakeSquad extends RefCounted:
	var entity_kind: StringName = &"squad"
	var def_id: StringName
	var def: Dictionary
	var team: int
	var pos: Vector3
	var morale := 100.0
	var supply := 1.0
	var ammo := 0
	var veterancy := 0
	var formation: StringName = &"line"
	var stance: StringName = &"defensive"
	var is_routing := false
	var alive := true
	var health := 1.0
	var in_combat := false
	var combat_target = null
	var cur := {type = &"idle"}
	var order_log: Array = []      # every order() call: {type, ...args}
	var abilities_used: Array = [] # [{id, pos}]
	var active := {}               # toggle ability id -> bool

	func is_alive() -> bool:
		return alive

	func get_center() -> Vector3:
		return pos

	func get_radius() -> float:
		return 2.0

	func get_soldier_count() -> int:
		return int(def.get("count", 1)) if alive else 0

	func get_health_fraction() -> float:
		return health if alive else 0.0

	func get_display_name() -> String:
		return def.get("name", "Squad")

	func order(type: StringName, args: Dictionary = {}, _queue: bool = false) -> void:
		cur = args.duplicate()
		cur.type = type
		order_log.append(cur)

	func get_order() -> Dictionary:
		return cur

	func is_idle() -> bool:
		return cur.get("type", &"idle") == &"idle"

	func is_in_combat() -> bool:
		return in_combat

	func get_combat_target():
		return combat_target

	func set_formation(id: StringName) -> void:
		formation = id

	func set_stance(id: StringName) -> void:
		stance = id

	func get_abilities() -> Array:
		var out := []
		for a in def.get("abilities", []):
			var ad: Dictionary = Defs.ability(a)
			var ok: bool = not ad.has("requires_tech") or Game.team(team).has_tech(ad.requires_tech)
			out.append({id = a, target = ad.get("target", &"none"), ready = ok, active = active.get(a, false),
				cooldown_left = 0.0, reason = ""})
		return out

	func use_ability(id: StringName, at = null) -> bool:
		if not (id in def.get("abilities", [])):
			return false
		abilities_used.append({id = id, pos = at})
		if Defs.ability(id).get("target", &"") == &"toggle":
			active[id] = not active.get(id, false)
		return true

	func last_order_type() -> StringName:
		return order_log[order_log.size() - 1].type if not order_log.is_empty() else &""

	func tick(dt: float) -> void:
		var t: StringName = cur.get("type", &"idle")
		var dest = null
		if t == &"move" or t == &"attack_move":
			dest = cur.get("pos")
		elif t == &"attack" and Game.is_valid_entity(cur.get("target")):
			dest = cur.target.get_center()
		if dest == null:
			return
		var to: Vector3 = dest - pos
		var speed: float = float(def.get("run_speed", 4.0))
		if to.length() <= speed * dt + 0.5:
			if t != &"attack":
				pos = dest
				cur = {type = &"idle"}
		else:
			pos += to.normalized() * speed * dt


# --------------------------------------------------------------- economy --

class FakeEconomy extends RefCounted:
	var world
	var units
	var buildings: Array = []
	var nodes: Array = []
	var jobs := {}                 # worker instance id -> {kind, target}
	var gather_rate := 0.9         # resource units per worker per second
	var build_requests := 0
	var rejected_builds: Array = []       # request_build calls that failed validation
	var production_requests := 0
	var rejected_production: Array = []
	var trades: Array = []
	var completed: Array = []      # def ids in completion order

	func snap_placement(_def_id: StringName, pos: Vector3, _rot_steps: int = 0) -> Vector3:
		return pos

	func _footprint(def_id: StringName, pos: Vector3, rot_steps: int) -> Array:
		var size: Vector2i = Defs.building(def_id).get("size", Vector2i.ONE)
		if rot_steps % 2 == 1:
			size = Vector2i(size.y, size.x)
		var origin: Vector2i = world.world_to_cell(pos - Vector3((size.x - 1) * 1.0, 0, (size.y - 1) * 1.0))
		var out := []
		for dx in size.x:
			for dz in size.y:
				out.append(origin + Vector2i(dx, dz))
		return out

	func is_unlocked(def_id: StringName, team: int) -> Dictionary:
		for req in Defs.building(def_id).get("requires", []):
			if get_buildings_of(team, req).is_empty():
				return {ok = false, reason = "requires %s" % req}
		if Defs.building(def_id).get("unique", false) and not get_buildings_of(team, def_id, true).is_empty():
			return {ok = false, reason = "unique"}
		return {ok = true, reason = ""}

	func can_place(def_id: StringName, team: int, pos: Vector3, rot_steps: int = 0) -> Dictionary:
		var cells := _footprint(def_id, pos, rot_steps)
		var unlock := is_unlocked(def_id, team)
		if not unlock.ok:
			return {ok = false, reason = unlock.reason, cells = cells, pos = pos}
		for c in cells:
			if not world.in_bounds(c) or world.unbuildable.has(c):
				return {ok = false, reason = "blocked", cells = cells, pos = pos}
		if world.fog and not world.is_explored(team, pos):
			return {ok = false, reason = "unexplored", cells = cells, pos = pos}
		return {ok = true, reason = "", cells = cells, pos = pos}

	func place_building(def_id: StringName, team: int, pos: Vector3, rot_steps: int = 0, prebuilt: bool = false):
		var b := FakeBuilding.new()
		b.def_id = def_id
		b.def = Defs.building(def_id)
		b.team = team
		b.pos = pos
		b.rot_steps = rot_steps
		b.max_hp = float(b.def.get("hp", 100.0))
		b.hp = b.max_hp if prebuilt else b.max_hp * 0.1
		b.is_constructed = prebuilt
		b.build_progress = 1.0 if prebuilt else 0.0
		b.cells = _footprint(def_id, pos, rot_steps)
		b.eco = self
		for c in b.cells:
			world.unbuildable[c] = b
		buildings.append(b)
		Events.building_placed.emit(b)
		if prebuilt:
			_complete(b)
		return b

	func request_build(def_id: StringName, team: int, pos: Vector3, rot_steps: int = 0, builders: Array = []):
		build_requests += 1
		var check := can_place(def_id, team, pos, rot_steps)
		if not check.ok:
			rejected_builds.append("%s: %s" % [def_id, check.reason])
			return null
		if not Game.team(team).spend(Defs.cost_of(def_id)):
			rejected_builds.append("%s: cost" % def_id)
			return null
		var b = place_building(def_id, team, pos, rot_steps, false)
		for w in builders:
			assign_worker(w, b)
		return b

	func request_wall_line(def_id: StringName, team: int, from: Vector3, to: Vector3, builders: Array = []) -> Array:
		var out := []
		var steps := int(ceil(from.distance_to(to) / 2.0))
		for i in steps + 1:
			var p: Vector3 = world.cell_to_world(world.world_to_cell(from.lerp(to, float(i) / maxf(steps, 1))))
			if can_place(def_id, team, p, 0).ok and Game.team(team).spend(Defs.cost_of(def_id)):
				out.append(place_building(def_id, team, p, 0, false))
		for w in builders:
			if not out.is_empty():
				assign_worker(w, out[0])
		return out

	func _complete(b) -> void:
		b.is_constructed = true
		b.build_progress = 1.0
		b.hp = b.max_hp
		b.supply_stock = float(b.def.get("supply_stock", 0.0))
		completed.append(b.def_id)
		for id in jobs.keys():
			if jobs[id].get("target") == b and jobs[id].kind == &"build":
				jobs.erase(id)
		_update_pop(b.team)
		Events.building_completed.emit(b)

	func destroy_building(b) -> void:
		if not b.alive:
			return
		b.alive = false
		buildings.erase(b)
		for c in b.cells:
			world.unbuildable.erase(c)
		for id in jobs.keys():
			if jobs[id].get("target") == b:
				jobs.erase(id)
		_update_pop(b.team)
		Events.building_destroyed.emit(b)

	func get_buildings(team: int = -1) -> Array:
		var out := []
		for b in buildings:
			if b.alive and (team < 0 or b.team == team):
				out.append(b)
		return out

	func query_buildings(pos: Vector3, radius: float, team: int = -1) -> Array:
		var out := []
		for b in get_buildings(team):
			if b.pos.distance_to(pos) <= radius + b.get_radius():
				out.append(b)
		return out

	func get_buildings_of(team: int, def_id: StringName, include_unfinished: bool = false) -> Array:
		var out := []
		for b in get_buildings(team):
			if b.def_id == def_id and (include_unfinished or b.is_constructed):
				out.append(b)
		return out

	func get_keep(team: int):
		var k := get_buildings_of(team, &"keep", true)
		return k[0] if not k.is_empty() else null

	func get_resource_nodes() -> Array:
		return nodes.filter(func(n): return n.is_alive())

	func find_resource_node(resource: StringName, from: Vector3, max_dist: float = 9999.0):
		var best = null
		var best_d := max_dist
		for n in nodes:
			if n.is_alive() and n.resource == resource and n.pos.distance_to(from) <= best_d:
				best_d = n.pos.distance_to(from)
				best = n
		return best

	func assign_worker(squad, target) -> void:
		var id: int = squad.get_instance_id()
		if target is FakeBuilding:
			if not target.is_constructed:
				jobs[id] = {kind = &"build", target = target}
			elif target.hp < target.max_hp or target.burning:
				jobs[id] = {kind = &"repair", target = target}
			elif target.def.has("produces"):
				jobs[id] = {kind = &"food", target = target}
		elif target is FakeNode:
			jobs[id] = {kind = target.resource, target = target}

	func auto_gather(squad, resource: StringName) -> bool:
		var id: int = squad.get_instance_id()
		if resource == &"wood":
			if world.find_nearest_tree(squad.get_center(), 90.0) < 0:
				return false
			jobs[id] = {kind = &"wood", target = null}
			return true
		var n = find_resource_node(resource, squad.get_center(), 150.0)
		if n == null:
			return false
		jobs[id] = {kind = resource, target = n}
		return true

	func get_idle_workers(team: int) -> Array:
		var out := []
		for s in units.get_squads(team):
			if s.def.get("category", &"") == &"worker" and not jobs.has(s.get_instance_id()):
				out.append(s)
		return out

	func get_worker_allocation(team: int) -> Dictionary:
		var out := {food = 0, wood = 0, stone = 0, iron = 0, gold = 0, build = 0, idle = 0}
		for s in units.get_squads(team):
			if s.def.get("category", &"") != &"worker":
				continue
			var j = jobs.get(s.get_instance_id())
			var k := String(j.kind) if j != null else "idle"
			if k == "repair":
				k = "build"
			out[k] = int(out.get(k, 0)) + 1
		return out

	func get_supply_at(_team: int, _pos: Vector3) -> float:
		return 1.0

	func get_supply_sources(team: int) -> Array:
		return get_buildings(team).filter(func(b): return b.def.has("supply_radius") and b.is_constructed)

	func get_trade_rates(_team: int) -> Dictionary:
		return {sell = 40.0, buy = 100.0}

	func count_pop(team: int) -> int:
		var n := 0
		for s in units.get_squads(team):
			n += int(s.def.get("pop", 1))
		return n

	func _update_pop(team: int) -> void:
		var ts := Game.team(team)
		if ts == null:
			return
		var cap := 0
		var queued := 0
		for b in get_buildings(team):
			if b.is_constructed:
				cap += int(b.def.get("provides_pop", 0))
			for q in b.queue:
				if q.kind == &"train":
					queued += int(Defs.unit(q.id).get("pop", 1))
		ts.pop_cap = mini(cap, Defs.MAX_POP)
		ts.pop = count_pop(team) + queued

	func tick(dt: float) -> void:
		var live := {}
		for s in units.squads:
			live[s.get_instance_id()] = s
		var builders := {}             # building -> count
		for id in jobs.keys():
			if not live.has(id):
				jobs.erase(id)
				continue
			var j: Dictionary = jobs[id]
			var w = live[id]
			var target = j.get("target")
			match j.kind:
				&"build":
					builders[target] = int(builders.get(target, 0)) + 1
				&"repair":
					target.hp = minf(target.max_hp, target.hp + 20.0 * dt)
					target.burning = false
					if target.hp >= target.max_hp:
						jobs.erase(id)
				_:
					if target is FakeNode:
						if not target.is_alive():
							jobs.erase(id)
							continue
						target.amount -= gather_rate * dt
					Game.team(w.team).add(j.kind, gather_rate * dt)
		for b in builders:
			if b.alive and not b.is_constructed:
				b.build_progress += float(builders[b]) * dt / float(b.def.get("build_time", 10.0))
				if b.build_progress >= 1.0:
					_complete(b)
		for b in buildings.duplicate():
			if b.queue.is_empty() or not b.is_constructed:
				continue
			var q: Dictionary = b.queue[0]
			var total: float = float(Defs.any(q.id).get("train_time", Defs.any(q.id).get("time", 10.0)))
			q.progress += dt / total
			if q.progress >= 1.0:
				b.queue.pop_front()
				if q.kind == &"train":
					var at: Vector3 = b.rally_point if b.rally_point != null else b.pos + Vector3(6, 0, 6)
					var s = units.spawn_squad(q.id, b.team, b.pos + (at - b.pos).limit_length(7.0))
					Game.team(b.team).stats.squads_trained += 1
					Events.production_finished.emit(b, q.id, s)
				else:
					Game.team(b.team).grant_tech(q.id)
		for t in Game.teams:
			_update_pop(t.id)


# ----------------------------------------------------------------- units --

class FakeUnits extends RefCounted:
	var squads: Array = []

	func spawn_squad(def_id: StringName, team: int, pos: Vector3, _opts: Dictionary = {}):
		var s := FakeSquad.new()
		s.def_id = def_id
		s.def = Defs.unit(def_id)
		s.team = team
		s.pos = pos
		s.ammo = int(s.def.get("ranged", {}).get("ammo", 0))
		squads.append(s)
		Events.squad_spawned.emit(s)
		return s

	func kill(s) -> void:
		if not s.alive:
			return
		s.alive = false
		squads.erase(s)
		Events.squad_destroyed.emit(s)

	func get_squads(team: int = -1) -> Array:
		var out := []
		for s in squads:
			if s.alive and (team < 0 or s.team == team):
				out.append(s)
		return out

	func query_squads(pos: Vector3, radius: float, team: int = -1) -> Array:
		var out := []
		for s in get_squads(team):
			if s.pos.distance_to(pos) <= radius + 2.0:
				out.append(s)
		return out

	func query_enemies(pos: Vector3, radius: float, team: int) -> Array:
		var out := []
		for s in squads:
			if s.alive and Game.is_enemy(team, s.team) and s.pos.distance_to(pos) <= radius + 2.0:
				out.append(s)
		return out

	func get_army_strength(team: int, _pos = null, _radius: float = 0.0) -> float:
		return float(get_squads(team).size())

	func tick(dt: float) -> void:
		for s in squads:
			s.tick(dt)


# ---------------------------------------------------------------- harness --

var world: FakeWorld
var eco: FakeEconomy
var units: FakeUnits
var ais: Array = []
var ended: Array = []              # [[winner, reason]] from Events.match_ended


## Boots a fake match. opts:
##   teams (2), ai_teams ([1]), difficulty (&"normal"), resources (&"standard"),
##   forest (true), berries (true), deposits (true), grace (-1 = profile default)
func boot(opts: Dictionary = {}) -> void:
	var cfg := Game.default_config()
	cfg.start_resources = opts.get("resources", &"standard")
	cfg.difficulty = opts.get("difficulty", &"normal")
	cfg.teams = []
	var ai_teams: Array = opts.get("ai_teams", [1])
	for i in int(opts.get("teams", 2)):
		cfg.teams.append({id = i, is_ai = i in ai_teams})
	Game.begin_match(cfg)
	world = FakeWorld.new()
	units = FakeUnits.new()
	eco = FakeEconomy.new()
	eco.world = world
	eco.units = units
	Game.world = world
	Game.units = units
	Game.economy = eco
	Events.match_ended.connect(_on_match_ended)
	for t in Game.teams:
		var pos: Vector3 = world.map_data.start_positions[t.id]
		eco.place_building(&"keep", t.id, pos, 0, true)
		var inward := (Vector3(128, 0, 128) - pos).normalized()
		for i in 5:
			units.spawn_squad(&"peasant", t.id, pos - inward * 9.0 + inward.cross(Vector3.UP) * (i - 2) * 3.0)
		units.spawn_squad(&"levy_spearmen", t.id, pos + inward * 12.0)
		if opts.get("forest", true):
			for i in 40:
				world.trees.append(pos - inward * 26.0 + Vector3((i % 8) * 3.0 - 12.0, 0, float(i / 8) * 3.0 - 6.0))
		if opts.get("berries", true):
			eco.nodes.append(FakeNode.new(&"berries", pos + inward.cross(Vector3.UP) * 22.0))
		if opts.get("deposits", true):
			eco.nodes.append(FakeNode.new(&"stone", pos - inward.cross(Vector3.UP) * 24.0))
			eco.nodes.append(FakeNode.new(&"gold", pos - inward * 20.0 - inward.cross(Vector3.UP) * 22.0))
			eco.nodes.append(FakeNode.new(&"iron", pos + inward * 6.0 - inward.cross(Vector3.UP) * 44.0))
	for n in eco.nodes:
		world.unbuildable[world.world_to_cell(n.pos)] = true
	for t in Game.teams:
		eco._update_pop(t.id)
		if t.is_ai:
			var cmd = AIScript.new()
			cmd.name = "AI_%d" % t.id
			cmd.auto_run = false
			add_child(cmd)
			cmd.setup(t.id, cfg.difficulty)
			if float(opts.get("grace", -1.0)) >= 0.0:
				cmd.bb.profile.grace = float(opts.grace)
			ais.append(cmd)
			Game.ais.append(cmd)


func _on_match_ended(winner: int, reason: String) -> void:
	ended.append([winner, reason])


func ai(index: int = 0):
	return ais[index]


## Advances fake world + AI by `seconds` of game time in dt steps.
func run(seconds: float, dt: float = 0.1) -> void:
	var steps := int(ceil(seconds / dt))
	for i in steps:
		eco.tick(dt)
		units.tick(dt)
		for a in ais:
			a.step(dt)


func give(team: int, amount: float) -> void:
	for r in Defs.RESOURCES:
		Game.team(team).resources[r] = amount


func spawn(def_id: StringName, team: int, pos: Vector3, n: int = 1) -> Array:
	var out := []
	for i in n:
		out.append(units.spawn_squad(def_id, team, pos + Vector3((i % 4) * 5.0, 0, float(i / 4) * 5.0)))
	return out


func prebuild(def_id: StringName, team: int, offset: Vector3):
	var pos: Vector3 = world.map_data.start_positions[team] + offset
	return eco.place_building(def_id, team, world.cell_to_world(world.world_to_cell(pos)), 0, true)


func cleanup() -> void:
	for a in ais:
		a.queue_free()
	ais.clear()
	# Break the fakes' reference cycles (RefCounted) so nothing leaks at exit.
	if eco != null:
		for b in eco.buildings:
			b.eco = null
			b.queue.clear()
			b.garrisoned.clear()
		eco.buildings.clear()
		eco.jobs.clear()
		eco.nodes.clear()
		eco.world = null
		eco.units = null
	if units != null:
		for s in units.squads:
			s.cur = {}
			s.order_log.clear()
			s.combat_target = null
		units.squads.clear()
	if world != null:
		world.unbuildable.clear()
	await super.cleanup()
