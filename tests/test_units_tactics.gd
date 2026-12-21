extends "res://tests/test_case.gd"
## Units subsystem: the battle rules that make positioning matter — flank and
## rear shocks, charge run-up, fatigue, missile troops caught in melee, routs
## that flee, lines that hold their shape — and the callouts that explain them.


func arena(offset: Vector3 = Vector3.ZERO) -> Vector3:
	return find_open_ground(32.0, offset)


func ok(s) -> bool:
	return is_instance_valid(s) and Game.is_valid_entity(s)


func hdist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func test_rear_charge_shocks_a_pinned_squad() -> void:
	await start_sandbox()
	var p := arena()
	var flanked := []
	var calls := []
	var routed := []
	Events.squad_flanked.connect(func(s, a, side): flanked.append([s, a, side]))
	Events.combat_callout.connect(func(_pos, kind, team): calls.append([kind, team]))
	Events.squad_routed.connect(func(s): routed.append(s))
	var victim = Game.units.spawn_squad(&"men_at_arms", 1, p + Vector3(6, 0, 0), {facing = Vector3(-1, 0, 0)})
	var anvil = Game.units.spawn_squad(&"men_at_arms", 0, p + Vector3(-8, 0, 0), {facing = Vector3(1, 0, 0)})
	var hammer = Game.units.spawn_squad(&"knights", 0, p + Vector3(30, 0, 0), {facing = Vector3(-1, 0, 0)})
	hammer.set_stance(&"hold")
	anvil.order(&"attack", {target = victim})
	victim.order(&"attack", {target = anvil})
	await simulate(6.0)
	check(ok(victim) and not victim.is_routing, "an even frontal fight is not over in six seconds")
	check(flanked.is_empty(), "no flank shock from a frontal fight")
	check(not victim.is_flanked(), "is_flanked() false before the rear charge")
	var before: float = victim.morale
	hammer.order(&"attack", {target = victim})
	var t := 0.0
	while t < 12.0 and flanked.is_empty() and ok(victim):
		await simulate(0.2)
		t += 0.2
	check(not flanked.is_empty(), "squad_flanked emitted")
	if not flanked.is_empty():
		check(flanked[0][0] == victim and flanked[0][1] == hammer, "victim and attacker reported")
		check_eq(flanked[0][2], 2, "taken in the rear")
	check(calls.has([&"rear", 1]), "REAR ATTACK callout for the victim's team")
	check(calls.has([&"charge", 0]), "CHARGE callout for the knights")
	if ok(victim):
		check(victim.is_routing or victim.morale < before - 20.0,
			"rear charge is a heavy morale shock (%.0f -> %.0f)" % [before, victim.morale])
	await simulate(4.0)
	check(victim in routed, "hammer and anvil breaks the squad")
	check(calls.has([&"routed", 1]), "ROUTED callout")


