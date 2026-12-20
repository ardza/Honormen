extends "res://tests/test_case.gd"
## Playback: API robustness, voice limiting, buses + settings, Events mapping,
## combat intensity and the music state machine. None of this relies on what
## the stub gameplay systems do; the tests emit Events themselves.

const Lib := preload("res://src/audio/sfx_library.gd")

var _saved: Dictionary = {}


## Voice gating runs on the wall clock (audio is real time), not on simulated frames.
func _wait_real(seconds: float) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame


func _save_settings() -> void:
	for k in ["master_volume", "music_volume", "sfx_volume"]:
		_saved[k] = InputHub.get_setting(k, null)


func _restore_settings() -> void:
	for k in _saved:
		if _saved[k] == null:
			InputHub.settings.erase(k)
		else:
			InputHub.settings[k] = _saved[k]
	Audio.apply_volumes()


func test_unknown_ids_and_null_positions() -> void:
	Audio.play(&"definitely_not_a_sound", Vector3.ZERO)
	Audio.play(&"definitely_not_a_sound")
	Audio.play_ui(&"definitely_not_a_sound")
	Audio.play(&"", null, -3.0)
	Audio.play(&"sword_clash")                 # null position -> non-positional
	Audio.play(&"sword_clash", null, -6.0)
	Audio.play(&"select", Vector3(1, 2, 3))    # UI sound with a position is fine too
	Audio.play_ui(&"select")
	Audio.play_ui(&"sword_clash")
	Audio.play(&"hammer", Vector3(40, 0, 40), 0.0)
	check(Audio.get_stream(&"definitely_not_a_sound") == null, "unknown stream is null")
	check(not Audio.has_sound(&"definitely_not_a_sound"))
	check(Audio.get_variation_count(&"definitely_not_a_sound") == 0)
	await get_tree().process_frame


func test_voice_limiting_under_burst() -> void:
	# make sure every stream exists so nothing is dropped as "not ready"
	var ids: Array = Audio.get_sound_ids()
	for id in ids:
		for v in Audio.get_variation_count(id):
			Audio.get_stream(id, v)
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var before: int = Audio.stats.played
	for i in 500:
		var id: StringName = ids[rng.randi() % ids.size()]
		Audio.play(id, Vector3(rng.randf_range(0, 200), 0, rng.randf_range(0, 200)))
	check(Audio.get_active_voice_count() <= Audio.MAX_SFX_VOICES + Audio.MAX_FLAT_VOICES, "global voice cap")
	var positional: int = Audio.get_active_voice_count(&"", true)
	for id in ids:
		var c: int = Audio.get_active_voice_count(id, true)
		check(c <= int(Lib.DEFS[id].cap), "%s: %d voices over its cap %d" % [id, c, Lib.DEFS[id].cap])
	check(positional <= Audio.MAX_SFX_VOICES, "at most %d positional voices, got %d" % [Audio.MAX_SFX_VOICES, positional])
	var played: int = Audio.stats.played - before
	check(played > 0 and played <= Audio.MAX_SFX_VOICES + ids.size(), "burst of 500 collapsed to %d plays" % played)
	# hammering one id only ever yields its cap
	await _wait_real(0.3)
	for i in 500:
		Audio.play(&"sword_clash", Vector3(40, 0, 40))
		Audio.play_ui(&"move")
	check(Audio.get_active_voice_count(&"sword_clash") <= int(Lib.DEFS[&"sword_clash"].cap), "sword_clash cap")
	check(Audio.get_active_voice_count(&"move") <= int(Lib.DEFS[&"move"].cap), "move cap")
	await get_tree().process_frame


func test_priority_steals_low_priority_voice() -> void:
	for v in Audio.get_variation_count(&"collapse"):
		Audio.get_stream(&"collapse", v)
	await _wait_real(0.35)
	# fill the pool with long-ish low priority sounds, spaced past their retrigger gaps
	var fillers: Array[StringName] = [&"march", &"hooves", &"tree_fall", &"gate", &"rout", &"boulder_launch",
		&"fire_loop", &"horse_whinny", &"charge_horn", &"rally_horn", &"build_complete", &"arrow_volley"]
	for f in fillers:
		for v in Audio.get_variation_count(f):
			Audio.get_stream(f, v)
	var guard := 0
	while Audio.get_active_voice_count() - _flat_count() < Audio.MAX_SFX_VOICES and guard < 40:
		for f in fillers:
			Audio.play(f, Vector3(40, 0, 40))
		await _wait_real(0.26)
		guard += 1
	var stolen_before: int = Audio.stats.stolen
	Audio.play(&"collapse", Vector3(40, 0, 40))
	if Audio.get_active_voice_count() - _flat_count() >= Audio.MAX_SFX_VOICES:
		check(Audio.get_active_voice_count(&"collapse") >= 1, "high priority sound got a voice in a full pool")
		check(Audio.stats.stolen >= stolen_before, "steal counter")
	check(Audio.get_active_voice_count() <= Audio.MAX_SFX_VOICES + Audio.MAX_FLAT_VOICES, "cap after steal")


