extends Node
## Adaptive procedural music. A bar-based sequencer composes each bar from
## seeded phrase tables (modal progressions over a tonic+fifth drone, rhythm
## cells, a constrained melodic walk with motif recall) and triggers
## pre-rendered instrument samples through a pool of players.
##
## States: &"menu" &"peace" &"tension" &"battle" &"victory" &"defeat".
## State changes take effect on the next bar line (or at once with immediate).

const Lib := preload("res://src/audio/sfx_library.gd")

const DORIAN: Array[int] = [0, 2, 3, 5, 7, 9, 10]
const AEOLIAN: Array[int] = [0, 2, 3, 5, 7, 8, 10]
const MIXOLYDIAN: Array[int] = [0, 2, 4, 5, 7, 9, 10]
const TONIC := 50          # D3
const VOICES := 14

## meter: 4 = 4/4 (16 steps/bar, bpm = quarter), 6 = 6/8 (12 steps/bar, bpm = dotted quarter).
## Layer values are 0..1 levels (0 = silent). drone is in dB.
const CFG := {
	&"menu": {mode = "dorian", meter = 4, bpm = 63.0, drone = -19.0, lute = 0.0, harp = 0.85, bass = 0.5,
		flute = 0.55, frame = 0.0, war = 0.0, shaker = 0.0, density = 0, melody_chance = 0.75},
	&"peace": {mode = "mixolydian", meter = 6, bpm = 50.0, drone = -21.0, lute = 0.8, harp = 0.0, bass = 0.45,
		flute = 0.35, frame = 0.0, war = 0.0, shaker = 0.0, density = 0, melody_chance = 0.4},
	&"tension": {mode = "aeolian", meter = 4, bpm = 80.0, drone = -16.0, lute = 0.75, harp = 0.0, bass = 0.7,
		flute = 0.3, frame = 0.6, war = 0.35, shaker = 0.0, density = 1, melody_chance = 0.35},
	&"battle": {mode = "aeolian", meter = 6, bpm = 104.0, drone = -14.0, lute = 0.9, harp = 0.0, bass = 0.85,
		flute = 0.6, frame = 0.9, war = 0.95, shaker = 0.5, density = 2, melody_chance = 0.7},
	&"victory": {mode = "mixolydian", meter = 4, bpm = 96.0, drone = -18.0, lute = 0.8, harp = 0.7, bass = 0.7,
		flute = 0.7, frame = 0.6, war = 0.3, shaker = 0.3, density = 1, melody_chance = 1.0},
	&"defeat": {mode = "aeolian", meter = 4, bpm = 48.0, drone = -15.0, lute = 0.0, harp = 0.5, bass = 0.6,
		flute = 0.6, frame = 0.0, war = 0.5, shaker = 0.0, density = 0, melody_chance = 0.8},
}

## Four-bar chord-root progressions (scale degrees) that sit well over a tonic drone.
const PROGRESSIONS := {
	"dorian": [[0, 0, 3, 0], [0, 6, 0, 0], [0, 3, 6, 0], [0, 2, 3, 0], [0, 6, 3, 0]],
	"aeolian": [[0, 0, 6, 0], [0, 5, 6, 0], [0, 3, 4, 0], [0, 6, 5, 4], [0, 0, 5, 6]],
	"mixolydian": [[0, 0, 6, 0], [0, 3, 0, 6], [0, 6, 3, 0], [0, 4, 3, 0], [0, 0, 3, 6]],
}
## Plucked accompaniment rhythm cells by [meter][density] -> list of step lists.
const ARP_RHYTHMS := {
	4: [
		[[0, 8], [0, 4, 8, 12], [0, 6, 8, 12], [0, 4, 8, 10, 12]],
		[[0, 4, 6, 8, 12, 14], [0, 3, 6, 8, 11, 14], [0, 2, 4, 8, 10, 12]],
		[[0, 2, 4, 6, 8, 10, 12, 14], [0, 2, 3, 6, 8, 10, 11, 14]],
	],
	6: [
		[[0, 6], [0, 4, 8], [0, 4, 6, 10], [0, 2, 4, 6]],
		[[0, 2, 4, 6, 8, 10], [0, 4, 6, 8, 10], [0, 2, 6, 8, 10]],
		[[0, 2, 4, 6, 8, 10], [0, 2, 4, 6, 8, 10, 11], [0, 2, 3, 4, 6, 8, 9, 10]],
	],
}
## Chord-tone contours for the accompaniment (indices into root/third/fifth/octave).
const ARP_CONTOURS := [[0, 2, 3, 2], [0, 1, 2, 3], [0, 2, 1, 2], [3, 2, 1, 2], [0, 3, 2, 1], [0, 2, 3, 1, 2, 3]]
const MELODY_RHYTHMS := {
	4: [[0, 4, 8, 12], [0, 6, 8], [0, 4, 6, 8, 12], [0, 8, 12, 14], [0, 2, 4, 8], [4, 8, 12]],
	6: [[0, 6], [0, 4, 6], [0, 6, 10], [0, 2, 4, 6, 10], [0, 4, 6, 8, 10], [6, 8, 10]],
}
const FRAME_PATTERNS := {
	4: [[[0, 1.0], [6, 0.45], [8, 0.8], [14, 0.4]], [[0, 1.0], [4, 0.4], [8, 0.8], [10, 0.4], [12, 0.6]],
		[[0, 1.0], [3, 0.4], [6, 0.6], [8, 0.9], [12, 0.6], [14, 0.5]]],
	6: [[[0, 1.0], [4, 0.45], [6, 0.8], [10, 0.45]], [[0, 1.0], [2, 0.35], [4, 0.5], [6, 0.85], [8, 0.35], [10, 0.5]],
		[[0, 1.0], [4, 0.5], [6, 0.8], [8, 0.4], [10, 0.6], [11, 0.4]]],
}

