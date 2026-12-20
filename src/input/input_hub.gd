extends Node
## Autoload "InputHub": registers the whole input map in code (pad + keyboard/mouse),
## tracks the active device (PS5 pad vs keyboard+mouse), exposes glyph ids for prompts,
## persisted settings, rebinding and rumble / DualSense light bar.
##
## Public API
##   device: StringName                       &"gamepad" | &"kbm" (last device that produced real input)
##   active_pad: int                          joypad id used for rumble / light bar (-1 = none)
##   is_gamepad() -> bool
##   set_device(dev)                          force the active device (tests, UI toggles)
##   glyph_for(action, for_device = &"") -> StringName
##   glyphs_for(action, for_device = &"") -> Array[StringName]   every binding on that device
##   get_stick(neg_x, pos_x, neg_y, pos_y) -> Vector2            radial deadzone + response curve
##   rumble(weak, strong, duration)
##   set_light(color) / flash_light(color, seconds)              DualSense light bar (no-op if unsupported)
##   get_setting / set_setting / save_settings / load_settings / reset_settings / get_settings_schema
##   get_bindings() / get_action_label(action) / rebind(action, event) / reset_bindings()
##
## Glyph ids
##   gamepad: &"cross" &"circle" &"square" &"triangle" &"l1" &"r1" &"l2" &"r2" &"l3" &"r3"
##            &"dpad_up" &"dpad_down" &"dpad_left" &"dpad_right" &"dpad" &"options" &"create"
##            &"touchpad" &"lstick" &"rstick"
##   kbm:     &"mouse_left" &"mouse_right" &"mouse_middle" &"mouse_wheel" or &"key:<LABEL>" (e.g. &"key:Q")

const SETTINGS_SECTION := "settings"
const BINDINGS_SECTION := "bindings"

const DEFAULT_SETTINGS := {
	"stick_deadzone": 0.18,
	"cam_pan_speed": 1.0,
	"cam_rotate_speed": 1.0,
	"cam_zoom_speed": 1.0,
	"invert_zoom": false,
	"invert_rotate": false,
	"cursor_magnetism": 0.6,
	"vibration": true,
	"vibration_strength": 1.0,
	"edge_scroll": true,
	"hold_time": 0.25,
	"master_volume": 0.8,
	"music_volume": 0.6,
	"sfx_volume": 0.9,
	"fullscreen": false,
	"show_fps": false,
	"ui_scale": 1.0,
	"colorblind": false,
}

const _SCHEMA := [
	{key = "stick_deadzone", label = "Stick Deadzone", type = &"float", min = 0.05, max = 0.4, step = 0.01, section = "Controller"},
	{key = "cursor_magnetism", label = "Reticle Magnetism", type = &"float", min = 0.0, max = 1.0, step = 0.05, section = "Controller"},
	{key = "hold_time", label = "Hold Time", type = &"float", min = 0.15, max = 0.6, step = 0.01, section = "Controller"},
	{key = "vibration", label = "Vibration", type = &"bool", min = 0.0, max = 1.0, step = 1.0, section = "Controller"},
	{key = "vibration_strength", label = "Vibration Strength", type = &"float", min = 0.0, max = 1.0, step = 0.05, section = "Controller"},
	{key = "cam_pan_speed", label = "Camera Pan Speed", type = &"float", min = 0.3, max = 2.5, step = 0.05, section = "Camera"},
	{key = "cam_rotate_speed", label = "Camera Rotate Speed", type = &"float", min = 0.3, max = 2.5, step = 0.05, section = "Camera"},
	{key = "cam_zoom_speed", label = "Camera Zoom Speed", type = &"float", min = 0.3, max = 2.5, step = 0.05, section = "Camera"},
	{key = "invert_zoom", label = "Invert Zoom", type = &"bool", min = 0.0, max = 1.0, step = 1.0, section = "Camera"},
	{key = "invert_rotate", label = "Invert Rotation", type = &"bool", min = 0.0, max = 1.0, step = 1.0, section = "Camera"},
	{key = "edge_scroll", label = "Mouse Edge Scrolling", type = &"bool", min = 0.0, max = 1.0, step = 1.0, section = "Camera"},
	{key = "master_volume", label = "Master Volume", type = &"float", min = 0.0, max = 1.0, step = 0.05, section = "Audio"},
	{key = "music_volume", label = "Music Volume", type = &"float", min = 0.0, max = 1.0, step = 0.05, section = "Audio"},
	{key = "sfx_volume", label = "Effects Volume", type = &"float", min = 0.0, max = 1.0, step = 0.05, section = "Audio"},
	{key = "fullscreen", label = "Fullscreen", type = &"bool", min = 0.0, max = 1.0, step = 1.0, section = "Display"},
	{key = "ui_scale", label = "Interface Scale", type = &"float", min = 0.75, max = 1.5, step = 0.05, section = "Display"},
	{key = "show_fps", label = "Show Frame Rate", type = &"bool", min = 0.0, max = 1.0, step = 1.0, section = "Display"},
	{key = "colorblind", label = "Colourblind-Friendly Colours", type = &"bool", min = 0.0, max = 1.0, step = 1.0, section = "Display"},
]

