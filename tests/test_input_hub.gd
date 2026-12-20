extends "res://tests/test_input_base.gd"

const REQUIRED: Array[StringName] = [
	&"cam_left", &"cam_right", &"cam_up", &"cam_down", &"cam_rotate_left", &"cam_rotate_right",
	&"cam_zoom_in", &"cam_zoom_out", &"select", &"cancel", &"command", &"attack_move", &"modifier",
	&"select_army", &"radial_command", &"radial_build", &"group_1", &"group_2", &"group_3",
	&"jump_to_alert", &"go_home", &"next_idle_worker", &"tactical_map", &"pause", &"rotate_left",
	&"rotate_right", &"stop"]


func _has_pad(action: StringName) -> bool:
	for e in InputMap.action_get_events(action):
		if e is InputEventJoypadButton or e is InputEventJoypadMotion:
			return true
	return false


func _has_kbm(action: StringName) -> bool:
	for e in InputMap.action_get_events(action):
		if e is InputEventKey or e is InputEventMouseButton:
			return true
	return false


func test_input_actions_have_both_devices() -> void:
	for a in REQUIRED:
		check(InputMap.has_action(a), "missing action %s" % a)
		if not InputMap.has_action(a):
			continue
		check(_has_pad(a), "%s has no pad binding" % a)
		check(_has_kbm(a), "%s has no keyboard/mouse binding" % a)
		check(InputHub.glyph_for(a, &"gamepad") != &"", "%s has no pad glyph" % a)
		check(InputHub.glyph_for(a, &"kbm") != &"", "%s has no kbm glyph" % a)
	for a in [&"ui_accept", &"ui_cancel", &"ui_up", &"ui_down", &"ui_left", &"ui_right"]:
		check(_has_pad(a), "%s not usable on the pad" % a)
		check(_has_kbm(a), "%s not usable on the keyboard" % a)


func test_input_glyphs_per_device() -> void:
	check_eq(InputHub.glyph_for(&"select", &"gamepad"), &"cross", "select pad")
	check_eq(InputHub.glyph_for(&"cancel", &"gamepad"), &"circle", "cancel pad")
	check_eq(InputHub.glyph_for(&"command", &"gamepad"), &"square", "command pad")
	check_eq(InputHub.glyph_for(&"attack_move", &"gamepad"), &"triangle", "attack_move pad")
	check_eq(InputHub.glyph_for(&"modifier", &"gamepad"), &"l1", "modifier pad")
	check_eq(InputHub.glyph_for(&"select_army", &"gamepad"), &"r1", "army pad")
	check_eq(InputHub.glyph_for(&"radial_command", &"gamepad"), &"r2", "orders pad")
	check_eq(InputHub.glyph_for(&"radial_build", &"gamepad"), &"l2", "build pad")
	check_eq(InputHub.glyph_for(&"cam_left", &"gamepad"), &"lstick", "pan pad")
	check_eq(InputHub.glyph_for(&"cam_zoom_in", &"gamepad"), &"rstick", "zoom pad")
	check_eq(InputHub.glyph_for(&"group_1", &"gamepad"), &"dpad_up", "group 1 pad")
	check_eq(InputHub.glyph_for(&"jump_to_alert", &"gamepad"), &"dpad_down", "alert pad")
	check_eq(InputHub.glyph_for(&"go_home", &"gamepad"), &"l3", "home pad")
	check_eq(InputHub.glyph_for(&"next_idle_worker", &"gamepad"), &"r3", "idle pad")
	check_eq(InputHub.glyph_for(&"pause", &"gamepad"), &"options", "pause pad")
	check_eq(InputHub.glyph_for(&"select", &"kbm"), &"mouse_left", "select kbm")
	check_eq(InputHub.glyph_for(&"command", &"kbm"), &"mouse_right", "command kbm")
	check_eq(InputHub.glyph_for(&"cam_zoom_in", &"kbm"), &"mouse_wheel", "zoom kbm")
	check_eq(InputHub.glyph_for(&"cam_rotate_left", &"kbm"), &"key:Q", "rotate kbm")
	check_eq(InputHub.glyph_for(&"cancel", &"kbm"), &"key:Escape", "cancel kbm")
	check_eq(InputHub.glyph_for(&"modifier", &"kbm"), &"key:Shift", "modifier kbm")
	# Default device = the active one.
	InputHub.set_device(&"gamepad")
	check_eq(InputHub.glyph_for(&"select"), &"cross", "active device glyph (pad)")
	InputHub.set_device(&"kbm")
	check_eq(InputHub.glyph_for(&"select"), &"mouse_left", "active device glyph (kbm)")
	check_eq(InputHub.glyph_for(&"no_such_action"), &"", "unknown action")


