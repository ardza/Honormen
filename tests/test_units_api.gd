extends "res://tests/test_case.gd"
## Units subsystem: spawn / entity contract, queries, damage entry points, projectiles.

class FakeBuilding extends Node3D:
	var entity_kind: StringName = &"building"
	var def_id: StringName = &"barracks"
	var def: Dictionary = {name = "Fake", size = Vector2i(2, 2)}
	var team: int = 1
	var rot_steps: int = 0
	var is_constructed := true
	var damage_taken := 0.0
	var hits := 0
	var last_type: StringName = &""
	var last_source = null
	var ignited := 0
	var garrison: Array = []
	var accept_garrison := true
	func is_alive() -> bool:
		return true
	func get_center() -> Vector3:
		return global_position
	func get_radius() -> float:
		return 2.0
	func get_display_name() -> String:
		return "Fake"
	func get_health_fraction() -> float:
		return 1.0
	func take_damage(amount: float, dmg_type: StringName, source = null, _hit_pos = null) -> void:
		damage_taken += amount
		hits += 1
		last_type = dmg_type
		last_source = source
	func get_approach_point(from: Vector3) -> Vector3:
		var d := from - global_position
		d.y = 0
		if d.length() < 0.1:
			d = Vector3(1, 0, 0)
		return Game.world.snap_to_ground(global_position + d.normalized() * 3.2)
	func ignite(_intensity: float = 1.0) -> void:
		ignited += 1
	func garrison_squad(squad) -> bool:
		if not accept_garrison:
			return false
		garrison.append(squad)
		squad.set_garrisoned(self)
		return true


## An open spot far from both keeps.
func arena(offset: Vector3 = Vector3.ZERO) -> Vector3:
	var w = Game.world
	return find_open_ground(36.0, offset)


func test_spawn_contract_every_unit() -> void:
	await start_sandbox()
	var spawned := []
	Events.squad_spawned.connect(func(s): spawned.append(s))
	var i := 0
	for id in Defs.units:
		var d: Dictionary = Defs.units[id]
		var pos := arena(Vector3((i % 4) * 12 - 18, 0, (i / 4) * 12 - 12))
		i += 1
		var s = Game.units.spawn_squad(id, 0, pos)
		check(s != null, "%s spawns" % id)
		if s == null:
			continue
		check(s in spawned, "%s emits squad_spawned" % id)
		check_eq(s.entity_kind, &"squad", "%s entity_kind" % id)
		check_eq(s.def_id, id, "def_id")
		check_eq(s.team, 0, "team")
		check(s.is_alive(), "%s alive" % id)
		check_eq(s.get_soldier_count(), int(d.count), "%s soldier count" % id)
		check_eq(s.get_max_soldiers(), int(d.count), "%s max soldiers" % id)
		check_eq(s.get_soldier_positions().size(), int(d.count), "%s positions" % id)
		check_near(s.get_health_fraction(), 1.0, 0.001, "%s health" % id)
		check_eq(s.get_display_name(), d.name, "name")
		check(s.get_radius() >= 1.0, "%s radius" % id)
		check(s.get_center().distance_to(pos) < 6.0, "%s centre near spawn" % id)
		check(absf(s.get_facing().length() - 1.0) < 0.01, "%s facing is unit length" % id)
		check(s.is_in_group("squads") and s.is_in_group("selectable") and s.is_in_group("team_0"), "%s groups" % id)
		check_eq(s.formation, d.formations[0], "%s default formation" % id)
		check_eq(s.get_max_ammo(), int(d.get("ranged", {}).get("ammo", 0)), "%s max ammo" % id)
		check_eq(s.ammo, s.get_max_ammo(), "%s starts with full ammo" % id)
		check(s.morale > 0.0 and s.morale <= 100.0, "%s morale range" % id)
		check(s.is_idle(), "%s idle" % id)
		check(not s.is_in_combat() and s.get_combat_target() == null, "%s not in combat" % id)
		check(s.is_visible_to_player(), "%s visible" % id)
		var ab: Array = s.get_abilities()
		check_eq(ab.size(), d.abilities.size(), "%s ability count" % id)
		for a in ab:
			for key in ["id", "name", "desc", "icon", "target", "cooldown", "cooldown_left", "ready", "active", "reason"]:
				check(a.has(key), "%s ability %s has %s" % [id, a.get("id"), key])
	check(Game.units.get_squads(0).size() >= Defs.units.size(), "get_squads")
	check_eq(Game.units.get_squads_of(0, &"knights").size(), 1, "get_squads_of")
	await simulate(0.5)


