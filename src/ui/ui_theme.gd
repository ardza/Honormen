class_name UITheme
extends RefCounted
## Shared look and helpers for every Honormen UI surface: palette, the one
## code-built Theme, fonts, text drawing, glyph lookup, settings access.
## "Manuscript meets console": dark oak + wrought iron panels, parchment ink,
## thin gold filigree. Sizes are tuned for 1080p read from a couch.

# --- palette ------------------------------------------------------------
const INK := Color("100c08")
const OAK_DARK := Color("1b140e")
const OAK := Color("2a1f16")
const OAK_LIGHT := Color("3f2e20")
const IRON := Color("202328")
const IRON_LIGHT := Color("3b4048")
const PARCHMENT := Color("f1e6cb")
const PARCHMENT_DIM := Color("bcae8f")
const PARCHMENT_DARK := Color("7d715b")
const GOLD := Color("dcb155")
const GOLD_DIM := Color("8d7137")
const GOLD_BRIGHT := Color("ffe39a")
const INFO := Color("8fb8e0")

# --- type scale (px at 1080p) ---------------------------------------------
const FS_TINY := 18
const FS_SMALL := 21
const FS_BODY := 25
const FS_LARGE := 30
const FS_HEAD := 42
const FS_TITLE := 132

## Bindings shown when InputHub has no answer for an action (ui_* built-ins).
const FALLBACK_GLYPHS := {
	&"ui_accept": {gamepad = &"cross", kbm = &"key:Enter"},
	&"ui_cancel": {gamepad = &"circle", kbm = &"key:Esc"},
	&"ui_up": {gamepad = &"dpad_up", kbm = &"key:Up"},
	&"ui_down": {gamepad = &"dpad_down", kbm = &"key:Down"},
	&"ui_left": {gamepad = &"dpad_left", kbm = &"key:Left"},
	&"ui_right": {gamepad = &"dpad_right", kbm = &"key:Right"},
	&"ui_nav": {gamepad = &"dpad", kbm = &"key:Arrows"},
	&"ui_adjust": {gamepad = &"dpad_right", kbm = &"key:Right"},
}

static var colorblind: bool = false
## Debug/showcase hook: {action: {gamepad = glyph, kbm = glyph}} consulted before InputHub.
static var glyph_override: Dictionary = {}
## Debug/showcase hook: forces the device used for prompts (&"" = ask InputHub).
static var device_override: StringName = &""

static var _theme: Theme = null
static var _bold: Font = null
static var _title: Font = null
static var _boxes: Dictionary = {}
static var _applied_fullscreen: int = -1


# --- semantic colours (colour-blind safe variants) -----------------------
static func warn() -> Color:
	return Color("ff9f1c") if colorblind else Color("e8583c")


static func good() -> Color:
	return Color("5fb0ff") if colorblind else Color("86c065")


static func caution() -> Color:
	return Color("f2e36b") if colorblind else Color("e6c34a")


## Health-style ramp: good -> caution -> warn as `f` falls.
static func ramp(f: float) -> Color:
	if f > 0.6:
		return good()
	if f > 0.3:
		return caution()
	return warn()


static func team_color(team: int) -> Color:
	if team < 0:
		return PARCHMENT_DIM
	var c: Color = Game.team_color(team)
	if team == Game.BANDIT_TEAM:
		return c
	if Game.team(team) == null:
		c = Game.TEAM_COLORS[team % Game.TEAM_COLORS.size()]
	return c


## Brightened team colour that stays readable on dark panels.
static func team_color_light(team: int) -> Color:
	return team_color(team).lerp(Color.WHITE, 0.35)


static func team_name(team: int) -> String:
	var t = Game.team(team)
	if t != null:
		return t.name
	if team < 0:
		return "Neutral"
	if team == Game.BANDIT_TEAM:
		return "Brigands"
	return Game.TEAM_NAMES[team % Game.TEAM_NAMES.size()]


