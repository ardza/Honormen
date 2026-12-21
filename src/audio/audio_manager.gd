extends Node
## Autoload "Audio": fully procedural sound. Every effect, ambience bed and
## music instrument is synthesized in code (see sfx_library.gd) on a worker
## thread at startup and cached; nothing is loaded from disk.
##
## Public API
##   play(id, pos = null, volume_db = 0)   positional one-shot (non-positional when pos is null)
##   play_ui(id)                           UI bus one-shot (works while paused)
##   set_music_state(state) / get_music_state()   &"menu" &"peace" &"tension" &"battle" &"victory" &"defeat"
##   get_combat_intensity()                0..1 decaying meter fed by combat Events near the camera
##   add_combat_intensity(amount, pos = null)
##   has_sound(id), get_sound_ids(), get_stream(id, variation), is_library_ready()
##   get_active_voice_count(id = &""), get_listener_focus(), apply_volumes()
##   music_auto (bool): when true (default) the music state follows the match.
##
## Sound ids: see sfx_library.gd DEFS. Other systems normally only emit Events;
## the mapping from Events to sounds lives here.

const S := preload("res://src/audio/synth.gd")
const Lib := preload("res://src/audio/sfx_library.gd")
const MusicScript := preload("res://src/audio/music_director.gd")
const AmbienceScript := preload("res://src/audio/ambience.gd")

const BUSES: Array[StringName] = [&"Music", &"SFX", &"UI", &"Ambience"]
const MAX_SFX_VOICES := 24
const MAX_FLAT_VOICES := 8
const MAX_FIRE_LOOPS := 4
const MAX_TRACKED_FIRES := 160
const UNIT_SIZE := 46.0            # metres at which a positional sound plays at its nominal level
const MAX_DISTANCE := 260.0
const ARROW_BATCH_MS := 80
const ALERT_HORN_COOLDOWN_MS := 8000
const PAUSE_DUCK_DB := -9.0

var music: Node = null             # MusicDirector
var ambience: Node = null
var music_auto: bool = true
## Counters for debugging / tests.
var stats := {played = 0, dropped_gap = 0, dropped_cap = 0, dropped_full = 0, stolen = 0, not_ready = 0}
## False when no audio device exists (CI / --headless use the dummy driver): voices are
## still tracked and limited, but nothing is handed to the mixer.
var output_enabled: bool = true
## Main-thread milliseconds spent in _ready (the startup cost the player feels).
var startup_ms: float = 0.0
## Worker milliseconds spent synthesizing the whole library (0 until finished).
var library_ms: float = 0.0

# --- stream cache (shared with the worker thread; guarded by _mutex) ---
var _streams: Dictionary = {}
var _mutex := Mutex.new()
var _thread: Thread = null
var _cancel: bool = false
var _worker_done: bool = false

# --- voices ---
var _v3d: Array[AudioStreamPlayer3D] = []
var _v3d_id: Array[StringName] = []
var _v3d_pri: PackedInt32Array = []
var _v3d_end: PackedInt64Array = []
var _v3d_start: PackedInt64Array = []
var _flat: Array[AudioStreamPlayer] = []
var _flat_id: Array[StringName] = []
var _flat_end: PackedInt64Array = []
var _last_play: Dictionary = {}    # id -> msec
var _last_var: Dictionary = {}     # id -> variation index
var _rng := RandomNumberGenerator.new()

# --- listener ---
var _has_listener: bool = false
var _cam_pos: Vector3 = Vector3.ZERO
var _focus: Vector3 = Vector3.ZERO
var _cam_height: float = 40.0

# --- game state ---
var _intensity: float = 0.0
var _battle_hold: float = 0.0
var _tension_hold: float = 0.0
var _end_state: StringName = &""
var _auto_state_last: StringName = &""
var _tick: float = 0.0
var _sight_tick: float = 0.0
var _paused: bool = false
var _arrow_count: int = 0
var _arrow_sum: Vector3 = Vector3.ZERO
var _arrow_t0: int = 0
var _last_alert_horn: int = -100000
var _last_keep_rumble: int = -100000
var _last_select: int = -100000
var _last_collapse_ms: int = -100000
var _last_collapse_pos: Vector3 = Vector3.ZERO
var _weapon_family: Dictionary = {}
var _fires: Array[Vector3] = []
var _fire_players: Array[AudioStreamPlayer3D] = []
var _fire_levels: PackedFloat32Array = []
var _fire_targets: PackedFloat32Array = []
var _fire_on: Array[bool] = []


func _ready() -> void:
	var t0 := Time.get_ticks_usec()
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rng.randomize()
	output_enabled = AudioServer.get_driver_name().to_lower() != "dummy"
	_setup_buses()
	_setup_voices()
	music = MusicScript.new()
	music.name = "Music"
	add_child(music)
	music.setup(self)
	ambience = AmbienceScript.new()
	ambience.name = "Ambience"
	add_child(ambience)
	ambience.setup(self)
	_connect_events()
	apply_volumes()
	_start_worker()
	startup_ms = (Time.get_ticks_usec() - t0) / 1000.0