var auto_advance: bool = true
var notes_scheduled: int = 0
var bars_played: int = 0

var _audio: Node = null
var _state: StringName = &"menu"
var _pending: StringName = &"menu"
var _cfg: Dictionary = CFG[&"menu"]
var _rng := RandomNumberGenerator.new()
var _players: Array[AudioStreamPlayer] = []
var _next_player: int = 0
var _drone: AudioStreamPlayer
var _drone_db: float = -60.0
var _events: Array = []        # [time, instrument, midi, velocity] sorted by time
var _ev_idx: int = 0
var _bar_time: float = 0.0
var _bar_len: float = 2.0
var _step: float = 0.125
var _phrase_bar: int = 0
var _progression: Array = [0, 0, 0, 0]
var _arp_rhythm: Array = [0, 8]
var _arp_contour: Array = [0, 2, 3, 2]
var _frame_pattern: Array = []
var _melody_on: bool = false
var _melody_degree: int = 4
var _motif: Array = []         # [[step, degree offset from chord root], ...] of the phrase's first bar
var _started: bool = false


func setup(audio: Node) -> void:
	_audio = audio
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rng.seed = 0x5EED_1066
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		p.bus = &"Music"
		add_child(p)
		_players.append(p)
	_drone = AudioStreamPlayer.new()
	_drone.bus = &"Music"
	_drone.volume_db = -60.0
	add_child(_drone)
	_enter_state(_state)
	_compose_bar()


func get_state() -> StringName:
	return _pending


## The state actually sounding right now (lags get_state() by up to one bar).
func get_playing_state() -> StringName:
	return _state


func set_state(state: StringName, immediate: bool = false) -> void:
	if not CFG.has(state):
		return
	_pending = state
	if immediate and state != _state:
		_enter_state(state)
		_bar_time = 0.0
		_compose_bar()


func reseed(new_seed: int) -> void:
	_rng.seed = new_seed


func _process(delta: float) -> void:
	if auto_advance:
		advance(minf(delta, 0.25))


## Moves the sequencer forward; triggers every note that became due.
func advance(dt: float) -> void:
	_update_drone(dt)
	_bar_time += dt
	while _ev_idx < _events.size() and _events[_ev_idx][0] <= _bar_time:
		var e: Array = _events[_ev_idx]
		_trigger(e[1], e[2], e[3])
		_ev_idx += 1
	if _bar_time >= _bar_len:
		_bar_time -= _bar_len
		bars_played += 1
		if _pending != _state:
			_enter_state(_pending)
		else:
			_phrase_bar = (_phrase_bar + 1) % 4
			if _phrase_bar == 0:
				_new_phrase()
		_compose_bar()


