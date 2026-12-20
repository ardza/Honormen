extends "res://tests/test_case.gd"
## World generation: determinism, symmetry / fairness, connectivity, time budget.

const WorldScript := preload("res://src/world/world.gd")


func _make(map_seed: int, map_size: StringName = &"medium", fog: bool = false):
	var w = WorldScript.new()
	add_child(w)
	w.setup({map_seed = map_seed, map_size = map_size, fog = fog})
	return w


func test_generation_is_deterministic() -> void:
	var a = _make(321)
	var b = _make(321)
	var c = _make(322)
	check(a.grid.heights == b.grid.heights, "same seed -> same heights")
	check(a.grid.ground == b.grid.ground, "same seed -> same terrain types")
	check_eq(a.get_tree_count(), b.get_tree_count(), "tree count")
	check(a.trees.pos == b.trees.pos, "same seed -> same trees")
	check_eq(str(a.map_data.start_positions), str(b.map_data.start_positions), "starts")
	check_eq(str(a.map_data.resource_sites), str(b.map_data.resource_sites), "sites")
	check_eq(str(a.map_data.points_of_interest), str(b.map_data.points_of_interest), "pois")
	check(a.grid.heights != c.grid.heights, "different seed -> different map")


func test_map_data_contract() -> void:
	var sizes := {&"small": 192.0, &"medium": 256.0, &"large": 320.0}
	for sz in sizes:
		var w = _make(5, sz)
		check_near(w.map_size.x, sizes[sz], 0.01, "map size %s" % sz)
		check_eq(w.grid_size, Vector2i(int(sizes[sz] / 2.0), int(sizes[sz] / 2.0)), "grid size")
		check(w.map_data.start_positions.size() >= 4, "4 starts")
		var kinds := {}
		for p in w.map_data.points_of_interest:
			kinds[p.kind] = kinds.get(p.kind, 0) + 1
		check(kinds.get(&"ford", 0) >= 2 and kinds.get(&"ford", 0) <= 3, "2-3 fords, got %s" % str(kinds))
		check(kinds.has(&"centre"), "centre poi")
		check(kinds.get(&"forest", 0) >= 2, "forest pois")
		for s in w.map_data.resource_sites:
			check(Defs.resource_nodes.has(s.kind), "site kind %s" % s.kind)
			check(s.amount > 0.0, "site amount")
			check(w.is_walkable(w.world_to_cell(s.pos)), "site on walkable ground")
			check_near(s.pos.y, w.get_height(s.pos.x, s.pos.z), 0.01, "site on ground")
		check(w.get_tree_count() > 500, "has forests (%d trees)" % w.get_tree_count())
		w.queue_free()


func test_symmetry_and_fair_starts() -> void:
	for map_seed in [11, 12, 13]:
		var w = _make(map_seed)
		var h: PackedFloat32Array = w.grid.heights
		var total := h.size()
		var worst := 0.0
		for i in range(0, total, 7):
			worst = maxf(worst, absf(h[i] - h[total - 1 - i]))
		check(worst < 0.001, "heightmap is point symmetric (seed %d, err %f)" % [map_seed, worst])
		var g: PackedByteArray = w.grid.ground
		var mism := 0
		for i in g.size():
			if g[i] != g[g.size() - 1 - i]:
				mism += 1
		check_eq(mism, 0, "terrain types symmetric")
		var starts: Array = w.map_data.start_positions
		var size: float = w.map_size.x
		check(starts[0].distance_to(Vector3(size - starts[1].x, starts[1].y, size - starts[1].z)) < 0.01, "start 0/1 mirrored")
		check(starts[2].distance_to(Vector3(size - starts[3].x, starts[3].y, size - starts[3].z)) < 0.01, "start 2/3 mirrored")
		for si in 4:
			var sp: Vector3 = starts[si]
			# flat, buildable plateau
			var buildable := 0
			var cells := 0
			for dz in range(-10, 11):
				for dx in range(-10, 11):
					if dx * dx + dz * dz > 100:
						continue
					cells += 1
					if w.is_buildable(w.world_to_cell(sp) + Vector2i(dx, dz)):
						buildable += 1
			check(buildable == cells, "start %d plateau buildable (%d/%d)" % [si, buildable, cells])
			check_near(w.get_height(sp.x + 12.0, sp.z - 9.0), sp.y, 0.05, "plateau flat")
			# resources near every start
			var counts := {}
			for s in w.map_data.resource_sites:
				if s.start == si:
					counts[s.kind] = counts.get(s.kind, 0) + 1
					check(s.pos.distance_to(sp) < 75.0, "start resource close (%s at %.0f m)" % [s.kind, s.pos.distance_to(sp)])
			check_eq(counts.get(&"berries", 0), 2, "start %d berries" % si)
			check_eq(counts.get(&"stone", 0), 2, "start %d stone" % si)
			check_eq(counts.get(&"iron", 0), 1, "start %d iron" % si)
			check_eq(counts.get(&"gold", 0), 1, "start %d gold" % si)
			check(w.find_nearest_tree(sp, 70.0) >= 0, "forest near start %d" % si)
		var contested := 0
		for s in w.map_data.resource_sites:
			if s.zone == &"contested":
				contested += 1
		check(contested >= 4, "contested resources (%d)" % contested)
		# mirrored trees: same count on both halves
		check_eq(w.get_tree_count() % 2, 0, "trees come in mirrored pairs")
		w.queue_free()