func _exit_tree() -> void:
	_cancel = true
	if _thread != null and _thread.is_started():
		_thread.wait_to_finish()
	_thread = null
	# Stop everything so no playback object outlives the audio server at quit.
	_silence(self)


func _silence(node: Node) -> void:
	for c in node.get_children():
		if c is AudioStreamPlayer or c is AudioStreamPlayer3D:
			c.stop()
			c.stream = null
		else:
			_silence(c)


# ---------------------------------------------------------------------------
# public API
# ---------------------------------------------------------------------------

## Positional one-shot. Unknown ids are ignored. `pos` may be null (non-positional).
func play(id: StringName, pos = null, volume_db: float = 0.0) -> void:
	var def = Lib.DEFS.get(id)
	if def == null:
		return
	if pos is Vector3:
		_play_3d(id, def, pos, volume_db)
	else:
		_play_flat(id, def, volume_db, &"UI" if def.get("ui", false) else &"SFX")


## Non-positional one-shot on the UI bus (keeps playing while the game is paused).
func play_ui(id: StringName) -> void:
	var def = Lib.DEFS.get(id)
	if def == null:
		return
	_play_flat(id, def, 0.0, &"UI")


func set_music_state(state: StringName) -> void:
	if music != null:
		music.set_state(state, state == &"victory" or state == &"defeat")


func get_music_state() -> StringName:
	return music.get_state() if music != null else &"menu"


func get_combat_intensity() -> float:
	return _intensity


## Feeds the combat-intensity meter. With a position the amount is scaled by how
## close it is to what the camera looks at.
func add_combat_intensity(amount: float, pos = null) -> void:
	var w := 1.0
	if pos is Vector3:
		w = _nearness(pos)
	_intensity = clampf(_intensity + amount * w, 0.0, 1.0)


func has_sound(id: StringName) -> bool:
	return Lib.DEFS.has(id)


func get_sound_ids() -> Array:
	return Lib.DEFS.keys()


func get_variation_count(id: StringName) -> int:
	if Lib.DEFS.has(id):
		return Lib.DEFS[id].n
	if Lib.INSTRUMENTS.has(id):
		return Lib.INSTRUMENTS[id].size()
	return 1 if Lib.AMBIENCE_IDS.has(id) else 0


## Starts a player if there is an audio device (used by the music and ambience too).
func start_player(player: Node, from: float = 0.0) -> void:
	if output_enabled:
		player.play(from)


## The stream for a sound variation, synthesizing it right now if needed.
## Also serves ambience beds (&"amb_*") and instrument samples. Null if unknown.
func get_stream(id: StringName, variation: int = 0) -> AudioStreamWAV:
	var key := Lib.stream_key(id, variation)
	_mutex.lock()
	var s = _streams.get(key)
	_mutex.unlock()
	if s != null:
		return s
	s = Lib.render(id, variation)
	if s != null:
		_mutex.lock()
		_streams[key] = s
		_mutex.unlock()
	return s


## The cached stream, or null while it has not been synthesized yet (never blocks
## while the background worker is still running).
func get_ready_stream(id: StringName, variation: int = 0) -> AudioStreamWAV:
	var key := Lib.stream_key(id, variation)
	_mutex.lock()
	var s = _streams.get(key)
	_mutex.unlock()
	if s == null and _worker_done:
		s = get_stream(id, variation)
	return s


func is_library_ready() -> bool:
	return _worker_done


## Number of positional + flat voices currently sounding (optionally for one id / positional only).
func get_active_voice_count(id: StringName = &"", positional_only: bool = false) -> int:
	var now := Time.get_ticks_msec()
	var c := 0
	for i in _v3d.size():
		if _v3d_end[i] > now and (id == &"" or _v3d_id[i] == id):
			c += 1
	if positional_only:
		return c
	for i in _flat.size():
		if _flat_end[i] > now and (id == &"" or _flat_id[i] == id):
			c += 1
	return c


## Ground point the camera looks at (Vector3.ZERO without a camera).
func get_listener_focus() -> Vector3:
	return _focus


func has_listener() -> bool:
	return _has_listener


## Re-reads the volume settings from InputHub and applies them to the buses.
func apply_volumes() -> void:
	var m := _setting("master_volume", 0.8)
	var mu := _setting("music_volume", 0.6)
	var sfx := _setting("sfx_volume", 0.9)
	var amb := _setting("ambience_volume", 0.75)
	_set_bus_linear(&"Master", m, 0.0)
	_set_bus_linear(&"Music", mu, 0.0)
	_set_bus_linear(&"UI", sfx, 0.0)
	_set_bus_linear(&"SFX", sfx, PAUSE_DUCK_DB if _paused else 0.0)
	_set_bus_linear(&"Ambience", sfx * amb, PAUSE_DUCK_DB if _paused else 0.0)