# --- fonts & text -------------------------------------------------------
static func font() -> Font:
	return ThemeDB.fallback_font


static func bold_font() -> Font:
	if _bold == null:
		var fv := FontVariation.new()
		fv.base_font = ThemeDB.fallback_font
		fv.variation_embolden = 0.7
		_bold = fv
	return _bold


static func title_font() -> Font:
	if _title == null:
		var fv := FontVariation.new()
		fv.base_font = ThemeDB.fallback_font
		fv.variation_embolden = 1.1
		fv.spacing_glyph = 10
		_title = fv
	return _title


static func text_size(text: String, size: int = FS_BODY, bold: bool = false) -> Vector2:
	var f := bold_font() if bold else font()
	return f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size)


## Draws single-line text with `pos` at the TOP-LEFT of the line box.
## `width` > 0 enables alignment / clipping inside that width.
static func text(ci: CanvasItem, pos: Vector2, s: String, size: int = FS_BODY, color: Color = PARCHMENT,
		align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT, width: float = -1.0, bold: bool = false,
		outline: int = 0) -> void:
	if s.is_empty():
		return
	var f := bold_font() if bold else font()
	var base := Vector2(pos.x, pos.y + f.get_ascent(size))
	if outline > 0:
		ci.draw_string_outline(f, base, s, align, width, size, outline, Color(0, 0, 0, 0.85 * color.a))
	ci.draw_string(f, base, s, align, width, size, color)


## Shortens `s` with an ellipsis so it fits `width` px.
static func fit(s: String, width: float, size: int = FS_BODY, bold: bool = false) -> String:
	if text_size(s, size, bold).x <= width:
		return s
	var out := s
	while out.length() > 1 and text_size(out + "…", size, bold).x > width:
		out = out.substr(0, out.length() - 1)
	return out.strip_edges() + "…"


static func line_height(size: int = FS_BODY) -> float:
	return font().get_height(size)


