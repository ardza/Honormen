extends "res://tests/test_case.gd"
## Holdings (control points), brigands, domination, edicts and match events:
## ControlPoint + MatchDirector, plus the HUD widgets and the AI detachment that use them.

const PointScript := preload("res://src/modes/control_point.gd")

var _captured: Array = []
var _news: Array = []
var _ended: Array = []


func _humans() -> Array:
	return [{id = 0, is_ai = false}, {id = 1, is_ai = false}]


## Full skirmish without AI commanders so nothing moves unless the test moves it.
func _begin(overrides: Dictionary = {}) -> void:
	var cfg := {map_seed = 7, fog = false, teams = _humans()}
	for k in overrides:
		cfg[k] = overrides[k]
	Events.control_point_captured.connect(func(p, o, n): _captured.append([p, o, n]))
	Events.announcement.connect(func(title, text, kind, pos): _news.append([title, text, kind, pos]))
	Events.match_ended.connect(func(w, r): _ended.append([w, r]))
	await start_match(cfg)


func _director():
	return Game.rules.director


func _point(kind: StringName, home_of: int = -99):
	for p in _director().get_points():
		if p.kind == kind and (home_of == -99 or p.home_of == home_of):
			return p
	return null


func _bandits() -> Array:
	return Game.units.get_squads(Game.BANDIT_TEAM)


func _steps(seconds: float) -> void:
	var d = _director()
	for i in int(ceil(seconds / 0.5)):
		d.step(0.5)


## Destroys `victim` as if `killer` struck the last blow.
func _slay(victim, killer) -> void:
	Events.soldier_killed.emit(victim, victim.get_center(), killer)
	victim.destroy()


func test_sandbox_and_switch_spawn_nothing() -> void:
	await start_sandbox()
	check(Game.rules.director == null, "no director in a sandbox")
	check_eq(get_tree().get_nodes_in_group("control_points").size(), 0, "no holdings in a sandbox")
	check_eq(Game.units.get_squads(Game.BANDIT_TEAM).size(), 0, "no brigands in a sandbox")
	await cleanup()
	await start_match({holdings = false, teams = _humans()})
	check(Game.rules.director == null, "holdings = false: no director")
	check_eq(Game.units.get_squads(Game.BANDIT_TEAM).size(), 0, "holdings = false: no brigands")
	await cleanup()
	await start_match({mode = &"siege"})
	check(Game.rules.director == null, "siege mode has no director")


func test_points_and_camps_placed() -> void:
	for map_seed in [7, 23, 1234]:
		await _begin({map_seed = map_seed})
		var d = _director()
		check(d != null, "skirmish has a director")
		var pts: Array = d.get_points()
		check(pts.size() >= 4, "seed %d: at least four holdings (got %d)" % [map_seed, pts.size()])
		for t in [0, 1]:
			var home = _point(&"village", t)
			check(home != null, "seed %d: team %d has a village on its doorstep" % [map_seed, t])
			if home == null:
				continue
			var keep = Game.economy.get_keep(t)
			var dist: float = home.get_center().distance_to(keep.get_center())
			check(dist > 38.0 and dist < 95.0, "home village a short march from the keep (%.0f m)" % dist)
			check_eq(d.get_guard_strength(home), 0.0, "home village is unguarded")
			check(Game.world.is_reachable(keep.get_approach_point(home.get_center()), home.get_capture_pos()),
				"home village can be walked to")
		for p in pts:
			check_eq(p.team, -1, "holdings start neutral")
			check(p.entity_kind == &"control_point" and p.is_alive() and p.get_display_name() != "", "entity contract")
			check(Game.is_valid_entity(p), "a holding is a valid entity")
			check(p.get_income_text().contains("/min"), "income text")
			if p.home_of < 0:
				check(d.get_guard_strength(p) > 0.0, "seed %d: contested %s is held by brigands" % [map_seed, p.kind])
			for q in pts:
				if q != p:
					check(p.get_center().distance_to(q.get_center()) > 40.0, "holdings are spread out")
		check(not _bandits().is_empty(), "brigand camps spawned")
		for s in _bandits():
			check(Game.team(s.team) == null and Game.is_enemy(0, s.team), "brigands are hostile and have no TeamState")
		check(Game.rules.get_objective_text().contains("holdings"), "objective mentions the domination route")
		check_eq(d.get_domination().team, -1, "nobody dominates at the start")
		await cleanup()
		_captured.clear()


