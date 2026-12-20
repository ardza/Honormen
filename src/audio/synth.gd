extends RefCounted
## DSP toolkit for the procedural audio. Everything works on mono
## PackedFloat32Array buffers at SR and is pure / deterministic (callers pass a
## seeded RandomNumberGenerator), so it can run on a worker thread.

const SR := 22050
const SRF := 22050.0

enum { SINE, SAW, SQUARE, TRI }


static func silence(seconds: float) -> PackedFloat32Array:
	var b := PackedFloat32Array()
	b.resize(maxi(1, int(seconds * SRF)))
	b.fill(0.0)
	return b


static func noise(seconds: float, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var n := maxi(1, int(seconds * SRF))
	var b := PackedFloat32Array()
	b.resize(n)
	for i in n:
		b[i] = rng.randf() * 2.0 - 1.0
	return b


## Oscillator with an exponential glide from f0 to f1 (f1 <= 0: constant).
## vib_hz / vib_depth add vibrato (depth as a fraction of the frequency).
static func tone(seconds: float, f0: float, f1: float = -1.0, shape: int = SINE,
		vib_hz: float = 0.0, vib_depth: float = 0.0) -> PackedFloat32Array:
	var n := maxi(1, int(seconds * SRF))
	var b := PackedFloat32Array()
	b.resize(n)
	if f1 <= 0.0:
		f1 = f0
	var ratio := pow(f1 / f0, 1.0 / float(n))
	var f := f0
	var ph := 0.0
	var vph := 0.0
	var vinc := vib_hz / SRF * TAU
	for i in n:
		var ff := f
		if vib_depth > 0.0:
			ff = f * (1.0 + vib_depth * sin(vph))
			vph += vinc
		ph += ff / SRF
		if ph >= 1.0:
			ph -= 1.0
		match shape:
			SINE:
				b[i] = sin(ph * TAU)
			SAW:
				b[i] = ph * 2.0 - 1.0
			SQUARE:
				b[i] = 1.0 if ph < 0.5 else -1.0
			_:
				b[i] = 4.0 * absf(ph - 0.5) - 1.0
		f *= ratio
	return b


## Sum of exponentially decaying sine partials (bells, blades, struck wood/stone).
static func modal(seconds: float, freqs: Array, taus: Array, amps: Array) -> PackedFloat32Array:
	var n := maxi(1, int(seconds * SRF))
	var b := PackedFloat32Array()
	b.resize(n)
	b.fill(0.0)
	for k in freqs.size():
		var fk: float = freqs[k]
		if fk >= SRF * 0.48:
			continue
		var w := TAU * fk / SRF
		var r := exp(-1.0 / (maxf(0.001, float(taus[k])) * SRF))
		var c := 2.0 * r * cos(w)
		var r2 := r * r
		var y2 := 0.0
		var y1 := float(amps[k]) * sin(w)
		for i in n:
			b[i] += y1
			var y := c * y1 - r2 * y2
			y2 = y1
			y1 = y
	return b


## Karplus-Strong plucked string. bright 0..1, sustain ~0.99..0.9995 per-period loss.
static func pluck(seconds: float, freq: float, rng: RandomNumberGenerator, bright: float = 0.6,
		sustain: float = 0.996) -> PackedFloat32Array:
	var n := maxi(1, int(seconds * SRF))
	var b := PackedFloat32Array()
	b.resize(n)
	var period := maxi(2, int(round(SRF / freq)))
	var line := PackedFloat32Array()
	line.resize(period)
	var prev := 0.0
	for i in period:
		var x := rng.randf() * 2.0 - 1.0
		prev = prev + (x - prev) * (0.25 + 0.75 * bright)   # pick position / brightness
		line[i] = prev
	var mean := 0.0
	for i in period:
		mean += line[i]
	mean /= float(period)
	for i in period:
		line[i] -= mean
	var idx := 0
	var last := 0.0
	var damp := 0.5 + 0.45 * bright      # averaging weight
	for i in n:
		var cur := line[idx]
		b[i] = cur
		var nv := (cur * damp + last * (1.0 - damp)) * sustain
		last = cur
		line[idx] = nv
		idx += 1
		if idx >= period:
			idx = 0
	return b


## In place: attack ramp then exponential decay with time constant tau.
static func decay(b: PackedFloat32Array, tau: float, attack: float = 0.001) -> PackedFloat32Array:
	var n := b.size()
	var an := maxi(1, int(attack * SRF))
	var k := exp(-1.0 / (maxf(0.0005, tau) * SRF))
	var e := 1.0
	for i in n:
		if i < an:
			b[i] *= float(i) / float(an)
		else:
			b[i] *= e
			e *= k
	return b


## In place: linear attack / hold / release shaped envelope over the whole buffer.
static func shape_env(b: PackedFloat32Array, attack: float, release: float, curve: float = 1.0) -> PackedFloat32Array:
	var n := b.size()
	var an := mini(n, maxi(1, int(attack * SRF)))
	var rn := mini(n, maxi(1, int(release * SRF)))
	for i in an:
		b[i] *= pow(float(i) / float(an), curve)
	for i in rn:
		b[n - 1 - i] *= pow(float(i) / float(rn), curve)
	return b


## In place: slow random amplitude wobble (wind gusts, crowd swell). depth 0..1.
static func wobble(b: PackedFloat32Array, rate_hz: float, depth: float, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var n := b.size()
	var seg := maxi(8, int(SRF / maxf(0.05, rate_hz)))
	var a := 1.0 - depth * rng.randf()
	var t := 0
	while t < n:
		var nxt := 1.0 - depth * rng.randf()
		var m := mini(seg, n - t)
		for i in m:
			var x := float(i) / float(seg)
			x = x * x * (3.0 - 2.0 * x)
			b[t + i] *= a + (nxt - a) * x
		a = nxt
		t += seg
	return b


static func gain(b: PackedFloat32Array, g: float) -> PackedFloat32Array:
	for i in b.size():
		b[i] *= g
	return b


## In place one-pole low-pass (6 dB/oct per pass).
static func lp(b: PackedFloat32Array, fc: float, passes: int = 1) -> PackedFloat32Array:
	var a := 1.0 - exp(-TAU * minf(fc, SRF * 0.45) / SRF)
	for p in passes:
		var y := 0.0
		for i in b.size():
			y += (b[i] - y) * a
			b[i] = y
	return b


## In place one-pole high-pass.
static func hp(b: PackedFloat32Array, fc: float, passes: int = 1) -> PackedFloat32Array:
	var a := 1.0 - exp(-TAU * minf(fc, SRF * 0.45) / SRF)
	for p in passes:
		var y := 0.0
		for i in b.size():
			var x := b[i]
			y += (x - y) * a
			b[i] = x - y
	return b


## In place state-variable band-pass (TPT form: stable at any frequency),
## optionally sweeping f0 -> f1 (exponential). Unity gain at the centre.
static func bp(b: PackedFloat32Array, f0: float, q: float = 2.0, f1: float = -1.0) -> PackedFloat32Array:
	var n := b.size()
	if f1 <= 0.0:
		f1 = f0
	f0 = clampf(f0, 20.0, SRF * 0.45)
	f1 = clampf(f1, 20.0, SRF * 0.45)
	var ratio := pow(f1 / f0, 16.0 / float(n))
	var f := f0
	var k := 1.0 / maxf(0.5, q)
	var sweeping := absf(f1 - f0) > 0.5
	var g := tan(PI * f / SRF)
	var a1 := 1.0 / (1.0 + g * (g + k))
	var a2 := g * a1
	var a3 := g * a2
	var ic1 := 0.0
	var ic2 := 0.0
	for i in n:
		if sweeping and (i & 15) == 0:
			g = tan(PI * f / SRF)
			a1 = 1.0 / (1.0 + g * (g + k))
			a2 = g * a1
			a3 = g * a2
			f *= ratio
		var v3 := b[i] - ic2
		var v1 := a1 * ic1 + a2 * v3
		var v2 := ic2 + a2 * ic1 + a3 * v3
		ic1 = 2.0 * v1 - ic1
		ic2 = 2.0 * v2 - ic2
		b[i] = v1 * k
	return b


## In place soft saturation.
static func drive(b: PackedFloat32Array, amount: float) -> PackedFloat32Array:
	var norm := 1.0 / tanh(amount)
	for i in b.size():
		b[i] = tanh(b[i] * amount) * norm
	return b


## In place feedback comb (body resonance / tiny room).
static func comb(b: PackedFloat32Array, delay: float, feedback: float, wet: float = 0.5) -> PackedFloat32Array:
	var d := maxi(1, int(delay * SRF))
	var line := PackedFloat32Array()
	line.resize(d)
	line.fill(0.0)
	var idx := 0
	for i in b.size():
		var x := b[i]
		var y := line[idx]
		line[idx] = x + y * feedback
		b[i] = x + y * wet
		idx += 1
		if idx >= d:
			idx = 0
	return b


## dst += src * g starting at `at` seconds; grows dst when needed. Returns dst.
static func add(dst: PackedFloat32Array, src: PackedFloat32Array, at: float = 0.0, g: float = 1.0) -> PackedFloat32Array:
	var off := maxi(0, int(at * SRF))
	var need := off + src.size()
	if need > dst.size():
		var old := dst.size()
		dst.resize(need)
		for i in range(old, need):
			dst[i] = 0.0
	for i in src.size():
		dst[off + i] += src[i] * g
	return dst


## Two formant band-passes over a source (vowel-ish colour).
static func formants(src: PackedFloat32Array, f1: float, f2: float, q: float = 5.0) -> PackedFloat32Array:
	var a := src.duplicate()
	var c := src.duplicate()
	bp(a, f1, q)
	bp(c, f2, q)
	for i in a.size():
		a[i] = a[i] + c[i] * 0.7
	return a


## Makes the buffer loop seamlessly by cross-fading its tail into its head.
static func make_loop(b: PackedFloat32Array, xfade: float) -> PackedFloat32Array:
	var x := mini(int(xfade * SRF), b.size() / 2)
	var n := b.size() - x
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		out[i] = b[i]
	for i in x:
		var t := float(i) / float(x)
		# equal-power crossfade between the tail (fading out) and the head (fading in)
		out[i] = b[i] * sqrt(t) + b[n + i] * sqrt(1.0 - t)
	return out


## Removes DC, guards NaN, normalises to `peak`, and adds click-free edges.
static func finalize(b: PackedFloat32Array, peak: float = 0.85, edge_fade: bool = true) -> PackedFloat32Array:
	var n := b.size()
	var mean := 0.0
	for i in n:
		var v := b[i]
		if is_nan(v) or is_inf(v):
			v = 0.0
			b[i] = 0.0
		mean += v
	mean /= float(maxi(1, n))
	var mx := 0.000001
	for i in n:
		var v := b[i] - mean
		b[i] = v
		var av := absf(v)
		if av > mx:
			mx = av
	var g := peak / mx
	for i in n:
		b[i] *= g
	if edge_fade:
		var fi := mini(n / 2, 32)
		for i in fi:
			b[i] *= float(i) / float(fi)
		var fo := mini(n / 2, 220)
		for i in fo:
			b[n - 1 - i] *= float(i) / float(fo)
	return b


static func to_wav(b: PackedFloat32Array, loop: bool = false) -> AudioStreamWAV:
	var n := b.size()
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	for i in n:
		bytes.encode_s16(i * 2, int(clampf(b[i], -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = SR
	w.stereo = false
	w.data = bytes
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = n
	return w


## {peak, rms, dc, seconds, nan: bool} measured from a 16-bit mono stream.
static func analyze(w: AudioStreamWAV) -> Dictionary:
	var d := w.data
	var n := d.size() / 2
	if n == 0:
		return {peak = 0.0, rms = 0.0, dc = 0.0, seconds = 0.0, samples = 0}
	var peak := 0
	var sum := 0.0
	var sq := 0.0
	for i in n:
		var v := d.decode_s16(i * 2)
		var a := absi(v)
		if a > peak:
			peak = a
		sum += v
		sq += float(v) * float(v)
	return {peak = peak / 32767.0, rms = sqrt(sq / n) / 32767.0, dc = sum / n / 32767.0,
		seconds = float(n) / float(w.mix_rate), samples = n}


static func midi_hz(m: float) -> float:
	return 440.0 * pow(2.0, (m - 69.0) / 12.0)
