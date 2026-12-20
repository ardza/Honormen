class_name UIControlsRef
extends Control
## Auto-generated controls reference: every action with its DualSense and
## keyboard/mouse glyphs side by side, read live from InputHub so rebinding or
## a different binding table is reflected automatically.

## [{title, rows: [[label, [actions...]], ...]}]
const GROUPS := [
	{title = "Camera", rows = [
		["Pan camera", [&"cam_up", &"cam_left", &"cam_down", &"cam_right"]],
		["Rotate camera", [&"cam_rotate_left", &"cam_rotate_right"]],
		["Zoom in / out", [&"cam_zoom_in", &"cam_zoom_out"]],
		["Return to your keep", [&"go_home"]],
		["Jump to last alert", [&"jump_to_alert"]],
		["Tactical map", [&"tactical_map"]],
	]},
	{title = "Command", rows = [
		["Select / confirm", [&"select"]],
		["Order: move, attack, gather", [&"command"]],
		["Attack-move", [&"attack_move"]],
		["Cancel / deselect", [&"cancel"]],
		["Halt", [&"stop"]],
		["Modifier: add, queue orders", [&"modifier"]],
		["Select whole army", [&"select_army"]],
		["Orders wheel", [&"radial_command"]],
		["Build wheel", [&"radial_build"]],
		["Rotate building", [&"rotate_left", &"rotate_right"]],
		["Control groups", [&"group_1", &"group_2", &"group_3"]],
		["Next idle worker", [&"next_idle_worker"]],
	]},
	{title = "Menus", rows = [
		["Pause", [&"pause"]],
		["Accept", [&"ui_accept"]],
		["Back", [&"ui_cancel"]],
		["Navigate", [&"ui_nav"]],
	]},
]

const ROW_H := 50.0
const GLYPH_H := 36.0
const HEAD_H := 46.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(1500, _column_height(0) + 8)


func _ready() -> void:
	Events.input_device_changed.connect(func(_d: StringName) -> void: queue_redraw())
	Events.settings_changed.connect(queue_redraw)


## Friendly label for an action name (&"" if the action is not documented).
static func label_for(action: StringName) -> String:
	for g in GROUPS:
		for row in g.rows:
			if action in row[1]:
				return row[0]
	return ""


## All action names covered by the reference.
static func all_actions() -> Array[StringName]:
	var out: Array[StringName] = []
	for g in GROUPS:
		for row in g.rows:
			for a in row[1]:
				out.append(a)
	return out


static func row_count() -> int:
	var n := 0
	for g in GROUPS:
		n += g.rows.size()
	return n


## Unique, non-empty glyphs for a list of actions on a device.
static func glyphs_for(actions: Array, device: StringName) -> Array[StringName]:
	var out: Array[StringName] = []
	for a in actions:
		var g := UITheme.glyph(a, device)
		if g != &"" and not (g in out):
			out.append(g)
	return out


# Column 0 = Camera + Menus, column 1 = Command.
func _column_groups(col: int) -> Array:
	return [GROUPS[0], GROUPS[2]] if col == 0 else [GROUPS[1]]


func _column_height(col: int) -> float:
	var h := 0.0
	for g in _column_groups(col):
		h += HEAD_H + g.rows.size() * ROW_H + 14.0
	return maxf(h, HEAD_H + GROUPS[1].rows.size() * ROW_H + 14.0)


func _draw() -> void:
	var gap := 36.0
	var col_w := (size.x - gap) * 0.5
	var active := UITheme.device()
	for col in 2:
		var x := col * (col_w + gap)
		var y := 0.0
		var pad_x := x + col_w * 0.56
		var kbm_x := x + col_w * 0.78
		for g in _column_groups(col):
			UITheme.text(self, Vector2(x + 6, y + 6), g.title, UITheme.FS_LARGE, UITheme.GOLD, HORIZONTAL_ALIGNMENT_LEFT, -1, true)
			for head in [[pad_x, "Controller", &"gamepad"], [kbm_x, "Keys / Mouse", &"kbm"]]:
				var hc: Color = UITheme.GOLD_BRIGHT if head[2] == active else UITheme.PARCHMENT_DARK
				UITheme.text(self, Vector2(head[0] - col_w * 0.11, y + 16), head[1], UITheme.FS_TINY, hc,
					HORIZONTAL_ALIGNMENT_CENTER, col_w * 0.22, head[2] == active)
			y += HEAD_H
			draw_line(Vector2(x, y - 4), Vector2(x + col_w, y - 4), Color(UITheme.GOLD_DIM, 0.8), 2.0)
			var i := 0
			for row in g.rows:
				var rr := Rect2(x, y, col_w, ROW_H - 4)
				if i % 2 == 0:
					draw_rect(rr, Color(1, 1, 1, 0.035))
				UITheme.text(self, Vector2(x + 14, y + (ROW_H - 4 - UITheme.line_height(UITheme.FS_SMALL)) * 0.5),
					UITheme.fit(row[0], col_w * 0.44, UITheme.FS_SMALL), UITheme.FS_SMALL, UITheme.PARCHMENT)
				_draw_glyphs(glyphs_for(row[1], &"gamepad"), Vector2(pad_x, rr.get_center().y), active == &"gamepad")
				_draw_glyphs(glyphs_for(row[1], &"kbm"), Vector2(kbm_x, rr.get_center().y), active == &"kbm")
				y += ROW_H
				i += 1
			y += 14.0


func _draw_glyphs(glyphs: Array[StringName], center: Vector2, is_active: bool) -> void:
	if glyphs.is_empty():
		UITheme.text(self, center - Vector2(20, UITheme.line_height(UITheme.FS_SMALL) * 0.5), "—", UITheme.FS_SMALL,
			UITheme.PARCHMENT_DARK, HORIZONTAL_ALIGNMENT_CENTER, 40)
		return
	var h := GLYPH_H
	var total := 0.0
	for g in glyphs:
		total += GlyphIcon.width_of(g, h) + 5.0
	total -= 5.0
	if total > 190.0:
		h *= 190.0 / total
		total = 190.0
	var x := center.x - total * 0.5
	for g in glyphs:
		var w := GlyphIcon.width_of(g, h)
		GlyphIcon.paint(self, g, Vector2(x + w * 0.5, center.y), h, false, false, 1.0 if is_active else 0.62)
		x += w + 5.0 * h / GLYPH_H