func test_spawn_options() -> void:
	await start_sandbox()
	var p := arena()
	var s = Game.units.spawn_squad(&"levy_spearmen", 0, p, {count = 5, veterancy = 2, facing = Vector3(1, 0, 0)})
	check_eq(s.get_soldier_count(), 5, "count override")
	check_eq(s.veterancy, 2, "veterancy option")
	check(s.get_facing().dot(Vector3(1, 0, 0)) > 0.95, "facing option")
	var r = Game.units.spawn_squad(&"levy_spearmen", 0, p + Vector3(0, 0, 12), {rally = p + Vector3(10, 0, 12)})
	check_eq(r.get_order().type, &"move", "rally option issues a move")
	Game.team(0).grant_tech(&"drill")
	Game.team(0).grant_tech(&"veteran_sergeants")
	var v = Game.units.spawn_squad(&"men_at_arms", 0, p + Vector3(0, 0, -12))
	check_eq(v.veterancy, 1, "start_veterancy tech")
	check(v.get_max_morale() > Defs.unit(&"men_at_arms").morale, "drill + veterancy raise max morale")


func test_destroy_signal_and_queries() -> void:
	await start_sandbox()
	var p := arena()
	var a = Game.units.spawn_squad(&"men_at_arms", 0, p)
	var b = Game.units.spawn_squad(&"levy_spearmen", 1, p + Vector3(30, 0, 0))
	await simulate(0.2)
	check(a in Game.units.query_squads(p, 5.0), "query_squads finds a")
	check(not (b in Game.units.query_squads(p, 5.0)), "query_squads radius")
	check(b in Game.units.query_enemies(p, 40.0, 0), "query_enemies finds b")
	check(not (a in Game.units.query_enemies(p, 40.0, 0)), "query_enemies excludes own team")
	check(Game.units.query_squads(p, 5.0, 1).is_empty(), "query_squads team filter")
	var strength: float = Game.units.get_army_strength(1, p + Vector3(30, 0, 0), 10.0)
	check(strength > 0.0, "army strength > 0")
	check_near(Game.units.get_army_strength(1, p + Vector3(-60, 0, 0), 5.0), 0.0, 0.001, "army strength radius")
	check(Game.units.get_army_strength(0, p, 10.0) > strength, "men-at-arms outvalue levies")
	var destroyed := []
	Events.squad_destroyed.connect(func(s): destroyed.append(s))
	b.destroy()
	check(b in destroyed, "squad_destroyed emitted")
	check(not b.is_alive(), "destroyed squad not alive")
	check(not (b in Game.units.get_squads(1)), "destroyed squad not listed")
	check(not Game.is_valid_entity(b), "destroyed squad invalid entity")
	await simulate(0.2)
	check(Game.units.query_enemies(p, 40.0, 0).is_empty(), "no enemies left nearby")


