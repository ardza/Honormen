extends "res://tests/test_case.gd"
## VFX: every API entry point and every Events-driven effect runs in a match,
## pools and caps hold, and nothing breaks when things are freed mid-effect.

const KINDS: Array[StringName] = [&"dust", &"blood", &"sparks", &"splinters", &"rubble", &"smoke_puff",
	&"embers", &"heal", &"rally"]


func _pos() -> Vector3:
	return Game.world.map_data.start_positions[0]


func test_vfx_is_published() -> void:
	await start_match()
	check(Game.vfx != null, "Game.vfx set")
	check(Game.vfx is VFXManager, "is a VFXManager")
	for m in ["spawn", "attach_fire", "detach_fire", "attach_smoke", "ping"]:
		check(Game.vfx.has_method(m), "has %s()" % m)


func test_every_spawn_kind() -> void:
	await start_match()
	var vfx = Game.vfx
	var before: int = vfx.get_stats().spawned
	for k in KINDS:
		check(vfx.KINDS.has(k), "documented kind %s exists" % k)
		vfx.spawn(k, _pos())
		vfx.spawn(k, _pos() + Vector3(3, 1, 0), 2.5, Vector3(1, 0.2, 0))
		await get_tree().process_frame
	for k in vfx.KINDS:
		vfx.spawn(k, _pos() + Vector3(0, 0, 5), 0.5, Vector3.ZERO)      # zero dir is tolerated
	check(vfx.get_stats().spawned - before >= KINDS.size() * 2, "spawns registered")
	vfx.spawn(&"not_a_kind", _pos())
	vfx.spawn(&"", _pos(), -5.0)
	vfx.spawn_tinted(&"rally", _pos(), Color.RED, 100.0)
	vfx.add_decal(&"not_a_decal", _pos(), 2.0)
	check(vfx.get_stats().emitters > 0, "emitters are live")
	await simulate(0.3)


func test_spawn_caps_under_flood() -> void:
	await start_match()
	var vfx = Game.vfx
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var kinds: Array = vfx.KINDS.keys()
	var nodes_before: int = vfx.get_child_count()
	for frame in 20:
		for i in 300:                 # a 600-soldier melee worth of requests
			vfx.spawn(kinds[rng.randi() % kinds.size()], _pos() + Vector3(rng.randf_range(-30, 30), 0, rng.randf_range(-30, 30)))
			Events.melee_hit.emit(_pos() + Vector3(rng.randf_range(-30, 30), 1, rng.randf_range(-30, 30)), &"slash", i % 3 == 0)
		for i in 40:
			vfx.ping(_pos() + Vector3(i, 0, 0), Color.GREEN, 2.0)
			vfx.add_decal(&"scorch", _pos() + Vector3(i, 0, 3), 2.0)
		await get_tree().process_frame
	var s: Dictionary = vfx.get_stats()
	var pool_total := 0
	for k in vfx.KINDS:
		pool_total += int(vfx.KINDS[k].pool)
	check(s.emitters <= pool_total, "emitters %d within pools %d" % [s.emitters, pool_total])
	check(s.rings <= vfx.MAX_RINGS, "rings capped (%d)" % s.rings)
	check(s.decals <= vfx.MAX_DECALS, "decals capped (%d)" % s.decals)
	check(s.throttled > 0, "the flood was throttled")
	check(vfx.get_live_effect_count() <= vfx.get_effect_cap(), "live effects within the cap")
	check_eq(vfx.get_child_count(), nodes_before, "no nodes were created by one-shots (everything pooled)")


