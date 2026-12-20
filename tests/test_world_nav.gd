extends "res://tests/test_case.gd"
## Pathfinding, gates, partial paths, line of sight, cover.

const WorldScript := preload("res://src/world/world.gd")

var w
var sp: Vector3
var sc: Vector2i


func _make(map_seed: int = 77) -> void:
	w = WorldScript.new()
	add_child(w)
	w.setup({map_seed = map_seed, map_size = &"medium", fog = false})
	sp = w.map_data.start_positions[0]
	sc = w.world_to_cell(sp)


func _path_len(from: Vector3, path: PackedVector3Array) -> float:
	var l := 0.0
	var prev := from
	for p in path:
		l += Vector2(p.x - prev.x, p.z - prev.z).length()
		prev = p
	return l


## True if any point along the polyline is inside a non-walkable cell.
func _crosses_blocked(from: Vector3, path: PackedVector3Array) -> bool:
	var prev := from
	for p in path:
		var steps := int(prev.distance_to(p) / 0.25) + 1
		for i in steps + 1:
			var q := prev.lerp(p, float(i) / steps)
			if not w.is_walkable(w.world_to_cell(q)):
				return true
		prev = p
	return false


func _ring(center: Vector2i, r: int) -> Array:
	var cells := []
	for d in range(-r, r + 1):
		cells.append(center + Vector2i(d, -r))
		cells.append(center + Vector2i(d, r))
		if absi(d) != r:
			cells.append(center + Vector2i(-r, d))
			cells.append(center + Vector2i(r, d))
	return cells


func test_path_on_open_ground_is_direct() -> void:
	_make()
	var a := sp + Vector3(-12, 0, 0)
	var b := sp + Vector3(12, 0, 5)
	var path: PackedVector3Array = w.find_path(a, b)
	check(path.size() >= 1 and path.size() <= 3, "open ground path is smoothed (%d points)" % path.size())
	check(path[path.size() - 1].distance_to(w.snap_to_ground(b)) < 0.01, "ends exactly at destination")
	check(_path_len(a, path) < a.distance_to(b) * 1.1, "near straight")
	for p in path:
		check_near(p.y, w.get_height(p.x, p.z), 0.01, "points on ground")


func test_path_goes_around_wall() -> void:
	_make()
	var a := sp + Vector3(-12, 0, 0)
	var b := sp + Vector3(12, 0, 0)
	var wall := []
	for dz in range(-6, 7):
		wall.append(sc + Vector2i(0, dz))
	w.set_cells_blocked(wall, true, &"wall", 0)
	check(not w.is_walkable(sc), "wall blocks cell")
	check(not w.is_buildable(sc), "wall cell not buildable")
	check_eq(w.get_blocker_kind(sc), &"wall", "blocker kind")
	var path: PackedVector3Array = w.find_path(a, b)
	check(path.size() >= 2, "detour has corners")
	check(not _crosses_blocked(a, path), "path avoids the wall")
	check(_path_len(a, path) > 30.0, "detour is longer (%.1f m)" % _path_len(a, path))
	check(path[path.size() - 1].distance_to(w.snap_to_ground(b)) < 0.01, "still reaches destination")
	# incremental unblocking restores the direct route
	w.set_cells_blocked(wall, false)
	check(w.is_walkable(sc), "unblocked")
	check(_path_len(a, w.find_path(a, b)) < 25.0, "direct again after removal")


