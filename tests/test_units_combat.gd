extends "res://tests/test_case.gd"
## Units subsystem: melee, ranged, morale, abilities, veterancy, sieges, performance.

const Api := preload("res://tests/test_units_api.gd")


func arena(offset: Vector3 = Vector3.ZERO) -> Vector3:
	# 32 m is the largest clear patch on the test map: asking for 36 silently fell back
	# to the map centre, a ford in a forest (slow ground, trees in the way)
	return find_open_ground(32.0, offset)


func hdist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func alive_count(s) -> int:
	return s.get_soldier_count() if is_instance_valid(s) and Game.is_valid_entity(s) else 0


## Runs until one side is dead/routing or `limit` seconds pass.
func fight(a, b, limit: float) -> void:
	var t := 0.0
	while t < limit:
		await simulate(1.0)
		t += 1.0
		var a_out: bool = not is_instance_valid(a) or not Game.is_valid_entity(a) or a.is_routing
		var b_out: bool = not is_instance_valid(b) or not Game.is_valid_entity(b) or b.is_routing
		if a_out or b_out:
			return


func test_melee_stronger_squad_wins() -> void:
	await start_sandbox()
	var p := arena()
	var hits := [0]
	Events.melee_hit.connect(func(_pos, _w, _blocked): hits[0] += 1)
	var attacked := []
	Events.entity_attacked.connect(func(v, _a): attacked.append(v))
	var maa = Game.units.spawn_squad(&"men_at_arms", 0, p + Vector3(-8, 0, 0), {facing = Vector3(1, 0, 0)})
	var levy = Game.units.spawn_squad(&"levy_spearmen", 1, p + Vector3(8, 0, 0), {facing = Vector3(-1, 0, 0)})
	maa.order(&"attack", {target = levy})
	levy.order(&"attack", {target = maa})
	await simulate(6.0)
	check(maa.is_in_combat() and levy.is_in_combat(), "both squads in combat")
	check(maa.get_combat_target() == levy, "combat target reported")
	await fight(maa, levy, 90.0)
	check(hits[0] > 10, "melee_hit events (%d)" % hits[0])
	check(levy in attacked and maa in attacked, "entity_attacked emitted for both")
	check(is_instance_valid(maa) and Game.is_valid_entity(maa) and not maa.is_routing, "men-at-arms still standing")
	check(not is_instance_valid(levy) or not Game.is_valid_entity(levy) or levy.is_routing, "levy destroyed or broken")
	check(Game.team(0).stats.kills > 0 and Game.team(1).stats.losses > 0, "kills / losses counted")
	check(alive_count(maa) > alive_count(levy), "winner has more men left")


func test_braced_spears_beat_cavalry() -> void:
	await start_sandbox()
	var p := arena()
	var charges := [0]
	Events.charge_impact.connect(func(_pos, _s): charges[0] += 1)
	var spears = Game.units.spawn_squad(&"levy_spearmen", 0, p + Vector3(-12, 0, 0), {facing = Vector3(1, 0, 0)})
	var horse = Game.units.spawn_squad(&"hobelars", 1, p + Vector3(16, 0, 0), {facing = Vector3(-1, 0, 0)})
	check(spears.use_ability(&"brace"), "brace")
	check(spears.is_braced(), "braced")
	horse.order(&"attack", {target = spears})
	await fight(spears, horse, 80.0)
	check(charges[0] > 0, "charge_impact emitted")
	check(is_instance_valid(spears) and Game.is_valid_entity(spears) and not spears.is_routing, "spearmen hold")
	check(not is_instance_valid(horse) or not Game.is_valid_entity(horse) or horse.is_routing, "cavalry broken on the spears")


func test_cavalry_charge_hurts_unbraced_archers() -> void:
	await start_sandbox()
	var p := arena()
	var archers = Game.units.spawn_squad(&"archers", 0, p + Vector3(-14, 0, 0), {facing = Vector3(1, 0, 0)})
	archers.ammo = 0
	var knights = Game.units.spawn_squad(&"knights", 1, p + Vector3(16, 0, 0), {facing = Vector3(-1, 0, 0)})
	check(knights.use_ability(&"charge", archers.get_center()), "charge ability")
	await fight(archers, knights, 40.0)
	check(is_instance_valid(knights) and Game.is_valid_entity(knights) and knights.get_soldier_count() >= 5, "knights barely scratched")
	check(not is_instance_valid(archers) or not Game.is_valid_entity(archers) or archers.is_routing
		or archers.get_soldier_count() <= 4, "archers ridden down")