func test_attach_and_detach_fire() -> void:
	await start_match()
	var vfx = Game.vfx
	var holder := Node3D.new()
	_match.add_child(holder)
	holder.global_position = _pos() + Vector3(10, 0, 0)
	var h: Node3D = vfx.attach_fire(holder, 1.5, Vector3(0, 2, 0))
	check(h != null, "handle returned")
	check_eq(h.get_parent(), holder, "handle is parented to the burning node")
	check_near(h.position.y, 2.0, 0.001, "offset applied")
	check_eq(vfx.get_stats().fires, 1, "one fire tracked")
	await simulate(0.5)
	check(vfx.get_stats().lights >= 1, "nearest fire got a light")
	holder.global_position += Vector3(5, 0, 0)
	check_near(h.global_position.x, holder.global_position.x, 0.001, "follows its node")
	vfx.detach_fire(h)
	check(h.dying, "smouldering")
	vfx.detach_fire(h)                       # twice is fine
	await simulate(8.0)
	check(not is_instance_valid(h), "handle freed itself after the fade")
	check_eq(vfx.get_stats().fires, 0, "no fires left")
	vfx.detach_fire(h)                       # freed handle
	vfx.detach_fire(null)
	check(vfx.attach_fire(null) == null, "null node -> null handle")
	holder.queue_free()


func test_fire_parent_freed_first() -> void:
	await start_match()
	var vfx = Game.vfx
	var handles: Array = []
	var holders: Array = []
	for i in 5:
		var holder := Node3D.new()
		_match.add_child(holder)
		holder.global_position = _pos() + Vector3(i * 4, 0, 8)
		holders.append(holder)
		handles.append(vfx.attach_fire(holder, 1.0))
	var smoke: Node3D = vfx.attach_smoke(holders[0], Vector3(0, 3, 0), 1.0)
	check(smoke != null, "attach_smoke returns a handle")
	await simulate(0.5)
	check_eq(vfx.get_stats().fires, 5)
	for holder in holders:
		holder.queue_free()
	await simulate(0.5)
	for h in handles:
		check(not is_instance_valid(h), "handle went with its parent")
		vfx.detach_fire(h)
	vfx.detach_fire(smoke)
	check_eq(vfx.get_stats().fires, 0, "freed fires pruned")
	check_eq(vfx.get_stats().smokes, 0, "freed smoke pruned")
	check_eq(vfx.get_stats().lights, 0, "lights released")
	var freed := Node3D.new()
	freed.free()
	await simulate(0.2)


func test_fire_caps() -> void:
	await start_match()
	var vfx = Game.vfx
	var holder := Node3D.new()
	_match.add_child(holder)
	holder.global_position = _pos()
	var made := 0
	var lite := 0
	for i in vfx.MAX_FIRE_HANDLES + 40:
		var h = vfx.attach_fire(holder, 1.0, Vector3(i * 4.0, 0, 0))
		if h != null:
			made += 1
			if h.lite:
				lite += 1
	check_eq(made, vfx.MAX_FIRE_HANDLES, "hard cap on fire handles")
	check_eq(made - lite, vfx.MAX_FIRES, "only MAX_FIRES get the full smoke/ember treatment")
	await simulate(0.5)
	check(vfx.get_stats().lights <= vfx.MAX_FIRE_LIGHTS, "light cap")
	check(vfx.get_stats().lights >= 1)
	for i in vfx.MAX_SMOKES + 10:
		vfx.attach_smoke(holder, Vector3(0, 3, i))
	check_eq(vfx.get_stats().smokes, vfx.MAX_SMOKES, "smoke column cap")
	holder.queue_free()
	await simulate(0.3)


