extends RefCounted
## Shared state of one AICommander ("blackboard"). Managers read the world
## through this object: it caches own squads/buildings once per perception tick,
## remembers what the team has SEEN of the enemy (fog-respecting) and offers the
## small helpers every manager needs. It holds no references to managers.

const RES: Array[StringName] = [&"food", &"wood", &"stone", &"iron", &"gold"]
const MEMORY_TIME := 180.0         # seconds an unseen enemy squad is remembered
const BASE_RADIUS := 70.0          # what counts as "at home"

var team: int = 1
var difficulty: StringName = &"normal"
var profile: Dictionary = {}
var ts: TeamState = null
var time: float = 0.0              # the commander's own clock (pauses with the tree)

# --- geography ---
var keep = null
var home: Vector3 = Vector3.ZERO
var has_home: bool = false
var enemy_team: int = -1
var enemy_home: Vector3 = Vector3.ZERO
var front_dir: Vector3 = Vector3(1, 0, 0)   # unit vector home -> enemy
var rally: Vector3 = Vector3.ZERO
var siege_attacker: bool = false   # "Hold the Keep" attacker: no economy, fed by scripted waves

# --- own forces (refreshed by refresh()) ---
var workers: Array = []
var military: Array = []
var carts: Array = []
var lord = null
var buildings: Array = []          # own live buildings, finished or not
var by_def: Dictionary = {}        # def_id -> Array (finished or not)
var unit_counts: Dictionary = {}   # def_id -> living squads

# --- plans shared between managers ---
var need_build: Dictionary = {}    # upcoming spend of the build planner
var need_army: Dictionary = {}     # upcoming spend of production
var need_tech: Dictionary = {}     # upcoming spend of research
var reserve: Dictionary = {}       # resources production must leave untouched
var farms_wanted: int = 0
var camp_requests: Array = []      # [{id, pos}] drop-off camps the economy wants
var tower_requests: Array = []     # [Vector3] from the defence manager
var forward_depot_pos = null       # Vector3 wanted by the military, or null
var forward_depot = null           # the depot building once placed
var needs_siege: bool = false      # enemy base is walled off
var under_attack: bool = false
var phase: int = 0                 # 0 early, 1 mid (blacksmith), 2 late (siege workshop / 12 min)

# --- memory of the enemy ---
var enemy_seen: Dictionary = {}        # instance id -> {ref, team, def_id, category, value, pos, t}
var enemy_buildings: Dictionary = {}   # instance id -> {ref, team, def_id, pos, t}
var _scouted_at: Dictionary = {}       # enemy team -> last time any of its military was seen
var _next_enemy_pick: float = 0.0
var _refresh_count: int = 0
var _value_cache: Dictionary = {}
var notes: Array[String] = []          # recent decisions, newest last (debug overlay)


func setup(p_team: int, p_difficulty: StringName, p_profile: Dictionary) -> void:
	team = p_team
	difficulty = p_difficulty
	profile = p_profile
	ts = Game.team(team)
	var sp = start_pos_of(team)
	if sp != null:
		home = sp
		has_home = true
	rally = home


func valid(e) -> bool:
	return Game.is_valid_entity(e)


## Drops entities that died or were freed since the last refresh, so managers that run
## between refreshes never touch a freed instance.
func prune() -> void:
	for arr: Array in [workers, military, carts, buildings]:
		for i in range(arr.size() - 1, -1, -1):
			if not Game.is_valid_entity(arr[i]):
				arr.remove_at(i)
	for k in by_def:
		var arr: Array = by_def[k]
		for i in range(arr.size() - 1, -1, -1):
			if not Game.is_valid_entity(arr[i]):
				arr.remove_at(i)
	if not Game.is_valid_entity(lord):
		lord = null
	if not Game.is_valid_entity(keep):
		keep = null
	if not Game.is_valid_entity(forward_depot):
		forward_depot = null


func note(text: String) -> void:
	notes.append("[%d:%02d] %s" % [int(time / 60.0), int(time) % 60, text])
	if notes.size() > 8:
		notes.pop_front()


## Known start position of a team (the one piece of map knowledge the AI is given), or null.
func start_pos_of(t: int):
	if Game.world == null:
		return null
	var sp: Array = Game.world.map_data.get("start_positions", [])
	if t >= 0 and t < sp.size():
		return sp[t]
	return null


func live_enemy_teams() -> Array[int]:
	var out: Array[int] = []
	for e in Game.enemies_of(team):
		var t := Game.team(e)
		if t != null and not t.defeated:
			out.append(e)
	return out


# ---------------------------------------------------------------- refresh --

func refresh() -> void:
	ts = Game.team(team)
	if Game.economy == null or Game.units == null or Game.world == null or ts == null:
		return
	_refresh_count += 1
	keep = Game.economy.get_keep(team)
	if not valid(keep):
		keep = null
	else:
		home = keep.get_center()
		has_home = true
	_refresh_buildings()
	_refresh_squads()
	siege_attacker = keep == null and Game.config.get("mode", &"skirmish") == &"siege"
	if count_built(&"siege_workshop") > 0 or time > 720.0:
		phase = 2
	elif count_built(&"blacksmith") > 0:
		phase = 1
	else:
		phase = 0
	_observe()
	_pick_enemy()


