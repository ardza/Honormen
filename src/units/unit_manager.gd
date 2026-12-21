class_name UnitManager
extends Node3D
## Owns all squads, projectiles and combat queries. Ticks every squad at the
## physics rate (squads have no _physics_process of their own), maintains the
## soldier spatial hash, and renders soldiers / banners / missiles through
## MultiMesh batches.
##
## Beyond the original contract: get_squads_of(team, def_id), get_soldier_count(team),
## get_lord(team), query_soldiers(pos, radius, team_filter), `squads` (live array, read-only),
## `time` (simulation clock).

const SquadScript := preload("res://src/units/squad.gd")
const Soldier := preload("res://src/units/soldier.gd")
const Projectiles := preload("res://src/units/projectiles.gd")
const UnitRenderer := preload("res://src/units/unit_renderer.gd")

const HASH_CELL := 3.0
const HASH_INV := 1.0 / HASH_CELL
const CORPSE_TIME := 45.0         # the fallen stay on the field: a battle leaves a mark
const MAX_CORPSES := 420
const PATHS_PER_TICK := 4

## Living squads (may briefly contain squads that died this tick: check is_alive()).
var squads: Array = []
## Spatial hash of living, un-garrisoned soldiers: int key -> Array[Soldier]. Rebuilt every tick.
var grid: Dictionary = {}
var corpses: Array = []
## Simulation clock in seconds (advances with physics ticks, pauses with the tree).
var time := 0.0

var _tick := 0
var _uid := 0
var _path_budget := PATHS_PER_TICK
var _purge := false
var _attacked: Dictionary = {}
var _proj: Node3D = null
var _renderer: Node3D = null


func _ready() -> void:
	_proj = Projectiles.new()
	_proj.name = "Projectiles"
	_proj.mgr = self
	add_child(_proj)
	_renderer = UnitRenderer.new()
	_renderer.name = "UnitRenderer"
	_renderer.mgr = self
	add_child(_renderer)
	Events.tech_researched.connect(_on_tech)


func setup(_config: Dictionary) -> void:
	pass


## opts: {veterancy: int, count: int (override soldier count), facing: Vector3, rally: Vector3}
func spawn_squad(def_id: StringName, team: int, pos: Vector3, opts: Dictionary = {}):
	if not Defs.units.has(def_id):
		push_warning("UnitManager.spawn_squad: unknown unit '%s'" % def_id)
		return null
	var s: Squad = SquadScript.new()
	s.name = "%s_%d" % [def_id, _uid + 1]
	s._mgr = self
	add_child(s)
	s._batch = _renderer.batch_for(Defs.unit(def_id))
	s.setup(def_id, team, Game.world.snap_to_ground(pos), opts)
	squads.append(s)
	s.tree_exiting.connect(_on_squad_exiting.bind(s))
	Events.squad_spawned.emit(s)
	return s


## Living squads; team = -1 for all. Includes garrisoned squads.
func get_squads(team: int = -1) -> Array:
	var out := []
	for s: Squad in squads:
		if s._alive and (team < 0 or s.team == team):
			out.append(s)
	return out


## Living squads of one unit type for a team.
func get_squads_of(team: int, def_id: StringName) -> Array:
	var out := []
	for s: Squad in squads:
		if s._alive and s.team == team and s.def_id == def_id:
			out.append(s)
	return out


## The team's Banner Lord squad, or null.
func get_lord(team: int):
	for s: Squad in squads:
		if s._alive and s.team == team and s.category == &"hero":
			return s
	return null


func get_soldier_count(team: int = -1) -> int:
	var n := 0
	for s: Squad in squads:
		if s._alive and (team < 0 or s.team == team):
			n += s.soldiers.size()
	return n


## Living squads whose centre is within radius. team = -1 for all teams. Garrisoned squads are excluded.
func query_squads(pos: Vector3, radius: float, team: int = -1) -> Array:
	var out := []
	for s: Squad in squads:
		if s._alive and s._garrison == null and (team < 0 or s.team == team):
			var dx := s._center.x - pos.x
			var dz := s._center.z - pos.z
			var r := radius + s._radius
			if dx * dx + dz * dz <= r * r:
				out.append(s)
	return out


## Living enemy squads of `team` within radius. Garrisoned squads are excluded.
func query_enemies(pos: Vector3, radius: float, team: int) -> Array:
	var out := []
	for s: Squad in squads:
		if s._alive and s._garrison == null and s.team != team and s.team >= 0 and team >= 0:
			var dx := s._center.x - pos.x
			var dz := s._center.z - pos.z
			var r := radius + s._radius
			if dx * dx + dz * dz <= r * r:
				out.append(s)
	return out