func test_input_device_switching() -> void:
	var seen: Array = []
	var on_change := func(d: StringName) -> void: seen.append(d)
	Events.input_device_changed.connect(on_change)
	InputHub.set_device(&"kbm")
	seen.clear()
	var pad := InputEventJoypadButton.new()
	pad.device = 0
	pad.button_index = JOY_BUTTON_DPAD_DOWN
	pad.pressed = true
	Input.parse_input_event(pad)
	Input.flush_buffered_events()
	check_eq(InputHub.device, &"gamepad", "pad button switches to gamepad")
	check(InputHub.is_gamepad())
	check_eq(seen, [&"gamepad"], "one change signal")
	pad = pad.duplicate()
	pad.pressed = false
	Input.parse_input_event(pad)
	# Tiny mouse jitter and stick noise must not steal the device.
	var jitter := InputEventMouseMotion.new()
	jitter.relative = Vector2(1, 0)
	jitter.screen_relative = Vector2(1, 0)
	jitter.position = Vector2(200, 200)
	Input.parse_input_event(jitter)
	Input.flush_buffered_events()
	check_eq(InputHub.device, &"gamepad", "mouse jitter ignored")
	var key := InputEventKey.new()
	key.physical_keycode = KEY_F9
	key.pressed = true
	Input.parse_input_event(key)
	Input.flush_buffered_events()
	check_eq(InputHub.device, &"kbm", "key switches to kbm")
	var noise := InputEventJoypadMotion.new()
	noise.device = 0
	noise.axis = JOY_AXIS_LEFT_X
	noise.axis_value = 0.1
	Input.parse_input_event(noise)
	Input.flush_buffered_events()
	check_eq(InputHub.device, &"kbm", "stick noise ignored")
	noise = noise.duplicate()
	noise.axis_value = 0.9
	Input.parse_input_event(noise)
	Input.flush_buffered_events()
	check_eq(InputHub.device, &"gamepad", "stick deflection switches to gamepad")
	noise = noise.duplicate()
	noise.axis_value = 0.0
	Input.parse_input_event(noise)
	var move := InputEventMouseMotion.new()
	move.relative = Vector2(30, 4)
	move.screen_relative = Vector2(30, 4)
	move.position = Vector2(240, 210)
	Input.parse_input_event(move)
	Input.flush_buffered_events()
	check_eq(InputHub.device, &"kbm", "real mouse motion switches to kbm")
	key = key.duplicate()
	key.pressed = false
	Input.parse_input_event(key)
	Input.flush_buffered_events()
	Events.input_device_changed.disconnect(on_change)


func test_input_settings_round_trip() -> void:
	InputHub.settings_path = "user://settings_test_input.cfg"
	InputHub.reset_settings()
	check_near(InputHub.get_setting("stick_deadzone"), 0.18, 0.0001, "default deadzone")
	check_eq(InputHub.get_setting("vibration"), true, "default vibration")
	check_eq(InputHub.get_setting("nope", 7), 7, "fallback default")
	var changes := [0]
	var on_change := func() -> void: changes[0] += 1
	Events.settings_changed.connect(on_change)
	InputHub.set_setting("cam_pan_speed", 1.75)
	InputHub.set_setting("invert_zoom", true)
	InputHub.set_setting("cursor_magnetism", 0.25)
	InputHub.set_setting("hold_time", 0.4)
	check_eq(changes[0], 4, "settings_changed emitted per change")
	Events.settings_changed.disconnect(on_change)
	InputHub.save_settings()
	InputHub.reset_settings()
	check_near(InputHub.get_setting("cam_pan_speed"), 1.0, 0.0001, "reset restores default")
	InputHub.load_settings()
	check_near(InputHub.get_setting("cam_pan_speed"), 1.75, 0.0001, "pan speed persisted")
	check_eq(InputHub.get_setting("invert_zoom"), true, "invert persisted")
	check_near(InputHub.get_setting("cursor_magnetism"), 0.25, 0.0001, "magnetism persisted")
	check_near(InputHub.get_setting("hold_time"), 0.4, 0.0001, "hold time persisted")
	check_near(InputHub.get_setting("music_volume"), 0.6, 0.0001, "untouched default kept")
	# Out-of-range values are clamped to the schema.
	InputHub.set_setting("stick_deadzone", 5.0)
	check(InputHub.get_setting("stick_deadzone") <= 0.4, "deadzone clamped")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(InputHub.settings_path))


func test_input_settings_schema() -> void:
	var schema: Array = InputHub.get_settings_schema()
	var keys := {}
	for row in schema:
		for f in ["key", "label", "type", "min", "max", "step", "section"]:
			check(row.has(f), "schema row %s lacks %s" % [row.get("key", "?"), f])
		check(row.type in [&"bool", &"float", &"choice"], "schema type of %s" % row.key)
		keys[row.key] = true
	for k in InputHub.DEFAULT_SETTINGS:
		check(keys.has(k), "setting %s missing from schema" % k)
		check(InputHub.settings.has(k), "setting %s has no value" % k)


func test_input_rebind() -> void:
	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_G
	check(InputHub.rebind(&"attack_move", ev), "rebind accepted")
	check_eq(InputHub.glyph_for(&"attack_move", &"kbm"), &"key:G", "glyph follows the rebind")
	check_eq(InputHub.glyph_for(&"attack_move", &"gamepad"), &"triangle", "pad binding untouched")
	check(not InputHub.rebind(&"not_an_action", ev), "unknown action rejected")
	var listed := false
	for row in InputHub.get_bindings():
		if row.action == &"attack_move":
			listed = row.kbm.has(&"key:G")
	check(listed, "get_bindings lists the new key")
	InputHub.reset_bindings()
	check_eq(InputHub.glyph_for(&"attack_move", &"kbm"), &"key:F", "reset restores default")


func test_input_stick_shaping() -> void:
	InputHub.reset_settings()
	check_eq(InputHub.shape_stick(Vector2(0.1, 0.05)), Vector2.ZERO, "inside the deadzone")
	var half := InputHub.shape_stick(Vector2(0.6, 0.0))
	check(half.x > 0.0 and half.x < 0.6, "curve softens mid deflection")
	check_near(InputHub.shape_stick(Vector2(1.0, 0.0)).x, 1.0, 0.001, "full deflection")
	check_near(InputHub.shape_stick(Vector2(0.0, -1.0)).y, -1.0, 0.001, "full deflection (y)")
	# Rumble must be a harmless no-op without a pad / on keyboard.
	InputHub.set_device(&"kbm")
	InputHub.rumble(1.0, 1.0, 0.1)
	Events.rumble_requested.emit(0.5, 0.5, 0.1)
