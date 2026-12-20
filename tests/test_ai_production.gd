extends "res://tests/test_ai_harness.gd"
## AI production: queueing, population, counters, research, specials.


func test_production_queued_and_respects_pop() -> void:
	boot({resources = &"high"})
	var max_over := 0
	for i in 60:
		run(6.0)
		var ts := Game.team(1)
		max_over = maxi(max_over, ts.pop - ts.pop_cap)
	check(max_over <= 0, "population never exceeds the cap (over by %d)" % max_over)
	check(Game.team(1).stats.squads_trained >= 6, "squads were trained: %d" % Game.team(1).stats.squads_trained)
	check(ai().bb.military.size() >= 4, "an army exists: %d" % ai().bb.military.size())
	check_eq(eco.rejected_production.size(), 0, "no rejected production calls: %s" % str(eco.rejected_production))


func test_counters_cavalry_with_spears() -> void:
	boot()
	run(2.0)
	var a = ai()
	var base: Dictionary = a.production.composition().duplicate()
	spawn(&"knights", 0, Vector3(120, 0, 120), 4)
	a.bb.refresh()
	var w: Dictionary = a.production.composition()
	check(float(w[&"levy_spearmen"]) > float(base[&"levy_spearmen"]) + 0.15,
			"spear share rises against cavalry: %.2f -> %.2f" % [base[&"levy_spearmen"], w[&"levy_spearmen"]])


func test_counters_archers_with_cavalry() -> void:
	boot()
	prebuild(&"blacksmith", 1, Vector3(-14, 0, 14))
	run(2.0)
	var a = ai()
	check_eq(a.bb.phase, 1, "mid phase with a blacksmith")
	var base: Dictionary = a.production.composition().duplicate()
	spawn(&"archers", 0, Vector3(120, 0, 120), 5)
	a.bb.refresh()
	var w: Dictionary = a.production.composition()
	check(float(w[&"hobelars"]) > float(base[&"hobelars"]) + 0.05,
			"light horse share rises against archers: %.2f -> %.2f" % [base[&"hobelars"], w[&"hobelars"]])


func test_easy_ignores_enemy_composition() -> void:
	boot({difficulty = &"easy"})
	run(3.0)
	var a = ai()
	var base: Dictionary = a.production.composition().duplicate()
	spawn(&"knights", 0, Vector3(120, 0, 120), 4)
	a.bb.refresh()
	var w: Dictionary = a.production.composition()
	check_near(float(w[&"levy_spearmen"]), float(base[&"levy_spearmen"]), 0.001, "easy does not counter")


func test_fog_hides_enemy_composition() -> void:
	boot()
	world.fog = true
	run(2.0)
	var a = ai()
	spawn(&"knights", 0, Vector3(40, 0, 60), 4)      # far from anything team 1 owns
	a.bb.refresh()
	check_eq(a.bb.enemy_seen.size(), 0, "unseen enemies are unknown")
	check(a.bb.enemy_composition().is_empty(), "no composition without sight")


func test_research_is_queued() -> void:
	boot({resources = &"high"})
	prebuild(&"barracks", 1, Vector3(-14, 0, 14))
	prebuild(&"blacksmith", 1, Vector3(-14, 0, -14))
	var a = ai()
	run(2.0)
	spawn(&"levy_spearmen", 1, a.bb.rally, 4)
	run(60.0)
	var researching := Game.team(1).techs.size()
	for b in eco.get_buildings(1):
		for q in b.queue:
			if q.kind == &"research":
				researching += 1
	check(researching >= 1, "a technology is researched or under way")


func test_supply_carts_follow_depots() -> void:
	boot({resources = &"high"})
	run(2.0)
	check_eq(ai().bb.carts.size(), 0, "no carts without a depot")
	prebuild(&"supply_depot", 1, Vector3(-30, 0, -30)).supply_stock = 20.0
	run(60.0)
	var a = ai()
	check(a.bb.carts.size() >= 1, "cart trained once a depot exists")
	var hauled := false
	for c in a.bb.carts:
		for o in c.order_log:
			if o.type == &"haul":
				hauled = true
	check(hauled, "idle cart sent to haul")