func test_flank_and_rear_bonus() -> void:
	await start_sandbox()
	var p := arena()
	# victim faces +X; attackers stand in front (east) and behind (west)
	var victim = Game.units.spawn_squad(&"levy_spearmen", 1, p, {facing = Vector3(1, 0, 0)})
	# (far enough apart that nobody on hold stance turns to face a neighbour)
	var front = Game.units.spawn_squad(&"men_at_arms", 0, p + Vector3(17, 0, 0))
	var rear = Game.units.spawn_squad(&"men_at_arms", 0, p + Vector3(-17, 0, 0))
	var side = Game.units.spawn_squad(&"men_at_arms", 0, p + Vector3(0, 0, 17))
	for s in [victim, front, rear, side]:
		s.set_stance(&"hold")
	await simulate(0.2)
	check_eq(front._flank_vs(victim), 0, "front")
	check_eq(side._flank_vs(victim), 1, "flank")
	check_eq(rear._flank_vs(victim), 2, "rear")
	var totals := {}
	for att in [front, side, rear]:
		var sum := 0.0
		for i in 60:
			var t = victim.soldiers[0]
			t.hp = 10000.0
			att._melee_dmg = att._melee_base
			att._melee_attack(att.soldiers[0], t)
			sum += 10000.0 - t.hp
			t.hp = t.max_hp
		totals[att] = sum
	check(totals[side] > totals[front] * 1.1, "flank attacks hit harder (%.0f vs %.0f)" % [totals[side], totals[front]])
	check(totals[rear] > totals[side] * 1.05, "rear attacks hit hardest (%.0f vs %.0f)" % [totals[rear], totals[side]])
	check(victim.morale < victim.get_max_morale() or victim.is_routing, "flank attacks shake morale")


func test_ranged_consumes_ammo_and_kills() -> void:
	await start_sandbox()
	var p := arena()
	var fired := [0]
	Events.projectile_fired.connect(func(_pos, _kind, _team): fired[0] += 1)
	var archers = Game.units.spawn_squad(&"archers", 0, p + Vector3(-14, 0, 0), {facing = Vector3(1, 0, 0)})
	var target = Game.units.spawn_squad(&"levy_spearmen", 1, p + Vector3(14, 0, 0), {facing = Vector3(-1, 0, 0)})
	target.set_stance(&"hold")
	archers.order(&"attack", {target = target})
	var t := 0.0
	while t < 60.0 and Game.is_valid_entity(target) and target.get_soldier_count() > 6 and not target.is_routing:
		await simulate(1.0)
		t += 1.0
	check(fired[0] >= 10, "volleys loosed (%d arrows)" % fired[0])
	check(archers.ammo < archers.get_max_ammo(), "ammo consumed (%d/%d)" % [archers.ammo, archers.get_max_ammo()])
	check(not Game.is_valid_entity(target) or target.get_soldier_count() < 12 or target.is_routing, "arrows kill")
	check(hdist(archers.get_center(), p + Vector3(-14, 0, 0)) < 6.0, "archers shot from where they stood")
	# out of ammo: no more arrows, squad closes to melee instead
	if Game.is_valid_entity(target) and not target.is_routing:
		archers.ammo = 0
		await simulate(1.5)
		var before: int = fired[0]
		await simulate(4.0)
		check_eq(fired[0], before, "no ammo, no arrows")