# ---------------------------------------------------------------------------
# setup
# ---------------------------------------------------------------------------

func _setup_buses() -> void:
	for b in BUSES:
		if AudioServer.get_bus_index(b) == -1:
			AudioServer.add_bus()
			var idx := AudioServer.bus_count - 1
			AudioServer.set_bus_name(idx, b)
			AudioServer.set_bus_send(idx, &"Master")
			if b == &"SFX" or b == &"Ambience":
				var lpf := AudioEffectLowPassFilter.new()
				lpf.cutoff_hz = 900.0
				AudioServer.add_bus_effect(idx, lpf)
				AudioServer.set_bus_effect_enabled(idx, AudioServer.get_bus_effect_count(idx) - 1, false)
			if b == &"SFX":
				var rev := AudioEffectReverb.new()
				rev.room_size = 0.35
				rev.damping = 0.6
				rev.wet = 0.09
				rev.dry = 1.0
				rev.spread = 0.8
				AudioServer.add_bus_effect(idx, rev)
	var master := AudioServer.get_bus_index(&"Master")
	if master >= 0 and not _has_effect(master, "AudioEffectHardLimiter"):
		var comp := AudioEffectCompressor.new()
		comp.threshold = -10.0
		comp.ratio = 2.5
		comp.attack_us = 8000.0
		comp.release_ms = 220.0
		AudioServer.add_bus_effect(master, comp)
		var lim := AudioEffectHardLimiter.new()
		lim.ceiling_db = -0.6
		lim.pre_gain_db = 0.0
		AudioServer.add_bus_effect(master, lim)


func _has_effect(bus: int, cls: String) -> bool:
	return _find_effect(bus, cls) >= 0


func _find_effect(bus: int, cls: String) -> int:
	for i in AudioServer.get_bus_effect_count(bus):
		var e := AudioServer.get_bus_effect(bus, i)
		if e != null and e.is_class(cls):
			return i
	return -1


func _setup_voices() -> void:
	_v3d_pri.resize(MAX_SFX_VOICES)
	_v3d_end.resize(MAX_SFX_VOICES)
	_v3d_start.resize(MAX_SFX_VOICES)
	for i in MAX_SFX_VOICES:
		var p := _make_3d(&"SFX")
		_v3d.append(p)
		_v3d_id.append(&"")
		_v3d_pri[i] = 0
		_v3d_end[i] = 0
		_v3d_start[i] = 0
	_flat_end.resize(MAX_FLAT_VOICES)
	for i in MAX_FLAT_VOICES:
		var p := AudioStreamPlayer.new()
		p.bus = &"UI"
		add_child(p)
		_flat.append(p)
		_flat_id.append(&"")
		_flat_end[i] = 0
	_fire_levels.resize(MAX_FIRE_LOOPS)
	_fire_targets.resize(MAX_FIRE_LOOPS)
	for i in MAX_FIRE_LOOPS:
		var p := _make_3d(&"SFX")
		p.unit_size = UNIT_SIZE * 0.8
		p.volume_db = -60.0
		_fire_players.append(p)
		_fire_levels[i] = 0.0
		_fire_targets[i] = 0.0
		_fire_on.append(false)


func _make_3d(bus: StringName) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.bus = bus
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_SQUARE_DISTANCE
	p.unit_size = UNIT_SIZE
	p.max_distance = MAX_DISTANCE
	p.max_db = 3.0
	p.panning_strength = 0.7
	p.attenuation_filter_cutoff_hz = 6000.0
	p.attenuation_filter_db = -18.0
	p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	add_child(p)
	return p


func _start_worker() -> void:
	var jobs: Array = []
	# What the first seconds need comes first: UI clicks, then the music, then combat.
	for id in [&"move", &"select", &"back", &"open", &"error", &"radial_tick", &"place", &"select_unit",
			&"order_move", &"order_attack"]:
		_queue_jobs(jobs, id)
	for inst in [&"drone", &"harp", &"lute", &"flute", &"frame_drum", &"war_drum", &"shaker"]:
		for v in Lib.INSTRUMENTS[inst].size():
			jobs.append([inst, v])
	jobs.append([&"amb_wind", 0])
	for id in Lib.DEFS:
		if not _jobs_has(jobs, id):
			_queue_jobs(jobs, id)
	for id in Lib.AMBIENCE_IDS:
		if id != &"amb_wind":
			jobs.append([id, 0])
	_thread = Thread.new()
	var err := _thread.start(_worker.bind(jobs), Thread.PRIORITY_LOW)
	if err != OK:
		_thread = null
		_worker_done = true     # fall back to synthesizing on demand


func _queue_jobs(jobs: Array, id: StringName) -> void:
	for v in Lib.DEFS[id].n:
		jobs.append([id, v])


func _jobs_has(jobs: Array, id: StringName) -> bool:
	for j in jobs:
		if j[0] == id:
			return true
	return false