func test_capture_rules() -> void:
	await start_sandbox()
	var pos := find_open_ground(30.0)
	var p = PointScript.new()
	_match.add_child(p)
	p.setup(&"sawmill", pos, 0, -1)
	Events.control_point_captured.connect(func(pt, o, n): _captured.append([pt, o, n]))
	check(not Game.world.is_walkable(Game.world.world_to_cell(p.get_center())), "the building blocks its cells")
	# Workers cannot raise a banner.
	var peasant = Game.units.spawn_squad(&"peasant", 0, p.get_capture_pos())
	for i in 30:
		p.step(0.5)
	check_eq(p.team, -1, "peasants do not capture")
	check_eq(p.progress, 0.0, "no progress from peasants")
	peasant.destroy()
	# One fighting squad takes CAPTURE_TIME.
	var mine = Game.units.spawn_squad(&"levy_spearmen", 0, p.get_capture_pos())
	p.step(PointScript.CAPTURE_TIME * 0.5)
	check_near(p.progress, 0.5, 0.01, "half-way after half the capture time")
	check_eq(p.capturing_team, 0, "claimant recorded")
	check_eq(p.get_banner_team(), 0, "the claimant's banner is on the pole")
	check_eq(p.team, -1, "not owned yet")
	p.step(PointScript.CAPTURE_TIME * 0.5 + 0.1)
	check_eq(p.team, 0, "captured")
	check_eq(_captured.size(), 1, "control_point_captured emitted once")
	check_eq(p.get_health_fraction(), 1.0, "banner fully raised")
	# Two sides present: contested, nothing moves.
	var theirs = Game.units.spawn_squad(&"levy_spearmen", 1, p.get_capture_pos() + Vector3(4, 0, 0))
	p.step(5.0)
	check(p.contested, "two sides present = contested")
	check_eq(p.team, 0, "contested holding keeps its owner")
	check_eq(p.progress, 1.0, "contested holding keeps its banner")
	# The enemy alone pulls it down to neutral, then raises its own.
	mine.destroy()
	p.step(PointScript.NEUTRALISE_TIME + 0.1)
	check_eq(p.team, -1, "neutralised first")
	check_eq(_captured.size(), 2, "neutralising emits")
	p.step(PointScript.CAPTURE_TIME + 0.1)
	check_eq(p.team, 1, "then taken by the other side")
	# Brigands never own a holding but sack it.
	theirs.destroy()
	var brigands = Game.units.spawn_squad(&"levy_spearmen", Game.BANDIT_TEAM, p.get_capture_pos())
	p.step(PointScript.NEUTRALISE_TIME + 0.1)
	check_eq(p.team, -1, "brigands sack an undefended holding")
	p.step(30.0)
	check_eq(p.team, -1, "brigands never own it")
	var again = Game.units.spawn_squad(&"levy_spearmen", 0, p.get_capture_pos() + Vector3(3, 0, 0))
	p.step(30.0)
	check_eq(p.team, -1, "no capture while brigands stand on it")
	brigands.destroy()
	again.destroy()
	p.take_damage(500.0, &"siege")
	check(p.is_alive(), "holdings cannot be destroyed")


func test_income_and_domination() -> void:
	await _begin()
	var d = _director()
	var ts := Game.team(0)
	var home = _point(&"village", 0)
	home.set_owner_team(0)
	check_eq(d.count_owned(0), 1, "count_owned")
	check_near(float(d.get_income_rate(0).get(&"food", 0.0)), 1.5, 0.001, "income rate")
	check_eq(int(ts.stats.holdings_taken), 1, "holdings_taken stat")
	var food0 := ts.get_res(&"food")
	var gold0 := ts.get_res(&"gold")
	_steps(10.0)
	check_near(ts.get_res(&"food") - food0, 15.0, 0.6, "village pays 1.5 food per second")
	check_near(ts.get_res(&"gold") - gold0, 4.0, 0.3, "village pays 0.4 gold per second")
	# Domination: hold `need` holdings for DOMINATION_TIME.
	var need: int = d.get_domination().need
	check(need >= 3 and need < d.get_points().size() + 1, "domination needs most holdings (%d)" % need)
	var given := 1
	for p in d.get_points():
		if p.team != 0 and given < need:
			# Clear the camp first so the brigands do not sack it again.
			for s in Game.units.query_squads(p.get_center(), 30.0, Game.BANDIT_TEAM):
				s.destroy()
			p.set_owner_team(0)
			given += 1
	_steps(1.0)
	check_eq(d.get_domination().team, 0, "team 0 is dominating")
	check(_news.any(func(n): return n[0] == "Domination"), "domination is announced")
	# Losing one breaks it.
	var lost = _point(&"village", 0)
	lost.set_owner_team(-1)
	_steps(1.0)
	check_eq(d.get_domination().team, -1, "domination broken")
	check(_news.any(func(n): return n[0] == "Domination broken"), "break is announced")
	lost.set_owner_team(0)
	_steps(1.0)
	check_near(float(d.get_domination().left), 120.0, 1.1, "countdown restarts")
	check(_ended.is_empty(), "no winner yet")
	d.income_mult = 0.0
	for i in 260:
		d.step(0.5)
		if Game.winner != -1:
			break
	await get_tree().process_frame
	check_eq(Game.winner, 0, "domination wins the match")
	check(not _ended.is_empty() and _ended[0][0] == 0 and String(_ended[0][1]).contains("holds the land"), "match_ended with the reason")
	check(d.get_timeline().has("domination_win"), "timeline records the win")