## Human-readable action names (rebinding screen, prompts fallback).
const ACTION_LABELS := {
	&"cam_left": "Pan Left", &"cam_right": "Pan Right", &"cam_up": "Pan Up", &"cam_down": "Pan Down",
	&"cam_rotate_left": "Rotate Camera Left", &"cam_rotate_right": "Rotate Camera Right",
	&"cam_zoom_in": "Zoom In", &"cam_zoom_out": "Zoom Out",
	&"select": "Select", &"cancel": "Cancel / Deselect", &"command": "Command",
	&"attack_move": "Attack-Move", &"modifier": "Modifier (Add / Queue)",
	&"select_army": "Select Army", &"radial_command": "Orders Wheel", &"radial_build": "Build Wheel",
	&"group_1": "Control Group 1", &"group_2": "Control Group 2", &"group_3": "Control Group 3",
	&"jump_to_alert": "Jump to Last Alert", &"go_home": "Jump to Keep",
	&"next_idle_worker": "Next Idle Worker", &"tactical_map": "Tactical Map", &"pause": "Pause",
	&"rotate_left": "Rotate Building Left", &"rotate_right": "Rotate Building Right", &"stop": "Halt",
}

const _PAD_BUTTON_GLYPHS := {
	JOY_BUTTON_A: &"cross", JOY_BUTTON_B: &"circle", JOY_BUTTON_X: &"square", JOY_BUTTON_Y: &"triangle",
	JOY_BUTTON_BACK: &"create", JOY_BUTTON_START: &"options",
	JOY_BUTTON_LEFT_STICK: &"l3", JOY_BUTTON_RIGHT_STICK: &"r3",
	JOY_BUTTON_LEFT_SHOULDER: &"l1", JOY_BUTTON_RIGHT_SHOULDER: &"r1",
	JOY_BUTTON_DPAD_UP: &"dpad_up", JOY_BUTTON_DPAD_DOWN: &"dpad_down",
	JOY_BUTTON_DPAD_LEFT: &"dpad_left", JOY_BUTTON_DPAD_RIGHT: &"dpad_right",
	JOY_BUTTON_TOUCHPAD: &"touchpad",
}
const _PAD_AXIS_GLYPHS := {
	JOY_AXIS_LEFT_X: &"lstick", JOY_AXIS_LEFT_Y: &"lstick",
	JOY_AXIS_RIGHT_X: &"rstick", JOY_AXIS_RIGHT_Y: &"rstick",
	JOY_AXIS_TRIGGER_LEFT: &"l2", JOY_AXIS_TRIGGER_RIGHT: &"r2",
}

const MOUSE_JITTER_PX := 3.0
const STICK_CURVE := 1.7

var device: StringName = &"kbm"
var active_pad: int = -1
var settings: Dictionary = {}
## Where settings are persisted (tests redirect this).
var settings_path: String = "user://settings.cfg"

var _default_bindings: Dictionary = {}     # action -> Array[InputEvent]
var _custom_bindings: Dictionary = {}      # action -> {&"pad"/&"kbm": serialized event}
var _light_base: Color = Color(0.18, 0.44, 0.82)
var _light_flash: Color = Color.RED
var _light_flash_left: float = 0.0
var _light_flash_total: float = 0.0
var _light_current: Color = Color(-1, -1, -1)
var _under_attack_cooldown: float = 0.0


func _init() -> void:
	settings = DEFAULT_SETTINGS.duplicate()
	_register_actions()