func test_ping_and_rings() -> void:
	await start_match()
	var vfx = Game.vfx
	Game.world.update_fog_now()          # the keep's sight, without waiting for the first fog tick
	check(Game.world.is_visible_to(Game.player_team, _pos()), "home is in sight")
	vfx.ping(_pos())
	vfx.ping(_pos() + Vector3(4, 0, 0), Color.RED, 3.0)
	vfx.ring(_pos(), Color.GOLD, 20.0, 1.0)
	check_eq(vfx.get_stats().rings, 3, "three rings live")
	await simulate(1.5)
	check_eq(vfx.get_stats().rings, 0, "rings expire")
	# Under the fog: world effects are hidden, the player's own order pings are not.
	var dark: Vector3 = _pos() + Vector3(26, 0, 26)
	for off in [Vector3(26, 0, 26), Vector3(-26, 0, 26), Vector3(26, 0, -26), Vector3(-26, 0, -26)]:
		var q: Vector3 = Game.world.clamp_to_map(_pos() + off * 1.6, 2.0)
		if not Game.world.is_visible_to(Game.player_team, q):
			dark = q
			break
	check(not Game.world.is_visible_to(Game.player_team, dark), "found fogged ground near home")
	vfx.ring(dark, Color.GOLD, 5.0, 0.5)
	check_eq(vfx.get_stats().rings, 0, "rings stay hidden in the fog")
	vfx.ping(dark, Color.GREEN, 2.0)
	check_eq(vfx.get_stats().rings, 1, "order pings show in the fog")
	await simulate(1.0)
	check_eq(vfx.get_stats().rings, 0, "ping expires")
	vfx.add_decal(&"scorch", _pos(), 2.0, 1.0)
	vfx.add_decal(&"crater", _pos(), 2.0, 1.0)
	vfx.add_decal(&"trample", _pos(), 2.0, 1.0)
	check_eq(vfx.get_stats().decals, 3, "three decals")
	await simulate(1.6)
	check_eq(vfx.get_stats().decals, 0, "decals fade out")


func test_events_driven_effects() -> void:
	await start_match()
	await simulate(0.6)
	var vfx = Game.vfx
	var p := _pos()
	var keep = Game.economy.get_keep(0)
	var squad = Game.units.get_squads(0)[0]
	var s0: Dictionary = vfx.get_stats()
	for w in [&"slash", &"pierce", &"blunt", &"siege", &""]:
		Events.melee_hit.emit(p + Vector3(randf() * 20, 1, randf() * 20), w, false)
		Events.melee_hit.emit(p + Vector3(randf() * 20, 1, randf() * 20), w, true)
	for kind in [&"arrow", &"bolt", &"boulder", &"fire_pot", &"mystery"]:
		Events.projectile_impact.emit(p + Vector3(randf() * 20, 0, -10), kind, true)
		Events.projectile_impact.emit(p + Vector3(randf() * 20, 0, -14), kind, false)
	await get_tree().process_frame
	Events.charge_impact.emit(p + Vector3(8, 0, 8), 1.4)
	Events.soldier_killed.emit(squad, p + Vector3(5, 0, 5), null)
	Events.squad_routed.emit(squad)
	Events.squad_rallied.emit(squad)
	Events.squad_promoted.emit(squad, 1)
	await get_tree().process_frame
	for a in [&"rally", &"inspire", &"charge", &"brace", &"volley", &"nope"]:
		Events.ability_used.emit(squad, a)
	Events.ability_used.emit(null, &"rally")
	Events.building_placed.emit(keep)
	Events.building_completed.emit(keep)
	Events.building_damaged.emit(keep, 40.0)
	Events.building_damaged.emit(null, 1.0)
	await get_tree().process_frame
	Events.structure_collapsed.emit(p + Vector3(-10, 0, 0), 6.0)
	Events.tree_felled.emit(p + Vector3(-14, 0, 4))
	for k in [&"under_attack", &"supply_low", &"building_complete", &"unit_trained", &"research_done", &"cant_place", &"info", &"not_enough"]:
		Events.alert.emit(k, "t", p + Vector3(0, 0, 12))
	Events.alert.emit(&"under_attack", "no position", Vector3.ZERO)
	Events.match_ended.emit(Game.player_team, "test")
	await simulate(0.4)
	var s1: Dictionary = vfx.get_stats()
	check(s1.spawned - s0.spawned >= 20, "events produced particle effects (%d)" % (s1.spawned - s0.spawned))
	check(s1.decals >= 3, "impacts left decals (%d)" % s1.decals)
	check(s1.ground_fires >= 1, "fire pot left a lingering ground fire")
	check(vfx.get_live_effect_count() <= vfx.get_effect_cap())
	await simulate(7.0)
	check_eq(vfx.get_stats().ground_fires, 0, "fire pot fire burned out")


