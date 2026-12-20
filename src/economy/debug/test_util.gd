extends RefCounted
## Helpers shared by tests/test_economy_*.gd. They only use public contracts, so the
## tests keep working when the stub World / Units are replaced by the real ones.

static func start_pos(team: int = 0) -> Vector3:
	return Game.world.map_data.start_positions[team]


static func make_rich(team: int = 0, amount: float = 5000.0) -> void:
	var ts: TeamState = Game.team(team)
	for r in Defs.RESOURCES:
		ts.resources[r] = amount


## A position where `def_id` can be placed (ignoring requires/unique), spiralling out from `near`.
static func find_spot(def_id: StringName, team: int, near: Vector3, min_r: float = 10.0, max_r: float = 60.0, rot: int = 0):
	var eco = Game.economy
	var r := min_r
	while r <= max_r:
		var steps := maxi(8, int(TAU * r / 4.0))
		for i in steps:
			var a := TAU * i / steps
			var p := near + Vector3(cos(a) * r, 0, sin(a) * r)
			var fp: Dictionary = Building.footprint(def_id, p, rot)
			var ok := true
			for c: Vector2i in fp.cells:
				if not Game.world.in_bounds(c) or eco.get_cell_owner(c) != null or not Game.world.is_buildable(c):
					ok = false
					break
			if ok:
				# keep a one-cell margin clear of other structures so tests do not interfere
				if eco.buildings_near_cells(fp.cells, 2).is_empty():
					return Game.world.snap_to_ground(fp.pos)
		r += 4.0
	return null


static func place(def_id: StringName, team: int, near: Vector3, prebuilt: bool = true, min_r: float = 10.0, rot: int = 0):
	var p = find_spot(def_id, team, near, min_r, 80.0, rot)
	if p == null:
		return null
	return Game.economy.place_building(def_id, team, p, rot, prebuilt)


static func spawn(def_id: StringName, team: int, near: Vector3):
	var p: Vector3 = Game.world.find_nearest_walkable(near, 20.0)
	return Game.units.spawn_squad(def_id, team, p)


static func add_node(kind: StringName, pos: Vector3, amount: float = -1.0):
	var n = load("res://src/economy/resource_node.gd").new()
	n.eco = Game.economy
	Game.economy.add_child(n)
	n.setup(kind, pos, amount)
	Game.economy._register_node(n)
	return n


## Steps physics frames until cond() is true or `timeout` game seconds pass.
static func wait_until(tc: Node, cond: Callable, timeout: float) -> bool:
	var frames := int(timeout * Engine.physics_ticks_per_second)
	for i in frames:
		if cond.call():
			return true
		await tc.get_tree().physics_frame
	return cond.call()