func test_take_damage_heal_and_losses() -> void:
	await start_sandbox()
	var p := arena()
	var s = Game.units.spawn_squad(&"levy_spearmen", 0, p)
	await simulate(0.2)
	var killed := []
	Events.soldier_killed.connect(func(sq, _pos, _killer): killed.append(sq))
	var losses0: int = Game.team(0).stats.losses
	s.take_damage(20.0, &"slash", null, s.get_center())
	check(s.get_health_fraction() < 1.0, "damage lowers health")
	check_eq(s.get_soldier_count(), 12, "small hit kills no one")
	var hf: float = s.get_health_fraction()
	s.heal(1000.0)
	check_near(s.get_health_fraction(), 1.0, 0.001, "heal restores")
	check(hf < 1.0)
	s.take_damage(400.0, &"siege", null, s.get_center())
	check(s.get_soldier_count() < 12, "big hit kills soldiers")
	check(killed.size() >= 1, "soldier_killed emitted")
	check(Game.team(0).stats.losses > losses0, "losses counted")
	var n: int = s.get_soldier_count()
	s.heal(100000.0)
	check_eq(s.get_soldier_count(), n, "heal does not revive")
	check(s.get_health_fraction() < 1.0, "health fraction counts the dead")
	var destroyed := []
	Events.squad_destroyed.connect(func(sq): destroyed.append(sq))
	for i in 40:
		if s.is_alive():
			s.take_damage(500.0, &"siege", null, null)
	check(not s.is_alive(), "squad dies when the last soldier falls")
	check(s in destroyed, "squad_destroyed on last death")


func test_area_damage_and_filter() -> void:
	await start_sandbox()
	var p := arena()
	var a = Game.units.spawn_squad(&"levy_spearmen", 0, p)
	var b = Game.units.spawn_squad(&"levy_spearmen", 1, p + Vector3(0, 0, 14))
	a.set_stance(&"hold")
	b.set_stance(&"hold")
	await simulate(0.3)
	Game.units.apply_area_damage(b.get_center(), 5.0, 30.0, &"blunt", null, 1)
	check_near(b.get_health_fraction(), 1.0, 0.001, "team_filter protects own team")
	Game.units.apply_area_damage(b.get_center(), 5.0, 30.0, &"blunt", null, 0)
	check(b.get_health_fraction() < 1.0, "enemies of team_filter are hurt")
	check_near(a.get_health_fraction(), 1.0, 0.001, "out of radius untouched")
	Game.units.apply_area_damage(a.get_center(), 5.0, 30.0, &"blunt", null, -1)
	check(a.get_health_fraction() < 1.0, "-1 = friendly fire")


func test_projectiles_hit_and_emit() -> void:
	await start_sandbox()
	var p := arena()
	var victim = Game.units.spawn_squad(&"levy_spearmen", 1, p)
	victim.set_stance(&"hold")
	await simulate(0.3)
	var fired := [0]
	var impacts := [0]
	Events.projectile_fired.connect(func(_pos, _kind, _team): fired[0] += 1)
	Events.projectile_impact.connect(func(_pos, _kind, _hit): impacts[0] += 1)
	var spec := {damage = 30.0, type = &"pierce", projectile = &"arrow", accuracy = 1.0}
	for i in 30:
		Game.units.fire_projectile(p + Vector3(-25, 6, 0), victim, spec, 0, null)
	check_eq(fired[0], 30, "projectile_fired per shot")
	check(Game.units.get_projectile_count() > 0, "projectiles in flight")
	await simulate(3.0)
	check_eq(impacts[0], 30, "projectile_impact per shot")
	check_eq(Game.units.get_projectile_count(), 0, "all landed")
	check(victim.get_health_fraction() < 0.9, "tower-style fire hurts the squad (%.2f)" % victim.get_health_fraction())
	# boulder at a point: splash
	# boulder at a point: splash, friend or foe
	var packed = Game.units.spawn_squad(&"levy_spearmen", 1, p + Vector3(0, 0, 30))
	packed.set_stance(&"hold")
	await simulate(0.3)
	Game.units.fire_projectile(p + Vector3(-30, 3, 30), packed.get_center(),
		{damage = 200.0, type = &"siege", projectile = &"boulder", accuracy = 1.0, splash = 4.5}, 0, null)
	await simulate(3.0)
	check(not Game.is_valid_entity(packed) or packed.get_soldier_count() < 12, "boulder splash kills")