func test_generic_ground_fires_avoid_doubling() -> void:
	await start_match()
	var vfx = Game.vfx
	var p := _pos() + Vector3(0, 0, 20)
	# plain burning patch
	Events.fire_started.emit(p)
	Events.fire_started.emit(p + Vector3(1, 0, 0))        # same spot: no second fire
	await simulate(0.8)
	check_eq(vfx.get_stats().ground_fires, 1, "one generic ground fire")
	Events.fire_extinguished.emit(p)
	await simulate(8.0)
	check_eq(vfx.get_stats().ground_fires, 0, "extinguished")
	# a building fire: event + handle for the same place, in both orders
	var holder := Node3D.new()
	_match.add_child(holder)
	holder.global_position = p + Vector3(30, 0, 0)
	Events.fire_started.emit(holder.global_position)
	var h1 = vfx.attach_fire(holder, 1.0)
	await simulate(0.8)
	check_eq(vfx.get_stats().ground_fires, 0, "handle wins when attached right after the event")
	var holder2 := Node3D.new()
	_match.add_child(holder2)
	holder2.global_position = p + Vector3(60, 0, 0)
	var h2 = vfx.attach_fire(holder2, 1.0)
	Events.fire_started.emit(holder2.global_position)
	await simulate(0.8)
	check_eq(vfx.get_stats().ground_fires, 0, "no generic fire next to an attached one")
	check_eq(vfx.get_stats().fires, 2, "just the two handles")
	# a ground fire that was already burning is replaced by a later handle
	var q := p + Vector3(90, 0, 0)
	Events.fire_started.emit(q)
	await simulate(0.8)
	check_eq(vfx.get_stats().ground_fires, 1)
	var holder3 := Node3D.new()
	_match.add_child(holder3)
	holder3.global_position = q
	vfx.attach_fire(holder3, 1.0)
	await simulate(8.0)
	check_eq(vfx.get_stats().ground_fires, 0, "ground fire handed over to the attached fire")
	# cap
	for i in vfx.MAX_GROUND_FIRES * 3:
		Events.fire_started.emit(p + Vector3(i * 6.0, 0, 40))
		if i % 8 == 0:
			await simulate(0.4)
	await simulate(0.8)
	check(vfx.get_stats().ground_fires <= vfx.MAX_GROUND_FIRES, "ground fire cap")
	vfx.detach_fire(h1)
	vfx.detach_fire(h2)


func test_free_match_mid_effects() -> void:
	await start_match()
	var vfx = Game.vfx
	var p := _pos()
	var keep = Game.economy.get_keep(0)
	for k in vfx.KINDS:
		vfx.spawn(k, p)
	var h = vfx.attach_fire(keep, 2.0, Vector3(0, 3, 0))
	var sm = vfx.attach_smoke(keep, Vector3(0, 5, 0))
	Events.fire_started.emit(p + Vector3(15, 0, 0))
	Events.projectile_impact.emit(p, &"fire_pot", true)
	Events.structure_collapsed.emit(p, 8.0)
	vfx.ping(p, Color.WHITE, 2.0)
	await simulate(0.3)
	# tear the whole match down with everything still burning
	await cleanup()
	check(not is_instance_valid(vfx), "vfx freed with the match")
	check(not is_instance_valid(h) and not is_instance_valid(sm), "handles freed with the match")
	check(Game.vfx == null)
	# late events with no VFX manager around must be harmless
	Events.melee_hit.emit(p, &"slash", false)
	Events.projectile_impact.emit(p, &"boulder", true)
	Events.fire_started.emit(p)
	Events.structure_collapsed.emit(p, 5.0)
	await get_tree().process_frame
	# and a new match starts clean
	await start_match()
	check(Game.vfx != null and Game.vfx != vfx)
	check_eq(Game.vfx.get_stats().fires, 0)
	Game.vfx.spawn(&"dust", p)
	await simulate(0.2)