func _enter_tree() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	load_settings()
	var pads := Input.get_connected_joypads()
	if not pads.is_empty():
		active_pad = pads[0]
		device = &"gamepad"
	else:
		device = &"kbm"
	_apply_cursor_visibility()
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	Events.rumble_requested.connect(rumble)
	Events.match_started.connect(_on_match_started)
	Events.entity_attacked.connect(_on_entity_attacked)
	Events.alert.connect(_on_alert)
	Events.quit_to_menu_requested.connect(func() -> void: set_light(Color(0.9, 0.75, 0.4)))


func _process(delta: float) -> void:
	_under_attack_cooldown = maxf(0.0, _under_attack_cooldown - delta)
	if _light_flash_left > 0.0:
		_light_flash_left = maxf(0.0, _light_flash_left - delta)
		var k := 0.0
		if _light_flash_total > 0.0 and _light_flash_left > 0.0:
			k = 0.5 + 0.5 * sin(_light_flash_left * 18.0)
		_push_light(_light_base.lerp(_light_flash, k))


# ---------------------------------------------------------------------------
# Action registration
# ---------------------------------------------------------------------------

static func key(code: Key, ctrl: bool = false, shift: bool = false) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.ctrl_pressed = ctrl
	e.shift_pressed = shift
	return e


static func mouse(button: MouseButton) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	return e


static func pad_button(button: JoyButton) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.button_index = button
	e.device = -1
	return e


static func pad_axis(axis: JoyAxis, value: float) -> InputEventJoypadMotion:
	var e := InputEventJoypadMotion.new()
	e.axis = axis
	e.axis_value = value
	e.device = -1
	return e


func _register_actions() -> void:
	# Camera — left stick pans, right stick orbits (X) and zooms (Y).
	_action(&"cam_left", [pad_axis(JOY_AXIS_LEFT_X, -1.0), key(KEY_A), key(KEY_LEFT)], 0.1)
	_action(&"cam_right", [pad_axis(JOY_AXIS_LEFT_X, 1.0), key(KEY_D), key(KEY_RIGHT)], 0.1)
	_action(&"cam_up", [pad_axis(JOY_AXIS_LEFT_Y, -1.0), key(KEY_W), key(KEY_UP)], 0.1)
	_action(&"cam_down", [pad_axis(JOY_AXIS_LEFT_Y, 1.0), key(KEY_S), key(KEY_DOWN)], 0.1)
	_action(&"cam_rotate_left", [pad_axis(JOY_AXIS_RIGHT_X, -1.0), key(KEY_Q)], 0.1)
	_action(&"cam_rotate_right", [pad_axis(JOY_AXIS_RIGHT_X, 1.0), key(KEY_E)], 0.1)
	_action(&"cam_zoom_in", [pad_axis(JOY_AXIS_RIGHT_Y, -1.0), mouse(MOUSE_BUTTON_WHEEL_UP), key(KEY_EQUAL)], 0.1)
	_action(&"cam_zoom_out", [pad_axis(JOY_AXIS_RIGHT_Y, 1.0), mouse(MOUSE_BUTTON_WHEEL_DOWN), key(KEY_MINUS)], 0.1)
	# Face buttons.
	_action(&"select", [pad_button(JOY_BUTTON_A), mouse(MOUSE_BUTTON_LEFT)])
	_action(&"cancel", [pad_button(JOY_BUTTON_B), key(KEY_ESCAPE)])
	_action(&"command", [pad_button(JOY_BUTTON_X), mouse(MOUSE_BUTTON_RIGHT)])
	_action(&"attack_move", [pad_button(JOY_BUTTON_Y), key(KEY_F)])
	# Shoulders / triggers.
	_action(&"modifier", [pad_button(JOY_BUTTON_LEFT_SHOULDER), key(KEY_SHIFT)])
	_action(&"select_army", [pad_button(JOY_BUTTON_RIGHT_SHOULDER), key(KEY_A, true)])
	_action(&"radial_command", [pad_axis(JOY_AXIS_TRIGGER_RIGHT, 1.0), key(KEY_C)])
	_action(&"radial_build", [pad_axis(JOY_AXIS_TRIGGER_LEFT, 1.0), key(KEY_B)])
	_action(&"rotate_left", [pad_button(JOY_BUTTON_LEFT_SHOULDER), key(KEY_Z)])
	_action(&"rotate_right", [pad_button(JOY_BUTTON_RIGHT_SHOULDER), key(KEY_R)])
	# D-pad.
	_action(&"group_1", [pad_button(JOY_BUTTON_DPAD_UP), key(KEY_1)])
	_action(&"group_2", [pad_button(JOY_BUTTON_DPAD_LEFT), key(KEY_2)])
	_action(&"group_3", [pad_button(JOY_BUTTON_DPAD_RIGHT), key(KEY_3)])
	_action(&"jump_to_alert", [pad_button(JOY_BUTTON_DPAD_DOWN), key(KEY_SPACE)])
	# Stick clicks and system buttons.
	_action(&"go_home", [pad_button(JOY_BUTTON_LEFT_STICK), key(KEY_H)])
	_action(&"next_idle_worker", [pad_button(JOY_BUTTON_RIGHT_STICK), key(KEY_PERIOD)])
	_action(&"tactical_map", [pad_button(JOY_BUTTON_TOUCHPAD), key(KEY_M)])
	_action(&"pause", [pad_button(JOY_BUTTON_START), key(KEY_ESCAPE), key(KEY_P)])
	_action(&"stop", [pad_button(JOY_BUTTON_BACK), key(KEY_X)])
	# Built-in UI actions so focus-driven menus work on the pad.
	_ensure(&"ui_accept", [pad_button(JOY_BUTTON_A), key(KEY_ENTER), key(KEY_SPACE)])
	_ensure(&"ui_cancel", [pad_button(JOY_BUTTON_B), key(KEY_ESCAPE)])
	_ensure(&"ui_up", [pad_button(JOY_BUTTON_DPAD_UP), pad_axis(JOY_AXIS_LEFT_Y, -1.0), key(KEY_UP)])
	_ensure(&"ui_down", [pad_button(JOY_BUTTON_DPAD_DOWN), pad_axis(JOY_AXIS_LEFT_Y, 1.0), key(KEY_DOWN)])
	_ensure(&"ui_left", [pad_button(JOY_BUTTON_DPAD_LEFT), pad_axis(JOY_AXIS_LEFT_X, -1.0), key(KEY_LEFT)])
	_ensure(&"ui_right", [pad_button(JOY_BUTTON_DPAD_RIGHT), pad_axis(JOY_AXIS_LEFT_X, 1.0), key(KEY_RIGHT)])


