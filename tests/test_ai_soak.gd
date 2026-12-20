extends "res://tests/test_ai_harness.gd"
## Long runs: the real stub backend (robustness) and the fake backend (cost).


func test_stub_backend_60s() -> void:
	await start_match({teams = [{id = 0, is_ai = true}, {id = 1, is_ai = true}], difficulty = &"hard"})
	check_eq(Game.ais.size(), 2, "two commanders")
	await simulate(60.0)
	for a in Game.ais:
		check(not a.is_inert(), "commander alive")
		check(a.bb.time > 55.0, "AI clock advanced: %.1f" % a.bb.time)
		check(a.get_debug_state().contains("army:"), "debug text")
		check(a.builder.open_sites() <= int(a.bb.profile.max_sites), "no foundation spam on the stub")
	# The stub economy can train nothing and never finishes a building: the AI must
	# back off instead of hammering it.
	check(Game.economy.get_buildings(1).size() <= 5, "bounded building requests: %d" % Game.economy.get_buildings(1).size())


func test_four_ai_teams_stub() -> void:
	var teams := []
	for i in 4:
		teams.append({id = i, is_ai = true})
	await start_match({teams = teams, difficulty = &"easy"})
	await simulate(20.0)
	check_eq(Game.ais.size(), 4, "four commanders")
	for a in Game.ais:
		check(a.bb.enemy_team >= 0 and a.bb.enemy_team != a.team, "each picked an enemy")


func test_tick_cost_budget() -> void:
	boot({resources = &"high", ai_teams = [0, 1], grace = 0.0})
	run(600.0)
	for a in ais:
		var st: Dictionary = a.get_tick_stats()
		check(int(st.ticks) > 1000, "managers ran")
		# Debug-build budget: a manager tick averages well under a millisecond and
		# no single tick may eat a whole 30 Hz frame.
		check(int(st.avg_usec) < 1500, "average manager tick %d usec" % st.avg_usec)
		check(int(st.max_usec) < 33000, "worst manager tick %d usec" % st.max_usec)
		print("      team %d: %d ticks, avg %d usec, max %d usec, army %d, buildings %d, state %s" % [a.team,
				st.ticks, st.avg_usec, st.max_usec, a.bb.military.size(), a.bb.buildings.size(), a.military.state_name()])


func test_ai_vs_ai_full_game_progresses() -> void:
	boot({resources = &"standard", ai_teams = [0, 1], grace = 0.0, difficulty = &"hard"})
	run(900.0)
	for a in ais:
		check(a.bb.count_built(&"barracks") >= 1, "team %d has a barracks" % a.team)
		check(a.bb.military.size() >= 5, "team %d fields an army (%d)" % [a.team, a.bb.military.size()])
		check(a.bb.workers.size() >= 12, "team %d grew its economy (%d workers)" % [a.team, a.bb.workers.size()])
	var launched := 0
	for a in ais:
		launched += a.military.attacks_launched
	check(launched >= 1, "someone attacked within 15 minutes")