func _enter_state(state: StringName) -> void:
	_state = state
	_cfg = CFG[state]
	var meter: int = _cfg.meter
	if meter == 6:
		_step = 60.0 / float(_cfg.bpm) / 6.0
		_bar_len = _step * 12.0
	else:
		_step = 60.0 / float(_cfg.bpm) / 4.0
		_bar_len = _step * 16.0
	_phrase_bar = 0
	_melody_degree = 4
	_new_phrase()


func _new_phrase() -> void:
	var meter: int = _cfg.meter
	var progs: Array = PROGRESSIONS[_cfg.mode]
	_progression = progs[_rng.randi() % progs.size()]
	var rh: Array = ARP_RHYTHMS[meter][_cfg.density]
	_arp_rhythm = rh[_rng.randi() % rh.size()]
	_arp_contour = ARP_CONTOURS[_rng.randi() % ARP_CONTOURS.size()]
	var fp: Array = FRAME_PATTERNS[meter]
	_frame_pattern = fp[_rng.randi() % fp.size()]
	_melody_on = _rng.randf() < float(_cfg.melody_chance)
	_motif = []


func _scale() -> Array[int]:
	match _cfg.mode:
		"dorian":
			return DORIAN
		"mixolydian":
			return MIXOLYDIAN
	return AEOLIAN


func _degree_to_midi(degree: int, base: int) -> int:
	var sc := _scale()
	var oct := int(floor(float(degree) / 7.0))
	return base + sc[posmod(degree, 7)] + 12 * oct


func _compose_bar() -> void:
	_events.clear()
	_ev_idx = 0
	var meter: int = _cfg.meter
	var steps := 12 if meter == 6 else 16
	var beat := 6 if meter == 6 else 4
	var root: int = _progression[_phrase_bar]
	var chord := [root, root + 2, root + 4, root + 7]
	var last_bar := _phrase_bar == 3

	# --- bass: root on the downbeat, fifth (or octave) mid-bar
	var bass: float = _cfg.bass
	if bass > 0.0:
		_add(0, &"lute", _degree_to_midi(root, TONIC - 12), bass)
		if _cfg.density > 0 or _rng.randf() < 0.4:
			_add(steps / 2, &"lute", _degree_to_midi(root + (4 if _rng.randf() < 0.7 else 7), TONIC - 12), bass * 0.75)

	# --- plucked accompaniment (lute or harp)
	var pl_level: float = maxf(float(_cfg.lute), float(_cfg.harp))
	if pl_level > 0.0:
		var inst: StringName = &"lute" if float(_cfg.lute) >= float(_cfg.harp) else &"harp"
		var k := 0
		for st in _arp_rhythm:
			if int(st) != 0 and _rng.randf() < 0.12:
				k += 1
				continue                      # occasional breath
			var ci: int = _arp_contour[k % _arp_contour.size()]
			var deg: int = chord[ci]
			if _rng.randf() < 0.1:
				deg += 1                      # passing tone
			var accent := 1.0 if int(st) % beat == 0 else 0.72
			_add(int(st), inst, _degree_to_midi(deg, TONIC), pl_level * accent * _rng.randf_range(0.85, 1.0))
			k += 1
		if last_bar and float(_cfg.harp) > 0.0 and float(_cfg.lute) > 0.0:
			# cadence flourish when both plucked voices are present
			for j in 4:
				_add(steps - 4 + j, &"harp", _degree_to_midi(chord[j % 4] + 7, TONIC), 0.5)

	# --- melody: constrained walk, the first bar's motif returns in bar 3
	var fl: float = _cfg.flute
	if fl > 0.0 and _melody_on:
		var mel_inst: StringName = &"flute"
		var notes: Array = []
		if _phrase_bar == 2 and not _motif.is_empty() and _rng.randf() < 0.75:
			for m in _motif:
				notes.append([m[0], root + int(m[1]) + (1 if _rng.randf() < 0.15 else 0)])
		else:
			var rhs: Array = MELODY_RHYTHMS[meter]
			var rh: Array = rhs[_rng.randi() % rhs.size()]
			for st in rh:
				var strong := int(st) % beat == 0
				var d := _melody_degree
				if strong:
					d = _nearest_chord_degree(d + _rng.randi_range(-1, 1), root)
				else:
					d += [-1, 1, 1, -1, 2, -2][_rng.randi() % 6]
				d = clampi(d, 0, 11)
				_melody_degree = d
				notes.append([int(st), d])
			if _phrase_bar == 0:
				_motif = []
				for nt in notes:
					_motif.append([nt[0], int(nt[1]) - root])
		if last_bar and not notes.is_empty():
			# phrases come to rest on the tonic or fifth
			notes[notes.size() - 1][1] = _nearest_of(int(notes[notes.size() - 1][1]), [0, 4, 7])
			_melody_degree = notes[notes.size() - 1][1]
		for nt in notes:
			_add(int(nt[0]), mel_inst, _degree_to_midi(int(nt[1]), TONIC + 12), fl * _rng.randf_range(0.8, 1.0))

	# --- percussion
	var fr: float = _cfg.frame
	if fr > 0.0:
		for hit in _frame_pattern:
			if float(hit[1]) < 0.5 and _rng.randf() < 0.2:
				continue
			_add(int(hit[0]), &"frame_drum", _rng.randi() % 3, fr * float(hit[1]))
		if last_bar and _cfg.density >= 1:
			for j in 3:                       # pickup fill into the next phrase
				_add(steps - 3 + j, &"frame_drum", j % 3, fr * (0.5 + 0.15 * j))
	var war: float = _cfg.war
	if war > 0.0:
		_add(0, &"war_drum", 0, war)
		if _cfg.density >= 2:
			_add(steps / 2, &"war_drum", 1, war * 0.8)
			if last_bar:
				_add(steps - 2, &"war_drum", 1, war * 0.7)
		elif _cfg.density == 0 and _phrase_bar % 2 == 1:
			_events.pop_back()                # slow toll: every other bar only
	var sh: float = _cfg.shaker
	if sh > 0.0:
		for st in range(0, steps, 2):
			_add(st, &"shaker", st % 2, sh * (0.9 if st % beat == 0 else 0.5))

	_events.sort_custom(_by_time)