func _action(action: StringName, events: Array, deadzone: float = 0.5) -> void:
	if InputMap.has_action(action):
		InputMap.action_erase_events(action)
		InputMap.action_set_deadzone(action, deadzone)
	else:
		InputMap.add_action(action, deadzone)
	for e in events:
		InputMap.action_add_event(action, e)
	_default_bindings[action] = events.duplicate()


## Adds the events to a built-in action without removing its engine defaults.
func _ensure(action: StringName, events: Array) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.5)
	for e in events:
		if not _has_equivalent(action, e):
			InputMap.action_add_event(action, e)


func _has_equivalent(action: StringName, event: InputEvent) -> bool:
	for e in InputMap.action_get_events(action):
		if _serialize_event(e) == _serialize_event(event):
			return true
	return false


# ---------------------------------------------------------------------------
# Device tracking
# ---------------------------------------------------------------------------

func is_gamepad() -> bool:
	return device == &"gamepad"


func set_device(dev: StringName) -> void:
	if dev != &"gamepad" and dev != &"kbm":
		return
	if dev == device:
		return
	device = dev
	_apply_cursor_visibility()
	Events.input_device_changed.emit(device)


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton:
		if event.pressed:
			_use_pad(event.device)
	elif event is InputEventJoypadMotion:
		var dz: float = maxf(float(settings.get("stick_deadzone", 0.18)), 0.1) + 0.12
		if absf(event.axis_value) > dz:
			_use_pad(event.device)
	elif event is InputEventKey:
		if event.pressed and not event.echo:
			set_device(&"kbm")
	elif event is InputEventMouseButton:
		if event.pressed:
			set_device(&"kbm")
	elif event is InputEventMouseMotion:
		# screen_relative is in real pixels (relative is scaled by the window stretch).
		var rel: Vector2 = event.screen_relative if event.screen_relative != Vector2.ZERO else event.relative
		if rel.length() > MOUSE_JITTER_PX:
			set_device(&"kbm")


func _use_pad(pad_id: int) -> void:
	if pad_id >= 0 and pad_id != active_pad:
		active_pad = pad_id
		_light_current = Color(-1, -1, -1)
		_push_light(_light_base)
	set_device(&"gamepad")


