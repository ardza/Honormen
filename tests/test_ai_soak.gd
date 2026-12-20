extends "res://tests/test_ai_harness.gd"
## Long runs: the real game backend (robustness) and the fake backend (cost).


func test_real_backend_60s() -> void:
	await start_match({teams = [{id = 0, is_ai = true}, {id = 1, is_ai = true}], difficulty = &"hard"})
	check_eq(Game.ais.size(), 2, "two commanders")
	var start_total := {}
	for t in Game.teams:
		start_total[t.id] = _total(t.resources)
	await simulate(60.0)
	for a in Game.ais:
		check(not a.is_inert(), "commander alive")
		check(a.bb.time > 55.0, "AI clock advanced: %.1f" % a.bb.time)
		check(a.get_debug_state().contains("army:"), "debug text")
		check(a.builder.open_sites() <= int(a.bb.profile.max_sites), "no foundation spam")
	# Against the real economy the opening minute must show progress without
	# spam: a few finished buildings, bounded foundations, every peasant at work,
	# and nothing bought that the treasury could not pay for.
	for t in Game.teams:
		var built := 0
		var unfinished := 0
		var spent := 0.0
		for b in Game.economy.get_buildings(t.id):
			if b.def_id == &"keep":
				continue
			spent += _total(b.def.get("cost", {}))
			if b.is_constructed:
				built += 1
			else:
				unfinished += 1
		var ai = Game.ais[t.id]
		check(built >= 2, "team %d finished buildings in the first minute (%d)" % [t.id, built])
		check(unfinished <= int(ai.bb.profile.max_sites), "team %d open foundations bounded (%d)" % [t.id, unfinished])
		check(built + unfinished <= 10, "team %d bounded building requests: %d" % [t.id, built + unfinished])
		for r in t.resources:
			check(float(t.resources[r]) >= 0.0, "team %d never overdraws %s" % [t.id, r])
		var income: float = float(t.stats.get("gathered", 0.0))
		check(spent + _total(t.resources) <= float(start_total[t.id]) + income + 1.0,
				"team %d paid for what it built (spent %.0f, left %.0f, start %.0f, gathered %.0f)" % [t.id, spent,
				_total(t.resources), start_total[t.id], income])
		check(Game.economy.get_workers(t.id).size() >= 5, "team %d kept its peasants" % t.id)
		check(Game.economy.get_idle_workers(t.id).size() <= 1, "team %d peasants are employed" % t.id)


func _total(d: Dictionary) -> float:
	var v := 0.0
	for k in d:
		v += float(d[k])
	return v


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
