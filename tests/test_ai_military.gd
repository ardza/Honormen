extends "res://tests/test_ai_harness.gd"
## AI military: attack timing, cohesion, retreat, defence, micro, robustness.

const S := MilitaryScript.State


## Boots with no grace period and an idle economy so the army is all that matters.
func _boot_army(opts: Dictionary = {}) -> void:
	opts.grace = 0.0
	opts.forest = false
	opts.berries = false
	opts.deposits = false
	boot(opts)
	give(1, 0.0)
	run(2.0)


func test_attack_only_above_threshold() -> void:
	_boot_army()
	var a = ai()
	spawn(&"men_at_arms", 0, world.map_data.start_positions[0], 6)     # visible enemy army
	spawn(&"levy_spearmen", 1, a.bb.rally, 4)
	run(40.0)
	check_eq(a.military.attacks_launched, 0, "no attack while outnumbered")
	check_eq(a.military.state, S.MUSTER, "still mustering")
	check(a.military.last_ratio < 1.0, "ratio below one: %.2f" % a.military.last_ratio)
	spawn(&"men_at_arms", 1, a.bb.rally, 12)
	run(20.0)
	check_eq(a.military.attacks_launched, 1, "attack once strong enough")
	check(a.military.state == S.STAGE or a.military.state == S.ASSAULT, "army on the march")


func test_army_marches_together_and_reaches_enemy() -> void:
	_boot_army({difficulty = &"easy"})
	var a = ai()
	a.bb.profile.grace = 0.0
	spawn(&"men_at_arms", 1, a.bb.rally, 8)
	spawn(&"archers", 1, a.bb.rally, 3)
	run(30.0)
	check_eq(a.military.attacks_launched, 1, "launched")
	run(20.0)
	# Cohesion mid-march: the main army stays one body.
	var centre: Vector3 = a.bb.centroid(a.military.main)
	var spread := 0.0
	for s in a.military.main:
		spread = maxf(spread, s.pos.distance_to(centre))
	check(spread < 45.0, "army keeps together on the march (spread %.0f m)" % spread)
	check(centre.distance_to(a.bb.home) > 40.0, "army left home")
	run(200.0)
	check(a.military.state == S.ASSAULT, "assault reached: %s" % a.military.state_name())
	var keep0 = eco.get_keep(0)
	var attacking := 0
	for s in a.military.main:
		if s.cur.get("type") == &"attack" or s.pos.distance_to(keep0.pos) < 60.0:
			attacking += 1
	check(attacking >= 6, "army is at the enemy base: %d" % attacking)


func test_retreats_when_outmatched() -> void:
	_boot_army()
	var a = ai()
	spawn(&"men_at_arms", 1, a.bb.rally, 10)
	run(40.0)
	check(a.military.state == S.STAGE, "marching: %s" % a.military.state_name())
	var centre: Vector3 = a.bb.centroid(a.military.main)
	spawn(&"knights", 0, centre + Vector3(12, 0, 12), 24)
	run(4.0)
	check(a.military.state == S.RETREAT or a.military.state == S.REGROUP, "retreating: %s" % a.military.state_name())
	check_eq(a.military.retreat_reason, "outmatched", "reason")
	for s in a.military.main:
		check_eq(s.last_order_type(), &"move", "retreat is a plain move")
		check(s.cur.get("pos", Vector3.ZERO).distance_to(a.bb.rally) < 5.0, "falls back to the rally point")
	check_eq(a.military.failed_assaults, 1, "failure remembered")


func test_retreats_when_starving() -> void:
	_boot_army()
	var a = ai()
	spawn(&"men_at_arms", 1, a.bb.rally, 10)
	run(40.0)
	for s in a.military.main:
		s.supply = 0.1
	run(3.0)
	check_eq(a.military.retreat_reason, "starving", "retreats when supply runs out")