func test_starts_reach_each_other_and_resources() -> void:
	for sz in [&"small", &"medium", &"large"]:
		for map_seed in [1, 2, 3, 7, 42, 1234]:
			var w = _make(map_seed, sz)
			var starts: Array = w.map_data.start_positions
			for i in 4:
				check(w.is_walkable(w.world_to_cell(starts[i])), "start walkable")
				for j in range(i + 1, 4):
					check(w.is_reachable(starts[i], starts[j]), "seed %d %s: start %d -> %d reachable" % [map_seed, sz, i, j])
			var path: PackedVector3Array = w.find_path(starts[0], starts[1], {allow_partial = false})
			check(path.size() > 0, "seed %d %s: path 0 -> 1" % [map_seed, sz])
			if path.size() > 0:
				check(path[path.size() - 1].distance_to(starts[1]) < 0.5, "path ends at destination")
			for s in w.map_data.resource_sites:
				var from: Vector3 = starts[maxi(s.start, 0)]
				check(w.is_reachable(from, s.pos), "seed %d %s: %s site reachable" % [map_seed, sz, s.kind])
			for p in w.map_data.points_of_interest:
				if p.kind == &"ford":
					check(w.is_reachable(starts[0], p.pos), "ford reachable")
					check(w.get_terrain_type(p.pos) == &"ford", "ford poi is ford terrain (%s)" % w.get_terrain_type(p.pos))
			w.queue_free()


func test_generation_time_budget() -> void:
	var w = _make(99, &"large")
	print("      large map generated in %d ms (%d trees)" % [w.generation_msec, w.get_tree_count()])
	check(w.generation_msec < 2000, "large map generation took %d ms" % w.generation_msec)


func test_terrain_queries() -> void:
	var w = _make(8)
	var sp: Vector3 = w.map_data.start_positions[0]
	check_eq(w.snap_to_ground(sp + Vector3(0, 50, 0)).y, w.get_height(sp.x, sp.z), "snap_to_ground")
	var hit = w.raycast_ground(sp + Vector3(0, 40, 34), (sp - (sp + Vector3(0, 40, 34))).normalized())
	check(hit != null, "raycast hits")
	if hit != null:
		check(hit.distance_to(sp) < 0.3, "raycast hits the aimed ground point (%s vs %s)" % [hit, sp])
	check(w.raycast_ground(sp + Vector3(0, 40, 0), Vector3.UP) == null, "upward ray misses")
	var c: Vector3 = w.clamp_to_map(Vector3(-50, 3, 9999), 2.0)
	check(c.x == 2.0 and c.z == w.map_size.y - 2.0 and c.y == 3.0, "clamp_to_map")
	check_eq(w.world_to_cell(Vector3(5.0, 0, 9.9)), Vector2i(2, 4), "world_to_cell")
	var cw: Vector3 = w.cell_to_world(Vector2i(2, 4))
	check(cw.x == 5.0 and cw.z == 9.0, "cell_to_world centre")
	check(not w.is_walkable(Vector2i(-1, 0)) and not w.in_bounds(w.grid_size), "bounds")
	# terrain types and speeds line up
	var seen := {}
	for z in range(1, int(w.map_size.y), 3):
		for x in range(1, int(w.map_size.x), 3):
			var p := Vector3(x, 0, z)
			var t: StringName = w.get_terrain_type(p)
			seen[t] = true
			var sm: float = w.get_speed_mult(p)
			if t == &"road":
				check(sm > 1.0, "road fast")
			elif t in [&"forest", &"ford", &"mud"]:
				check(sm < 1.0, "%s slow" % t)
			if t == &"water" or t == &"rock":
				check(not w.is_walkable(w.world_to_cell(p)), "%s unwalkable" % t)
	for t in [&"grass", &"forest", &"road", &"ford", &"water"]:
		check(seen.has(t), "map contains %s" % t)
	# height advantage
	var pois: Array = w.map_data.points_of_interest
	for p in pois:
		if p.kind == &"hill":
			var adv: float = w.get_height_advantage(p.pos, pois[0].pos)
			check(adv > 0.0 and adv <= 1.0, "hill above ford")
			check_near(w.get_height_advantage(pois[0].pos, p.pos), -adv, 0.001, "antisymmetric")
	check(w.get_minimap_texture() != null, "minimap texture")
	check(w.get_fog_texture(0) != null, "fog texture")