## Positions of living soldiers within radius. team_filter = -1 for every team.
func query_soldiers(pos: Vector3, radius: float, team_filter: int = -1) -> PackedVector3Array:
	var out := PackedVector3Array()
	var r2 := radius * radius
	var x0 := int((pos.x - radius) * HASH_INV)
	var x1 := int((pos.x + radius) * HASH_INV)
	var z0 := int((pos.z - radius) * HASH_INV)
	var z1 := int((pos.z + radius) * HASH_INV)
	for cz in range(z0, z1 + 1):
		for cx in range(x0, x1 + 1):
			var arr = grid.get(cz * 4096 + cx)
			if arr == null:
				continue
			for o: Soldier in arr:
				if o.hp > 0.0 and (team_filter < 0 or o.team == team_filter):
					var dx := o.pos.x - pos.x
					var dz := o.pos.z - pos.z
					if dx * dx + dz * dz <= r2:
						out.append(o.pos)
	return out


## Launch a ballistic projectile. target: Node (squad/building) or Vector3.
## spec: {damage, type, projectile: &"arrow"|&"bolt"|&"boulder"|&"fire_pot", accuracy, splash?, fire?: bool,
##        armor_pierce?, siege_mult? (damage multiplier vs buildings, default 0.15)}
func fire_projectile(from: Vector3, target, spec: Dictionary, team: int, source = null) -> void:
	if target is Vector3:
		_proj.launch(from, target, Vector3.ZERO, spec, team, source, null)
		return
	if not Game.is_valid_entity(target):
		return
	if target is Squad:
		var arr: Array = target.soldiers
		if arr.is_empty() or target._garrison != null:
			return
		var s: Soldier = arr[randi() % arr.size()]
		_proj.launch(from, s.pos, s.vel, spec, team, source, null)
	else:
		var r: float = target.get_radius() * 0.45
		var aim: Vector3 = target.get_center() + Vector3(randf_range(-r, r), 0, randf_range(-r, r))
		_proj.launch(from, aim, Vector3.ZERO, spec, team, source, target)


## Internal launch with an explicit aim point and target velocity (for leading).
func launch(from: Vector3, aim: Vector3, tvel: Vector3, spec: Dictionary, team: int, source, target_building) -> void:
	_proj.launch(from, aim, tvel, spec, team, source, target_building)


## Number of missiles currently in the air.
func get_projectile_count() -> int:
	return _proj.active.size()


## Damages squads (and buildings, via Game.economy) in a radius. Friendly fire if team_filter = -1;
## otherwise only enemies of `team_filter` are hurt. Soldiers take full damage at the centre, falling off
## quadratically to 15 % at the rim; buildings take the full amount.
func apply_area_damage(pos: Vector3, radius: float, damage: float, dmg_type: StringName, source = null, team_filter: int = -1) -> void:
	area_damage(pos, radius, damage, dmg_type, source, team_filter, false, 1.0)


## apply_area_damage with knockdown and a building damage multiplier. Returns soldiers hit.
func area_damage(pos: Vector3, radius: float, damage: float, dmg_type: StringName, source, team_filter: int,
		knockdown: bool, building_mult: float) -> int:
	if source != null and not is_instance_valid(source):
		source = null
	var hits := 0
	var r2 := radius * radius
	var x0 := int((pos.x - radius) * HASH_INV)
	var x1 := int((pos.x + radius) * HASH_INV)
	var z0 := int((pos.z - radius) * HASH_INV)
	var z1 := int((pos.z + radius) * HASH_INV)
	for cz in range(z0, z1 + 1):
		for cx in range(x0, x1 + 1):
			var arr = grid.get(cz * 4096 + cx)
			if arr == null:
				continue
			for o: Soldier in arr:
				if o.hp <= 0.0 or o.hidden:
					continue
				if team_filter >= 0 and o.team == team_filter:
					continue
				var dx := o.pos.x - pos.x
				var dz := o.pos.z - pos.z
				var d2 := dx * dx + dz * dz
				var rr := radius + o.radius * 0.5
				if d2 > rr * rr:
					continue
				var f := clampf(1.15 - sqrt(d2) / radius, 0.0, 1.0)
				f = maxf(0.15, f * f)
				var sq: Squad = o.squad
				if not sq._alive:
					continue
				hits += 1
				if knockdown and sq._mass < 5.0:
					var d := maxf(0.2, sqrt(d2))
					o.vel += Vector3(dx / d, 0, dz / d) * 5.0 * f
					o.knock = maxf(o.knock, 1.0 + f)
				sq.on_missile(pos)
				sq.hurt(o, damage * f, dmg_type, source, pos)
	if Game.economy and building_mult > 0.0:
		for b in Game.economy.query_buildings(pos, radius):
			if not b.is_alive():
				continue
			if team_filter >= 0 and b.team == team_filter:
				continue
			note_attacked(b, source)
			b.take_damage(damage * building_mult, dmg_type, source, pos)
	return hits