func _refresh_buildings() -> void:
	buildings.clear()
	by_def.clear()
	for b in Game.economy.get_buildings(team):
		if not valid(b):
			continue
		buildings.append(b)
		if not by_def.has(b.def_id):
			by_def[b.def_id] = []
		by_def[b.def_id].append(b)
	if forward_depot != null and not valid(forward_depot):
		forward_depot = null


func _refresh_squads() -> void:
	workers.clear()
	military.clear()
	carts.clear()
	unit_counts.clear()
	lord = null
	for s in Game.units.get_squads(team):
		if not valid(s):
			continue
		unit_counts[s.def_id] = int(unit_counts.get(s.def_id, 0)) + 1
		var cat: StringName = s.def.get("category", &"infantry")
		if cat == &"worker":
			workers.append(s)
		elif cat == &"support":
			carts.append(s)
		else:
			military.append(s)
			if cat == &"hero":
				lord = s


## Records every enemy squad/building the team can currently see.
func _observe() -> void:
	var world = Game.world
	for e in live_enemy_teams():
		for s in Game.units.get_squads(e):
			if not valid(s):
				continue
			var pos: Vector3 = s.get_center()
			if not world.is_visible_to(team, pos):
				continue
			var cat: StringName = s.def.get("category", &"infantry")
			enemy_seen[s.get_instance_id()] = {ref = s, team = e, def_id = s.def_id, category = cat,
				value = squad_value(s), pos = pos, t = time}
			if cat != &"worker" and cat != &"support":
				_scouted_at[e] = time
		if _refresh_count % 3 == 1:
			for b in Game.economy.get_buildings(e):
				if valid(b) and world.is_visible_to(team, b.get_center()):
					enemy_buildings[b.get_instance_id()] = {ref = b, team = e, def_id = b.def_id,
						pos = b.get_center(), t = time}
	for id in enemy_seen.keys():
		var rec: Dictionary = enemy_seen[id]
		if not valid(rec.ref) or time - float(rec.t) > MEMORY_TIME:
			enemy_seen.erase(id)
	for id in enemy_buildings.keys():
		if not valid(enemy_buildings[id].ref):
			enemy_buildings.erase(id)


## Nearest / weakest living enemy team. Sticky so the AI does not dither.
func _pick_enemy() -> void:
	var cur := Game.team(enemy_team) if enemy_team >= 0 else null
	if cur != null and not cur.defeated and time < _next_enemy_pick:
		return
	_next_enemy_pick = time + 45.0
	var best := -1
	var best_score := INF
	for e in live_enemy_teams():
		var sp = start_pos_of(e)
		var d: float = home.distance_to(sp) if sp != null else 200.0
		var score := d * (1.0 + known_enemy_strength(e) / 2000.0)
		if e == enemy_team:
			score *= 0.75
		if score < best_score:
			best_score = score
			best = e
	if best == enemy_team and best >= 0:
		return
	enemy_team = best
	if best < 0:
		return
	var sp2 = start_pos_of(best)
	enemy_home = sp2 if sp2 != null else Vector3(Game.world.map_size.x, 0, Game.world.map_size.y) * 0.5
	var d2 := enemy_home - home
	d2.y = 0.0
	front_dir = d2.normalized() if d2.length() > 1.0 else Vector3(1, 0, 0)
	rally = ground(home + front_dir * 26.0)
	note("target: %s" % Game.team(best).name)


# ---------------------------------------------------------------- helpers --

## Clamped, walkable ground point near pos.
func ground(pos: Vector3) -> Vector3:
	var world = Game.world
	if world == null:
		return pos
	var p: Vector3 = world.clamp_to_map(pos, 4.0)
	return world.find_nearest_walkable(p, 20.0)


func count_of(def_id: StringName) -> int:
	return (by_def.get(def_id, []) as Array).size()


func count_built(def_id: StringName) -> int:
	var n := 0
	for b in by_def.get(def_id, []):
		if b.is_constructed:
			n += 1
	return n


func built_of(def_id: StringName) -> Array:
	var out := []
	for b in by_def.get(def_id, []):
		if valid(b) and b.is_constructed:
			out.append(b)
	return out


## Rough combat worth of a unit type, derived from its cost.
func def_value(def_id: StringName) -> float:
	if _value_cache.has(def_id):
		return _value_cache[def_id]
	var d: Dictionary = Defs.unit(def_id)
	var c: Dictionary = d.get("cost", {})
	var v: float = float(c.get("food", 0)) + float(c.get("wood", 0)) + float(c.get("stone", 0)) \
			+ 1.5 * float(c.get("iron", 0)) + 2.0 * float(c.get("gold", 0))
	match d.get("category", &"infantry"):
		&"worker":
			v = 5.0
		&"support":
			v = 0.0
		&"siege":
			v *= 0.25          # engines do not win field battles
	_value_cache[def_id] = v
	return v