# --- styleboxes ---------------------------------------------------------
static func box(bg: Color, border: Color, border_w: int = 2, radius: int = 6, margin: float = 0.0,
		shadow: int = 0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(margin)
	sb.anti_aliasing = true
	if shadow > 0:
		sb.shadow_color = Color(0, 0, 0, 0.45)
		sb.shadow_size = shadow
		sb.shadow_offset = Vector2(0, 2)
	return sb


## Cached named styleboxes for immediate-mode drawing.
static func named_box(id: StringName) -> StyleBoxFlat:
	if _boxes.has(id):
		return _boxes[id]
	var sb: StyleBoxFlat
	match id:
		&"panel":
			sb = box(Color(OAK_DARK, 0.94), GOLD_DIM, 2, 8, 18, 8)
		&"panel_iron":
			sb = box(Color(IRON, 0.92), Color(0, 0, 0, 0.6), 2, 8, 14, 6)
		&"card":
			sb = box(Color(OAK, 0.96), Color(GOLD_DIM, 0.7), 1, 6, 10)
		&"card_hi":
			sb = box(Color(OAK_LIGHT, 0.98), GOLD, 2, 6, 10)
		&"chip":
			sb = box(Color(INK, 0.72), Color(0, 0, 0, 0), 0, 18, 8)
		&"plate":
			sb = box(Color(INK, 0.86), Color(GOLD_DIM, 0.8), 1, 5, 8, 4)
		&"bar_bg":
			sb = box(Color(0, 0, 0, 0.7), Color(0, 0, 0, 0.9), 1, 3)
		&"toast":
			sb = box(Color(OAK_DARK, 0.95), GOLD_DIM, 1, 6, 12, 6)
		_:
			sb = box(Color(OAK_DARK, 0.94), GOLD_DIM, 2, 6, 12)
	_boxes[id] = sb
	return sb


static func theme() -> Theme:
	if _theme != null:
		return _theme
	var t := Theme.new()
	t.default_font = font()
	t.default_font_size = FS_BODY

	# Labels
	t.set_color(&"font_color", &"Label", PARCHMENT)
	t.set_font_size(&"font_size", &"Label", FS_BODY)
	t.set_constant(&"line_spacing", &"Label", 4)
	for v in [[&"Small", FS_SMALL, PARCHMENT_DIM, false], [&"Tiny", FS_TINY, PARCHMENT_DIM, false],
			[&"Large", FS_LARGE, PARCHMENT, false], [&"Heading", FS_HEAD, GOLD, true],
			[&"Gold", FS_BODY, GOLD, true], [&"Dim", FS_BODY, PARCHMENT_DIM, false]]:
		t.set_type_variation(v[0], &"Label")
		t.set_font_size(&"font_size", v[0], v[1])
		t.set_color(&"font_color", v[0], v[2])
		if v[3]:
			t.set_font(&"font", v[0], bold_font())

	# Panels
	t.set_stylebox(&"panel", &"PanelContainer", box(Color(OAK_DARK, 0.95), GOLD_DIM, 2, 8, 22, 10))
	t.set_stylebox(&"panel", &"Panel", box(Color(OAK_DARK, 0.95), GOLD_DIM, 2, 8, 22, 10))
	t.set_type_variation(&"IronPanel", &"PanelContainer")
	t.set_stylebox(&"panel", &"IronPanel", box(Color(IRON, 0.93), Color(0, 0, 0, 0.7), 2, 8, 14, 6))
	t.set_type_variation(&"BarPanel", &"PanelContainer")
	var bar := box(Color(OAK_DARK, 0.92), GOLD_DIM, 0, 0, 0, 8)
	bar.border_width_bottom = 2
	bar.content_margin_left = 20
	bar.content_margin_right = 20
	bar.content_margin_top = 6
	bar.content_margin_bottom = 8
	t.set_stylebox(&"panel", &"BarPanel", bar)

	# Buttons
	var normal := box(Color(OAK, 0.96), GOLD_DIM, 2, 5)
	var hover := box(OAK_LIGHT, GOLD, 2, 5)
	var pressed := box(Color("5a4024"), GOLD_BRIGHT, 2, 5)
	var disabled := box(Color(OAK_DARK, 0.8), Color(GOLD_DIM, 0.35), 2, 5)
	var focus := box(Color(0, 0, 0, 0), GOLD_BRIGHT, 3, 6)
	focus.draw_center = false
	focus.set_expand_margin_all(3)
	for sb: StyleBoxFlat in [normal, hover, pressed, disabled]:
		sb.content_margin_left = 30
		sb.content_margin_right = 30
		sb.content_margin_top = 13
		sb.content_margin_bottom = 13
	t.set_stylebox(&"normal", &"Button", normal)
	t.set_stylebox(&"hover", &"Button", hover)
	t.set_stylebox(&"pressed", &"Button", pressed)
	t.set_stylebox(&"disabled", &"Button", disabled)
	t.set_stylebox(&"focus", &"Button", focus)
	t.set_font_size(&"font_size", &"Button", FS_LARGE)
	t.set_color(&"font_color", &"Button", PARCHMENT)
	t.set_color(&"font_hover_color", &"Button", GOLD_BRIGHT)
	t.set_color(&"font_focus_color", &"Button", GOLD_BRIGHT)
	t.set_color(&"font_pressed_color", &"Button", Color.WHITE)
	t.set_color(&"font_disabled_color", &"Button", PARCHMENT_DARK)

	# Scrolling
	var grab := box(GOLD_DIM, GOLD_DIM, 0, 4)
	var track := box(Color(0, 0, 0, 0.4), Color(0, 0, 0, 0), 0, 4)
	track.content_margin_left = 5
	track.content_margin_right = 5
	t.set_stylebox(&"scroll", &"VScrollBar", track)
	t.set_stylebox(&"grabber", &"VScrollBar", grab)
	t.set_stylebox(&"grabber_highlight", &"VScrollBar", box(GOLD, GOLD, 0, 4))
	t.set_stylebox(&"grabber_pressed", &"VScrollBar", box(GOLD_BRIGHT, GOLD, 0, 4))
	t.set_stylebox(&"focus", &"ScrollContainer", StyleBoxEmpty.new())

	# Separators
	var sep := StyleBoxLine.new()
	sep.color = Color(GOLD_DIM, 0.8)
	sep.thickness = 2
	t.set_stylebox(&"separator", &"HSeparator", sep)
	t.set_constant(&"separation", &"HSeparator", 18)
	t.set_constant(&"separation", &"VBoxContainer", 10)
	t.set_constant(&"separation", &"HBoxContainer", 12)
	_theme = t
	return t


# --- settings / devices ---------------------------------------------------
static func setting(key: String, default = null):
	var v = InputHub.get_setting(key, default) if InputHub.has_method("get_setting") else default
	return default if v == null else v


static func ui_scale() -> float:
	return clampf(float(setting("ui_scale", 1.0)), 0.75, 1.5)


## Re-reads display/accessibility settings. Call on ready and on Events.settings_changed.
static func apply_settings(tree: SceneTree) -> void:
	colorblind = bool(setting("colorblind", false))
	if tree == null or tree.root == null:
		return
	var s := ui_scale()
	if not is_equal_approx(tree.root.content_scale_factor, s):
		tree.root.content_scale_factor = s
	var fs_raw = setting("fullscreen", null)
	if fs_raw != null and not Game.headless:
		var fs := 1 if bool(fs_raw) else 0
		if fs != _applied_fullscreen:
			# Never force windowed on first read: only react to a real change of the setting.
			if _applied_fullscreen != -1 or fs == 1:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if fs == 1
					else DisplayServer.WINDOW_MODE_WINDOWED)
			_applied_fullscreen = fs


