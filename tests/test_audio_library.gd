extends "res://tests/test_case.gd"
## Synthesis: every documented sound renders to a sane buffer, deterministically
## and within the time budget.
## Set HONORMEN_AUDIO_DUMP=/some/dir to also write the rendered WAVs there.

const S := preload("res://src/audio/synth.gd")
const Lib := preload("res://src/audio/sfx_library.gd")

const DOCUMENTED: Array[StringName] = [
	&"sword_clash", &"shield_block", &"spear_thrust", &"blunt_thud", &"arrow_loose", &"arrow_volley",
	&"arrow_hit", &"arrow_miss", &"bolt_loose", &"boulder_launch", &"boulder_impact", &"fire_pot_burst",
	&"death_cry", &"horse_whinny", &"hooves", &"charge_impact", &"charge_horn", &"rally_horn", &"alert_horn",
	&"march", &"chop", &"tree_fall", &"mine", &"hammer", &"build_complete", &"collapse", &"fire_ignite",
	&"fire_loop", &"gate", &"research_done", &"unit_ready", &"promotion", &"rout", &"coins", &"victory",
	&"defeat", &"move", &"select", &"back", &"error", &"open", &"order_move", &"order_attack",
	&"select_unit", &"place", &"radial_tick",
]


func _check_stream(label: String, w: AudioStreamWAV, min_s: float, max_s: float, loop: bool) -> void:
	check(w != null, "%s: no stream" % label)
	if w == null:
		return
	check_eq(w.format, AudioStreamWAV.FORMAT_16_BITS, "%s format" % label)
	var a := S.analyze(w)
	check(a.samples > 0, "%s: empty buffer" % label)
	check(a.seconds >= min_s and a.seconds <= max_s, "%s: odd length %.3fs" % [label, a.seconds])
	check(a.peak > 0.25, "%s: too quiet (peak %.3f)" % [label, a.peak])
	check(a.peak <= 0.95, "%s: clipping (peak %.3f)" % [label, a.peak])
	check(a.rms > 0.01 and a.rms < 0.6, "%s: odd rms %.4f" % [label, a.rms])
	check(absf(a.dc) < 0.02, "%s: DC offset %.4f" % [label, a.dc])
	check_eq(w.loop_mode == AudioStreamWAV.LOOP_FORWARD, loop, "%s loop flag" % label)
	if loop:
		check_eq(w.loop_end, a.samples, "%s loop end" % label)
		# the seam must not click: last and first samples are close
		var d := w.data
		var jump := absf(d.decode_s16(0) - d.decode_s16(d.size() - 2)) / 32767.0
		var typical := 0.0
		for i in range(1, mini(4000, a.samples)):
			typical = maxf(typical, absf(d.decode_s16(i * 2) - d.decode_s16(i * 2 - 2)) / 32767.0)
		check(jump <= typical * 1.25 + 0.02, "%s: loop seam jump %.3f (typical step %.3f)" % [label, jump, typical])
	var dump := OS.get_environment("HONORMEN_AUDIO_DUMP")
	if dump != "":
		w.save_to_wav(dump.path_join(label.replace("#", "_") + ".wav"))


func test_every_documented_id_exists() -> void:
	for id in DOCUMENTED:
		check(Audio.has_sound(id), "missing sound id %s" % id)
		check(Audio.get_variation_count(id) >= 1, "no variations for %s" % id)


func test_sfx_buffers_valid() -> void:
	for id in Lib.DEFS:
		for v in Lib.DEFS[id].n:
			var w := Audio.get_stream(id, v)
			_check_stream("%s#%d" % [id, v], w, 0.02, 4.0, Lib.is_loop(id))


func test_ambience_and_instruments_valid() -> void:
	for id in Lib.AMBIENCE_IDS:
		_check_stream(String(id), Audio.get_stream(id, 0), 3.0, 12.0, true)
	for inst in Lib.INSTRUMENTS:
		for v in Lib.INSTRUMENTS[inst].size():
			_check_stream("%s#%d" % [inst, v], Audio.get_stream(inst, v), 0.03, 8.0, inst == &"drone")


func test_variations_differ_and_render_is_deterministic() -> void:
	var a := Lib.render(&"sword_clash", 0)
	var b := Lib.render(&"sword_clash", 0)
	var c := Lib.render(&"sword_clash", 1)
	check(a.data == b.data, "same id + variation must render identically")
	check(a.data != c.data, "variations must differ")
	check(Lib.render(&"no_such_sound", 0) == null, "unknown id renders null")


func test_generation_time_budget() -> void:
	# What the player feels at boot is the main-thread cost; the library itself
	# is synthesized on a worker thread.
	check(Audio.startup_ms < 1500.0, "Audio startup took %.0f ms on the main thread" % Audio.startup_ms)
	# The first-needed sounds (UI clicks) must be cheap enough to make on demand.
	var t0 := Time.get_ticks_usec()
	for id in [&"move", &"select", &"back", &"error", &"open", &"radial_tick"]:
		Lib.render(id, 0)
	var ui_ms := (Time.get_ticks_usec() - t0) / 1000.0
	check(ui_ms < 400.0, "UI sounds took %.0f ms" % ui_ms)
	# Whole library on the worker: wait for it and check the total stays reasonable.
	var waited := 0.0
	while not Audio.is_library_ready() and waited < 60.0:
		await get_tree().create_timer(0.1).timeout
		waited += 0.1
	check(Audio.is_library_ready(), "library not ready after 60 s")
	print("      audio: startup %.1f ms main thread, library %.0f ms on worker" % [Audio.startup_ms, Audio.library_ms])
	check(Audio.library_ms < 30000.0, "library synthesis took %.0f ms" % Audio.library_ms)


func test_synth_primitives() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var n := S.noise(0.1, rng)
	check_eq(n.size(), int(0.1 * S.SR), "noise length")
	var t := S.tone(0.1, 440.0)
	var crossings := 0
	for i in range(1, t.size()):
		if t[i - 1] < 0.0 and t[i] >= 0.0:
			crossings += 1
	check(absi(crossings - 44) <= 1, "440 Hz tone has %d cycles in 0.1 s" % crossings)
	var p := S.pluck(0.5, 220.0, rng)
	var head := 0.0
	var tail := 0.0
	for i in 2000:
		head += absf(p[i])
		tail += absf(p[p.size() - 1 - i])
	check(head > tail * 1.5, "plucked string decays")
	var bad := PackedFloat32Array([0.5, NAN, 3.0, -2.0, INF])
	S.finalize(bad, 0.8, false)
	for v in bad:
		check(not is_nan(v) and absf(v) <= 0.81, "finalize cleans NaN and normalises")
	var loop := S.make_loop(S.noise(1.0, rng), 0.2)
	check_eq(loop.size(), int(S.SR * 1.0) - int(S.SR * 0.2), "loop length")