func test_loose_and_shield_wall_reduce_arrow_hits() -> void:
	await start_sandbox()
	var p := arena()
	var res := {}
	var i := 0
	for form in [&"line", &"shield_wall"]:
		var sq = Game.units.spawn_squad(&"men_at_arms", 1, p + Vector3(0, 0, i * 30.0 - 15.0), {facing = Vector3(-1, 0, 0)})
		sq.set_stance(&"hold")
		sq.set_formation(form)
		res[form] = sq
		i += 1
	await simulate(5.0)
	var spec := {damage = 12.0, type = &"pierce", projectile = &"arrow", accuracy = 0.9}
	for k in 150:
		for form in res:
			Game.units.fire_projectile(res[form].get_center() + Vector3(-28, 2, 0), res[form], spec, 0, null)
		if k % 10 == 0:
			await simulate(0.2)
	await simulate(3.0)
	var line_loss: float = 1.0 - (res[&"line"].get_health_fraction() if Game.is_valid_entity(res[&"line"]) else 0.0)
	var wall_loss: float = 1.0 - (res[&"shield_wall"].get_health_fraction() if Game.is_valid_entity(res[&"shield_wall"]) else 0.0)
	check(line_loss > 0.05, "arrows hurt a line (%.2f)" % line_loss)
	check(wall_loss < line_loss * 0.75, "shield wall sheds frontal arrows (%.2f vs %.2f)" % [wall_loss, line_loss])


func test_morale_rout_and_rally() -> void:
	await start_sandbox()
	var p := arena()
	var routed := []
	var rallied := []
	Events.squad_routed.connect(func(s): routed.append(s))
	Events.squad_rallied.connect(func(s): rallied.append(s))
	var s = Game.units.spawn_squad(&"levy_spearmen", 0, p)
	var enemy = Game.units.spawn_squad(&"men_at_arms", 1, p + Vector3(10, 0, 0))
	enemy.set_stance(&"hold")
	await simulate(0.3)
	check_near(s.morale, s.get_max_morale(), 1.0, "starts at full morale")
	s.add_morale(-10.0)
	check(s.morale < s.get_max_morale() and not s.is_routing, "morale can be lowered")
	s.add_morale(-500.0)
	check(s.is_routing, "broken squad routs")
	check(s in routed, "squad_routed emitted")
	check_eq(s.get_order().type, &"rout")
	s.order(&"move", {pos = p + Vector3(10, 0, 0)})
	check_eq(s.get_order().type, &"rout", "routing squads ignore orders")
	check(not s.use_ability(&"brace"), "routing squads cannot use abilities")
	await simulate(4.0)
	check(not Game.is_valid_entity(s) or hdist(s.get_center(), enemy.get_center()) > 12.0, "routers flee from the enemy")
	enemy.destroy()
	var t := 0.0
	while Game.is_valid_entity(s) and s.is_routing and t < 25.0:
		await simulate(0.5)
		t += 0.5
	check(Game.is_valid_entity(s) and not s.is_routing, "rallies once safe")
	check(s in rallied, "squad_rallied emitted")
	check(s.is_idle(), "rallied squad awaits orders")
	check(s.morale >= 25.0, "rallied morale")
	# siege engines and lords never rout
	var ram = Game.units.spawn_squad(&"battering_ram", 0, p + Vector3(0, 0, 20))
	ram.add_morale(-500.0)
	check(not ram.is_routing, "engines do not rout")


func test_lord_rally_and_inspire() -> void:
	await start_sandbox()
	var p := arena()
	var lord = Game.units.spawn_squad(&"lord", 0, p)
	var s = Game.units.spawn_squad(&"levy_spearmen", 0, p + Vector3(10, 0, 0))
	var used := []
	Events.ability_used.connect(func(sq, id): used.append(id))
	await simulate(0.3)
	s.add_morale(-500.0)
	check(s.is_routing)
	check(lord.use_ability(&"rally"), "rally usable")
	check(not s.is_routing, "rally stops the rout")
	check(&"rally" in used, "ability_used emitted")
	check(not lord.use_ability(&"rally"), "rally on cooldown")
	check(lord.use_ability(&"inspire"), "inspire usable")
	var ab := {}
	for a in lord.get_abilities():
		ab[a.id] = a
	check(ab[&"rally"].cooldown_left > 50.0 and not ab[&"rally"].ready, "rally cooldown reported")
	check(ab[&"inspire"].active, "inspire active")
	# losing the lord shakes the army
	await simulate(1.0)
	var m: float = s.morale
	lord.destroy()
	check(s.morale < m or s.is_routing, "lord's death shocks morale")