func test_edicts_pay_out() -> void:
	await _begin()
	var d = _director()
	var ts := Game.team(0)
	check(d.get_bounty(0).is_empty(), "no edict in the first seconds")
	check(d.get_bounty(1).is_empty(), "edicts are for the player's house only")
	_steps(5.0)
	var b: Dictionary = d.get_bounty(0)
	check_eq(b.get("id"), &"claim", "first edict: capture a holding")
	check(_news.any(func(n): return String(n[0]).begins_with("Edict:") and n[3] != Vector3.ZERO),
		"edict announced with a place to jump to")
	check_eq(int(b.progress), 0, "no progress yet")
	var wood0 := ts.get_res(&"wood")
	_point(&"village", 0).set_owner_team(0)
	_steps(1.0)
	check(d.get_bounty(0).is_empty(), "edict done")
	check_near(ts.get_res(&"wood") - wood0, 120.0, 0.01, "reward paid")
	check_eq(int(ts.stats.edicts), 1, "edicts stat")
	check_eq(d.get_bounties_done(0), 1, "bounties done")
	# Next in the chain after the gap: kill a brigand squad.
	_steps(d.BOUNTY_GAP + 1.0)
	check_eq(d.get_bounty(0).get("id"), &"scour", "second edict follows")
	var camp = _point(&"sawmill")
	var victim = Game.units.query_squads(camp.get_center(), 30.0, Game.BANDIT_TEAM)[0]
	var hero = Game.units.get_squads_of(0, &"levy_spearmen")[0]
	var gold0 := ts.get_res(&"gold")
	_slay(victim, hero)
	check_near(ts.get_res(&"gold") - gold0, 40.0 + 100.0, 0.01, "loot + camp reward for clearing a one-squad camp")
	check(d.get_timeline().has("first_camp_cleared"), "timeline: camp cleared")
	_steps(1.0)
	check_near(ts.get_res(&"gold") - gold0, 40.0 + 100.0 + 120.0, 2.0, "edict reward on top")
	check_eq(d.get_bounties_done(0), 2, "two edicts done")
	# Timed edicts lapse without paying.
	check(d.force_bounty(0, &"raze"), "force_bounty")
	check(float(d.get_bounty(0).time_left) > 200.0, "timed edict reports time left")
	d.income_mult = 0.0
	var before := ts.resources.duplicate()
	_steps(245.0)
	check(d.get_bounty(0).get("id") != &"raze", "edict lapsed")
	check_eq(d.get_bounties_done(0), 2, "lapsed edict is not counted")
	check_near(ts.get_res(&"stone"), float(before[&"stone"]), 0.01, "lapsed edict pays nothing")
	# Hold-type edict counts consecutive seconds.
	d.force_bounty(0, &"hold2")
	_point(&"sawmill").set_owner_team(0)
	_steps(30.0)
	check_near(float(d.get_bounty(0).progress), 30.0, 1.0, "hold edict counts seconds")
	_point(&"sawmill").set_owner_team(-1)
	_steps(1.0)
	check_eq(float(d.get_bounty(0).progress), 0.0, "hold edict resets when a holding is lost")