func test_projectile_damages_building() -> void:
	await start_sandbox()
	var p := arena()
	# A real building: splash and stray missiles find buildings through Economy.query_buildings.
	var b = Game.economy.place_building(&"barracks", 1, p, 0, true)
	check(Game.is_valid_entity(b), "barracks placed")
	var attacked := []
	Events.entity_attacked.connect(func(v, _a): attacked.append(v))
	var c: Vector3 = b.get_center()
	var boulder := {damage = 100.0, type = &"siege", projectile = &"boulder", accuracy = 1.0, splash = 3.0, siege_mult = 1.0}
	Game.units.fire_projectile(c + Vector3(-30, 3, 0), b, boulder, 0, null)
	await simulate(4.0)
	var after_boulder: float = b.get_health_fraction()
	check(after_boulder < 1.0, "projectile damages the building")
	check(b in attacked, "entity_attacked for the building")
	# single-target missiles aimed at the building land on it too
	var bolt := {damage = 60.0, type = &"siege", projectile = &"bolt", accuracy = 1.0, siege_mult = 1.0}
	for i in 5:
		Game.units.fire_projectile(c + Vector3(-30, 3, 0), b, bolt, 0, null)
	await simulate(3.0)
	check(b.get_health_fraction() < after_boulder, "aimed missiles damage the building")
	# the owner's own stray arrows do not
	var hp: float = b.hp
	Game.units.fire_projectile(c + Vector3(-30, 3, 0), c, bolt, 1, null)
	await simulate(3.0)
	check_near(b.hp, hp, 0.01, "no friendly fire from single missiles")
	# fire missiles set flammable buildings alight
	var pot := {damage = 20.0, type = &"fire", projectile = &"fire_pot", accuracy = 1.0, splash = 3.0, siege_mult = 1.0, fire = true}
	Game.units.fire_projectile(c + Vector3(-30, 3, 0), b, pot, 0, null)
	await simulate(4.0)
	check(not Game.is_valid_entity(b) or b.is_burning(), "fire missiles ignite the building")


func test_garrison_and_resupply() -> void:
	await start_sandbox()
	var p := arena()
	var b := FakeBuilding.new()
	b.team = 0
	Game.economy.add_child(b)
	b.global_position = p
	var s = Game.units.spawn_squad(&"archers", 0, p + Vector3(12, 0, 0))
	s.ammo = 3
	check_eq(s.ammo, 3, "ammo writable")
	s.supply = 0.2
	s.resupply(5, 0.5)
	check_eq(s.ammo, 8, "resupply adds ammo")
	check_near(s.supply, 0.7, 0.001, "resupply adds supply")
	s.resupply(1000, 5.0)
	check_eq(s.ammo, s.get_max_ammo(), "ammo capped")
	check_near(s.supply, 1.0, 0.001, "supply capped")
	s.order(&"garrison", {building = b})
	await simulate(10.0)
	check(s in b.garrison, "garrison_squad called on arrival")
	check(s.is_garrisoned(), "squad garrisoned")
	check(not s.is_visible_to_player(), "garrisoned squad hidden")
	check(not (s in Game.units.query_squads(p, 30.0)), "garrisoned squad not targetable via queries")
	check(s in Game.units.get_squads(0), "garrisoned squad still counted")
	s.set_garrisoned(null)
	check(not s.is_garrisoned(), "released")
	await simulate(0.3)
	check(s in Game.units.query_squads(p, 12.0), "released near the building")
	check(s.get_center().distance_to(p) > 1.5, "released outside the footprint")
	# refused garrison ends the order
	b.accept_garrison = false
	s.order(&"garrison", {building = b})
	await simulate(4.0)
	check(not s.is_garrisoned() and s.is_idle(), "refused garrison -> idle")
	b.queue_free()