func test_charge_needs_a_run_up() -> void:
	await start_sandbox()
	var p := arena()
	var strengths := []
	var charged := []
	Events.charge_impact.connect(func(_pos, s): strengths.append(s))
	Events.squad_charged.connect(func(s, _t): charged.append(s))
	# from a standing start right next to the enemy
	var k1 = Game.units.spawn_squad(&"knights", 0, p + Vector3(-4, 0, 0), {facing = Vector3(1, 0, 0)})
	var t1 = Game.units.spawn_squad(&"men_at_arms", 1, p + Vector3(4, 0, 0), {facing = Vector3(-1, 0, 0)})
	t1.set_stance(&"hold")
	k1.order(&"attack", {target = t1})
	await simulate(0.3)
	check(k1.get_charge_momentum() < 0.5, "no momentum at a standing start (%.2f)" % k1.get_charge_momentum())
	await simulate(4.0)
	var near := 0.0
	for s in strengths:
		near = maxf(near, s)
	check(not (k1 in charged), "no CHARGE call for a shuffle into contact")
	k1.destroy()
	t1.destroy()
	await simulate(0.5)
	strengths.clear()
	# with thirty metres to build speed
	var k2 = Game.units.spawn_squad(&"knights", 0, p + Vector3(-22, 0, 0), {facing = Vector3(1, 0, 0)})
	var t2 = Game.units.spawn_squad(&"men_at_arms", 1, p + Vector3(8, 0, 0), {facing = Vector3(-1, 0, 0)})
	t2.set_stance(&"hold")
	k2.order(&"attack", {target = t2})
	var t := 0.0
	while t < 12.0 and strengths.is_empty():
		await simulate(0.2)
		t += 0.2
	check(k2 in charged, "squad_charged emitted for a real charge")
	check(k2.is_charging(), "is_charging() during the impact")
	check_near(k2.get_charge_momentum(), 1.0, 0.01, "full momentum after a long run")
	var far := 0.0
	for s in strengths:
		far = maxf(far, s)
	check(far > 0.0, "the run-up charge lands")
	check(far > near * 1.4, "run-up charge hits far harder (%.2f vs %.2f)" % [far, near])


func test_tired_squad_loses_to_fresh() -> void:
	await start_sandbox()
	var p := arena()
	var calls := []
	Events.combat_callout.connect(func(_pos, kind, team): calls.append([kind, team]))
	var fresh = Game.units.spawn_squad(&"men_at_arms", 0, p + Vector3(-6, 0, 0), {facing = Vector3(1, 0, 0)})
	var tired = Game.units.spawn_squad(&"men_at_arms", 1, p + Vector3(6, 0, 0), {facing = Vector3(-1, 0, 0)})
	tired.set_stamina(0.0)
	check(tired.is_exhausted() and not fresh.is_exhausted(), "is_exhausted()")
	fresh.order(&"attack", {target = tired})
	tired.order(&"attack", {target = fresh})
	var t := 0.0
	while t < 90.0 and ok(fresh) and ok(tired) and not fresh.is_routing and not tired.is_routing:
		await simulate(1.0)
		t += 1.0
	check(ok(fresh) and not fresh.is_routing, "the fresh squad holds")
	check(not ok(tired) or tired.is_routing, "the exhausted squad breaks")
	check(t > 6.0, "an even-numbered melee lasts more than a few seconds (%.0f s)" % t)
	# a long melee wears men down
	if ok(fresh):
		check(fresh.get_stamina() < 0.95, "fighting costs stamina (%.2f)" % fresh.get_stamina())


func test_archers_caught_in_melee_stop_shooting() -> void:
	await start_sandbox()
	var p := arena()
	var archers = Game.units.spawn_squad(&"archers", 0, p + Vector3(-6, 0, 0), {facing = Vector3(1, 0, 0)})
	var foe = Game.units.spawn_squad(&"men_at_arms", 1, p + Vector3(6, 0, 0), {facing = Vector3(-1, 0, 0)})
	foe.order(&"attack", {target = archers})
	var t := 0.0
	var caught := false
	while t < 15.0 and ok(archers) and not archers.is_routing:
		await simulate(0.5)
		t += 0.5
		var fighting := 0
		for st in archers.get_soldier_states():
			if st == &"fighting":
				fighting += 1
		if fighting >= 4:
			caught = true
			break
	check(caught, "the swordsmen reach the archers")
	if caught and ok(archers):
		await simulate(1.0)
		var fired := [0]
		Events.projectile_fired.connect(func(_pos, _kind, team):
			if team == 0:
				fired[0] += 1)
		await simulate(3.0)
		check(fired[0] <= 1, "no volleys while locked in melee (%d arrows)" % fired[0])
	await simulate(40.0)
	check(not ok(archers) or archers.is_routing or archers.get_soldier_count() < foe.get_soldier_count(),
		"archers lose the melee")


