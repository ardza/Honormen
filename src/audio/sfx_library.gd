extends RefCounted
## Recipes for every synthesized sound effect, ambience bed and music
## instrument sample. `render(id, variation)` is pure and deterministic, so the
## Audio autoload can call it from a worker thread and cache the result.

const S := preload("res://src/audio/synth.gd")

## Playback parameters per sound id:
##   n    number of pre-rendered variations
##   pri  priority (higher steals voices from lower)
##   cap  max simultaneous voices of this id
##   gap  minimum retrigger interval (ms)
##   vol  base volume (dB)      pv  random pitch spread (+-fraction)
##   ui   non-positional, UI bus
const DEFS := {
	# --- combat ---
	&"sword_clash": {n = 4, pri = 3, cap = 4, gap = 45, vol = -3.0, pv = 0.10},
	&"shield_block": {n = 3, pri = 3, cap = 3, gap = 60, vol = -3.0, pv = 0.10},
	&"spear_thrust": {n = 3, pri = 3, cap = 3, gap = 60, vol = -4.0, pv = 0.10},
	&"blunt_thud": {n = 3, pri = 3, cap = 3, gap = 60, vol = -2.0, pv = 0.10},
	&"arrow_loose": {n = 3, pri = 2, cap = 3, gap = 50, vol = -6.0, pv = 0.12},
	&"arrow_volley": {n = 3, pri = 5, cap = 2, gap = 200, vol = -2.0, pv = 0.06},
	&"arrow_hit": {n = 3, pri = 2, cap = 3, gap = 50, vol = -6.0, pv = 0.12},
	&"arrow_miss": {n = 3, pri = 1, cap = 2, gap = 70, vol = -9.0, pv = 0.12},
	&"bolt_loose": {n = 3, pri = 2, cap = 3, gap = 60, vol = -5.0, pv = 0.08},
	&"boulder_launch": {n = 2, pri = 7, cap = 2, gap = 250, vol = 0.0, pv = 0.05},
	&"boulder_impact": {n = 3, pri = 8, cap = 3, gap = 120, vol = 2.0, pv = 0.06},
	&"fire_pot_burst": {n = 2, pri = 7, cap = 2, gap = 150, vol = 0.0, pv = 0.06},
	&"death_cry": {n = 6, pri = 4, cap = 3, gap = 140, vol = -7.0, pv = 0.10},
	&"horse_whinny": {n = 3, pri = 4, cap = 2, gap = 500, vol = -6.0, pv = 0.06},
	&"hooves": {n = 3, pri = 4, cap = 3, gap = 250, vol = -4.0, pv = 0.06},
	&"charge_impact": {n = 3, pri = 8, cap = 2, gap = 200, vol = 1.0, pv = 0.05},
	&"charge_horn": {n = 2, pri = 9, cap = 2, gap = 800, vol = -2.0, pv = 0.02},
	&"rally_horn": {n = 2, pri = 9, cap = 2, gap = 800, vol = -2.0, pv = 0.02},
	&"alert_horn": {n = 2, pri = 10, cap = 1, gap = 1500, vol = -3.0, pv = 0.0},
	&"march": {n = 3, pri = 1, cap = 2, gap = 500, vol = -12.0, pv = 0.06},
	&"rout": {n = 2, pri = 6, cap = 2, gap = 700, vol = -4.0, pv = 0.05},
	&"battle_cry": {n = 3, pri = 7, cap = 2, gap = 600, vol = -3.0, pv = 0.05},
	# --- economy / world ---
	&"chop": {n = 4, pri = 1, cap = 3, gap = 90, vol = -9.0, pv = 0.10},
	&"tree_fall": {n = 2, pri = 5, cap = 2, gap = 300, vol = -3.0, pv = 0.06},
	&"mine": {n = 4, pri = 1, cap = 3, gap = 90, vol = -10.0, pv = 0.10},
	&"hammer": {n = 4, pri = 1, cap = 3, gap = 90, vol = -9.0, pv = 0.10},
	&"build_complete": {n = 2, pri = 7, cap = 2, gap = 400, vol = -4.0, pv = 0.02},
	&"collapse": {n = 2, pri = 9, cap = 2, gap = 300, vol = 2.0, pv = 0.06},
	&"wood_creak": {n = 3, pri = 3, cap = 2, gap = 300, vol = -6.0, pv = 0.10},
	&"stone_crack": {n = 3, pri = 3, cap = 2, gap = 300, vol = -5.0, pv = 0.10},
	&"fire_ignite": {n = 2, pri = 5, cap = 2, gap = 250, vol = -4.0, pv = 0.08},
	&"fire_loop": {n = 2, pri = 2, cap = 4, gap = 0, vol = -6.0, pv = 0.05, loop = true},
	&"gate": {n = 2, pri = 5, cap = 2, gap = 400, vol = -4.0, pv = 0.05},
	&"research_done": {n = 1, pri = 8, cap = 1, gap = 500, vol = -5.0, pv = 0.0, ui = true},
	&"unit_ready": {n = 2, pri = 7, cap = 1, gap = 400, vol = -6.0, pv = 0.02, ui = true},
	&"promotion": {n = 1, pri = 7, cap = 1, gap = 400, vol = -6.0, pv = 0.0},
	&"coins": {n = 3, pri = 4, cap = 2, gap = 120, vol = -8.0, pv = 0.08, ui = true},
	&"victory": {n = 1, pri = 10, cap = 1, gap = 2000, vol = -2.0, pv = 0.0, ui = true},
	&"defeat": {n = 1, pri = 10, cap = 1, gap = 2000, vol = -2.0, pv = 0.0, ui = true},
	# --- UI ---
	&"move": {n = 2, pri = 5, cap = 2, gap = 25, vol = -14.0, pv = 0.04, ui = true},
	&"select": {n = 1, pri = 6, cap = 2, gap = 40, vol = -10.0, pv = 0.02, ui = true},
	&"back": {n = 1, pri = 6, cap = 2, gap = 40, vol = -10.0, pv = 0.02, ui = true},
	&"error": {n = 1, pri = 7, cap = 1, gap = 250, vol = -8.0, pv = 0.0, ui = true},
	&"open": {n = 1, pri = 6, cap = 1, gap = 80, vol = -11.0, pv = 0.02, ui = true},
	&"order_move": {n = 2, pri = 6, cap = 2, gap = 60, vol = -10.0, pv = 0.04, ui = true},
	&"order_attack": {n = 2, pri = 6, cap = 2, gap = 60, vol = -9.0, pv = 0.04, ui = true},
	&"select_unit": {n = 3, pri = 5, cap = 2, gap = 60, vol = -13.0, pv = 0.06, ui = true},
	&"place": {n = 2, pri = 6, cap = 2, gap = 60, vol = -8.0, pv = 0.05, ui = true},
	&"radial_tick": {n = 2, pri = 4, cap = 2, gap = 20, vol = -16.0, pv = 0.05, ui = true},
}