func test_ability_cooldowns_and_tech_gating() -> void:
	await start_sandbox()
	var p := arena()
	var sp = Game.units.spawn_squad(&"levy_spearmen", 0, p)
	var ar = Game.units.spawn_squad(&"archers", 0, p + Vector3(0, 0, 12), {facing = Vector3(1, 0, 0)})
	await simulate(0.3)
	check(not sp.use_ability(&"volley"), "ability the unit does not have")
	check(sp.use_ability(&"brace"), "brace on")
	var a: Dictionary = sp.get_abilities()[0]
	check(a.active and not a.ready and a.cooldown_left > 0.0, "brace active + cooling down")
	check(not sp.use_ability(&"brace"), "cannot toggle during cooldown")
	var c: Vector3 = sp.get_center()
	await simulate(float(a.cooldown) + 0.5)
	check(sp.get_abilities()[0].ready, "ready after cooldown")
	check(sp.use_ability(&"brace"), "brace off")
	check(not sp.get_abilities()[0].active, "brace inactive")
	check(hdist(sp.get_center(), c) < 1.5, "braced squad stood still")
	# tech gate
	var fa := {}
	for x in ar.get_abilities():
		fa[x.id] = x
	check(not fa[&"fire_arrows"].ready and fa[&"fire_arrows"].reason != "", "fire arrows locked with a reason")
	check(not ar.use_ability(&"fire_arrows"), "fire arrows need pitch_arrows")
	Game.team(0).grant_tech(&"pitch_arrows")
	check(ar.use_ability(&"fire_arrows"), "fire arrows after research")
	# volley through the order interface
	var ammo: int = ar.ammo
	ar.order(&"ability", {id = &"volley", pos = ar.get_center() + Vector3(20, 0, 0)})
	await simulate(0.3)
	check(Game.units.get_projectile_count() >= 5, "volley in the air (%d)" % Game.units.get_projectile_count())
	check(ar.ammo < ammo, "volley uses ammo")
	check(ar.is_idle(), "ability order completes")
	check(not ar.use_ability(&"volley", ar.get_center() + Vector3(20, 0, 0)), "volley on cooldown")
	# shield wall toggles the formation
	var maa = Game.units.spawn_squad(&"men_at_arms", 0, p + Vector3(0, 0, -12))
	check(maa.use_ability(&"shield_wall"))
	check_eq(maa.formation, &"shield_wall", "shield wall formation")
	# tech multipliers are re-read when research completes
	var hf_hp: float = maa.soldiers[0].max_hp
	var k = Game.units.spawn_squad(&"knights", 0, p + Vector3(20, 0, -12))
	var khp: float = k.soldiers[0].max_hp
	Game.team(0).grant_tech(&"barding")
	check_near(k.soldiers[0].max_hp, khp * 1.2, 0.5, "barding raises cavalry hp")
	check_near(maa.soldiers[0].max_hp, hf_hp, 0.01, "barding leaves infantry alone")


func test_veterancy_gain() -> void:
	await start_sandbox()
	var p := arena()
	var promoted := []
	Events.squad_promoted.connect(func(s, v): promoted.append([s, v]))
	var s = Game.units.spawn_squad(&"men_at_arms", 0, p)
	check_eq(s.veterancy, 0)
	s.add_xp(100000.0)
	check_eq(s.veterancy, 1, "one level per threshold")
	check(promoted.size() == 1 and promoted[0][0] == s and promoted[0][1] == 1, "squad_promoted emitted")
	for i in 5:
		s.add_xp(100000.0)
	check_eq(s.veterancy, 3, "capped at 3")
	# earned in battle (the veteran men-at-arms leave first: standing 20 m away on defensive
	# stance they used to wander over and take the kills, which made this check flaky)
	s.destroy()
	var vet = Game.units.spawn_squad(&"knights", 0, p + Vector3(0, 0, 20), {facing = Vector3(1, 0, 0)})
	for i in 3:
		var prey = Game.units.spawn_squad(&"peasant", 1, p + Vector3(8 + i * 2, 0, 20))
		vet.order(&"attack", {target = prey}, true)
	for i in 4:
		var prey2 = Game.units.spawn_squad(&"archers", 1, p + Vector3(16, 0, 14 + i * 5), {count = 4})
		prey2.ammo = 0
		vet.order(&"attack", {target = prey2}, true)
	var t := 0.0
	while t < 60.0 and Game.is_valid_entity(vet) and vet.veterancy == 0:
		await simulate(1.0)
		t += 1.0
	check(vet.veterancy >= 1, "fighting earns a promotion")