static func _by_time(a: Array, b: Array) -> bool:
	return a[0] < b[0]


func _add(step: int, inst: StringName, midi: int, vel: float) -> void:
	# a touch of human looseness keeps the plucks from sounding mechanical
	var t := float(step) * _step + _rng.randf_range(0.0, 0.012)
	_events.append([t, inst, midi, clampf(vel, 0.05, 1.0)])


func _nearest_chord_degree(d: int, root: int) -> int:
	var best := d
	var best_dist := 99
	for o in [-7, 0, 7]:
		for c in [0, 2, 4]:
			var cand: int = root + c + o
			var dist := absi(cand - d)
			if dist < best_dist:
				best_dist = dist
				best = cand
	return best


func _nearest_of(d: int, targets: Array) -> int:
	var best := d
	var best_dist := 99
	for t in targets:
		var dist := absi(int(t) - d)
		if dist < best_dist:
			best_dist = dist
			best = int(t)
	return best


func _trigger(inst: StringName, midi: int, vel: float) -> void:
	notes_scheduled += 1
	if _audio == null:
		return
	var bases: Array = Lib.INSTRUMENTS[inst]
	var vi := 0
	var pitch := 1.0
	if inst == &"lute" or inst == &"harp" or inst == &"flute":
		var best := 999
		for i in bases.size():
			var dist := absi(int(bases[i]) - midi)
			if dist < best:
				best = dist
				vi = i
		pitch = pow(2.0, float(midi - int(bases[vi])) / 12.0)
	else:
		vi = clampi(midi, 0, bases.size() - 1)
		pitch = _rng.randf_range(0.97, 1.03)
	var stream: AudioStream = _audio.get_ready_stream(inst, vi)
	if stream == null:
		return
	var p := _players[_next_player]
	_next_player = (_next_player + 1) % VOICES
	p.stream = stream
	p.pitch_scale = pitch
	p.volume_db = -9.0 + linear_to_db(vel) + _inst_trim(inst)
	_audio.start_player(p)


func _inst_trim(inst: StringName) -> float:
	match inst:
		&"flute":
			return -5.0
		&"harp":
			return -3.0
		&"war_drum":
			return 1.0
		&"shaker":
			return -12.0
		&"frame_drum":
			return -3.0
	return -2.0


func _update_drone(dt: float) -> void:
	var target: float = _cfg.drone
	_drone_db = move_toward(_drone_db, target, dt * 12.0)
	_drone.volume_db = _drone_db
	if not _started and _audio != null:
		var s: AudioStream = _audio.get_ready_stream(&"drone", 0)
		if s != null:
			_drone.stream = s
			_audio.start_player(_drone)
			_started = true