func _worker(jobs: Array) -> void:
	var t0 := Time.get_ticks_usec()
	for j in jobs:
		if _cancel:
			return
		var key := Lib.stream_key(j[0], j[1])
		_mutex.lock()
		var have := _streams.has(key)
		_mutex.unlock()
		if have:
			continue
		var s := Lib.render(j[0], j[1])
		_mutex.lock()
		if not _streams.has(key):
			_streams[key] = s
		_mutex.unlock()
	_on_worker_done.call_deferred((Time.get_ticks_usec() - t0) / 1000.0)


func _on_worker_done(ms: float) -> void:
	library_ms = ms
	_worker_done = true


func _connect_events() -> void:
	Events.match_started.connect(_on_match_started)
	Events.match_ended.connect(_on_match_ended)
	Events.pause_changed.connect(_on_pause_changed)
	Events.settings_changed.connect(apply_volumes)
	Events.projectile_fired.connect(_on_projectile_fired)
	Events.projectile_impact.connect(_on_projectile_impact)
	Events.melee_hit.connect(_on_melee_hit)
	Events.charge_impact.connect(_on_charge_impact)
	Events.soldier_killed.connect(_on_soldier_killed)
	Events.squad_routed.connect(_on_squad_routed)
	Events.squad_rallied.connect(_on_squad_rallied)
	Events.squad_charged.connect(_on_squad_charged)
	Events.squad_flanked.connect(_on_squad_flanked)
	Events.squad_promoted.connect(_on_squad_promoted)
	Events.ability_used.connect(_on_ability_used)
	Events.building_placed.connect(_on_building_placed)
	Events.building_completed.connect(_on_building_completed)
	Events.building_damaged.connect(_on_building_damaged)
	Events.building_destroyed.connect(_on_building_destroyed)
	Events.structure_collapsed.connect(_on_structure_collapsed)
	Events.fire_started.connect(_on_fire_started)
	Events.fire_extinguished.connect(_on_fire_extinguished)
	Events.tree_felled.connect(_on_tree_felled)
	Events.production_finished.connect(_on_production_finished)
	Events.tech_researched.connect(_on_tech_researched)
	Events.alert.connect(_on_alert)
	Events.supply_cart_lost.connect(_on_supply_cart_lost)
	Events.radial_opened.connect(_on_radial_opened)
	Events.radial_highlighted.connect(_on_radial_highlighted)
	Events.radial_closed.connect(_on_radial_closed)
	Events.selection_changed.connect(_on_selection_changed)
	Events.placement_started.connect(_on_placement_started)
	Events.placement_ended.connect(_on_placement_ended)


# ---------------------------------------------------------------------------
# voices
# ---------------------------------------------------------------------------

func _pick_stream(id: StringName, def: Dictionary) -> AudioStreamWAV:
	var n: int = def.n
	var v := _rng.randi() % n
	if n > 1 and v == int(_last_var.get(id, -1)):
		v = (v + 1) % n
	var s := get_ready_stream(id, v)
	if s == null:
		# still being synthesized: any variation that is ready will do
		for k in n:
			s = get_ready_stream(id, k)
			if s != null:
				v = k
				break
	_last_var[id] = v
	return s


func _gate(id: StringName, def: Dictionary, now: int) -> bool:
	if now - int(_last_play.get(id, -100000)) < int(def.gap):
		stats.dropped_gap += 1
		return false
	return true


func _play_3d(id: StringName, def: Dictionary, pos: Vector3, volume_db: float) -> void:
	var now := Time.get_ticks_msec()
	if not _gate(id, def, now):
		return
	var pri: int = def.pri
	var same := 0
	var free := -1
	var steal := -1
	var steal_pri := pri
	var steal_start := now + 1
	for i in MAX_SFX_VOICES:
		if _v3d_end[i] <= now:
			if free == -1:
				free = i
			continue
		if _v3d_id[i] == id:
			same += 1
		var vp := _v3d_pri[i]
		if vp < steal_pri or (vp == steal_pri and vp < pri and _v3d_start[i] < steal_start):
			steal = i
			steal_pri = vp
			steal_start = _v3d_start[i]
	if same >= int(def.cap):
		stats.dropped_cap += 1
		return
	var slot := free
	if slot == -1:
		if steal == -1:
			stats.dropped_full += 1
			return
		slot = steal
		stats.stolen += 1
	var stream := _pick_stream(id, def)
	if stream == null:
		stats.not_ready += 1
		return
	var p := _v3d[slot]
	var pitch := 1.0 + _rng.randf_range(-1.0, 1.0) * float(def.pv)
	p.stream = stream
	p.pitch_scale = pitch
	p.volume_db = float(def.vol) + volume_db + _rng.randf_range(-1.5, 0.5)
	p.global_position = pos
	start_player(p)
	_v3d_id[slot] = id
	_v3d_pri[slot] = pri
	_v3d_start[slot] = now
	_v3d_end[slot] = now + int(stream.get_length() / pitch * 1000.0)
	_last_play[id] = now
	stats.played += 1