func test_attack_building_calls_take_damage() -> void:
	await start_sandbox()
	var p := arena()
	var b := Api.FakeBuilding.new()
	Game.economy.add_child(b)
	b.global_position = p
	b.add_to_group("buildings")
	var attacked := []
	Events.entity_attacked.connect(func(v, _a): attacked.append(v))
	var maa = Game.units.spawn_squad(&"men_at_arms", 0, p + Vector3(-12, 0, 0), {facing = Vector3(1, 0, 0)})
	var ram = Game.units.spawn_squad(&"battering_ram", 0, p + Vector3(0, 0, 14), {facing = Vector3(0, 0, -1)})
	maa.order(&"attack", {target = b})
	await simulate(12.0)
	check(b.hits > 0, "infantry hit the building")
	check(b.last_source == maa, "source passed to take_damage")
	check(b in attacked, "entity_attacked for buildings")
	check(maa.get_combat_target() == b, "building reported as combat target")
	var per_hit: float = b.damage_taken / maxf(1, b.hits)
	check(per_hit < Defs.unit(&"men_at_arms").melee.damage * 0.5, "infantry use siege_mult (%.1f per hit)" % per_hit)
	var pos: PackedVector3Array = maa.get_soldier_positions()
	var inside := 0
	for q in pos:
		if absf(q.x - p.x) < 1.6 and absf(q.z - p.z) < 1.6:
			inside += 1
	check_eq(inside, 0, "nobody stands inside the footprint")
	maa.order(&"stop")
	b.hits = 0
	b.damage_taken = 0.0
	ram.order(&"attack", {target = b})
	await simulate(16.0)
	check(b.hits > 0, "ram hit the building")
	check_eq(b.last_type, &"siege", "ram deals siege damage")
	check(b.damage_taken / maxf(1, b.hits) > 60.0, "ram hits hard")
	# rams ignore soldiers
	var foe = Game.units.spawn_squad(&"peasant", 1, p + Vector3(6, 0, 14))
	ram.order(&"attack", {target = foe})
	await simulate(2.0)
	check(Game.is_valid_entity(foe) and foe.get_health_fraction() > 0.99, "rams cannot attack soldiers")
	b.queue_free()


func test_supply_effects() -> void:
	await start_sandbox()
	var p := arena()
	var s = Game.units.spawn_squad(&"men_at_arms", 0, p)
	s.set_stance(&"hold")
	await simulate(0.3)
	s.add_morale(-30.0)
	var m: float = s.morale
	# Economy owns `supply`; pin it for the duration of the check
	for i in 12:
		s.supply = 0.0
		await simulate(0.5)
	check(s.morale < m or s.is_routing, "starving squads lose heart")
	check(s.get_health_fraction() < 1.0, "starving squads weaken")
	check_eq(s.get_soldier_count(), 10, "starvation alone does not kill")


func test_performance_40_squads() -> void:
	await start_sandbox()
	var p := arena()
	var ids := [&"levy_spearmen", &"men_at_arms", &"archers", &"crossbowmen", &"knights"]
	for i in 20:
		var z := (i % 10 - 4.5) * 9.0
		var x := 14.0 + (i / 10) * 10.0
		var a = Game.units.spawn_squad(ids[i % ids.size()], 0, p + Vector3(-x, 0, z), {facing = Vector3(1, 0, 0)})
		var b = Game.units.spawn_squad(ids[(i + 2) % ids.size()], 1, p + Vector3(x, 0, z), {facing = Vector3(-1, 0, 0)})
		a.order(&"attack_move", {pos = p + Vector3(30, 0, z)})
		b.order(&"attack_move", {pos = p + Vector3(-30, 0, z)})
	var soldiers: int = Game.units.get_soldier_count()
	check(soldiers >= 350, "plenty of soldiers (%d)" % soldiers)
	var t0 := Time.get_ticks_msec()
	await simulate(10.0)
	var ms := Time.get_ticks_msec() - t0
	print("      perf: 40 squads / %d soldiers, 10 s simulated in %d ms (%.1f ms per tick)" % [soldiers, ms, ms / 300.0])
	check(ms < 15000, "10 simulated seconds took %d ms" % ms)
	check(Game.team(0).stats.kills + Game.team(1).stats.kills > 0, "the battle was joined")
