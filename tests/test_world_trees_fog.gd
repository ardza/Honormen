extends "res://tests/test_case.gd"
## Trees (harvest, felling, fire) and fog of war.

const WorldScript := preload("res://src/world/world.gd")

var _felled: Array = []


func _make(map_seed: int = 55, fog: bool = false):
	var w = WorldScript.new()
	add_child(w)
	w.setup({map_seed = map_seed, map_size = &"medium", fog = fog})
	return w


func _on_felled(pos: Vector3) -> void:
	_felled.append(pos)


func test_tree_harvest_and_felling() -> void:
	var w = _make()
	Events.tree_felled.connect(_on_felled)
	var sp: Vector3 = w.map_data.start_positions[0]
	var id: int = w.find_nearest_tree(sp, 100.0)
	check(id >= 0, "tree found near start")
	check_eq(w.find_nearest_tree(sp, 5.0), -1, "none inside the start clearing")
	check(w.is_tree_alive(id), "alive")
	var tp: Vector3 = w.get_tree_pos(id)
	check_near(tp.y, w.get_height(tp.x, tp.z), 0.01, "tree on the ground")
	check_eq(w.get_terrain_type(tp), &"forest", "tree cell is forest")
	check(not w.is_buildable(w.world_to_cell(tp)), "tree blocks building")
	check(w.is_walkable(w.world_to_cell(tp)), "forest is walkable")
	# brute-force nearest matches the spatial hash
	var best := -1
	var best_d := 1e18
	for i in w.get_tree_count():
		var d: float = Vector2(w.trees.pos[i].x - sp.x, w.trees.pos[i].z - sp.z).length_squared()
		if d < best_d:
			best_d = d
			best = i
	check_eq(id, best, "find_nearest_tree is exact")
	var total: float = w.get_tree_wood(id)
	check(total >= 80.0 and total <= 150.0, "wood amount %.0f" % total)
	var taken := 0.0
	var guard := 0
	while w.is_tree_alive(id) and guard < 100:
		taken += w.harvest_tree(id, 13.0)
		guard += 1
	check_near(taken, total, 0.01, "all wood accounted for")
	check(not w.is_tree_alive(id), "felled")
	check_eq(w.harvest_tree(id, 10.0), 0.0, "nothing more to take")
	check_eq(_felled.size(), 1, "tree_felled emitted once")
	if _felled.size() == 1:
		check(_felled[0].distance_to(tp) < 0.1, "signal position")
	check(w.find_nearest_tree(sp, 100.0) != id, "next nearest is another tree")
	# once every tree in the cell is gone the ground is plain again
	for other in w.get_trees_in_radius(tp, 3.0):
		w.harvest_tree(other, 1000.0)
	check(w.get_terrain_type(tp) != &"forest", "cleared cell is no longer forest")
	check(w.is_buildable(w.world_to_cell(tp)), "cleared cell is buildable")
	await simulate(2.0)   # falling animation finishes without errors
	Events.tree_felled.disconnect(_on_felled)


func test_damage_trees_in_radius() -> void:
	var w = _make()
	var wood = null
	for p in w.map_data.points_of_interest:
		if p.kind == &"forest":
			wood = p.pos
	var before: int = w.trees.alive_count()
	var here: int = 0
	for id in w.get_trees_in_radius(wood, 6.0):
		if w.is_tree_alive(id):
			here += 1
	check(here > 3, "trees at the forest poi (%d)" % here)
	check_eq(w.damage_trees_in_radius(wood, 6.0), here, "returns number destroyed")
	check_eq(w.trees.alive_count(), before - here, "they are gone")
	check_eq(w.damage_trees_in_radius(wood, 6.0), 0, "nothing left to destroy")


func test_fire_burns_and_spreads() -> void:
	await start_match({map_seed = 55, fog = false})
	var w = Game.world
	var wood = null
	for p in w.map_data.points_of_interest:
		if p.kind == &"forest":
			wood = p.pos
	var id: int = w.find_nearest_tree(wood, 30.0)
	var before: int = w.trees.alive_count()
	w.ignite_tree(id)
	check(w.is_tree_burning(id), "burning")
	check(not w.is_tree_alive(id), "burning trees are not harvestable")
	check_eq(w.harvest_tree(id, 10.0), 0.0, "no wood from a burning tree")
	w.ignite_area(wood + Vector3(4, 0, 4), 5.0)
	check(w.trees.burning_count() >= 2, "ignite_area lights trees")
	await simulate(22.0)
	check(not w.is_tree_burning(id), "burned out")
	check(not w.is_tree_alive(id), "and dead")
	var lost: int = before - w.trees.alive_count()
	check(lost > 3, "fire spread to neighbours (%d trees lost)" % lost)
	check(lost < before, "but not the whole map")


func test_fog_of_war() -> void:
	await start_match({map_seed = 55, fog = true})
	var w = Game.world
	check(w.is_fog_enabled(), "fog on")
	var s0: Vector3 = w.map_data.start_positions[0]
	var s1: Vector3 = w.map_data.start_positions[1]
	await simulate(0.7)
	check(w.is_visible_to(0, s0), "own base visible")
	check(w.is_explored(0, s0), "own base explored")
	check(not w.is_visible_to(0, s1), "enemy base hidden")
	check(not w.is_explored(0, s1), "enemy base unexplored")
	check(w.is_visible_to(1, s1), "enemy sees its own base")
	check(not w.is_visible_to(1, s0), "and not ours")
	check(not w.is_visible_to(0, Vector3(-5, 0, -5)), "outside the map is never visible")
	# a scout reveals new ground; leaving turns it into explored-but-hidden
	var far := Vector3(w.map_size.x * 0.5, 0, s0.z)
	far = w.find_nearest_walkable(far, 30.0)
	check(not w.is_visible_to(0, far), "far point hidden before scouting")
	var scout = Game.units.spawn_squad(&"peasant", 0, far)
	w.update_fog_now()
	check(w.is_visible_to(0, far), "scout reveals")
	check(not w.is_visible_to(1, far), "only for its own team")
	scout.global_position = s0
	if scout.has_method("destroy"):
		scout.destroy()
	await simulate(0.2)
	w.update_fog_now()
	check(not w.is_visible_to(0, far), "hidden again after leaving")
	check(w.is_explored(0, far), "but remembered")
	var tex: Texture2D = w.get_fog_texture(0)
	check(tex != null and tex.get_width() == w.grid_size.x, "fog texture is 1 px per cell")


func test_fog_disabled_shows_everything() -> void:
	var w = _make(55, false)
	check(not w.is_fog_enabled(), "fog off")
	check(w.is_visible_to(0, w.map_data.start_positions[1]), "everything visible")
	check(w.is_explored(1, Vector3(3, 0, 3)), "everything explored")
	check(w.get_fog_texture(0) != null, "texture still provided")