func _play_flat(id: StringName, def: Dictionary, volume_db: float, bus: StringName) -> void:
	var now := Time.get_ticks_msec()
	if not _gate(id, def, now):
		return
	var same := 0
	var slot := -1
	var oldest := 0
	for i in MAX_FLAT_VOICES:
		if _flat_end[i] <= now:
			if slot == -1:
				slot = i
			continue
		if _flat_id[i] == id:
			same += 1
		if _flat_end[i] < _flat_end[oldest]:
			oldest = i
	if same >= int(def.cap):
		stats.dropped_cap += 1
		return
	if slot == -1:
		slot = oldest
		stats.stolen += 1
	var stream := _pick_stream(id, def)
	if stream == null:
		stats.not_ready += 1
		return
	var p := _flat[slot]
	var pitch := 1.0 + _rng.randf_range(-1.0, 1.0) * float(def.pv)
	p.stream = stream
	p.bus = bus
	p.pitch_scale = pitch
	p.volume_db = float(def.vol) + volume_db
	start_player(p)
	_flat_id[slot] = id
	_flat_end[slot] = now + int(stream.get_length() / pitch * 1000.0)
	_last_play[id] = now
	stats.played += 1


# ---------------------------------------------------------------------------
# per-frame
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	_update_listener()
	if _arrow_count > 0 and Time.get_ticks_msec() - _arrow_t0 >= ARROW_BATCH_MS:
		_flush_arrows()
	if not _paused:
		_intensity = maxf(0.0, _intensity - delta * (0.03 + 0.07 * _intensity))
		_battle_hold = maxf(0.0, _battle_hold - delta)
		_tension_hold = maxf(0.0, _tension_hold - delta)
	for i in MAX_FIRE_LOOPS:
		var lvl := move_toward(_fire_levels[i], _fire_targets[i], delta * 1.5)
		_fire_levels[i] = lvl
		var p := _fire_players[i]
		if lvl > 0.01:
			p.volume_db = linear_to_db(lvl) - 4.0
		elif _fire_on[i]:
			_fire_on[i] = false
			p.stop()
	_tick -= delta
	if _tick <= 0.0:
		_tick = 0.25
		_update_fire_loops()
		_update_music_state()


func _update_listener() -> void:
	var cam: Camera3D = null
	if Game.in_match and Game.player != null and is_instance_valid(Game.player):
		var c = Game.player.get("camera")
		if c != null and is_instance_valid(c) and c is Camera3D and c.is_inside_tree():
			cam = c
	if cam == null:
		var vp := get_viewport()
		if vp != null:
			cam = vp.get_camera_3d()
	if cam == null:
		_has_listener = false
		return
	_has_listener = true
	_cam_pos = cam.global_position
	var fwd := -cam.global_transform.basis.z
	var ground := 0.0
	if Game.world != null and is_instance_valid(Game.world) and Game.world.has_method("get_height"):
		ground = Game.world.get_height(_cam_pos.x, _cam_pos.z)
	_cam_height = maxf(5.0, _cam_pos.y - ground)
	if fwd.y < -0.05:
		_focus = _cam_pos + fwd * minf(_cam_height / -fwd.y, 400.0)
	else:
		_focus = _cam_pos + fwd * 40.0
		_focus.y = ground


## 0..1: how close a world position is to what the player is looking at.
func _nearness(pos: Vector3) -> float:
	if not _has_listener:
		return 1.0
	var d := Vector2(pos.x - _focus.x, pos.z - _focus.z).length()
	var view := 25.0 + _cam_height * 0.6
	return clampf(1.0 - (d - view) / (60.0 + _cam_height), 0.0, 1.0)


func _update_music_state() -> void:
	if not Game.in_match:
		_end_state = &""
	else:
		_sight_tick -= 0.25
		if _sight_tick <= 0.0:
			_sight_tick = 1.0
			if _enemies_in_view():
				_tension_hold = 6.0
	if not music_auto or music == null:
		return
	var want := _auto_state()
	if want != _auto_state_last:
		_auto_state_last = want
		set_music_state(want)


func _auto_state() -> StringName:
	if not Game.in_match:
		return &"menu"
	if _end_state != &"":
		return _end_state
	if _intensity > 0.45:
		_battle_hold = 8.0
		return &"battle"
	if _battle_hold > 0.0 and _intensity > 0.12:
		return &"battle"
	if _intensity > 0.1:
		_tension_hold = maxf(_tension_hold, 6.0)
	if _tension_hold > 0.0:
		return &"tension"
	return &"peace"


func _enemies_in_view() -> bool:
	var units = Game.units
	if units == null or not is_instance_valid(units) or not units.has_method("query_enemies") or not _has_listener:
		return false
	var enemies: Array = units.query_enemies(_focus, 30.0 + _cam_height * 0.5, Game.player_team)
	if enemies.is_empty():
		return false
	var world = Game.world
	if world == null or not is_instance_valid(world) or not world.has_method("is_visible_to"):
		return true
	for e in enemies:
		if Game.is_valid_entity(e) and world.is_visible_to(Game.player_team, e.get_center()):
			return true
	return false