func test_gates_own_vs_enemy() -> void:
	_make()
	var ring := _ring(sc, 4)
	var gate := sc + Vector2i(4, 0)
	ring.erase(gate)
	w.set_cells_blocked(ring, true, &"wall", 0)
	w.set_cells_blocked([gate], true, &"gate_closed", 0)
	var outside := sp + Vector3(20, 0, 2)
	var inside := sp
	check(w.is_reachable(outside, inside, 0), "owner reaches through own closed gate")
	check(not w.is_reachable(outside, inside, 1), "enemy cannot")
	check(not w.is_reachable(outside, inside), "neutral cannot")
	var own: PackedVector3Array = w.find_path(outside, inside, {team = 0, allow_partial = false})
	check(own.size() > 0, "owner path exists")
	if own.size() > 0:
		check(own[own.size() - 1].distance_to(inside) < 0.5, "owner path ends inside")
		var through_gate := false
		var prev := outside
		for p in own:
			for i in 41:
				if w.world_to_cell(prev.lerp(p, i / 40.0)) == gate:
					through_gate = true
			prev = p
		check(through_gate, "owner path passes the gate cell")
	check(w.find_path(outside, inside, {team = 1, allow_partial = false}).size() == 0, "enemy: no full path")
	# partial path: gets as close as possible but stays outside
	var part: PackedVector3Array = w.find_path(outside, inside, {team = 1})
	check(part.size() > 0, "enemy partial path")
	if part.size() > 0:
		var end := part[part.size() - 1]
		check(end.distance_to(inside) < outside.distance_to(inside), "partial path gets closer")
		check(end.distance_to(inside) >= 6.0, "partial path stays outside the walls (%.1f m)" % end.distance_to(inside))
		check(not _crosses_blocked(outside, part), "partial path never crosses walls")
	# opening the gate lets everyone through
	w.set_cells_blocked([gate], true, &"gate_open", 0)
	check(w.is_walkable(gate), "open gate walkable")
	check(w.is_reachable(outside, inside, 1), "enemy passes open gate")
	check(w.find_path(outside, inside, {team = 1, allow_partial = false}).size() > 0, "enemy path via open gate")
	w.set_cells_blocked([gate], true, &"gate_closed", 0)
	check(not w.is_reachable(outside, inside, 1), "closed again")
	check(w.is_reachable(outside, inside, 0), "owner still fine")


func test_target_inside_building_gets_adjacent_point() -> void:
	_make()
	var cells := []
	for dz in 4:
		for dx in 4:
			cells.append(sc + Vector2i(dx - 2, dz - 2))
	w.set_cells_blocked(cells, true, &"building", 0)
	var from := sp + Vector3(18, 0, 0)
	var path: PackedVector3Array = w.find_path(from, sp, {team = 1})
	check(path.size() > 0, "path to a building exists")
	if path.size() > 0:
		var end := path[path.size() - 1]
		check(w.is_walkable(w.world_to_cell(end)), "ends on walkable ground")
		check(end.distance_to(sp) < 8.0, "ends beside the building (%.1f m)" % end.distance_to(sp))
	check(w.is_reachable(from, sp, 1), "building counts as reachable")
	var near: Vector3 = w.find_nearest_walkable(sp, 20.0)
	check(w.is_walkable(w.world_to_cell(near)) and near.distance_to(sp) < 7.0, "find_nearest_walkable")


func test_wide_units_need_wide_gaps() -> void:
	_make()
	var wall := []
	for dz in range(-12, 13):
		if dz != 0:
			wall.append(sc + Vector2i(0, dz))
	w.set_cells_blocked(wall, true, &"wall", 0)
	var a := sp + Vector3(-10, 0, 1)
	var b := sp + Vector3(10, 0, 1)
	var narrow: PackedVector3Array = w.find_path(a, b)
	var wide: PackedVector3Array = w.find_path(a, b, {size = 2.0})
	check(narrow.size() > 0 and wide.size() > 0, "both find a path")
	check(_path_len(a, narrow) < 26.0, "infantry squeezes through the 1-cell gap (%.1f)" % _path_len(a, narrow))
	check(_path_len(a, wide) > 40.0, "siege engine goes around (%.1f)" % _path_len(a, wide))
	w.set_cells_blocked([sc + Vector2i(0, 1)], false)
	check(_path_len(a, w.find_path(a, b, {size = 2.0})) < 28.0, "2-cell gap is wide enough")


func test_roads_are_preferred() -> void:
	_make()
	var starts: Array = w.map_data.start_positions
	var path: PackedVector3Array = w.find_path(starts[0], starts[1])
	check(path.size() > 2, "long path")
	var on_road := 0
	var samples := 0
	var prev: Vector3 = starts[0]
	for p in path:
		for i in 10:
			var t: StringName = w.get_terrain_type(prev.lerp(p, i / 10.0))
			samples += 1
			if t == &"road" or t == &"ford":
				on_road += 1
			check(t != &"water" and t != &"rock", "never through %s" % t)
		prev = p
	check(on_road > samples / 3, "cross-map path mostly follows roads (%d/%d)" % [on_road, samples])


