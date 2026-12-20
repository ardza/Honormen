class_name UISettingsPanel
extends VBoxContainer
## Settings screen shared by the main menu and the pause menu. Built from
## InputHub.get_settings_schema() when the hub provides one, otherwise from
## FALLBACK_SCHEMA. Values go through InputHub.get_setting / set_setting and
## are saved when the screen closes.

signal closed()

const SECTION_ORDER := ["Controller", "Camera", "Audio", "Display", "Accessibility"]
const FALLBACK_SCHEMA := [
	{key = "stick_deadzone", label = "Stick dead zone", type = &"float", min = 0.05, max = 0.5, step = 0.01, default = 0.2, section = "Controller", format = &"percent"},
	{key = "cursor_magnetism", label = "Cursor snap to targets", type = &"float", min = 0.0, max = 1.0, step = 0.05, default = 0.5, section = "Controller"},
	{key = "hold_time", label = "Hold-to-confirm time", type = &"float", min = 0.15, max = 1.0, step = 0.05, default = 0.35, section = "Controller", format = &"seconds"},
	{key = "vibration", label = "Vibration", type = &"bool", default = true, section = "Controller"},
	{key = "vibration_strength", label = "Vibration strength", type = &"float", min = 0.0, max = 1.0, step = 0.05, default = 1.0, section = "Controller"},
	{key = "cam_pan_speed", label = "Camera pan speed", type = &"float", min = 0.25, max = 3.0, step = 0.05, default = 1.0, section = "Camera", format = &"x"},
	{key = "cam_rotate_speed", label = "Camera rotate speed", type = &"float", min = 0.25, max = 3.0, step = 0.05, default = 1.0, section = "Camera", format = &"x"},
	{key = "cam_zoom_speed", label = "Camera zoom speed", type = &"float", min = 0.25, max = 3.0, step = 0.05, default = 1.0, section = "Camera", format = &"x"},
	{key = "invert_zoom", label = "Invert zoom", type = &"bool", default = false, section = "Camera"},
	{key = "invert_rotate", label = "Invert rotation", type = &"bool", default = false, section = "Camera"},
	{key = "edge_scroll", label = "Mouse edge scrolling", type = &"bool", default = true, section = "Camera"},
	{key = "master_volume", label = "Master volume", type = &"float", min = 0.0, max = 1.0, step = 0.05, default = 0.8, section = "Audio"},
	{key = "music_volume", label = "Music volume", type = &"float", min = 0.0, max = 1.0, step = 0.05, default = 0.6, section = "Audio"},
	{key = "sfx_volume", label = "Effects volume", type = &"float", min = 0.0, max = 1.0, step = 0.05, default = 0.8, section = "Audio"},
	{key = "fullscreen", label = "Fullscreen", type = &"bool", default = false, section = "Display"},
	{key = "show_fps", label = "Show frame rate", type = &"bool", default = false, section = "Display"},
	{key = "ui_scale", label = "Interface size", type = &"float", min = 0.75, max = 1.5, step = 0.05, default = 1.0, section = "Accessibility", format = &"x"},
	{key = "colorblind", label = "Colour-blind friendly palette", type = &"bool", default = false, section = "Accessibility"},
]

var _rows: Dictionary = {}       # key -> UIOptionRow
var _schema: Array = []
var _list: VBoxContainer
var _scroll: ScrollContainer
var _back: UIButton
var _reset: UIButton
var _last_rumble_ms := 0
var _dirty := false


func _init() -> void:
	add_theme_constant_override(&"separation", 14)


func _ready() -> void:
	if _list == null:
		build()


static func schema_from_hub() -> Array:
	if InputHub.has_method("get_settings_schema"):
		var s = InputHub.get_settings_schema()
		if s is Array and not s.is_empty():
			return s
	return FALLBACK_SCHEMA


## (Re)builds the rows. Pass a schema to override the hub/fallback one.
func build(schema: Array = []) -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_rows.clear()
	_schema = schema if not schema.is_empty() else schema_from_hub()
	var head := Label.new()
	head.text = "Settings"
	head.theme_type_variation = &"Heading"
	add_child(head)
	add_child(HSeparator.new())
	_scroll = ScrollContainer.new()
	_scroll.follow_focus = true
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.custom_minimum_size = Vector2(900, 560)
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override(&"separation", 8)
	_scroll.add_child(_list)

	# Group by section, known sections first, unknown ones after in schema order.
	var sections: Array = SECTION_ORDER.duplicate()
	for e in _schema:
		var s := String(e.get("section", "Other"))
		if not (s in sections):
			sections.append(s)
	for s in sections:
		var first := true
		for e in _schema:
			if String(e.get("section", "Other")) != s or String(e.get("key", "")) == "":
				continue
			if first:
				var sl := Label.new()
				sl.text = s
				sl.theme_type_variation = &"Gold"
				if _list.get_child_count() > 0:
					var spacer := Control.new()
					spacer.custom_minimum_size = Vector2(0, 10)
					_list.add_child(spacer)
				_list.add_child(sl)
				first = false
			var row := UIOptionRow.from_schema(e, UITheme.setting(String(e.key), e.get("default", null)))
			row.custom_minimum_size.x = 860
			row.changed.connect(_on_changed)
			_list.add_child(row)
			_rows[row.key] = row
	var end_pad := Control.new()
	end_pad.custom_minimum_size = Vector2(0, 6)
	_list.add_child(end_pad)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override(&"separation", 20)
	_reset = UIButton.new("Reset to defaults")
	_reset.pressed.connect(reset_to_defaults)
	_back = UIButton.new("Back", &"back")
	_back.pressed.connect(close)
	buttons.add_child(_back)
	buttons.add_child(_reset)
	add_child(buttons)


func get_row_count() -> int:
	return _rows.size()


func get_row(key: String) -> UIOptionRow:
	return _rows.get(key)


func get_keys() -> Array:
	return _rows.keys()


func focus_first() -> void:
	for c in _list.get_children():
		if c is UIOptionRow:
			UIButton.focus_quietly(c)
			return
	UIButton.focus_quietly(_back)


func _on_changed(key: String, value) -> void:
	_dirty = true
	if InputHub.has_method("set_setting"):
		InputHub.set_setting(key, value)
	if key == "vibration" and value:
		_rumble(0.5, 0.8, 0.25)
	elif key == "vibration_strength":
		_rumble(0.3, 0.6, 0.12)


func _rumble(weak: float, strong: float, duration: float) -> void:
	var now := Time.get_ticks_msec()
	if now - _last_rumble_ms < 150:
		return
	_last_rumble_ms = now
	if InputHub.has_method("rumble"):
		InputHub.rumble(weak, strong, duration)


func reset_to_defaults() -> void:
	_dirty = true
	if InputHub.has_method("reset_settings"):
		InputHub.reset_settings()
		# Keys the hub has no default for fall back to the schema's own default.
		var defaults := {}
		for e in _schema:
			if e.has("key") and e.has("default"):
				defaults[String(e.key)] = e.default
		for key: String in _rows:
			_rows[key].set_value(UITheme.setting(key, defaults.get(key, _rows[key].value)))
	else:
		for e in _schema:
			if e.has("default") and _rows.has(String(e.key)):
				_rows[String(e.key)].set_value(e.default)
				if InputHub.has_method("set_setting"):
					InputHub.set_setting(String(e.key), e.default)
	Events.settings_changed.emit()


## Saves and signals `closed` (the owner swaps the page back).
func close() -> void:
	save()
	closed.emit()


func save() -> void:
	if _dirty and InputHub.has_method("save_settings"):
		InputHub.save_settings()
	_dirty = false