## Looping ambience beds (single variation each).
const AMBIENCE_IDS: Array[StringName] = [&"amb_wind", &"amb_birds", &"amb_river", &"amb_forest", &"amb_battle"]

## Music instrument samples: id -> rendered base pitches (MIDI). Notes between
## bases are reached with pitch_scale.
const INSTRUMENTS := {
	&"lute": [45, 50, 55, 60, 65, 70, 75],
	&"harp": [50, 57, 64, 71, 78],
	&"flute": [62, 67, 72, 77, 82],
	&"frame_drum": [0, 1, 2],       # variations, not pitches
	&"war_drum": [0, 1],
	&"shaker": [0, 1],
	&"drone": [38],                 # looping tonic + fifth (D2)
}


static func stream_key(id: StringName, variation: int) -> StringName:
	return StringName("%s#%d" % [id, variation])


static func is_loop(id: StringName) -> bool:
	return id == &"fire_loop" or id == &"drone" or String(id).begins_with("amb_")


static func _rng(id: StringName, variation: int) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = hash(String(id)) * 31 + variation * 7919 + 17
	return r


## Renders one variation of a sound into a ready-to-play stream (null if unknown id).
static func render(id: StringName, variation: int) -> AudioStreamWAV:
	var rng := _rng(id, variation)
	var b := PackedFloat32Array()
	var peak := 0.85
	if INSTRUMENTS.has(id):
		b = _instrument(id, variation, rng)
	elif AMBIENCE_IDS.has(id):
		b = _ambience(id, rng)
		peak = 0.7
	elif DEFS.has(id):
		b = _sfx(id, variation, rng)
	else:
		return null
	var loop := is_loop(id)
	S.finalize(b, peak, not loop)
	return S.to_wav(b, loop)


# ---------------------------------------------------------------------------
# building blocks
# ---------------------------------------------------------------------------

static func _thud(dur: float, f0: float, f1: float, tau: float, nfc: float, ntau: float, ngain: float,
		rng: RandomNumberGenerator) -> PackedFloat32Array:
	var b := S.decay(S.tone(dur, f0, f1), tau, 0.002)
	var nz := S.decay(S.lp(S.noise(dur, rng), nfc, 2), ntau, 0.001)
	return S.add(b, nz, 0.0, ngain)


static func _clang(dur: float, base: float, tau: float, rng: RandomNumberGenerator, bright: float = 1.0) -> PackedFloat32Array:
	var ratios := [1.0, 1.47, 2.09, 2.56, 3.39, 4.08, 5.3]
	var freqs := []
	var taus := []
	var amps := []
	for k in ratios.size():
		freqs.append(base * ratios[k] * rng.randf_range(0.97, 1.03))
		taus.append(tau * rng.randf_range(0.5, 1.1) / (1.0 + 0.25 * k))
		amps.append(rng.randf_range(0.5, 1.0) * pow(bright, k) / (1.0 + 0.3 * k))
	var b := S.modal(dur, freqs, taus, amps)
	var click := S.decay(S.hp(S.noise(0.03, rng), 3000.0), 0.006, 0.0005)
	return S.add(b, click, 0.0, 1.2)


static func _whoosh(dur: float, f0: float, f1: float, q: float, rng: RandomNumberGenerator,
		attack: float, release: float) -> PackedFloat32Array:
	return S.shape_env(S.bp(S.noise(dur, rng), f0, q, f1), attack, release, 1.5)


## Brassy natural horn: filtered saw with a slow attack and a little breath.
static func _horn(notes: Array, rng: RandomNumberGenerator, bright: float = 1100.0) -> PackedFloat32Array:
	var out := S.silence(0.05)
	for nt in notes:
		var f := S.midi_hz(float(nt[0]))
		var d: float = nt[2]
		var b := S.tone(d, f * 0.985, f, S.SAW, 5.2, 0.006)
		var sub := S.tone(d, f * 0.5, -1.0, S.TRI)
		S.add(b, sub, 0.0, 0.35)
		var breath := S.bp(S.noise(d, rng), f * 3.0, 1.2)
		S.add(b, breath, 0.0, 0.10)
		S.lp(b, bright, 2)
		S.bp(b, f * 2.0, 0.7)
		S.shape_env(b, 0.07, minf(0.25, d * 0.45), 1.3)
		S.add(out, b, float(nt[1]), 1.0)
	S.comb(out, 0.031, 0.35, 0.25)
	S.comb(out, 0.047, 0.3, 0.2)
	return out