## Sum of a rough combat value of living squads (AI strength estimates): training cost
## (iron x1.5, gold x2) x health fraction x veterancy; routing squads count for little,
## workers and carts for almost nothing. With `pos`, only squads within `radius`.
func get_army_strength(team: int, pos = null, radius: float = 0.0) -> float:
	var total := 0.0
	for s: Squad in squads:
		if not s._alive or s.team != team:
			continue
		if pos is Vector3:
			var dx: float = s._center.x - pos.x
			var dz: float = s._center.z - pos.z
			var r := radius + s._radius
			if dx * dx + dz * dz > r * r:
				continue
		var v := s._value * s.get_health_fraction() * (1.0 + 0.12 * s.veterancy)
		if s.is_routing:
			v *= 0.2
		total += v
	return total


# --- internals used by Squad / Projectiles ------------------------------------

func next_uid() -> int:
	_uid += 1
	return _uid


func take_path_budget() -> bool:
	if _path_budget <= 0:
		return false
	_path_budget -= 1
	return true


func remove_squad(_s: Squad) -> void:
	_purge = true


func add_corpse(s: Soldier, sq: Squad) -> void:
	s.death_t = 0.0
	s.batch = sq._batch
	s.color = sq._color
	s.shown = sq._vis
	s.squad = null
	corpses.append(s)
	if corpses.size() > MAX_CORPSES:
		corpses.pop_front()


## Emits Events.entity_attacked for a building at most once a second.
func note_attacked(victim, attacker) -> void:
	if victim == null or attacker == null or not is_instance_valid(attacker):
		return
	var id: int = victim.get_instance_id()
	if time - _attacked.get(id, -10.0) >= 1.0:
		_attacked[id] = time
		Events.entity_attacked.emit(victim, attacker)


func _on_tech(team: int, _tech_id: StringName) -> void:
	for s: Squad in squads:
		if s._alive and s.team == team:
			s._refresh_stats()


func _physics_process(delta: float) -> void:
	if not Game.in_match or Game.world == null:
		return
	time += delta
	_tick += 1
	_path_budget = PATHS_PER_TICK
	_rebuild_grid()
	for s: Squad in squads:
		s.tick(delta, _tick)
	_proj.tick(delta)
	var n := corpses.size()
	if n > 0:
		for c: Soldier in corpses:
			c.death_t += delta
			c.prev_pos = c.pos
			if c.death_t < 0.6:
				# thrown back by the blow that killed him
				c.pos.x += c.vel.x * delta
				c.pos.z += c.vel.z * delta
				c.vel *= 0.82
		while not corpses.is_empty() and corpses[0].death_t > CORPSE_TIME:
			corpses.pop_front()
	if _purge:
		_purge = false
		var keep := []
		for s: Squad in squads:
			if s._alive:
				keep.append(s)
		squads = keep
	if _tick % 900 == 0:
		_attacked.clear()


## A squad freed by anything other than its own death path (tests, scene teardown) must
## leave the list at once: iterating a freed instance is a hard error.
func _on_squad_exiting(s) -> void:
	squads.erase(s)


func _rebuild_grid() -> void:
	if _tick % 600 == 0:
		grid.clear()
	else:
		for arr: Array in grid.values():
			arr.clear()
	for sq: Squad in squads:
		if not sq._alive or sq._garrison != null:
			continue
		for s: Soldier in sq.soldiers:
			s.duel_prev = s.duel_n
			s.duel_n = 0
			var key := int(s.pos.x * HASH_INV) + int(s.pos.z * HASH_INV) * 4096
			var arr = grid.get(key)
			if arr == null:
				arr = []
				grid[key] = arr
			arr.append(s)


func _process(_delta: float) -> void:
	if not Game.in_match:
		return
	var f := Engine.get_physics_interpolation_fraction()
	_renderer.draw(f)
	_proj.draw(f)


func _exit_tree() -> void:
	for sq in squads:
		if is_instance_valid(sq):
			for s in sq.soldiers:
				s.target = null
				s.near = null
	grid.clear()
	corpses.clear()
