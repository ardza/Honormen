extends Node
## Looping procedural ambience beds, cross-faded by what the camera is looking
## at: wind (always), birds (calm), river (near water), forest rustle (in
## woods) and a distant "battle bed" that follows the combat-intensity meter.

const BEDS: Array[StringName] = [&"amb_wind", &"amb_birds", &"amb_river", &"amb_forest", &"amb_battle"]
const SILENT_DB := -60.0
const PROBE_OFFSETS: Array[Vector2] = [
	Vector2(0, 0), Vector2(10, 0), Vector2(-10, 0), Vector2(0, 10), Vector2(0, -10),
	Vector2(18, 18), Vector2(-18, 18), Vector2(18, -18), Vector2(-18, -18),
	Vector2(28, 0), Vector2(-28, 0), Vector2(0, 28), Vector2(0, -28),
]

var _audio: Node = null
var _players: Dictionary = {}     # id -> AudioStreamPlayer
var _levels: Dictionary = {}      # id -> current linear level
var _targets: Dictionary = {}     # id -> target linear level
var _on: Dictionary = {}          # id -> bed started
var _tick: float = 0.0


func setup(audio: Node) -> void:
	_audio = audio
	process_mode = Node.PROCESS_MODE_ALWAYS
	for id in BEDS:
		var p := AudioStreamPlayer.new()
		p.bus = &"Ambience"
		p.volume_db = SILENT_DB
		add_child(p)
		_players[id] = p
		_levels[id] = 0.0
		_targets[id] = 0.0
		_on[id] = false


## Current linear level (0..1) of a bed, e.g. get_level(&"amb_battle").
func get_level(id: StringName) -> float:
	return _levels.get(id, 0.0)


func get_target(id: StringName) -> float:
	return _targets.get(id, 0.0)


func _process(delta: float) -> void:
	_tick -= delta
	if _tick <= 0.0:
		_tick = 0.4
		update_targets()
	for id in BEDS:
		var p: AudioStreamPlayer = _players[id]
		var lvl: float = move_toward(_levels[id], _targets[id], delta * 0.45)
		_levels[id] = lvl
		if lvl > 0.002:
			if not _on[id]:
				var s: AudioStream = _audio.get_ready_stream(id, 0)
				if s == null:
					continue
				_on[id] = true
				p.stream = s
				_audio.start_player(p)
			p.volume_db = linear_to_db(lvl)
		elif _on[id]:
			_on[id] = false
			p.stop()


## Re-evaluates the mix from the listener context. Called a few times a second.
func update_targets() -> void:
	var intensity: float = _audio.get_combat_intensity()
	if not Game.in_match or Game.world == null or not is_instance_valid(Game.world):
		_targets[&"amb_wind"] = 0.3
		_targets[&"amb_birds"] = 0.0
		_targets[&"amb_river"] = 0.0
		_targets[&"amb_forest"] = 0.0
		_targets[&"amb_battle"] = 0.0
		return
	var water := 0.0
	var forest := 0.0
	var world = Game.world
	if world.has_method("get_terrain_type"):
		var focus: Vector3 = _audio.get_listener_focus()
		var w := 1.0
		var total := 0.0
		for off in PROBE_OFFSETS:
			w = 1.0 / (1.0 + off.length() * 0.06)
			total += w
			var t: StringName = world.get_terrain_type(focus + Vector3(off.x, 0.0, off.y))
			if t == &"water" or t == &"ford":
				water += w
			elif t == &"forest":
				forest += w
		water = clampf(water / total * 2.2, 0.0, 1.0)
		forest = clampf(forest / total * 1.6, 0.0, 1.0)
	var calm := clampf(1.0 - intensity * 4.0, 0.0, 1.0)
	_targets[&"amb_wind"] = 0.45 - 0.2 * forest
	_targets[&"amb_birds"] = calm * (0.3 + 0.35 * forest) * (1.0 - 0.5 * water)
	_targets[&"amb_river"] = water * 0.8
	_targets[&"amb_forest"] = forest * 0.6
	_targets[&"amb_battle"] = clampf(sqrt(intensity) * 0.9, 0.0, 0.85)