func _flat_count() -> int:
	var c := 0
	for id in Audio.get_sound_ids():
		if Lib.DEFS[id].get("ui", false):
			c += Audio.get_active_voice_count(id)
	return c


func test_buses_exist_and_follow_settings() -> void:
	for b in [&"Master", &"Music", &"SFX", &"UI", &"Ambience"]:
		check(AudioServer.get_bus_index(b) >= 0, "bus %s missing" % b)
	for b in [&"Music", &"SFX", &"UI", &"Ambience"]:
		check_eq(AudioServer.get_bus_send(AudioServer.get_bus_index(b)), &"Master", "%s send" % b)
	_save_settings()
	InputHub.set_setting("master_volume", 0.5)     # emits Events.settings_changed
	InputHub.set_setting("music_volume", 0.25)
	InputHub.set_setting("sfx_volume", 1.0)
	check_near(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(&"Master")), linear_to_db(0.5), 0.05, "master dB")
	check_near(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(&"Music")), linear_to_db(0.25), 0.05, "music dB")
	check_near(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(&"SFX")), 0.0, 0.05, "sfx dB")
	check_near(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(&"UI")), 0.0, 0.05, "ui dB")
	InputHub.set_setting("music_volume", 0.0)
	check(AudioServer.is_bus_mute(AudioServer.get_bus_index(&"Music")), "zero volume mutes the bus")
	InputHub.set_setting("music_volume", 0.6)
	check(not AudioServer.is_bus_mute(AudioServer.get_bus_index(&"Music")), "unmuted again")
	# pausing ducks and low-passes the world, not the UI or music
	var sfx := AudioServer.get_bus_index(&"SFX")
	var before := AudioServer.get_bus_volume_db(sfx)
	Events.pause_changed.emit(true)
	check(AudioServer.get_bus_volume_db(sfx) < before - 3.0, "SFX ducked while paused")
	check_near(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(&"UI")), 0.0, 0.05, "UI not ducked")
	var lpf := -1
	for i in AudioServer.get_bus_effect_count(sfx):
		if AudioServer.get_bus_effect(sfx, i) is AudioEffectLowPassFilter:
			lpf = i
	check(lpf >= 0 and AudioServer.is_bus_effect_enabled(sfx, lpf), "low-pass on while paused")
	Events.pause_changed.emit(false)
	check_near(AudioServer.get_bus_volume_db(sfx), before, 0.05, "SFX restored")
	check(lpf >= 0 and not AudioServer.is_bus_effect_enabled(sfx, lpf), "low-pass off again")
	_restore_settings()


func test_combat_intensity_rises_and_decays() -> void:
	await start_match()
	Events.match_started.emit(Game.config)       # resets the meter
	check_near(Audio.get_combat_intensity(), 0.0, 0.001, "starts calm")
	var pos: Vector3 = Audio.get_listener_focus()
	for i in 20:
		Events.melee_hit.emit(pos, &"slash", i % 3 == 0)
		Events.projectile_fired.emit(pos, &"arrow", 0)
		Events.projectile_impact.emit(pos, &"arrow", true)
	Events.soldier_killed.emit(null, pos, null)
	var a: float = Audio.get_combat_intensity()
	check(a > 0.2, "intensity rose with combat (%.3f)" % a)
	Events.charge_impact.emit(pos, 1.0)
	Events.projectile_impact.emit(pos, &"boulder", true)
	var b: float = Audio.get_combat_intensity()
	check(b > a, "heavier events add more")
	check(b <= 1.0, "clamped to 1")
	for i in 200:
		Audio.add_combat_intensity(0.1)
	check_near(Audio.get_combat_intensity(), 1.0, 0.001, "saturates at 1")
	await simulate(3.0)
	var c: float = Audio.get_combat_intensity()
	check(c < 0.9, "decays over time (%.3f)" % c)
	await simulate(12.0)
	check(Audio.get_combat_intensity() < c * 0.5, "keeps decaying (%.3f)" % Audio.get_combat_intensity())
	# far-away fighting barely registers when there is a camera
	if Audio.has_listener():
		Events.match_started.emit(Game.config)
		for i in 20:
			Events.melee_hit.emit(pos + Vector3(900, 0, 900), &"slash", false)
		check(Audio.get_combat_intensity() < 0.01, "distant combat ignored")