func test_line_of_sight() -> void:
	_make()
	var a := sp + Vector3(-10, 0, 0)
	var b := sp + Vector3(10, 0, 0)
	check(w.line_of_sight(a, b), "clear on the plateau")
	var wall := []
	for dz in range(-3, 4):
		wall.append(sc + Vector2i(0, dz))
	w.set_cells_blocked(wall, true, &"wall", 0)
	check(not w.line_of_sight(a, b), "wall blocks")
	check(not w.line_of_sight(b, a), "wall blocks both ways")
	check(w.line_of_sight(a, a + Vector3(0, 0, 14)), "parallel to the wall is clear")
	# the structure you are shooting at does not block the shot
	check(w.line_of_sight(a, w.cell_to_world(sc)), "target inside the wall is visible")
	w.set_cells_blocked(wall, true, &"gate_open", 0)
	check(w.line_of_sight(a, b), "open gate is see-through")
	w.set_cells_blocked(wall, false)
	check(w.line_of_sight(a, b), "clear after removal")
	# deep forest blocks sight
	var poi_forest = null
	for p in w.map_data.points_of_interest:
		if p.kind == &"forest":
			poi_forest = p.pos
			break
	check(poi_forest != null, "forest poi exists")
	if poi_forest != null:
		var blocked := 0
		for ang in 8:
			var d := Vector3(cos(ang * TAU / 8.0), 0, sin(ang * TAU / 8.0)) * 22.0
			if not w.line_of_sight(poi_forest - d, poi_forest + d):
				blocked += 1
		check(blocked >= 4, "sight lines across a wood are mostly blocked (%d/8)" % blocked)


func test_cover_is_directional() -> void:
	_make()
	var pos: Vector3 = w.cell_to_world(sc)
	var east := pos + Vector3(30, 0, 0)
	var west := pos - Vector3(30, 0, 0)
	check_near(w.get_cover(pos, east), 0.0, 0.001, "no cover in the open")
	w.set_cells_blocked([sc + Vector2i(1, 0)], true, &"wall", 0)
	var c_east: float = w.get_cover(pos, east)
	var c_west: float = w.get_cover(pos, west)
	check(c_east >= 0.5 and c_east <= 0.9, "heavy cover behind the wall (%.2f)" % c_east)
	check(c_west < 0.2, "none from the open side (%.2f)" % c_west)
	check(w.get_cover(pos, pos + Vector3(0, 0, 30)) < 0.2, "none from the flank")
	# find_cover_near picks the sheltered side of the wall
	var spot = w.find_cover_near(pos + Vector3(-6, 0, 4), east, 12.0)
	check(spot != null, "cover spot found")
	if spot != null:
		check(w.get_cover(spot, east) >= 0.5, "spot is covered")
		check(w.is_walkable(w.world_to_cell(spot)), "spot walkable")
	check(w.find_cover_near(pos + Vector3(0, 0, 14), west, 4.0) == null, "no cover -> null")
	w.set_cells_blocked([sc + Vector2i(1, 0)], false)
	# forest gives light cover from every side
	var tid: int = w.find_nearest_tree(sp, 100.0)
	var tp: Vector3 = w.get_tree_pos(tid)
	var fc: float = w.get_cover(tp, tp + Vector3(40, 0, 0))
	check(fc >= 0.25 and fc <= 0.5, "forest cover (%.2f)" % fc)
	check_near(w.get_cover(tp, tp - Vector3(0, 0, 40)), fc, 0.16, "omnidirectional")


func test_pathfinding_is_fast() -> void:
	_make()
	var starts: Array = w.map_data.start_positions
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	w.find_path(starts[0], starts[1], {team = 0})
	var t0 := Time.get_ticks_usec()
	var found := 0
	for i in 200:
		var a: Vector3 = w.find_nearest_walkable(Vector3(rng.randf() * 256.0, 0, rng.randf() * 256.0), 40.0)
		var b: Vector3 = w.find_nearest_walkable(Vector3(rng.randf() * 256.0, 0, rng.randf() * 256.0), 40.0)
		if w.find_path(a, b, {team = i % 2}).size() > 0:
			found += 1
	var per := (Time.get_ticks_usec() - t0) / 200.0 / 1000.0
	print("      %.2f ms per random cross-map path (%d/200 found)" % [per, found])
	check(per < 8.0, "average path query %.2f ms" % per)
	check(found > 150, "most random paths resolve")
	# walls placed one cell at a time stay cheap
	t0 = Time.get_ticks_usec()
	for i in 200:
		w.set_cells_blocked([sc + Vector2i(i % 20 - 10, 8)], i < 100 or i % 2 == 0, &"wall", 0)
	var per_wall := (Time.get_ticks_usec() - t0) / 200.0 / 1000.0
	check(per_wall < 0.5, "set_cells_blocked %.3f ms per cell" % per_wall)
