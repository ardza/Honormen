extends "res://tests/test_ai_harness.gd"
## AI economy: worker allocation, farms, housing, camps, market.


func test_workers_all_put_to_work() -> void:
	boot()
	run(15.0)
	check_eq(eco.get_idle_workers(1).size(), 0, "idle AI workers")
	var alloc := eco.get_worker_allocation(1)
	check(int(alloc.food) >= 1, "someone gathers food")
	check(int(alloc.wood) >= 1, "someone gathers wood")
	# The human's peasants are never touched.
	check_eq(eco.get_idle_workers(0).size(), 5, "human peasants left alone")


func test_allocation_follows_shortfall() -> void:
	boot()
	run(4.0)
	var a = ai()
	for i in 5:
		units.spawn_squad(&"peasant", 1, a.bb.home + Vector3(i * 2.0, 0, -8))
	give(1, 2000.0)
	Game.team(1).resources[&"stone"] = 0.0
	# Drive the economy manager alone so the plan's need stays fixed.
	for i in 30:
		a.bb.time += 1.5
		a.bb.refresh()
		a.bb.need_build = {&"stone": 800.0}
		a.bb.need_army = {}
		a.bb.need_tech = {}
		a.economy_mgr.tick()
		eco.tick(0.1)
	check(int(a.economy_mgr.target_alloc.get(&"stone", 0)) >= 4, "stone target follows the shortfall: %s" % a.economy_mgr.target_alloc)
	check(int(eco.get_worker_allocation(1).stone) >= 4, "workers actually moved to stone: %s" % eco.get_worker_allocation(1))
	check(float(a.economy_mgr.shortfall[&"stone"]) > 0.0, "shortfall recorded")


func test_farms_built_and_staffed_without_berries() -> void:
	boot({berries = false, resources = &"high"})
	run(150.0)
	var farms := eco.get_buildings_of(1, &"farm")
	check(farms.size() >= 1, "a farmstead was built")
	var staffed := 0
	for f in farms:
		staffed += f.get_worker_count()
		check(f.get_worker_count() <= int(f.def.worker_slots), "farm not over-staffed")
	check(staffed >= 1, "farm is worked")


func test_houses_before_pop_cap() -> void:
	boot({resources = &"high"})
	run(240.0)
	var ts := Game.team(1)
	check(eco.get_buildings_of(1, &"house").size() >= 1, "cottage built")
	check(ts.pop_cap > 10, "pop cap raised: %d" % ts.pop_cap)
	check(ts.pop <= ts.pop_cap, "pop within cap")
	check(ai().bb.workers.size() > 5, "peasants were trained")
	check_eq(eco.rejected_production.size(), 0, "no rejected production: %s" % str(eco.rejected_production))


func test_lumber_camp_when_forest_is_far() -> void:
	boot({forest = false, resources = &"high"})
	var home: Vector3 = world.map_data.start_positions[1]
	for i in 30:
		world.trees.append(home + Vector3(-52.0 - (i % 5) * 3.0, 0, -10.0 + float(i / 5) * 3.0))
	run(120.0)
	var camps := eco.get_buildings_of(1, &"lumber_camp", true)
	check(camps.size() >= 1, "lumber camp requested")
	if not camps.is_empty():
		check(camps[0].pos.distance_to(home + Vector3(-52, 0, -4)) < 24.0, "camp is at the tree line")


func test_market_trades_surplus() -> void:
	boot()
	run(3.0)
	var a = ai()
	prebuild(&"market", 1, Vector3(-14, 0, 14))
	give(1, 0.0)
	Game.team(1).resources[&"food"] = 3000.0
	a.bb.refresh()
	a.bb.need_build = {&"gold": 200.0}
	a.economy_mgr._compute_targets()
	a.economy_mgr._trade()
	check(Game.team(1).get_res(&"gold") > 0.0, "sold food for gold")
	check(&"sell_food" in eco.trades, "sell_food action used")
	# With gold in hand and wood short, it buys.
	Game.team(1).resources[&"gold"] = 500.0
	a.bb.need_build = {&"wood": 400.0}
	a.economy_mgr._compute_targets()
	a.economy_mgr._trade()
	check(&"buy_wood" in eco.trades, "buy_wood action used")
