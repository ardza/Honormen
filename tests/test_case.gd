extends Node
## Base class for tests. See test_runner.gd.

const MatchScript := preload("res://src/core/match.gd")

var failed: Array[String] = []
var _match: Node = null


func check(cond: bool, msg: String = "check failed") -> void:
	if not cond:
		failed.append(msg)


func check_eq(a, b, msg: String = "") -> void:
	if a != b:
		failed.append("%s expected %s, got %s" % [msg, str(b), str(a)])


func check_near(a: float, b: float, eps: float = 0.01, msg: String = "") -> void:
	if absf(a - b) > eps:
		failed.append("%s expected ~%s, got %s" % [msg, str(b), str(a)])


## Starts a full match (all subsystems) and returns after one frame.
## Pass overrides for Game.default_config(), e.g. {map_seed = 7, fog = false}.
func start_match(overrides: Dictionary = {}) -> Node:
	var cfg := Game.default_config()
	cfg.map_seed = 1234
	for k in overrides:
		cfg[k] = overrides[k]
	_match = MatchScript.new()
	_match.name = "Match"
	add_child(_match)
	_match.start(cfg)
	await get_tree().process_frame
	return _match


## Lets the simulation run for `seconds` of game time (physics + process).
func simulate(seconds: float) -> void:
	var frames := int(ceil(seconds * Engine.physics_ticks_per_second))
	for i in frames:
		await get_tree().physics_frame


func cleanup() -> void:
	if _match:
		_match.queue_free()
		_match = null
		await get_tree().process_frame
	Game.clear_match()