func _flush_arrows() -> void:
	var c := _arrow_count
	var pos := _arrow_sum / float(c)
	_arrow_count = 0
	_arrow_sum = Vector3.ZERO
	if c >= 5:
		play(&"arrow_volley", pos, minf(6.0, float(c) * 0.15))
	else:
		play(&"arrow_loose", pos, float(c - 1))


func _update_fire_loops() -> void:
	# Nearest fires to the focus get the looping crackle voices.
	var used: Array[int] = []
	for slot in MAX_FIRE_LOOPS:
		var best := -1
		var best_d := 1.0e12
		for i in _fires.size():
			if used.has(i):
				continue
			var d := _fires[i].distance_squared_to(_focus)
			if d < best_d:
				# keep loop voices spread out: skip fires right next to an already chosen one
				var crowded := false
				for u in used:
					if _fires[u].distance_squared_to(_fires[i]) < 36.0:
						crowded = true
						break
				if crowded:
					continue
				best_d = d
				best = i
		var p := _fire_players[slot]
		if best == -1:
			_fire_targets[slot] = 0.0
			continue
		used.append(best)
		var near := 0
		for f in _fires:
			if f.distance_squared_to(_fires[best]) < 100.0:
				near += 1
		_fire_targets[slot] = clampf(0.55 + 0.1 * near, 0.0, 1.0)
		if p.global_position.distance_squared_to(_fires[best]) > 0.01:
			if _fire_levels[slot] > 0.05 and p.global_position.distance_squared_to(_fires[best]) > 400.0:
				_fire_levels[slot] = 0.0      # jumped far: fade in again at the new place
			p.global_position = _fires[best]
		if not _fire_on[slot]:
			var s := get_ready_stream(&"fire_loop", slot % 2)
			if s != null:
				_fire_on[slot] = true
				p.stream = s
				p.pitch_scale = 0.94 + 0.05 * slot
				start_player(p, _rng.randf() * 2.0)


# ---------------------------------------------------------------------------
# Events -> sounds
# ---------------------------------------------------------------------------

func _on_match_started(_cfg: Dictionary) -> void:
	_intensity = 0.0
	_battle_hold = 0.0
	_tension_hold = 0.0
	_end_state = &""
	_fires.clear()
	_arrow_count = 0


func _on_match_ended(winner_team: int, _reason: String) -> void:
	var won := winner_team == Game.player_team
	_end_state = &"victory" if won else &"defeat"
	_auto_state_last = _end_state
	set_music_state(_end_state)
	play_ui(&"victory" if won else &"defeat")
	_fires.clear()


func _on_pause_changed(paused: bool) -> void:
	_paused = paused
	for b in [&"SFX", &"Ambience"]:
		var idx := AudioServer.get_bus_index(b)
		if idx < 0:
			continue
		var fx := _find_effect(idx, "AudioEffectLowPassFilter")
		if fx >= 0:
			AudioServer.set_bus_effect_enabled(idx, fx, paused)
	apply_volumes()


func _on_projectile_fired(pos: Vector3, kind: StringName, _team: int) -> void:
	match kind:
		&"arrow":
			if _arrow_count == 0:
				_arrow_t0 = Time.get_ticks_msec()
			_arrow_count += 1
			_arrow_sum += pos
			add_combat_intensity(0.005, pos)
		&"bolt":
			play(&"bolt_loose", pos)
			add_combat_intensity(0.006, pos)
		&"boulder":
			play(&"boulder_launch", pos)
			add_combat_intensity(0.03, pos)
		&"fire_pot":
			play(&"boulder_launch", pos, -6.0)
			add_combat_intensity(0.03, pos)
		_:
			play(&"arrow_loose", pos)


func _on_projectile_impact(pos: Vector3, kind: StringName, hit: bool) -> void:
	match kind:
		&"boulder":
			play(&"boulder_impact", pos)
			add_combat_intensity(0.06, pos)
			_impact_feedback(pos, 0.6, 0.35, 0.75, 0.3)
		&"fire_pot":
			play(&"fire_pot_burst", pos)
			add_combat_intensity(0.05, pos)
			_impact_feedback(pos, 0.25, 0.3, 0.3, 0.2)
		_:
			play(&"arrow_hit" if hit else &"arrow_miss", pos)
			add_combat_intensity(0.006 if hit else 0.003, pos)


func _on_melee_hit(pos: Vector3, weapon: StringName, blocked: bool) -> void:
	add_combat_intensity(0.012, pos)
	if blocked:
		play(&"shield_block", pos)
		return
	var fam = _weapon_family.get(weapon)
	if fam == null:
		fam = _classify_weapon(weapon)
		_weapon_family[weapon] = fam
	play(fam, pos)