func _apply_cursor_visibility() -> void:
	if DisplayServer.get_name() == "headless":
		return
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN if device == &"gamepad" else Input.MOUSE_MODE_VISIBLE


func _on_joy_connection_changed(pad_id: int, connected: bool) -> void:
	if connected:
		if active_pad < 0:
			active_pad = pad_id
			_light_current = Color(-1, -1, -1)
			_push_light(_light_base)
		return
	if pad_id != active_pad:
		return
	var was_gamepad := device == &"gamepad"
	var others: Array = []
	for p in Input.get_connected_joypads():
		if p != pad_id:
			others.append(p)
	active_pad = others[0] if not others.is_empty() else -1
	if was_gamepad:
		if Game.in_match:
			Game.set_paused(true)
			Events.alert.emit(&"info", "Controller disconnected", Vector3.ZERO)
		if active_pad < 0:
			set_device(&"kbm")


# ---------------------------------------------------------------------------
# Glyphs
# ---------------------------------------------------------------------------

func glyph_for(action: StringName, for_device: StringName = &"") -> StringName:
	var all := glyphs_for(action, for_device)
	return all[0] if not all.is_empty() else &""


func glyphs_for(action: StringName, for_device: StringName = &"") -> Array[StringName]:
	var dev: StringName = for_device if for_device != &"" else device
	var out: Array[StringName] = []
	if not InputMap.has_action(action):
		return out
	for e in InputMap.action_get_events(action):
		var g := glyph_for_event(e)
		if g == &"":
			continue
		var is_pad: bool = e is InputEventJoypadButton or e is InputEventJoypadMotion
		if is_pad == (dev == &"gamepad") and not out.has(g):
			out.append(g)
	return out


func glyph_for_event(e: InputEvent) -> StringName:
	if e is InputEventJoypadButton:
		return _PAD_BUTTON_GLYPHS.get(e.button_index, &"")
	if e is InputEventJoypadMotion:
		return _PAD_AXIS_GLYPHS.get(e.axis, &"")
	if e is InputEventMouseButton:
		match e.button_index:
			MOUSE_BUTTON_LEFT:
				return &"mouse_left"
			MOUSE_BUTTON_RIGHT:
				return &"mouse_right"
			MOUSE_BUTTON_MIDDLE:
				return &"mouse_middle"
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				return &"mouse_wheel"
		return &""
	if e is InputEventKey:
		return StringName("key:" + _key_label(e))
	return &""


func _key_label(e: InputEventKey) -> String:
	var code: Key = e.keycode
	if code == KEY_NONE:
		code = e.physical_keycode
		if DisplayServer.get_name() != "headless":
			var mapped := DisplayServer.keyboard_get_keycode_from_physical(e.physical_keycode)
			if mapped != KEY_NONE:
				code = mapped
	var label := OS.get_keycode_string(code)
	if label == "":
		label = "?"
	if e.ctrl_pressed:
		label = "Ctrl+" + label
	if e.alt_pressed:
		label = "Alt+" + label
	if e.shift_pressed and code != KEY_SHIFT:
		label = "Shift+" + label
	return label


# ---------------------------------------------------------------------------
# Analogue helpers
# ---------------------------------------------------------------------------

## 2D stick vector from four actions with a radial deadzone and a smooth power
## curve (fine control near the centre, full speed at the rim). Keys give 1.0.
func get_stick(neg_x: StringName, pos_x: StringName, neg_y: StringName, pos_y: StringName) -> Vector2:
	var v := Vector2(
		Input.get_action_raw_strength(pos_x) - Input.get_action_raw_strength(neg_x),
		Input.get_action_raw_strength(pos_y) - Input.get_action_raw_strength(neg_y))
	return shape_stick(v)


func shape_stick(v: Vector2) -> Vector2:
	var dz: float = clampf(float(settings.get("stick_deadzone", 0.18)), 0.0, 0.9)
	var m := v.length()
	if m <= dz:
		return Vector2.ZERO
	var t := clampf((m - dz) / (1.0 - dz), 0.0, 1.0)
	return v / m * pow(t, STICK_CURVE)


# ---------------------------------------------------------------------------
# Rumble & light bar
# ---------------------------------------------------------------------------

