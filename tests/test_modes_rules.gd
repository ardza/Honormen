extends "res://tests/test_case.gd"
## SkirmishRules against the real (stub) backend: starting bases, defeat and
## victory, the "Hold the Keep" siege mode, scores.

var ended: Array = []


func _teams(n: int, ai_from: int = 1) -> Array:
	var out := []
	for i in n:
		out.append({id = i, is_ai = i >= ai_from})
	return out


func _begin(overrides: Dictionary) -> void:
	Events.match_ended.connect(func(w, r): ended.append([w, r]))
	await start_match(overrides)


func _count(team: int, def_id: StringName) -> int:
	var n := 0
	for s in Game.units.get_squads(team):
		if s.def_id == def_id:
			n += 1
	return n


func _raze_keep(team: int) -> void:
	var keep = Game.economy.get_keep(team)
	keep._alive = false          # the stub has no damage model
	Events.building_destroyed.emit(keep)


func test_starting_bases_two_to_four_teams() -> void:
	for n in [2, 3, 4]:
		await start_match({teams = _teams(n)})
		for t in Game.teams:
			var keep = Game.economy.get_keep(t.id)
			check(keep != null and keep.is_constructed, "%d teams: team %d has a finished keep" % [n, t.id])
			var sp: Vector3 = Game.world.map_data.start_positions[t.id]
			check(keep.get_center().distance_to(sp) < 4.0, "keep at the start position")
			check_eq(_count(t.id, &"peasant"), 5, "%d teams: team %d peasants" % [n, t.id])
			check_eq(_count(t.id, &"levy_spearmen"), 1, "starting spearmen")
			check_eq(_count(t.id, &"archers"), 1, "starting archers on standard resources")
			for s in Game.units.get_squads(t.id):
				check(s.get_center().distance_to(sp) < 24.0, "units start near the keep")
				check(Game.world.is_walkable(Game.world.world_to_cell(s.get_center())), "on walkable ground")
		check_eq(Game.rules.get_time_left(), -1.0, "skirmish is untimed")
		check(Game.rules.get_objective_text() != "", "objective text")
		await cleanup()


func test_low_resources_no_archers() -> void:
	await start_match({start_resources = &"low"})
	check_eq(_count(0, &"archers"), 0, "no archers on low resources")
	check_eq(_count(0, &"levy_spearmen"), 1, "spearmen still there")


func test_human_peasants_left_idle() -> void:
	await start_match()
	await simulate(2.0)
	for s in Game.units.get_squads(0):
		check(s.is_idle(), "%s of the human has no orders" % s.def_id)


func test_keep_destroyed_ends_two_team_match() -> void:
	await _begin({})
	_raze_keep(1)
	check(Game.team(1).defeated, "team 1 defeated at once")
	await simulate(0.2)
	check_eq(ended.size(), 1, "match_ended emitted once")
	check_eq(Game.winner, 0, "human wins")
	if not ended.is_empty():
		check_eq(ended[0][0], 0, "winner in the signal")


func test_three_teams_last_one_standing() -> void:
	await _begin({teams = _teams(3)})
	_raze_keep(2)
	await simulate(0.2)
	check(Game.team(2).defeated, "team 2 out")
	check_eq(ended.size(), 0, "match goes on with two teams left")
	check_eq(Game.winner, -1, "no winner yet")
	_raze_keep(1)
	await simulate(0.2)
	check_eq(Game.winner, 0, "last team standing wins")
	check_eq(ended.size(), 1, "ended once")


func test_human_loses_immediately() -> void:
	await _begin({teams = _teams(3)})
	_raze_keep(0)
	await simulate(0.2)
	check(Game.team(0).defeated, "human defeated")
	check(Game.winner == 1 or Game.winner == 2, "an AI house wins although two remain: %d" % Game.winner)
	check_eq(ended.size(), 1, "ended once")


func test_ai_only_match_continues_when_team_zero_falls() -> void:
	await _begin({teams = _teams(3, 0)})
	_raze_keep(0)
	await simulate(0.2)
	check_eq(Game.winner, -1, "soak match continues while two AI houses stand")


func test_simultaneous_fall_is_a_draw() -> void:
	await _begin({})
	_raze_keep(0)
	_raze_keep(1)
	await simulate(0.2)
	check_eq(ended.size(), 1, "one result")
	if not ended.is_empty():
		check_eq(ended[0][0], -1, "draw")


func test_keep_lost_without_signal_is_noticed() -> void:
	await _begin({})
	Game.economy.get_keep(1)._alive = false
	await simulate(1.5)
	check(Game.team(1).defeated, "periodic check catches a vanished keep")
	check_eq(Game.winner, 0, "winner declared")