func _classify_weapon(weapon: StringName) -> StringName:
	var w := String(weapon).to_lower()
	for k in ["pierce", "spear", "pike", "lance", "halberd", "dagger"]:
		if w.contains(k):
			return &"spear_thrust"
	for k in ["blunt", "mace", "hammer", "club", "fist", "staff", "siege", "ram", "tool"]:
		if w.contains(k):
			return &"blunt_thud"
	return &"sword_clash"


func _on_charge_impact(pos: Vector3, strength: float) -> void:
	var s := clampf(strength, 0.2, 2.0)
	play(&"charge_impact", pos, linear_to_db(clampf(s, 0.5, 1.6)))
	play(&"hooves", pos, -3.0)
	if _rng.randf() < 0.5:
		play(&"horse_whinny", pos, -4.0)
	add_combat_intensity(0.12, pos)
	_impact_feedback(pos, clampf(0.3 * s, 0.15, 0.7), 0.4, clampf(0.45 * s, 0.2, 0.9), 0.3)


func _on_soldier_killed(squad, pos: Vector3, _killer) -> void:
	add_combat_intensity(0.03, pos)
	play(&"death_cry", pos)
	if _rng.randf() < 0.15 and _entity_ok(squad) and squad.get("def") is Dictionary \
			and String(squad.def.get("category", "")) == "cavalry":
		play(&"horse_whinny", pos, -5.0)


func _on_squad_routed(squad) -> void:
	if _entity_node_ok(squad):
		var pos: Vector3 = squad.get_center()
		play(&"rout", pos)
		add_combat_intensity(0.1, pos)
		# a break in the line is felt: sharper when it is the player's own
		if squad.get("team") == Game.player_team:
			_impact_feedback(pos, 0.2, 0.5, 0.25, 0.35)
		else:
			_impact_feedback(pos, 0.1, 0.25, 0.0, 0.2)


## A charge begins: the roar of men on foot, horn and hooves for cavalry.
func _on_squad_charged(squad, _target) -> void:
	if not _entity_node_ok(squad):
		return
	var pos: Vector3 = squad.get_center()
	var mounted: bool = squad.get("def") is Dictionary and squad.def.get("mounted", false)
	if mounted:
		play(&"hooves", pos, 2.0)
		play(&"charge_horn", pos, -5.0)
		_impact_feedback(pos, 0.0, 0.35, 0.15, 0.5)
	else:
		play(&"battle_cry", pos)
	add_combat_intensity(0.06, pos)


func _on_squad_flanked(squad, _attacker, side: int) -> void:
	if not _entity_node_ok(squad):
		return
	var pos: Vector3 = squad.get_center()
	play(&"charge_impact", pos, -4.0)
	play(&"death_cry", pos, 2.0)
	add_combat_intensity(0.1, pos)
	var k := 1.0 if side >= 2 else 0.7
	_impact_feedback(pos, 0.25 * k, 0.3 * k, 0.5 * k, 0.3)


func _on_squad_rallied(squad) -> void:
	if _entity_node_ok(squad):
		play(&"rally_horn", squad.get_center(), -3.0)


func _on_squad_promoted(squad, _veterancy: int) -> void:
	if _entity_node_ok(squad) and squad.get("team") == Game.player_team:
		play(&"promotion", squad.get_center())


func _on_ability_used(squad, ability_id: StringName) -> void:
	if not _entity_node_ok(squad):
		return
	var pos: Vector3 = squad.get_center()
	match ability_id:
		&"charge":
			play(&"charge_horn", pos)
			play(&"hooves", pos)
			add_combat_intensity(0.08, pos)
		&"rally", &"inspire":
			play(&"rally_horn", pos)
		&"volley":
			play(&"arrow_volley", pos, 2.0)
			add_combat_intensity(0.05, pos)
		&"brace", &"shield_wall", &"pavise":
			play(&"shield_block", pos, 2.0)
			play(&"march", pos, 4.0)
		&"fire_arrows":
			play(&"fire_ignite", pos, -6.0)


func _on_building_placed(building) -> void:
	if Game.match_time < 0.5 or not _entity_node_ok(building):
		return
	play(&"place", building.get_center(), 0.0 if building.get("team") == Game.player_team else -6.0)


func _on_building_completed(building) -> void:
	if Game.match_time < 0.5 or not _entity_node_ok(building):
		return
	play(&"build_complete", building.get_center(), 0.0 if building.get("team") == Game.player_team else -8.0)


func _on_building_damaged(building, amount: float) -> void:
	if not _entity_node_ok(building):
		return
	var pos: Vector3 = building.get_center()
	add_combat_intensity(0.02, pos)
	var mat: StringName = &"wood"
	var def = building.get("def")
	if def is Dictionary:
		mat = def.get("material", &"wood")
	play(&"stone_crack" if mat == &"stone" else &"wood_creak", pos, clampf(amount * 0.05, 0.0, 4.0))
	# The player's keep under attack is felt in the hands.
	if building.get("team") == Game.player_team and building.get("def_id") == &"keep":
		var now := Time.get_ticks_msec()
		if now - _last_keep_rumble > 2000:
			_last_keep_rumble = now
			Events.rumble_requested.emit(0.25, 0.45, 0.25)