## Abstract vocal-ish grunt: glottal pulse + breath through two formants.
static func _voice(dur: float, f0: float, f1: float, fa: float, fb: float, rng: RandomNumberGenerator,
		breath: float = 0.25) -> PackedFloat32Array:
	var src := S.tone(dur, f0, f1, S.SAW, rng.randf_range(5.0, 9.0), 0.03)
	S.add(src, S.noise(dur, rng), 0.0, breath)
	var b := S.formants(src, fa, fb, 4.5)
	S.lp(b, 2600.0)
	return S.shape_env(b, 0.025, dur * 0.6, 1.6)


## Stick-slip wood creak.
static func _creak(dur: float, f0: float, f1: float, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var b := S.tone(dur, f0, f1, S.SAW, rng.randf_range(9.0, 15.0), 0.12)
	# irregular gating gives the "stuttering" friction quality
	var n := b.size()
	var i := 0
	while i < n:
		var on := int(rng.randf_range(0.004, 0.02) * S.SRF)
		var off := int(rng.randf_range(0.002, 0.012) * S.SRF)
		for j in range(i + on, mini(n, i + on + off)):
			b[j] *= 0.15
		i += on + off
	S.bp(b, rng.randf_range(500.0, 900.0), 2.5)
	S.comb(b, 0.0043, 0.6, 0.5)
	return S.shape_env(b, dur * 0.25, dur * 0.35)


static func _bell(midi: float, dur: float, tau: float, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var f := S.midi_hz(midi)
	var ratios := [0.5, 1.0, 1.19, 1.5, 2.0, 2.51, 3.01, 4.1]
	var amps := [0.35, 1.0, 0.45, 0.3, 0.55, 0.25, 0.2, 0.12]
	var freqs := []
	var taus := []
	for k in ratios.size():
		freqs.append(f * ratios[k] * rng.randf_range(0.998, 1.002))
		taus.append(tau / (0.6 + 0.45 * k))
	var b := S.modal(dur, freqs, taus, amps)
	var strike := S.decay(S.bp(S.noise(0.02, rng), f * 4.0, 1.5), 0.004)
	return S.add(b, strike, 0.0, 0.5)


## Scatters `count` short filtered-noise grains (debris, crackle) over [t0, t1].
static func _grains(dst: PackedFloat32Array, count: int, t0: float, t1: float, fc0: float, fc1: float,
		tau: float, g: float, rng: RandomNumberGenerator) -> void:
	for k in count:
		var gr := S.noise(tau * 5.0, rng)
		S.bp(gr, rng.randf_range(fc0, fc1), 2.0)
		S.decay(gr, tau * rng.randf_range(0.5, 1.2), 0.0005)
		var t := rng.randf_range(t0, t1)
		S.add(dst, gr, t, g * rng.randf_range(0.3, 1.0))


static func _clop(rng: RandomNumberGenerator) -> PackedFloat32Array:
	var b := _thud(0.07, rng.randf_range(190.0, 260.0), 110.0, 0.014, 1400.0, 0.008, 0.6, rng)
	return S.bp(b, rng.randf_range(500.0, 800.0), 1.2)


# ---------------------------------------------------------------------------
# sound effects
# ---------------------------------------------------------------------------

static func _sfx(id: StringName, v: int, rng: RandomNumberGenerator) -> PackedFloat32Array:
	match id:
		&"sword_clash":
			var b := _clang(0.36, rng.randf_range(1500.0, 2500.0), 0.11, rng, 0.95)
			S.add(b, _clang(0.2, rng.randf_range(2600.0, 3600.0), 0.05, rng), rng.randf_range(0.0, 0.02), 0.5)
			return b
		&"shield_block":
			var b := _thud(0.26, rng.randf_range(170.0, 210.0), 85.0, 0.055, 1300.0, 0.03, 0.8, rng)
			S.add(b, S.modal(0.2, [rng.randf_range(700.0, 950.0), 1420.0], [0.04, 0.025], [0.35, 0.2]))
			return S.comb(b, 0.0061, 0.45, 0.4)
		&"spear_thrust":
			var b := _whoosh(0.2, 700.0, rng.randf_range(2200.0, 3000.0), 1.6, rng, 0.07, 0.08)
			S.add(b, _thud(0.12, 240.0, 120.0, 0.03, 1800.0, 0.015, 0.9, rng), 0.13, 1.1)
			return b
		&"blunt_thud":
			var b := _thud(0.32, rng.randf_range(95.0, 125.0), 50.0, 0.08, 650.0, 0.04, 0.9, rng)
			S.add(b, S.modal(0.1, [rng.randf_range(380.0, 520.0)], [0.02], [0.25]))
			return b
		&"arrow_loose":
			return _arrow_loose(rng)
		&"arrow_volley":
			var b := S.silence(0.95)
			for k in 14 + v * 3:
				S.add(b, _arrow_loose(rng), rng.randf_range(0.0, 0.3) * rng.randf(), rng.randf_range(0.35, 1.0))
			S.add(b, _whoosh(0.8, 1800.0, 900.0, 1.0, rng, 0.12, 0.5), 0.1, 0.8)
			return b
		&"arrow_hit":
			var b := _thud(0.15, rng.randf_range(280.0, 360.0), 150.0, 0.025, 1900.0, 0.012, 1.0, rng)
			S.add(b, S.modal(0.12, [rng.randf_range(520.0, 700.0)], [0.03], [0.3]))
			return b
		&"arrow_miss":
			var b := _thud(0.2, rng.randf_range(120.0, 160.0), 70.0, 0.04, 500.0, 0.03, 1.0, rng)
			# the shaft quivering in the ground
			var q := S.tone(0.16, rng.randf_range(380.0, 470.0), -1.0, S.SINE, 38.0, 0.05)
			S.add(b, S.decay(q, 0.05), 0.01, 0.18)
			return b
		&"bolt_loose":
			var b := S.decay(S.hp(S.noise(0.03, rng), 2200.0), 0.004, 0.0005)
			S.add(b, _thud(0.12, 260.0, 120.0, 0.028, 1500.0, 0.012, 0.7, rng), 0.0, 1.0)
			S.add(b, S.decay(S.pluck(0.2, rng.randf_range(110.0, 135.0), rng, 0.7, 0.97), 0.05), 0.0, 0.7)
			S.add(b, _whoosh(0.16, 2600.0, 1400.0, 1.5, rng, 0.02, 0.12), 0.02, 0.5)
			return b
		&"boulder_launch":
			var b := _creak(0.5, rng.randf_range(60.0, 80.0), 120.0, rng)
			S.add(b, _thud(0.3, 130.0, 60.0, 0.07, 900.0, 0.04, 0.9, rng), 0.48, 1.6)
			S.add(b, S.lp(_whoosh(0.85, 250.0, 950.0, 0.9, rng, 0.12, 0.6), 1800.0), 0.5, 1.5)
			return b
		&"boulder_impact":
			var b := _thud(1.0, rng.randf_range(62.0, 78.0), 32.0, 0.22, 420.0, 0.14, 1.1, rng)
			S.add(b, S.decay(S.lp(S.noise(0.2, rng), 2500.0), 0.03, 0.001), 0.0, 0.8)
			_grains(b, 26, 0.06, 0.75, 500.0, 2600.0, 0.012, 0.35, rng)
			return S.drive(b, 1.6)
		&"fire_pot_burst":
			var b := S.silence(0.9)
			for k in 7:
				S.add(b, S.modal(0.08, [rng.randf_range(2400.0, 5200.0), rng.randf_range(3200.0, 6800.0)],
					[0.02, 0.012], [0.6, 0.4]), rng.randf_range(0.0, 0.07), rng.randf_range(0.4, 1.0))
			var whoomp := S.noise(0.85, rng)
			S.bp(whoomp, 180.0, 0.8, 1400.0)
			S.lp(whoomp, 2200.0)
			S.add(b, S.shape_env(whoomp, 0.09, 0.6, 1.6), 0.02, 2.2)
			_grains(b, 18, 0.1, 0.8, 1500.0, 5000.0, 0.004, 0.5, rng)
			return b
		&"death_cry":
			var vowels := [[620.0, 1050.0], [730.0, 1150.0], [460.0, 820.0], [540.0, 900.0], [680.0, 1250.0], [500.0, 1000.0]]
			var vw: Array = vowels[v % vowels.size()]
			var f0 := rng.randf_range(125.0, 215.0)
			var d := rng.randf_range(0.26, 0.42)
			return _voice(d, f0 * 1.12, f0 * rng.randf_range(0.6, 0.78), vw[0], vw[1], rng, 0.35)
		&"horse_whinny":
			var top := rng.randf_range(1250.0, 1550.0)
			var a := S.tone(0.28, 800.0, top, S.SAW, 13.0, 0.05)
			var c := S.tone(0.6, top, rng.randf_range(520.0, 680.0), S.SAW, 9.0, 0.11)
			var src := S.add(a, c, 0.28, 1.0)
			S.add(src, S.noise(0.88, rng), 0.0, 0.25)
			var b := S.formants(src, 1700.0, 2900.0, 3.0)
			return S.shape_env(b, 0.05, 0.3, 1.4)
		&"hooves":
			var b := S.silence(1.0)
			for h in 3:   # three horses, slightly out of phase
				var t := rng.randf_range(0.0, 0.1)
				var stride := rng.randf_range(0.3, 0.36)
				while t < 0.9:
					for beat in [0.0, 0.07, 0.14]:   # gallop triplet
						S.add(b, _clop(rng), t + beat + rng.randf_range(0.0, 0.012), rng.randf_range(0.5, 1.0))
					t += stride
			return S.shape_env(b, 0.03, 0.25)
		&"charge_impact":
			var b := _thud(0.8, 90.0, 42.0, 0.16, 800.0, 0.1, 1.2, rng)
			for k in 4:
				S.add(b, _clang(0.25, rng.randf_range(1300.0, 2900.0), 0.07, rng), rng.randf_range(0.0, 0.16), 0.35)
			for k in 3:
				S.add(b, _thud(0.2, rng.randf_range(150.0, 220.0), 80.0, 0.05, 1200.0, 0.03, 0.9, rng),
					rng.randf_range(0.02, 0.22), 0.6)
			_grains(b, 10, 0.05, 0.5, 600.0, 2400.0, 0.012, 0.3, rng)
			return S.drive(b, 1.5)
		&"charge_horn":
			# rising fifth, urgent
			return _horn([[57 + v * 0, 0.0, 0.35], [57, 0.38, 0.3], [64, 0.7, 0.85]], rng, 1500.0)
		&"rally_horn":
			# three-note rising call on a lower horn
			return _horn([[50, 0.0, 0.42], [57, 0.42, 0.42], [62, 0.84, 0.9]], rng, 1000.0)
		&"alert_horn":
			return _horn([[60, 0.0, 0.3], [60, 0.36, 0.5]], rng, 1700.0)
		&"march":
			var b := S.silence(1.2)
			for k in 22:
				var beat := float(k % 4) * 0.28 + rng.randf_range(-0.04, 0.04)
				S.add(b, _thud(0.09, rng.randf_range(110.0, 170.0), 70.0, 0.02, rng.randf_range(350.0, 800.0), 0.02, 1.4, rng),
					clampf(beat + 0.05, 0.0, 1.05), rng.randf_range(0.3, 1.0))
			_grains(b, 10, 0.0, 1.1, 3500.0, 6000.0, 0.004, 0.12, rng)   # mail and buckles
			return S.shape_env(b, 0.05, 0.2)
		&"battle_cry":
			# a dozen throats rising together into a roar, over pounding feet
			var b := S.silence(1.3)
			for k in 9:
				var f0 := rng.randf_range(120.0, 190.0)
				S.add(b, _voice(rng.randf_range(0.55, 0.9), f0, f0 * rng.randf_range(1.25, 1.5), rng.randf_range(650.0, 780.0),
					rng.randf_range(1050.0, 1250.0), rng, 0.45), rng.randf_range(0.0, 0.3), rng.randf_range(0.4, 0.8))
			var t := 0.05
			while t < 1.1:
				S.add(b, _thud(0.1, rng.randf_range(110.0, 160.0), 70.0, 0.02, 600.0, 0.02, 1.2, rng), t, 0.5)
				t += rng.randf_range(0.05, 0.11)
			return S.drive(b, 1.4)
		&"rout":
			var b := S.silence(1.4)
			for k in 7:
				var f0 := rng.randf_range(150.0, 280.0)
				S.add(b, _voice(rng.randf_range(0.25, 0.5), f0, f0 * 0.75, rng.randf_range(500.0, 750.0),
					rng.randf_range(950.0, 1300.0), rng, 0.5), rng.randf_range(0.0, 0.9), rng.randf_range(0.3, 0.7))
			var t := 0.0
			while t < 1.2:   # faltering drum
				S.add(b, _thud(0.2, 120.0, 70.0, 0.05, 700.0, 0.03, 0.6, rng), t, 0.7)
				t += rng.randf_range(0.09, 0.2)
			return S.shape_env(b, 0.03, 0.4)
		&"chop":
			var b := _thud(0.2, rng.randf_range(320.0, 400.0), 190.0, 0.02, 2100.0, 0.011, 1.0, rng)
			S.add(b, S.modal(0.18, [rng.randf_range(480.0, 580.0), rng.randf_range(820.0, 930.0)], [0.035, 0.02], [0.45, 0.25]))
			return b
		&"tree_fall":
			var b := _creak(0.6, 90.0, rng.randf_range(210.0, 280.0), rng)
			_grains(b, 16, 0.1, 0.7, 900.0, 3200.0, 0.006, 0.6, rng)
			var leaves := S.hp(S.noise(0.9, rng), 2400.0)
			S.add(b, S.shape_env(leaves, 0.3, 0.45, 1.5), 0.45, 0.45)
			S.add(b, _thud(0.6, 85.0, 40.0, 0.14, 700.0, 0.09, 1.1, rng), 0.95, 2.0)
			_grains(b, 10, 0.95, 1.4, 700.0, 2600.0, 0.01, 0.4, rng)
			return b
		&"mine":
			var b := S.modal(0.25, [rng.randf_range(2000.0, 2600.0), rng.randf_range(3200.0, 3900.0), 5100.0],
				[0.03, 0.02, 0.01], [0.8, 0.5, 0.3])
			S.add(b, _thud(0.1, 300.0, 160.0, 0.015, 2600.0, 0.01, 1.2, rng), 0.0, 0.9)
			_grains(b, 5, 0.03, 0.2, 1200.0, 3600.0, 0.006, 0.25, rng)
			return b
		&"hammer":
			var b := _thud(0.18, rng.randf_range(460.0, 560.0), 300.0, 0.016, 2400.0, 0.009, 0.9, rng)
			S.add(b, S.modal(0.16, [rng.randf_range(1100.0, 1350.0), 1900.0], [0.03, 0.015], [0.4, 0.2]))
			return S.comb(b, 0.0037, 0.4, 0.3)
		&"build_complete":
			var b := _bell(74, 1.5, 0.55, rng)
			S.add(b, _bell(81, 1.3, 0.5, rng), 0.16, 0.8)
			S.add(b, _bell(86, 1.1, 0.6, rng), 0.32, 0.75)
			S.add(b, _thud(0.15, 420.0, 260.0, 0.02, 2000.0, 0.01, 0.8, rng), 0.0, 0.5)
			return b
		&"collapse":
			var b := S.silence(2.3)
			var rumble := S.lp(S.noise(2.2, rng), 170.0, 2)
			S.wobble(rumble, 7.0, 0.6, rng)
			S.add(b, S.shape_env(rumble, 0.12, 1.6, 1.5), 0.0, 5.0)
			S.add(b, S.decay(S.tone(1.4, 52.0, 30.0), 0.5, 0.03), 0.05, 0.9)
			for k in 5:
				S.add(b, _thud(0.4, rng.randf_range(70.0, 130.0), 40.0, 0.1, 900.0, 0.07, 1.2, rng),
					rng.randf_range(0.05, 1.1), rng.randf_range(0.5, 1.0))
			_grains(b, 60, 0.05, 1.9, 400.0, 3000.0, 0.012, 0.4, rng)
			return S.drive(b, 1.4)
		&"wood_creak":
			var b := _creak(rng.randf_range(0.3, 0.45), rng.randf_range(80.0, 120.0), rng.randf_range(140.0, 220.0), rng)
			_grains(b, 5, 0.02, 0.3, 900.0, 3000.0, 0.006, 0.6, rng)
			return b
		&"stone_crack":
			var b := _thud(0.3, rng.randf_range(140.0, 190.0), 70.0, 0.04, 2400.0, 0.02, 1.4, rng)
			S.add(b, S.modal(0.1, [rng.randf_range(1700.0, 2400.0), 3300.0], [0.015, 0.01], [0.4, 0.3]))
			_grains(b, 9, 0.04, 0.28, 900.0, 3400.0, 0.008, 0.45, rng)
			return b
		&"fire_ignite":
			var b := S.noise(0.8, rng)
			S.bp(b, 260.0, 0.8, rng.randf_range(1700.0, 2300.0))
			S.shape_env(b, 0.12, 0.5, 1.5)
			S.gain(b, 2.0)
			_grains(b, 14, 0.1, 0.75, 1500.0, 5000.0, 0.004, 0.5, rng)
			return b
		&"fire_loop":
			var b := S.lp(S.noise(3.4, rng), 420.0, 2)
			S.wobble(b, 5.0, 0.5, rng)
			S.gain(b, 2.2)
			var flutter := S.bp(S.noise(3.4, rng), 900.0, 0.8)
			S.wobble(flutter, 11.0, 0.8, rng)
			S.add(b, flutter, 0.0, 0.35)
			_grains(b, 150, 0.0, 3.35, 1400.0, 6000.0, 0.003, 0.9, rng)
			_grains(b, 14, 0.0, 3.3, 500.0, 1400.0, 0.012, 0.9, rng)   # deeper pops
			return S.make_loop(b, 0.4)
		&"gate":
			var b := _creak(0.9, rng.randf_range(55.0, 75.0), rng.randf_range(95.0, 130.0), rng)
			for k in 12:   # chain
				S.add(b, S.modal(0.06, [rng.randf_range(2200.0, 4200.0), rng.randf_range(3000.0, 6000.0)],
					[0.012, 0.008], [0.5, 0.4]), 0.05 + k * 0.07 + rng.randf_range(0.0, 0.02), 0.22)
			S.add(b, _thud(0.4, 95.0, 45.0, 0.1, 700.0, 0.06, 1.0, rng), 0.95, 1.8)
			return b
		&"research_done":
			var b := S.silence(1.6)
			var notes := [62, 69, 74, 76, 81]
			for k in notes.size():
				S.add(b, S.pluck(1.2, S.midi_hz(notes[k]), rng, 0.75, 0.997), k * 0.085, 0.8)
			S.add(b, _bell(86, 1.2, 0.5, rng), 0.42, 0.35)
			return S.shape_env(b, 0.002, 0.4)
		&"unit_ready":
			var b := _drum_frame(rng, 0.9)
			S.add(b, _drum_frame(rng, 1.0), 0.11, 1.0)
			S.add(b, _horn([[62, 0.0, 0.2], [69 - v * 2, 0.2, 0.45]], rng, 1500.0), 0.2, 0.9)
			return b
		&"promotion":
			var b := S.silence(1.1)
			var notes := [69, 74, 78, 81]
			for k in notes.size():
				S.add(b, S.pluck(0.8, S.midi_hz(notes[k]), rng, 0.9, 0.996), k * 0.07, 0.8)
			S.add(b, _bell(93, 0.8, 0.3, rng), 0.28, 0.4)
			return S.shape_env(b, 0.002, 0.3)
		&"coins":
			var b := S.silence(0.45)
			for k in 5 + v:
				S.add(b, S.modal(0.14, [rng.randf_range(3100.0, 4300.0), rng.randf_range(5200.0, 7400.0), rng.randf_range(8000.0, 9500.0)],
					[0.035, 0.022, 0.01], [0.8, 0.5, 0.3]), rng.randf_range(0.0, 0.28), rng.randf_range(0.4, 1.0))
			return b
		&"victory":
			var b := _horn([[62, 0.0, 0.3], [66, 0.3, 0.3], [69, 0.6, 0.3], [74, 0.9, 1.5]], rng, 1700.0)
			S.add(b, _horn([[50, 0.9, 1.5], [57, 0.9, 1.5]], rng, 1100.0), 0.0, 0.55)
			for k in 10:   # drum roll into the final note
				S.add(b, _drum_frame(rng, 0.9), 0.5 + k * 0.04, 0.25 + k * 0.04)
			S.add(b, _drum_war(rng), 0.9, 0.9)
			S.add(b, _bell(86, 1.6, 0.7, rng), 0.92, 0.3)
			return b
		&"defeat":
			var b := _bell(43, 3.2, 2.4, rng)
			S.add(b, _bell(43, 2.0, 1.8, rng), 1.35, 0.7)
			var low := S.tone(3.2, 73.4, 69.0, S.TRI)
			S.add(b, S.shape_env(S.lp(low, 300.0), 0.3, 2.0), 0.0, 0.5)
			return S.shape_env(b, 0.002, 1.2)
		# --- UI ---
		&"move":
			var b := S.modal(0.05, [rng.randf_range(1150.0, 1300.0), 2300.0], [0.008, 0.005], [0.8, 0.3])
			return S.add(b, S.decay(S.lp(S.noise(0.02, rng), 3000.0), 0.003), 0.0, 0.4)
		&"select":
			return S.shape_env(S.add(S.pluck(0.16, S.midi_hz(74), rng, 0.8, 0.985),
				S.pluck(0.16, S.midi_hz(81), rng, 0.8, 0.98), 0.02, 0.6), 0.001, 0.08)
		&"back":
			return S.shape_env(S.add(S.pluck(0.16, S.midi_hz(69), rng, 0.6, 0.985),
				S.pluck(0.16, S.midi_hz(62), rng, 0.6, 0.98), 0.03, 0.8), 0.001, 0.08)
		&"error":
			var b := _thud(0.1, 170.0, 130.0, 0.03, 500.0, 0.015, 0.5, rng)
			S.add(b, _thud(0.12, 140.0, 105.0, 0.035, 500.0, 0.015, 0.5, rng), 0.11, 1.0)
			return S.lp(b, 1200.0)
		&"open":
			var b := _whoosh(0.14, 900.0, 2600.0, 1.2, rng, 0.05, 0.07)
			S.gain(b, 0.5)
			return S.add(b, S.shape_env(S.pluck(0.2, S.midi_hz(69), rng, 0.7, 0.985), 0.001, 0.1), 0.05, 0.8)
		&"order_move":
			var b := S.pluck(0.18, S.midi_hz(62 + v * 2), rng, 0.6, 0.985)
			S.add(b, S.pluck(0.16, S.midi_hz(69 + v * 2), rng, 0.6, 0.985), 0.06, 0.8)
			return S.shape_env(b, 0.001, 0.08)
		&"order_attack":
			var b := _clang(0.16, rng.randf_range(1900.0, 2300.0), 0.035, rng, 0.9)
			S.gain(b, 0.5)
			return S.add(b, _thud(0.12, 150.0, 90.0, 0.03, 900.0, 0.015, 0.6, rng), 0.0, 1.0)
		&"select_unit":
			var b := _thud(0.08, rng.randf_range(210.0, 260.0), 150.0, 0.018, 900.0, 0.01, 0.5, rng)
			_grains(b, 3, 0.0, 0.05, 3800.0, 6000.0, 0.004, 0.25, rng)
			return b
		&"place":
			var b := _thud(0.2, rng.randf_range(150.0, 190.0), 80.0, 0.045, 1100.0, 0.025, 0.9, rng)
			S.add(b, S.modal(0.1, [rng.randf_range(600.0, 760.0)], [0.025], [0.3]), 0.0, 1.0)
			return b
		&"radial_tick":
			return S.modal(0.03, [rng.randf_range(1500.0, 1750.0), 3100.0], [0.004, 0.003], [0.8, 0.3])
	return S.silence(0.05)


static func _arrow_loose(rng: RandomNumberGenerator) -> PackedFloat32Array:
	var b := S.decay(S.pluck(0.22, rng.randf_range(150.0, 230.0), rng, 0.8, 0.975), 0.06)
	S.add(b, _whoosh(0.26, rng.randf_range(2600.0, 3600.0), rng.randf_range(1000.0, 1500.0), 1.4, rng, 0.03, 0.2), 0.015, 0.7)
	return b


# ---------------------------------------------------------------------------
# ambience beds (loops)
# ---------------------------------------------------------------------------

static func _ambience(id: StringName, rng: RandomNumberGenerator) -> PackedFloat32Array:
	match id:
		&"amb_wind":
			var b := S.noise(7.0, rng)
			S.bp(b, 420.0, 0.9)
			S.lp(b, 900.0)
			S.wobble(b, 0.45, 0.75, rng)
			var hiss := S.bp(S.noise(7.0, rng), 1500.0, 1.2)
			S.wobble(hiss, 0.3, 0.9, rng)
			S.add(b, hiss, 0.0, 0.25)
			return S.make_loop(b, 1.0)
		&"amb_birds":
			var b := S.silence(9.0)
			var t := 0.3
			while t < 7.6:
				var base := rng.randf_range(2300.0, 4200.0)
				var count := rng.randi_range(2, 5)
				var kind := rng.randi_range(0, 2)
				var g := rng.randf_range(0.25, 1.0)
				for k in count:
					var d := rng.randf_range(0.05, 0.11)
					var chirp: PackedFloat32Array
					if kind == 0:
						chirp = S.tone(d, base * 1.25, base * 0.85)
					elif kind == 1:
						chirp = S.tone(d, base * 0.85, base * 1.3)
					else:
						chirp = S.tone(d * 1.6, base, -1.0, S.SINE, 32.0, 0.08)
					S.shape_env(chirp, d * 0.3, d * 0.5)
					S.add(b, chirp, t + k * rng.randf_range(0.1, 0.16), g)
				t += rng.randf_range(0.7, 1.9)
			S.comb(b, 0.083, 0.3, 0.25)   # a little distance
			return S.make_loop(b, 0.8)
		&"amb_river":
			var b := S.noise(6.0, rng)
			S.bp(b, 1100.0, 0.7)
			S.wobble(b, 6.0, 0.35, rng)
			var low := S.lp(S.noise(6.0, rng), 300.0, 2)
			S.wobble(low, 1.5, 0.5, rng)
			S.add(b, low, 0.0, 1.6)
			for k in 60:   # burbles
				var f := rng.randf_range(500.0, 1500.0)
				var bl := S.decay(S.tone(0.06, f, f * rng.randf_range(1.2, 1.6)), 0.02, 0.004)
				S.add(b, bl, rng.randf_range(0.0, 5.9), rng.randf_range(0.1, 0.3))
			return S.make_loop(b, 0.8)
		&"amb_forest":
			var b := S.noise(7.0, rng)
			S.hp(b, 1800.0)
			S.lp(b, 5200.0)
			S.wobble(b, 0.9, 0.85, rng)
			S.wobble(b, 4.0, 0.3, rng)
			var body := S.bp(S.noise(7.0, rng), 650.0, 0.8)
			S.wobble(body, 0.5, 0.8, rng)
			S.add(b, body, 0.0, 0.5)
			_grains(b, 8, 0.2, 6.5, 1200.0, 2600.0, 0.008, 0.25, rng)   # twigs
			return S.make_loop(b, 1.0)
		&"amb_battle":
			var b := S.silence(8.0)
			for k in 70:
				S.add(b, _clang(0.22, rng.randf_range(1200.0, 2800.0), 0.06, rng, 0.8), rng.randf_range(0.0, 7.6),
					rng.randf_range(0.08, 0.3))
			for k in 40:
				S.add(b, _thud(0.2, rng.randf_range(100.0, 220.0), 70.0, 0.05, 1000.0, 0.03, 0.9, rng),
					rng.randf_range(0.0, 7.7), rng.randf_range(0.1, 0.3))
			for k in 34:
				var f0 := rng.randf_range(110.0, 240.0)
				S.add(b, _voice(rng.randf_range(0.3, 0.7), f0, f0 * rng.randf_range(0.7, 1.1), rng.randf_range(450.0, 760.0),
					rng.randf_range(900.0, 1300.0), rng, 0.6), rng.randf_range(0.0, 7.2), rng.randf_range(0.1, 0.3))
			var murmur := S.bp(S.noise(8.0, rng), 520.0, 1.0)
			S.wobble(murmur, 2.0, 0.6, rng)
			S.add(b, murmur, 0.0, 0.18)
			S.lp(b, 3200.0)                  # it is a *distant* battle
			S.comb(b, 0.071, 0.35, 0.3)
			S.comb(b, 0.113, 0.3, 0.25)
			return S.make_loop(b, 1.0)
	return S.silence(0.5)


# ---------------------------------------------------------------------------
# music instruments
# ---------------------------------------------------------------------------

static func _drum_frame(rng: RandomNumberGenerator, tune: float = 1.0) -> PackedFloat32Array:
	var b := _thud(0.35, 190.0 * tune, 120.0 * tune, 0.07, 1800.0, 0.02, 0.5, rng)
	S.add(b, S.modal(0.3, [165.0 * tune, 262.0 * tune, 371.0 * tune], [0.09, 0.05, 0.03], [0.5, 0.3, 0.15]))
	return b


static func _drum_war(rng: RandomNumberGenerator) -> PackedFloat32Array:
	var b := _thud(0.9, 92.0, 48.0, 0.2, 500.0, 0.05, 0.6, rng)
	S.add(b, S.modal(0.8, [61.0, 98.0, 143.0], [0.3, 0.16, 0.08], [0.6, 0.3, 0.15]))
	S.add(b, S.decay(S.lp(S.noise(0.05, rng), 2500.0), 0.008), 0.0, 0.5)   # beater
	return S.drive(b, 1.3)


static func _instrument(id: StringName, v: int, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var bases: Array = INSTRUMENTS[id]
	var base: int = bases[clampi(v, 0, bases.size() - 1)]
	match id:
		&"lute":
			var f := S.midi_hz(base)
			var b := S.pluck(1.5, f, rng, 0.55, 0.9965)
			# paired courses: a second, slightly detuned string
			S.add(b, S.pluck(1.5, f * 1.004, rng, 0.5, 0.996), 0.004, 0.7)
			S.comb(b, 1.0 / 190.0, 0.35, 0.3)      # body
			S.lp(b, 3200.0)
			return S.shape_env(b, 0.001, 0.5)
		&"harp":
			var f := S.midi_hz(base)
			var b := S.pluck(2.0, f, rng, 0.85, 0.9982)
			S.add(b, S.decay(S.tone(1.0, f * 2.0), 0.25, 0.002), 0.0, 0.12)
			S.lp(b, 5000.0)
			return S.shape_env(b, 0.001, 0.8)
		&"flute":
			var f := S.midi_hz(base)
			var b := S.tone(1.4, f * 0.992, f, S.SINE, 4.6, 0.007)
			S.add(b, S.tone(1.4, f * 2.0, -1.0, S.SINE, 4.6, 0.007), 0.0, 0.22)
			S.add(b, S.tone(1.4, f * 3.0, -1.0, S.SINE, 4.6, 0.007), 0.0, 0.07)
			var breath := S.bp(S.noise(1.4, rng), f * 2.0, 2.0)
			S.add(b, breath, 0.0, 0.10)
			var chiff := S.decay(S.bp(S.noise(0.08, rng), f * 3.0, 1.5), 0.02)
			S.add(b, chiff, 0.0, 0.25)
			return S.shape_env(b, 0.06, 0.5, 1.2)
		&"frame_drum":
			return _drum_frame(rng, [1.0, 1.12, 0.9][v % 3])
		&"war_drum":
			return _drum_war(rng)
		&"shaker":
			var b := S.hp(S.noise(0.09, rng), 4000.0)
			return S.decay(b, 0.018 + 0.01 * v, 0.004)
		&"drone":
			# Hurdy-gurdy-like sustained tonic + fifth. All partial frequencies are
			# snapped to whole cycles of the loop so it repeats without a seam.
			var secs := 6.0
			var n := int(secs * S.SRF)
			var b := PackedFloat32Array()
			b.resize(n)
			b.fill(0.0)
			var f0 := S.midi_hz(base)
			var voices := [[f0, 1.0], [f0 * 1.5, 0.6], [f0 * 2.0, 0.45], [f0 * 2.005, 0.3], [f0 * 3.0, 0.18]]
			for vc in voices:
				for h in range(1, 9):
					var fr: float = roundf(float(vc[0]) * h * secs) / secs
					if fr > 3200.0:
						break
					var amp: float = float(vc[1]) / pow(h, 1.25)
					var w := TAU * fr / S.SRF
					var ph := rng.randf() * TAU
					# sine by recurrence (much cheaper than sin() per sample)
					var c := 2.0 * cos(w)
					var y2 := amp * sin(ph - 2.0 * w)
					var y1 := amp * sin(ph - w)
					for i in n:
						var y := c * y1 - y2
						b[i] += y
						y2 = y1
						y1 = y
			# slow "wheel" pulsation, also loop-periodic
			var wl := TAU * (roundf(1.5 * secs) / secs) / S.SRF
			for i in n:
				b[i] *= 0.82 + 0.18 * sin(wl * i)
			return b
	return S.silence(0.1)