func test_waits_for_siege_when_walled_off() -> void:
	_boot_army()
	var a = ai()
	world.reachable = false
	spawn(&"men_at_arms", 1, a.bb.rally, 12)
	run(30.0)
	check_eq(a.military.attacks_launched, 0, "no attack into walls without engines")
	check(a.bb.needs_siege, "siege engines requested")
	spawn(&"battering_ram", 1, a.bb.rally, 1)
	run(15.0)
	check_eq(a.military.attacks_launched, 1, "attack once the ram arrives")
	check_eq(a.military.siege.size(), 1, "ram in the siege train")


func test_forward_depot_before_assault() -> void:
	_boot_army()
	var a = ai()
	give(1, 3000.0)
	a.bb.profile.max_army = 0          # freeze line production; this test is about supply
	spawn(&"men_at_arms", 1, a.bb.rally, 10)
	run(30.0)
	check(a.bb.forward_depot_pos != null, "forward depot planned")
	if a.bb.forward_depot_pos == null:
		return
	var frac: float = a.bb.forward_depot_pos.distance_to(a.bb.home) / a.bb.enemy_home.distance_to(a.bb.home)
	check(frac > 0.5 and frac < 0.85, "depot roughly two-thirds of the way (%.2f)" % frac)
	run(150.0)
	check(a.bb.forward_depot != null, "forward depot placed")
	check(a.military.state == S.ASSAULT or a.military.state == S.STAGE, "campaign continues: %s" % a.military.state_name())


func test_defence_responds_to_attack() -> void:
	boot()
	run(6.0)
	var a = ai()
	var keep = eco.get_keep(1)
	var guard: Array = a.military.guard
	check_eq(guard.size(), 1, "starting levy is the home guard")
	var raid_pos: Vector3 = a.bb.home - a.bb.front_dir * 14.0
	var raiders := spawn(&"hobelars", 0, raid_pos, 2)
	var orders_before: int = guard[0].order_log.size()
	Events.entity_attacked.emit(keep, raiders[0])
	run(0.5)
	check_eq(guard[0].order_log.size(), orders_before, "reaction delay respected")
	run(4.0)
	check(a.bb.under_attack, "under attack flag")
	check(guard[0].cur.get("pos", Vector3.ZERO).distance_to(raid_pos) < 16.0, "guard sent to the raid")
	check_eq(guard[0].last_order_type(), &"attack_move", "guard attack-moves")
	check(a.economy_mgr.count_job(&"flee") >= 1, "nearby workers flee")
	check_eq(a.military.state, S.DEFEND, "main army called in when the guard is outmatched")
	# Raid beaten off: back to normal.
	for r in raiders:
		units.kill(r)
	run(25.0)
	check(not a.bb.under_attack, "alarm cleared")
	check_eq(a.economy_mgr.count_job(&"flee"), 0, "workers back at work")
	check_eq(a.military.state, S.MUSTER, "army stands down")


func test_ignores_attacks_on_other_teams() -> void:
	boot()
	run(3.0)
	var a = ai()
	var foe := spawn(&"hobelars", 1, Vector3(100, 0, 100), 1)
	Events.entity_attacked.emit(eco.get_keep(0), foe[0])
	run(4.0)
	check(not a.bb.under_attack, "other team's trouble is not ours")


func test_spearmen_brace_against_cavalry() -> void:
	_boot_army()
	var a = ai()
	var spears := spawn(&"levy_spearmen", 1, a.bb.rally, 2)
	var archers := spawn(&"archers", 1, a.bb.rally + Vector3(0, 0, -10), 1)
	run(3.0)
	var cav := spawn(&"knights", 0, a.bb.rally + Vector3(14, 0, 0), 1)
	for s in spears:
		s.in_combat = true
	archers[0].in_combat = true
	spawn(&"levy_spearmen", 0, a.bb.rally + Vector3(20, 0, 4), 2)
	run(3.0)
	var braced := 0
	for s in spears:
		if s.active.get(&"brace", false):
			braced += 1
	check(braced >= 1, "spearmen brace when cavalry closes")
	var volleys := 0
	for u in archers[0].abilities_used:
		if u.id == &"volley":
			volleys += 1
	check(volleys >= 1, "archers volley a clump")
	# Cavalry gone: brace is released.
	units.kill(cav[0])
	run(4.0)
	for s in spears:
		check(not s.active.get(&"brace", false), "brace released")


