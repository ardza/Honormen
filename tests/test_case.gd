extends Node
## Base class for tests. See test_runner.gd.

const MatchScript := preload("res://src/core/match.gd")

var failed: Array[String] = []
var _match: Node = null


func check(cond: bool, msg: String = "check failed") -> void:
	if not cond:
		failed.append(msg)


func check_eq(a, b, msg: String = "") -> void:
	if a != b:
		failed.append("%s expected %s, got %s" % [msg, str(b), str(a)])


func check_near(a: float, b: float, eps: float = 0.01, msg: String = "") -> void:
	if absf(a - b) > eps:
		failed.append("%s expected ~%s, got %s" % [msg, str(b), str(a)])


## Starts a full match (all subsystems) and returns after one frame.
## Pass overrides for Game.default_config(), e.g. {map_seed = 7, fog = false}.
func start_match(overrides: Dictionary = {}) -> Node:
	var cfg := Game.default_config()
	cfg.map_seed = 1234
	for k in overrides:
		cfg[k] = overrides[k]
	_match = MatchScript.new()
	_match.name = "Match"
	add_child(_match)
	_match.start(cfg)
	await get_tree().process_frame
	return _match


## Starts a match with a real world but nothing in it: no starting bases, no AI
## commanders, no fog. For tests that need full control of what is on the field.
func start_sandbox(overrides: Dictionary = {}) -> Node:
	var cfg := {fog = false, sandbox = true}
	for k in overrides:
		cfg[k] = overrides[k]
	return await start_match(cfg)


## Centre of the open, level, tree-free patch of grass/road nearest the map
## centre (+ offset) whose every cell within `radius` metres is walkable.
## Falls back to the nearest walkable point if the map has no such patch.
func find_open_ground(radius: float = 30.0, offset: Vector3 = Vector3.ZERO) -> Vector3:
	var w = Game.world
	var centre := Vector3(w.map_size.x * 0.5, 0.0, w.map_size.y * 0.5) + offset
	var c0: Vector2i = w.world_to_cell(centre)
	var rc := int(ceil(radius / w.CELL))
	var best := Vector2i(-1, -1)
	var best_d := INF
	for cz in range(rc, w.grid_size.y - rc):
		for cx in range(rc, w.grid_size.x - rc):
			var d := Vector2(cx - c0.x, cz - c0.y).length_squared()
			if d >= best_d or not _is_open_cell(Vector2i(cx, cz)):
				continue
			var ok := true
			for dz in range(-rc, rc + 1):
				for dx in range(-rc, rc + 1):
					if dx * dx + dz * dz <= rc * rc and not _is_open_cell(Vector2i(cx + dx, cz + dz)):
						ok = false
						break
				if not ok:
					break
			if ok:
				best = Vector2i(cx, cz)
				best_d = d
	if best.x < 0:
		return w.find_nearest_walkable(centre, 20.0)
	if not w.get_trees_in_radius(w.cell_to_world(best), radius).is_empty():
		push_warning("find_open_ground: trees inside the patch")
	return w.cell_to_world(best)


func _is_open_cell(cell: Vector2i) -> bool:
	var w = Game.world
	if not w.is_walkable(cell):
		return false
	var p: Vector3 = w.cell_to_world(cell)
	var t: StringName = w.get_terrain_type(p)
	return (t == &"grass" or t == &"road") and w.get_slope(p) < 0.25


## Lets the simulation run for `seconds` of game time (physics + process).
func simulate(seconds: float) -> void:
	var frames := int(ceil(seconds * Engine.physics_ticks_per_second))
	for i in frames:
		await get_tree().physics_frame


func cleanup() -> void:
	if _match:
		_match.queue_free()
		_match = null
		await get_tree().process_frame
	Game.clear_match()