func test_match_events() -> void:
	await _begin()
	var d = _director()
	var ts := Game.team(0)
	var hero = Game.units.get_squads_of(0, &"levy_spearmen")[0]
	check(d.get_event().is_empty(), "no event at the start")
	check(d.get_next_event_in() > 60.0, "first event comes after the opening")
	# Pay wagon: a brigand cart to rob.
	check(d.force_event(&"wagon"), "wagon event starts")
	var e: Dictionary = d.get_event()
	check_eq(e.id, &"wagon", "event id")
	check(Game.is_valid_entity(e.wagon) and e.wagon.team == Game.BANDIT_TEAM, "the wagon is a brigand squad")
	check(_news.any(func(n): return n[0] == "Brigand pay wagon" and n[3] != Vector3.ZERO), "wagon announced with a position")
	var gold0 := ts.get_res(&"gold")
	_slay(e.wagon, hero)
	check_near(ts.get_res(&"gold") - gold0, 180.0, 0.01, "robbing the wagon pays its chest")
	check(d.get_event().is_empty(), "wagon event over")
	check(d.get_next_event_in() > 60.0, "the next event is a while away")
	# A wagon nobody stops gets away and pays nobody.
	d.force_event(&"wagon")
	var wagon = d.get_event().wagon
	gold0 = ts.get_res(&"gold")
	d.income_mult = 0.0
	_steps(d.WAGON_TIME + 2.0)
	check(not Game.is_valid_entity(wagon), "escaped wagon is removed")
	check(d.get_event().is_empty() or d.get_event().id != &"wagon", "escape ends the event")
	check_near(ts.get_res(&"gold"), gold0, 0.01, "no reward for an escaped wagon")
	# Free company: joins whoever holds the shrine.
	var shrine = _point(&"shrine")
	for s in Game.units.query_squads(shrine.get_center(), 30.0, Game.BANDIT_TEAM):
		s.destroy()
	shrine.set_owner_team(0)
	var maa: int = Game.units.get_squads_of(0, &"men_at_arms").size()
	check(d.force_event(&"mercenaries"), "mercenaries event starts")
	check_near(float(d.get_event().time_left), d.MERC_TIME, 0.6, "hourglass")
	_steps(d.MERC_TIME + 1.0)
	check_eq(Game.units.get_squads_of(0, &"men_at_arms").size(), maa + 1, "the holder gains a squad")
	check(_news.any(func(n): return n[0] == "The free company has sworn"), "hire announced")
	# Market fair doubles income, then ends.
	d.income_mult = 1.0
	check(d.force_event(&"fair"), "fair starts")
	check_near(float(d.get_income_rate(0).get(&"gold", 0.0)), 2.0, 0.001, "shrine pays double during the fair")
	_steps(d.FAIR_TIME + 1.0)
	check_eq(d.income_mult, 1.0, "fair over: normal income")
	# Raid: a warband marches on a holding of each house that owns one.
	var before := _bandits().size()
	_news.clear()
	check(d.force_event(&"raid"), "raid starts")
	check(_bandits().size() > before, "a warband spawned")
	check(_news.any(func(n): return n[0] == "Brigand raid" and n[2] == &"warn"), "the player is warned")
	var marching := false
	for s in _bandits():
		if s.get_order().get("type") == &"attack_move":
			marching = true
			check(s.get_center().distance_to(shrine.get_center()) > 30.0, "the warband starts a march away")
	check(marching, "the warband is on the march")


func test_hud_tracker_and_banner() -> void:
	await _begin()
	var hud = Game.hud
	check(hud.objectives != null and hud.banner != null and hud.holdings != null, "new widgets built")
	_steps(5.0)
	hud.objectives._refresh()
	check(hud.objectives.get_line_count() >= 3, "tracker shows objective, holdings and edict")
	check_eq(hud.objectives.get_bounty_title(), "Raise your banner", "tracker shows the edict")
	hud.banner.clear()
	Events.announcement.emit("Test news", "Something happened.", &"event", Vector3(10, 0, 10))
	check(hud.banner.is_showing(), "banner shows an announcement")
	check_eq(hud.banner.get_current_title(), "Test news", "banner title")
	var shown: int = hud.banner.get_shown_total()
	Events.announcement.emit("Test news", "Something happened.", &"event", Vector3(10, 0, 10))
	check_eq(hud.banner.get_queue_size(), 0, "identical news is dropped")
	for i in 8:
		Events.announcement.emit("News %d" % i, "More.", &"event", Vector3.ZERO)
	check(hud.banner.get_queue_size() <= 3, "queue is capped")
	Events.announcement.emit("Danger", "Run.", &"warn", Vector3.ZERO)
	check_eq(hud.banner.get_shown_total(), shown, "queued news waits its turn")
	# The alert that carries the jump position leaves no empty toast.
	var toasts: int = hud.get_alert_count()
	Events.alert.emit(&"info", "", Vector3(20, 0, 20))
	check_eq(hud.get_alert_count(), toasts, "silent alert adds no toast")
	check(Game.player.get_alert_positions().has(Vector3(20, 0, 20)), "but it is a jump target")
	_point(&"village", 0).set_owner_team(0)
	check(hud.alerts.get_texts().any(func(t): return String(t).contains("Village taken")), "capture toast")
	Game.end_match(0, "test")
	await get_tree().process_frame
	check(hud.end_screen.is_open(), "end screen opens")
	check(String(hud.end_screen._summary).contains("Holdings at the end: 1 of"), "end screen summarises holdings")


func test_ai_contests_holdings() -> void:
	Events.control_point_captured.connect(func(p, o, n): _captured.append([p, o, n]))
	await start_match({map_seed = 7, fog = false})
	var d = _director()
	var ai = Game.ais[0]
	check(ai.points != null, "the AI has a holdings manager")
	await simulate(75.0)
	check(d.count_owned(1) >= 1, "the AI holds its village after 75 s")
	check(ai.points.captures_ordered >= 1, "the party was sent out")
	check(d.get_timeline().has("first_capture"), "timeline: first capture")
	check(ai.get_debug_state().contains("holdings:"), "debug state lists the party")