func _on_building_destroyed(building) -> void:
	if not _entity_node_ok(building):
		return
	var size := 4.0
	if building.has_method("get_radius"):
		size = float(building.get_radius()) * 2.0
	_collapse_at(building.get_center(), size)


func _on_structure_collapsed(pos: Vector3, size: float) -> void:
	_collapse_at(pos, size)


func _collapse_at(pos: Vector3, size: float) -> void:
	var now := Time.get_ticks_msec()
	if now - _last_collapse_ms < 400 and pos.distance_squared_to(_last_collapse_pos) < 100.0:
		return      # building_destroyed + structure_collapsed describe the same event
	_last_collapse_ms = now
	_last_collapse_pos = pos
	var s := clampf(size / 6.0, 0.3, 1.5)
	play(&"collapse", pos, linear_to_db(clampf(s, 0.5, 1.4)))
	add_combat_intensity(0.1, pos)
	_impact_feedback(pos, clampf(0.5 * s, 0.2, 0.9), 0.5, clampf(0.7 * s, 0.3, 1.0), 0.3 + 0.3 * s)


func _on_fire_started(pos: Vector3) -> void:
	for f in _fires:
		if f.distance_squared_to(pos) < 9.0:
			return
	play(&"fire_ignite", pos)
	if _fires.size() >= MAX_TRACKED_FIRES:
		_fires.remove_at(0)
	_fires.append(pos)


func _on_fire_extinguished(pos: Vector3) -> void:
	var best := -1
	var best_d := 25.0
	for i in _fires.size():
		var d := _fires[i].distance_squared_to(pos)
		if d < best_d:
			best_d = d
			best = i
	if best >= 0:
		_fires.remove_at(best)


func _on_tree_felled(pos: Vector3) -> void:
	play(&"tree_fall", pos)


func _on_production_finished(building, _def_id: StringName, _squad) -> void:
	if _entity_node_ok(building) and building.get("team") == Game.player_team:
		play_ui(&"unit_ready")


func _on_tech_researched(team: int, _tech_id: StringName) -> void:
	if Game.in_match and team == Game.player_team and Game.match_time > 0.5:
		play_ui(&"research_done")


func _on_alert(kind: StringName, _text: String, _pos: Vector3) -> void:
	match kind:
		&"under_attack":
			_alert_horn()
		&"not_enough", &"cant_place", &"pop_cap":
			play_ui(&"error")


func _alert_horn() -> void:
	var now := Time.get_ticks_msec()
	if now - _last_alert_horn < ALERT_HORN_COOLDOWN_MS:
		return
	_last_alert_horn = now
	play_ui(&"alert_horn")


func _on_supply_cart_lost(team: int, pos: Vector3) -> void:
	play(&"wood_creak", pos, 3.0)
	play(&"blunt_thud", pos)
	if team == Game.player_team:
		_alert_horn()


func _on_radial_opened(_id: StringName, _title: String, _items: Array) -> void:
	play_ui(&"open")


func _on_radial_highlighted(index: int) -> void:
	if index >= 0:
		play_ui(&"radial_tick")


func _on_radial_closed(chosen_index: int) -> void:
	play_ui(&"select" if chosen_index >= 0 else &"back")


func _on_selection_changed(selection: Array) -> void:
	if selection.is_empty():
		return
	var now := Time.get_ticks_msec()
	if now - _last_select < 120:
		return
	_last_select = now
	play_ui(&"select_unit")


func _on_placement_started(_def_id: StringName) -> void:
	play_ui(&"open")


func _on_placement_ended(placed: bool) -> void:
	play_ui(&"place" if placed else &"back")


# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

## Camera shake + controller rumble for a strong event, scaled by how close it
## is to what the player is looking at.
func _impact_feedback(pos: Vector3, shake: float, weak: float, strong: float, duration: float) -> void:
	var near := _nearness(pos)
	if near <= 0.05:
		return
	Events.camera_shake_requested.emit(shake, pos)
	Events.rumble_requested.emit(weak * near, strong * near, duration)


func _entity_ok(e) -> bool:
	return e != null and is_instance_valid(e)


## Valid node with get_center() — also true for entities that just died (their
## death is often what the sound is about).
func _entity_node_ok(e) -> bool:
	return e != null and is_instance_valid(e) and e is Node and e.has_method("get_center")


func _setting(key: String, default: float) -> float:
	var v = InputHub.get_setting(key, default)
	if v is float or v is int:
		return clampf(float(v), 0.0, 1.0)
	return default


func _set_bus_linear(bus: StringName, linear: float, offset_db: float) -> void:
	var idx := AudioServer.get_bus_index(bus)
	if idx < 0:
		return
	AudioServer.set_bus_mute(idx, linear <= 0.001)
	AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(linear, 0.001)) + offset_db)