func squad_value(s) -> float:
	var v: float = def_value(s.def_id) * clampf(s.get_health_fraction(), 0.0, 1.0)
	if s.is_routing:
		v *= 0.2
	else:
		v *= 0.6 + 0.4 * clampf(float(s.morale) / 100.0, 0.0, 1.0)
	return v


func strength_of(squads: Array) -> float:
	var total := 0.0
	for s in squads:
		if valid(s):
			total += squad_value(s)
	return total


## Living enemy squads near pos that the team can actually see.
func visible_enemies_near(pos: Vector3, radius: float) -> Array:
	var out := []
	if Game.units == null:
		return out
	for s in Game.units.query_enemies(pos, radius, team):
		if not valid(s):
			continue
		var t := Game.team(s.team)
		if t != null and t.defeated and s.def.get("category", &"") == &"worker":
			continue
		if Game.world.is_visible_to(team, s.get_center()):
			out.append(s)
	return out


## Strength of visible enemy squads plus known shooting buildings around pos.
func enemy_strength_near(pos: Vector3, radius: float, include_defences: bool = true) -> float:
	var total := strength_of(visible_enemies_near(pos, radius))
	if include_defences:
		for id in enemy_buildings:
			var rec: Dictionary = enemy_buildings[id]
			if (rec.pos as Vector3).distance_to(pos) > radius or not valid(rec.ref):
				continue
			if not rec.ref.is_constructed or not rec.ref.def.has("attack"):
				continue
			total += 140.0 if rec.def_id == &"keep" else 80.0
	return total


func own_strength_near(pos: Vector3, radius: float) -> float:
	var total := 0.0
	for s in military:
		if valid(s) and s.get_center().distance_to(pos) <= radius:
			total += squad_value(s)
	return total


## Remembered (seen, not yet forgotten) military strength of an enemy team.
func known_enemy_strength(e_team: int) -> float:
	var total := 0.0
	for id in enemy_seen:
		var rec: Dictionary = enemy_seen[id]
		if rec.team == e_team and rec.category != &"worker" and rec.category != &"support":
			total += float(rec.value)
	return total


## What the AI believes the enemy can field. Without recent scouting it assumes
## an army that grows with match time rather than peeking through the fog.
func estimated_enemy_strength(e_team: int) -> float:
	var known := known_enemy_strength(e_team)
	var assumed := 180.0 + 70.0 * (time / 60.0)
	if _scouted_at.has(e_team) and time - float(_scouted_at[e_team]) < 150.0:
		return maxf(known, 120.0)
	return maxf(known, assumed)


## Share of each category among remembered enemy military squads ({} if nothing seen).
func enemy_composition() -> Dictionary:
	var shares := {}
	var total := 0.0
	for id in enemy_seen:
		var rec: Dictionary = enemy_seen[id]
		if rec.category == &"worker" or rec.category == &"support":
			continue
		var w: float = maxf(1.0, float(Defs.unit(rec.def_id).get("pop", 2)))
		shares[rec.category] = float(shares.get(rec.category, 0.0)) + w
		total += w
	for k in shares:
		shares[k] = float(shares[k]) / total
	return shares


func enemy_has_fortifications() -> bool:
	for id in enemy_buildings:
		var d: Dictionary = Defs.building(enemy_buildings[id].def_id)
		if d.get("is_wall", false) or (d.has("attack") and enemy_buildings[id].def_id != &"keep"):
			return true
	return false


## Affordable while leaving the build planner's reservation untouched.
func spendable(cost: Dictionary, ignore_reserve: bool = false) -> bool:
	if ts == null:
		return false
	if ignore_reserve or reserve.is_empty():
		return ts.can_afford(cost)
	for r in RES:
		var want: float = float(cost.get(r, cost.get(String(r), 0)))
		if want <= 0.0:
			continue
		if ts.get_res(r) < want + float(reserve.get(r, reserve.get(String(r), 0))):
			return false
	return true


## Does the team have population room for one more squad of def_id?
func pop_room(def_id: StringName) -> bool:
	if ts == null:
		return false
	var p: int = int(Defs.unit(def_id).get("pop", 1))
	return ts.pop + p <= mini(ts.pop_cap, Defs.MAX_POP)


static func add_cost(into: Dictionary, cost: Dictionary, mult: float = 1.0) -> void:
	for k in cost:
		var key := StringName(k)
		into[key] = float(into.get(key, 0.0)) + float(cost[k]) * mult


func centroid(squads: Array) -> Vector3:
	var sum := Vector3.ZERO
	var n := 0
	for s in squads:
		if valid(s):
			sum += s.get_center()
			n += 1
	return sum / float(n) if n > 0 else rally