func test_events_map_to_sounds_without_errors() -> void:
	await start_match()
	await simulate(0.6)                           # past the match-start grace period
	var pos: Vector3 = Game.world.map_data.start_positions[0]
	var keep = Game.economy.get_keep(0)
	var squad = Game.units.get_squads(0)[0]
	var before: int = Audio.stats.played + Audio.stats.dropped_gap + Audio.stats.dropped_cap \
		+ Audio.stats.dropped_full + Audio.stats.not_ready
	for kind in [&"arrow", &"bolt", &"boulder", &"fire_pot", &"mystery"]:
		Events.projectile_fired.emit(pos, kind, 0)
		Events.projectile_impact.emit(pos, kind, true)
		Events.projectile_impact.emit(pos, kind, false)
	for w in [&"slash", &"pierce", &"blunt", &"siege", &"fire", &"sword", &"spear", &"mace", &"", &"???"]:
		Events.melee_hit.emit(pos, w, false)
		Events.melee_hit.emit(pos, w, true)
	Events.charge_impact.emit(pos, 1.5)
	Events.soldier_killed.emit(squad, pos, null)
	Events.soldier_killed.emit(null, pos, null)
	Events.squad_routed.emit(squad)
	Events.squad_rallied.emit(squad)
	Events.squad_promoted.emit(squad, 2)
	for a in [&"charge", &"rally", &"inspire", &"volley", &"brace", &"shield_wall", &"pavise", &"fire_arrows", &"fire_pot", &"nope"]:
		Events.ability_used.emit(squad, a)
	Events.ability_used.emit(null, &"charge")
	Events.building_placed.emit(keep)
	Events.building_completed.emit(keep)
	Events.building_damaged.emit(keep, 25.0)
	Events.building_destroyed.emit(keep)
	Events.building_damaged.emit(null, 5.0)
	Events.structure_collapsed.emit(pos, 8.0)
	Events.fire_started.emit(pos)
	Events.fire_started.emit(pos + Vector3(20, 0, 0))
	Events.fire_extinguished.emit(pos)
	Events.fire_extinguished.emit(pos + Vector3(500, 0, 0))
	Events.tree_felled.emit(pos)
	Events.production_finished.emit(keep, &"peasant", squad)
	Events.tech_researched.emit(0, &"tempered_blades")
	Events.tech_researched.emit(1, &"tempered_blades")
	for k in [&"under_attack", &"not_enough", &"cant_place", &"pop_cap", &"info", &"supply_low"]:
		Events.alert.emit(k, "test", pos)
	Events.supply_cart_lost.emit(0, pos)
	Events.radial_opened.emit(&"build", "Build", [])
	Events.radial_highlighted.emit(2)
	Events.radial_highlighted.emit(-1)
	Events.radial_closed.emit(1)
	Events.radial_closed.emit(-1)
	Events.selection_changed.emit([squad])
	Events.selection_changed.emit([])
	Events.placement_started.emit(&"house")
	Events.placement_ended.emit(true)
	Events.placement_ended.emit(false)
	await simulate(0.5)                           # flushes the arrow batch, runs fire loops
	var after: int = Audio.stats.played + Audio.stats.dropped_gap + Audio.stats.dropped_cap \
		+ Audio.stats.dropped_full + Audio.stats.not_ready
	check(after - before >= 40, "events reached the sound layer (%d requests)" % (after - before))
	check(Audio.get_active_voice_count() <= Audio.MAX_SFX_VOICES + Audio.MAX_FLAT_VOICES)


func test_arrow_volley_aggregation() -> void:
	for v in Audio.get_variation_count(&"arrow_volley"):
		Audio.get_stream(&"arrow_volley", v)
	await _wait_real(0.3)
	var loose_before: int = Audio.stats.played
	for i in 30:
		Events.projectile_fired.emit(Vector3(40 + i, 0, 40), &"arrow", 0)
	check_eq(Audio.stats.played, loose_before, "arrows are batched, not played one by one")
	await _wait_real(0.2)
	check(Audio.get_active_voice_count(&"arrow_volley") >= 1, "30 arrows became a volley")


func test_rumble_and_shake_requests() -> void:
	await start_match()
	var got := {rumble = 0, shake = 0}
	var on_rumble := func(_w: float, _s: float, _d: float): got.rumble += 1
	var on_shake := func(_s: float, _p: Vector3): got.shake += 1
	Events.rumble_requested.connect(on_rumble)
	Events.camera_shake_requested.connect(on_shake)
	var pos: Vector3 = Audio.get_listener_focus()
	Events.projectile_impact.emit(pos, &"boulder", true)
	check(got.rumble >= 1 and got.shake >= 1, "boulder impact near the camera rumbles and shakes")
	Events.structure_collapsed.emit(pos + Vector3(30, 0, 0), 8.0)
	Events.charge_impact.emit(pos, 1.0)
	check(got.rumble >= 3 and got.shake >= 3, "collapse and charge too")
	var r: int = got.rumble
	Events.melee_hit.emit(pos, &"slash", false)
	Events.projectile_impact.emit(pos, &"arrow", true)
	check_eq(got.rumble, r, "small hits do not rumble")
	if Audio.has_listener():
		Events.projectile_impact.emit(pos + Vector3(2000, 0, 2000), &"boulder", true)
		check_eq(got.rumble, r, "far impacts do not rumble")
	var keep = Game.economy.get_keep(Game.player_team)
	if keep != null:
		await _wait_real(2.1)                      # the keep rumble is throttled in real time
		r = got.rumble
		Events.building_damaged.emit(keep, 10.0)
		check(got.rumble > r, "the player's keep under attack rumbles")
	Events.rumble_requested.disconnect(on_rumble)
	Events.camera_shake_requested.disconnect(on_shake)
