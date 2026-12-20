extends "res://tests/test_case.gd"
## Shared helpers for the input tests (no test_ methods here).

var player = null
var base: Vector3 = Vector3.ZERO
## Open ground ~30 m from the player's start toward the map centre.
var field: Vector3 = Vector3.ZERO


func boot(device: StringName = &"gamepad", overrides: Dictionary = {}) -> void:
	InputHub.settings_path = "user://settings_test_input.cfg"
	InputHub.reset_settings()
	var cfg := {fog = false, start_resources = &"high", teams = [{id = 0, is_ai = false}, {id = 1, is_ai = false}]}
	for k in overrides:
		cfg[k] = overrides[k]
	await start_match(cfg)
	player = Game.player
	InputHub.set_device(device)
	base = Game.world.map_data.start_positions[0]
	var size: Vector2 = Game.world.map_size
	var dir := Vector3(size.x * 0.5 - base.x, 0.0, size.y * 0.5 - base.z).normalized()
	field = Game.world.snap_to_ground(base + dir * 30.0)
	player.snap_camera_to(field)
	await frames(2)


func frames(n: int = 1) -> void:
	for i in n:
		await get_tree().process_frame


func press(action: StringName, strength: float = 1.0) -> void:
	Input.action_press(action, strength)


func release(action: StringName) -> void:
	Input.action_release(action)


func tap(action: StringName) -> void:
	press(action)
	await frames(1)
	release(action)
	await frames(2)


func hold(action: StringName, seconds: float) -> void:
	press(action)
	await frames(int(ceil(seconds * 30.0)) + 1)


func aim(pos: Vector3) -> void:
	player.cursor_override = pos
	await frames(2)


func spawn(def_id: StringName, team: int, offset: Vector3):
	return Game.units.spawn_squad(def_id, team, field + offset)


func release_all() -> void:
	for a in InputMap.get_actions():
		Input.action_release(a)


func cleanup() -> void:
	release_all()
	if player != null and is_instance_valid(player):
		player.cursor_override = null
	player = null
	await super.cleanup()
	InputHub.reset_settings()
	InputHub.reset_bindings()