func test_easy_uses_no_abilities() -> void:
	_boot_army({difficulty = &"easy"})
	var a = ai()
	var spears := spawn(&"levy_spearmen", 1, a.bb.rally, 2)
	run(3.0)
	spawn(&"knights", 0, a.bb.rally + Vector3(14, 0, 0), 1)
	for s in spears:
		s.in_combat = true
	run(4.0)
	for s in spears:
		check(s.abilities_used.is_empty(), "easy AI leaves abilities alone")


func test_scout_and_raiders() -> void:
	boot({grace = 0.0, forest = false, berries = false, deposits = false})
	world.fog = true
	give(1, 0.0)
	run(2.0)
	var a = ai()
	var hob := spawn(&"hobelars", 1, a.bb.rally, 3)
	run(8.0)
	check(a.military.scout != null, "a scout is assigned")
	check_eq(a.military.raiders.size(), 2, "the other hobelars raid")
	run(10.0)
	check(a.recon.scout_target != null, "scout has somewhere to go")
	check(a.military.scout.pos.distance_to(a.bb.rally) > 20.0, "scout rode out")
	# A cart seen on the road becomes the raiders' prey.
	var cart = units.spawn_squad(&"supply_cart", 0, a.military.raiders[0].pos + Vector3(30, 0, 0))
	run(6.0)
	check_eq(a.recon.raid_state, &"raiding", "raid begins")
	var hunting := 0
	for s in a.military.raiders:
		if s.cur.get("target") == cart:
			hunting += 1
	check(hunting >= 1, "raiders attack the cart")
	check(hob.size() == 3)


func test_defeated_team_goes_inert() -> void:
	boot({resources = &"high"})
	run(30.0)
	var a = ai()
	check(not a.is_inert(), "active while alive")
	Game.team(1).defeated = true
	run(1.0)
	check(a.is_inert(), "inert once defeated")
	var requests := eco.build_requests + eco.production_requests
	var orders := 0
	for s in units.get_squads(1):
		orders += s.order_log.size()
	run(30.0)
	var orders_after := 0
	for s in units.get_squads(1):
		orders_after += s.order_log.size()
	check_eq(eco.build_requests + eco.production_requests, requests, "no more requests")
	check_eq(orders_after, orders, "no more orders")


func test_stops_when_match_ends() -> void:
	boot()
	run(5.0)
	Game.end_match(0, "test")
	run(1.0)
	check(ai().is_inert(), "inert after the match ended")


func test_picks_nearest_live_enemy() -> void:
	boot({teams = 3, ai_teams = [1]})
	run(3.0)
	var a = ai()
	# Team 2 (216,40) is nearer to team 1 (216,216) than team 0 (40,40).
	check_eq(a.bb.enemy_team, 2, "nearest enemy first")
	Game.team(2).defeated = true
	run(3.0)
	check_eq(a.bb.enemy_team, 0, "moves on when that team is defeated")


func test_survives_dead_references() -> void:
	_boot_army()
	var a = ai()
	var army := spawn(&"men_at_arms", 1, a.bb.rally, 10)
	run(40.0)
	# Half the army and the keep's neighbours vanish mid-campaign.
	for i in 5:
		units.kill(army[i])
	for w in a.bb.workers.duplicate():
		units.kill(w)
	run(30.0)
	check(not a.is_inert(), "still running")
	check(a.get_debug_state().length() > 20, "debug state available")