func rumble(weak: float, strong: float, duration: float) -> void:
	if device != &"gamepad" or active_pad < 0:
		return
	if not bool(settings.get("vibration", true)):
		return
	var s: float = clampf(float(settings.get("vibration_strength", 1.0)), 0.0, 1.0)
	if s <= 0.0 or duration <= 0.0:
		return
	Input.start_joy_vibration(active_pad, clampf(weak * s, 0.0, 1.0), clampf(strong * s, 0.0, 1.0), duration)


## Sets the resting light bar colour (DualSense / DualShock). Silently ignored when unsupported.
func set_light(color: Color) -> void:
	_light_base = color
	if _light_flash_left <= 0.0:
		_push_light(color)


func flash_light(color: Color, seconds: float = 1.2) -> void:
	_light_flash = color
	_light_flash_left = seconds
	_light_flash_total = seconds


func _push_light(color: Color) -> void:
	if active_pad < 0 or color.is_equal_approx(_light_current):
		return
	_light_current = color
	if not Input.has_method(&"set_joy_light"):
		return
	if Input.has_method(&"has_joy_light") and not Input.call(&"has_joy_light", active_pad):
		return
	Input.call(&"set_joy_light", active_pad, color)


func _on_match_started(_cfg: Dictionary) -> void:
	set_light(Game.team_color(Game.player_team))


func _on_entity_attacked(victim, _attacker) -> void:
	if _under_attack_cooldown > 0.0 or not Game.in_match:
		return
	if victim != null and is_instance_valid(victim) and victim.get("team") == Game.player_team:
		_under_attack_cooldown = 4.0
		flash_light(Color(1.0, 0.08, 0.05), 1.5)


func _on_alert(kind: StringName, _text: String, _pos: Vector3) -> void:
	if kind == &"under_attack" and _under_attack_cooldown <= 0.0:
		_under_attack_cooldown = 4.0
		flash_light(Color(1.0, 0.08, 0.05), 1.5)


# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------

func get_setting(key_name: String, default = null):
	if settings.has(key_name):
		return settings[key_name]
	if default == null and DEFAULT_SETTINGS.has(key_name):
		return DEFAULT_SETTINGS[key_name]
	return default


func set_setting(key_name: String, value) -> void:
	if DEFAULT_SETTINGS.has(key_name):
		value = _coerce(key_name, value)
	if settings.has(key_name) and typeof(settings[key_name]) == typeof(value) and settings[key_name] == value:
		return
	settings[key_name] = value
	_apply_setting(key_name)
	Events.settings_changed.emit()


## [{key, label, type: &"bool"|&"float"|&"choice", min, max, step, section}] — `choice`
## entries also carry `options: Array[String]` (value = index).
func get_settings_schema() -> Array:
	return _SCHEMA.duplicate(true)


func reset_settings() -> void:
	settings = DEFAULT_SETTINGS.duplicate()
	_apply_setting("fullscreen")
	Events.settings_changed.emit()


func save_settings() -> void:
	var cfg := ConfigFile.new()
	for k in settings:
		cfg.set_value(SETTINGS_SECTION, k, settings[k])
	for action in _custom_bindings:
		cfg.set_value(BINDINGS_SECTION, String(action), _custom_bindings[action])
	var err := cfg.save(settings_path)
	if err != OK:
		push_warning("InputHub: could not save settings to %s (error %d)" % [settings_path, err])


func load_settings() -> void:
	settings = DEFAULT_SETTINGS.duplicate()
	var cfg := ConfigFile.new()
	if cfg.load(settings_path) == OK:
		if cfg.has_section(SETTINGS_SECTION):
			for k in cfg.get_section_keys(SETTINGS_SECTION):
				var v = cfg.get_value(SETTINGS_SECTION, k)
				settings[k] = _coerce(k, v) if DEFAULT_SETTINGS.has(k) else v
		_restore_default_bindings()
		_custom_bindings.clear()
		if cfg.has_section(BINDINGS_SECTION):
			for a in cfg.get_section_keys(BINDINGS_SECTION):
				var stored = cfg.get_value(BINDINGS_SECTION, a)
				if stored is Dictionary and InputMap.has_action(a):
					for slot in stored:
						var ev := _deserialize_event(stored[slot])
						if ev != null:
							_apply_binding(StringName(a), ev)
	_apply_setting("fullscreen")
	Events.settings_changed.emit()


func _coerce(key_name: String, value):
	var def = DEFAULT_SETTINGS[key_name]
	if def is bool:
		return bool(value)
	if def is float:
		if not (value is float or value is int):
			return def
		var v := float(value)
		for row in _SCHEMA:
			if row.key == key_name:
				v = clampf(v, row.min, row.max)
				break
		return v
	return value