static func device() -> StringName:
	if device_override != &"":
		return device_override
	var d = InputHub.get("device")
	return &"kbm" if d == &"kbm" else &"gamepad"


static func is_gamepad() -> bool:
	return device() == &"gamepad"


## Glyph id for `action` on `for_device` (default: the active device). &"" if unbound.
static func glyph(action: StringName, for_device: StringName = &"") -> StringName:
	if for_device == &"":
		for_device = device()
	if glyph_override.has(action):
		return glyph_override[action].get(for_device, &"")
	var g: StringName = &""
	if not FALLBACK_GLYPHS.has(action) or InputMap.has_action(action):
		if InputHub.has_method("glyph_for") and not (action in [&"ui_nav", &"ui_adjust"]):
			var r = InputHub.glyph_for(action, for_device)
			if r != null:
				g = StringName(r)
	if g == &"" and FALLBACK_GLYPHS.has(action):
		g = FALLBACK_GLYPHS[action].get(for_device, &"")
	return g


static func sfx(id: StringName) -> void:
	if Audio.has_method("play_ui"):
		Audio.play_ui(id)


## event.is_action_pressed that tolerates actions the InputMap doesn't have (yet).
static func pressed(event: InputEvent, action: StringName, allow_echo: bool = false) -> bool:
	return InputMap.has_action(action) and event.is_action_pressed(action, allow_echo)


static func action_strength(negative: StringName, positive: StringName) -> float:
	var v := 0.0
	if InputMap.has_action(positive):
		v += Input.get_action_strength(positive)
	if InputMap.has_action(negative):
		v -= Input.get_action_strength(negative)
	return v


static func format_time(seconds: float) -> String:
	var s := int(maxf(seconds, 0.0))
	if s >= 3600:
		return "%d:%02d:%02d" % [s / 3600, (s / 60) % 60, s % 60]
	return "%02d:%02d" % [s / 60, s % 60]


static func format_amount(v: float) -> String:
	var n := int(floor(v))
	if n >= 100000:
		return "%dk" % (n / 1000)
	if n >= 10000:
		return "%.1fk" % (n / 1000.0)
	return str(n)