func test_rout_flees_and_bodies_stay() -> void:
	await start_sandbox()
	var p := arena()
	var calls := []
	Events.combat_callout.connect(func(_pos, kind, team): calls.append([kind, team]))
	var levy = Game.units.spawn_squad(&"levy_spearmen", 1, p + Vector3(4, 0, 0), {facing = Vector3(-1, 0, 0)})
	var maa = Game.units.spawn_squad(&"men_at_arms", 0, p + Vector3(-6, 0, 0), {facing = Vector3(1, 0, 0)})
	maa.set_stance(&"hold")
	levy.take_damage(200.0, &"slash", maa, levy.get_center())
	check(Game.units.corpses.size() >= 1, "the dead are left on the field")
	var shown0: int = Game.vfx.callouts.shown
	levy.morale_shock(500.0)
	check(levy.is_routing, "broken")
	check(calls.has([&"routed", 1]), "routed callout emitted")
	await simulate(0.2)
	check(Game.vfx.callouts.shown > shown0, "callout displayed in the world")
	check(Game.vfx.callouts.live_count() >= 1 and Game.vfx.callouts.live_count() <= Game.vfx.callouts.POOL,
		"callout labels pooled")
	var d0 := hdist(levy.get_center(), maa.get_center())
	await simulate(5.0)
	check(ok(levy), "a broken squad that gets clear survives")
	if ok(levy):
		check(hdist(levy.get_center(), maa.get_center()) > d0 + 12.0, "routers run for it")
	await simulate(14.0)
	check(Game.units.corpses.size() >= 1, "bodies still there 20 s later")
	if ok(levy):
		check(not levy.is_routing, "rallies once clear of the enemy")
		check(calls.has([&"rallied", 1]), "rallied callout emitted")
	await simulate(3.0)
	check_eq(Game.vfx.callouts.live_count(), 0, "callouts fade out")


func test_lines_hold_their_shape_in_melee() -> void:
	await start_sandbox()
	var p := arena()
	var a = Game.units.spawn_squad(&"men_at_arms", 0, p + Vector3(-7, 0, 0), {facing = Vector3(1, 0, 0)})
	var b = Game.units.spawn_squad(&"men_at_arms", 1, p + Vector3(7, 0, 0), {facing = Vector3(-1, 0, 0)})
	var r0: float = a.get_radius()
	a.order(&"attack", {target = b})
	b.order(&"attack", {target = a})
	await simulate(9.0)
	check(ok(a) and ok(b), "both lines still fighting after nine seconds")
	if not (ok(a) and ok(b)):
		return
	check(a.is_in_combat() and b.is_in_combat(), "in combat")
	# men pick their own opponents instead of piling onto one
	var duelled := 0
	var worst := 0
	for s in b.soldiers:
		if s.duel_prev > 0:
			duelled += 1
		worst = maxi(worst, s.duel_prev)
	check(duelled >= 4, "several separate duels along the line (%d)" % duelled)
	check(worst <= 4, "no dog-pile on a single man (%d on one)" % worst)
	# the two bodies stay apart as lines, not one blob
	check(a.get_radius() < r0 * 1.7 + 1.0, "formation keeps its shape (radius %.1f -> %.1f)" % [r0, a.get_radius()])
	var fa: Vector3 = a.get_facing()
	var mean_a := 0.0
	var mean_b := 0.0
	for s in a.soldiers:
		mean_a += s.pos.x * fa.x + s.pos.z * fa.z
	for s in b.soldiers:
		mean_b += s.pos.x * fa.x + s.pos.z * fa.z
	mean_a /= a.soldiers.size()
	mean_b /= b.soldiers.size()
	var mixed := 0
	for s in a.soldiers:
		if s.pos.x * fa.x + s.pos.z * fa.z > mean_b:
			mixed += 1
	check(mean_b - mean_a > 1.5, "two distinct lines (%.1f m apart)" % (mean_b - mean_a))
	check(mixed <= 2, "few men behind the enemy line (%d)" % mixed)