func _apply_setting(key_name: String) -> void:
	if key_name == "fullscreen":
		if DisplayServer.get_name() == "headless":
			return
		var want := DisplayServer.WINDOW_MODE_FULLSCREEN if bool(settings.get("fullscreen", false)) else DisplayServer.WINDOW_MODE_WINDOWED
		var cur := DisplayServer.window_get_mode()
		var is_full := cur == DisplayServer.WINDOW_MODE_FULLSCREEN or cur == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
		if is_full != (want == DisplayServer.WINDOW_MODE_FULLSCREEN):
			DisplayServer.window_set_mode(want)


# ---------------------------------------------------------------------------
# Bindings
# ---------------------------------------------------------------------------

func get_action_label(action: StringName) -> String:
	return ACTION_LABELS.get(action, String(action).capitalize())


## [{action, label, pad: Array[StringName] glyphs, kbm: Array[StringName] glyphs, events: Array[InputEvent]}]
func get_bindings() -> Array:
	var out := []
	for action in ACTION_LABELS:
		out.append({
			action = action,
			label = ACTION_LABELS[action],
			pad = glyphs_for(action, &"gamepad"),
			kbm = glyphs_for(action, &"kbm"),
			events = InputMap.action_get_events(action),
		})
	return out


## Replaces the primary binding of `action` on the event's device class (pad or
## keyboard/mouse). Returns false for unknown actions / unsupported events.
## Call save_settings() to persist.
func rebind(action: StringName, event: InputEvent) -> bool:
	if not _default_bindings.has(action) or _serialize_event(event).is_empty():
		return false
	var ev: InputEvent = _deserialize_event(_serialize_event(event))
	_apply_binding(action, ev)
	var slot: StringName = &"pad" if _is_pad_event(ev) else &"kbm"
	var entry: Dictionary = _custom_bindings.get(action, {})
	entry[slot] = _serialize_event(ev)
	_custom_bindings[action] = entry
	Events.settings_changed.emit()
	return true


func reset_bindings() -> void:
	_custom_bindings.clear()
	_restore_default_bindings()
	Events.settings_changed.emit()


func _restore_default_bindings() -> void:
	for action in _default_bindings:
		InputMap.action_erase_events(action)
		for e in _default_bindings[action]:
			InputMap.action_add_event(action, e)


func _apply_binding(action: StringName, ev: InputEvent) -> void:
	var pad := _is_pad_event(ev)
	var kept: Array = []
	var replaced := false
	for e in InputMap.action_get_events(action):
		if _is_pad_event(e) == pad and not replaced:
			kept.append(ev)
			replaced = true
		else:
			kept.append(e)
	if not replaced:
		kept.append(ev)
	InputMap.action_erase_events(action)
	for e in kept:
		InputMap.action_add_event(action, e)


func _is_pad_event(e: InputEvent) -> bool:
	return e is InputEventJoypadButton or e is InputEventJoypadMotion


func _serialize_event(e: InputEvent) -> Dictionary:
	if e is InputEventKey:
		var code: int = e.physical_keycode if e.physical_keycode != KEY_NONE else e.keycode
		return {t = "key", k = code, ctrl = e.ctrl_pressed, shift = e.shift_pressed, alt = e.alt_pressed}
	if e is InputEventMouseButton:
		return {t = "mouse", b = e.button_index}
	if e is InputEventJoypadButton:
		return {t = "joyb", b = e.button_index}
	if e is InputEventJoypadMotion:
		return {t = "joya", a = e.axis, v = 1.0 if e.axis_value >= 0.0 else -1.0}
	return {}


func _deserialize_event(d) -> InputEvent:
	if not (d is Dictionary):
		return null
	match d.get("t", ""):
		"key":
			var k := key(int(d.get("k", 0)) as Key, bool(d.get("ctrl", false)), bool(d.get("shift", false)))
			k.alt_pressed = bool(d.get("alt", false))
			return k
		"mouse":
			return mouse(int(d.get("b", 1)) as MouseButton)
		"joyb":
			return pad_button(int(d.get("b", 0)) as JoyButton)
		"joya":
			return pad_axis(int(d.get("a", 0)) as JoyAxis, float(d.get("v", 1.0)))
	return null
