extends "res://tests/test_ai_harness.gd"
## AI build planner: build order, placement validity, rebuilding, upkeep.


func _index(list: Array, id: StringName) -> int:
	return list.find(id)


func test_build_order_advances() -> void:
	boot({resources = &"high"})
	run(420.0)
	var done: Array = eco.completed
	check(_index(done, &"barracks") >= 0, "barracks built")
	check(_index(done, &"archery_range") > _index(done, &"barracks"), "archery range after barracks")
	check(_index(done, &"blacksmith") > _index(done, &"barracks"), "blacksmith after barracks")
	check_eq(eco.rejected_builds.size(), 0, "no rejected build requests: %s" % str(eco.rejected_builds))


func test_build_waits_for_resources() -> void:
	boot({forest = false, berries = false, deposits = false})
	give(1, 0.0)
	run(60.0)
	check_eq(eco.get_buildings(1).size(), 1, "nothing built without resources")
	check_eq(eco.build_requests, 0, "no build request spam")
	# Income arrives: the order starts moving.
	give(1, 600.0)
	run(20.0)
	check(eco.get_buildings(1).size() > 1, "builds once affordable")


func test_placement_avoids_invalid_cells() -> void:
	boot({resources = &"high"})
	var home: Vector3 = world.map_data.start_positions[1]
	var hc: Vector2i = world.world_to_cell(home)
	# A lake over the eastern half of the base area.
	var lake := {}
	for dx in range(0, 30):
		for dz in range(-30, 30):
			var c := hc + Vector2i(dx + 4, dz)
			if not world.unbuildable.has(c):
				world.unbuildable[c] = true
				lake[c] = true
	run(300.0)
	check(eco.get_buildings(1).size() >= 4, "base still grows: %d" % eco.get_buildings(1).size())
	check_eq(eco.rejected_builds.size(), 0, "never asked for an invalid site: %s" % str(eco.rejected_builds))
	for b in eco.get_buildings(1):
		for c in b.cells:
			check(not lake.has(c), "%s stands in the lake" % b.def_id)
	# Walking gaps: no two non-wall buildings touch.
	var bs := eco.get_buildings(1)
	for i in bs.size():
		for j in range(i + 1, bs.size()):
			var gap: float = bs[i].pos.distance_to(bs[j].pos) - bs[i].get_radius() - bs[j].get_radius()
			check(gap >= 2.0, "%s and %s too close (%.1f)" % [bs[i].def_id, bs[j].def_id, gap])


func test_destroyed_building_is_rebuilt() -> void:
	boot({resources = &"high"})
	run(200.0)
	var barracks := eco.get_buildings_of(1, &"barracks")
	check(not barracks.is_empty(), "barracks built")
	if barracks.is_empty():
		return
	eco.destroy_building(barracks[0])
	give(1, 1500.0)
	run(90.0)
	check(not eco.get_buildings_of(1, &"barracks").is_empty(), "barracks rebuilt")


func test_damaged_building_repaired() -> void:
	boot()
	run(10.0)
	var keep = eco.get_keep(1)
	keep.hp = keep.max_hp * 0.5
	keep.burning = true
	run(12.0)
	check(ai().economy_mgr.count_job(&"repair") >= 1 or keep.hp > keep.max_hp * 0.5, "repair crew assigned")
	check(not keep.burning, "fire put out")


func test_site_search_is_bounded() -> void:
	boot()
	run(2.0)
	var a = ai()
	# Nowhere to build at all: the search must give up within its budget.
	for x in 128:
		for z in 128:
			world.unbuildable[Vector2i(x, z)] = true
	world.buildable_queries = 0
	var sites: Array = a.builder._find_sites(&"barracks", a.bb.home, 8.0, 60.0, Vector3.ZERO, 1)
	check(sites.is_empty(), "no site on a full map")
	check(world.buildable_queries <= a.builder.SEARCH_BUDGET + 64, "search bounded: %d" % world.buildable_queries)