func test_siege_setup() -> void:
	await start_match({mode = &"siege"})
	var rules = Game.rules
	check_eq(rules.get_mode(), &"siege")
	check_eq(rules.get_defender(), 0)
	check_near(rules.get_time_left(), 900.0, 1.0, "15 minute countdown on normal")
	check(rules.get_objective_text().contains("Hold"), "objective: %s" % rules.get_objective_text())
	check(Game.economy.get_keep(0) != null, "defender has a keep")
	check(Game.economy.get_keep(1) == null, "attacker has no keep")
	check(Game.economy.get_buildings_of(1, &"supply_depot").size() >= 1, "attacker war camp")
	check_eq(_count(1, &"peasant"), 0, "attacker has no economy")
	check_near(Game.team(1).get_res(&"wood"), 0.0, 0.01, "attacker has no stores")
	check(Game.team(0).get_res(&"wood") > 1000.0, "defender has extra stores")
	var walls: int = Game.economy.get_buildings_of(0, &"palisade").size()
	check(walls >= 70, "palisade ring: %d stakes" % walls)
	check_eq(Game.economy.get_buildings_of(0, &"palisade_gate").size(), 2, "two gates")
	check_eq(Game.economy.get_buildings_of(0, &"watchtower").size(), 4, "corner towers")
	check(Game.units.get_squads(0).size() >= 5 + 5, "garrison present")
	# Nothing was walled onto the keep or outside the ring twice.
	var seen := {}
	for w in Game.economy.get_buildings_of(0, &"palisade"):
		var c: Vector2i = Game.world.world_to_cell(w.get_center())
		check(not seen.has(c), "no stacked stakes")
		seen[c] = true


func test_siege_waves_escalate() -> void:
	await start_match({mode = &"siege"})
	var rules = Game.rules
	var first: Array = rules.wave_composition(0)
	var late: Array = rules.wave_composition(6)
	check(late.size() > first.size(), "later waves are bigger")
	check(not (&"battering_ram" in first), "no engines in the first wave")
	check(&"battering_ram" in rules.wave_composition(1), "rams from the second wave")
	check(&"mangonel" in late, "mangonels later")
	var before: int = Game.units.get_squads(1).size()
	rules._next_wave = 0.0
	await simulate(0.3)
	check(Game.units.get_squads(1).size() > before, "a wave spawned")
	check_eq(rules.get_wave_info().index, 1, "wave counter")
	check(rules.get_wave_info().next_in > 30.0, "next wave scheduled")
	# The commander takes the wave to the keep.
	await simulate(20.0)
	var moving := 0
	for s in Game.units.get_squads(1):
		if not s.is_idle() or s.get_center().distance_to(Game.world.map_data.start_positions[1]) > 15.0:
			moving += 1
	check(moving >= 2, "attackers are on the move")


func test_siege_timer_win() -> void:
	await _begin({mode = &"siege"})
	Game.rules._time_limit = 1.0
	Game.rules._next_wave = 999.0
	await simulate(1.5)
	check_eq(Game.winner, 0, "defender wins when the timer runs out")
	check_eq(ended.size(), 1)
	check_near(Game.rules.get_time_left(), 0.0, 0.1, "clock at zero")


func test_siege_loss_when_keep_falls() -> void:
	await _begin({mode = &"siege"})
	_raze_keep(0)
	await simulate(0.2)
	check_eq(Game.winner, 1, "attacker wins when the keep falls")
	check_eq(ended.size(), 1)


func test_siege_time_scales_with_difficulty() -> void:
	await start_match({mode = &"siege", difficulty = &"hard"})
	check_near(Game.rules.get_time_left(), 1080.0, 1.0, "18 minutes on hard")


func test_scores() -> void:
	await start_match({teams = _teams(3)})
	var t1 := Game.team(1)
	t1.stats.kills = 12
	t1.stats.gathered = 3000.0
	t1.grant_tech(&"drill")
	var scores: Dictionary = Game.rules.get_scores()
	check_eq(scores.size(), 3, "a score per team")
	for id in scores:
		var s: Dictionary = scores[id]
		check(s.has("military") and s.has("economy") and s.has("technology") and s.has("total"), "score fields")
		check_eq(int(s.total), int(s.military) + int(s.economy) + int(s.technology), "total adds up")
	check(int(scores[1].military) > int(scores[0].military), "kills raise the military score")
	check(int(scores[1].economy) > int(scores[0].economy), "gathering raises the economy score")
	check_eq(int(scores[1].technology), 100, "technology score")
	check(int(scores[2].total) > 0, "living assets count")


func test_sandbox_spawns_nothing() -> void:
	await start_sandbox()
	check(Game.rules != null and Game.world != null and Game.economy != null and Game.units != null, "subsystems present")
	check(Game.ais.is_empty(), "no AI commanders")
	check(Game.economy.get_buildings().is_empty(), "no starting bases")
	check(Game.units.get_squads(0).is_empty() and Game.units.get_squads(1).is_empty(), "no starting squads")
	await simulate(3.0)
	check_eq(Game.winner, -1, "nobody is defeated on an empty field")
	check(not Game.team(0).defeated and not Game.team(1).defeated, "teams stay in play")
