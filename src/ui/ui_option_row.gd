class_name UIOptionRow
extends Control
## One focusable settings/option row: label on the left, value widget on the
## right. Left/Right (D-pad, stick, arrows) adjust; Cross/Enter toggles or
## cycles; mouse clicks/drags work on the value area. No hover-only state.
##
## type: &"bool" | &"float" | &"choice" | &"int"

signal changed(key: String, value)

var key: String = ""
var label: String = ""
var type: StringName = &"bool"
var value = false
var min_value: float = 0.0
var max_value: float = 1.0
var step: float = 0.1
var choices: Array = []          # values for &"choice"
var choice_labels: Array = []    # display strings, parallel to `choices`
var format: StringName = &""     # &"percent" | &"seconds" | &"x" | &"" (auto)
var hint: String = ""            # shown by the owning screen for the focused row
var enabled: bool = true:
	set(v):
		enabled = v
		focus_mode = Control.FOCUS_ALL if v else Control.FOCUS_NONE
		queue_redraw()

var _dragging := false
var _repeat := 0


func _init() -> void:
	focus_mode = Control.FOCUS_ALL
	custom_minimum_size = Vector2(820, 60)
	mouse_filter = Control.MOUSE_FILTER_STOP


func _ready() -> void:
	focus_entered.connect(func() -> void:
		if not UIButton.is_quiet():
			UITheme.sfx(&"move")
		queue_redraw())
	focus_exited.connect(queue_redraw)
	mouse_entered.connect(func() -> void:
		if enabled and not has_focus():
			grab_focus())


## Builds a row from a schema entry {key, label, type, min, max, step, choices, labels, format, hint}.
static func from_schema(e: Dictionary, current) -> UIOptionRow:
	var r := UIOptionRow.new()
	r.key = String(e.get("key", ""))
	r.label = String(e.get("label", r.key.capitalize()))
	r.type = StringName(e.get("type", &"bool"))
	r.min_value = float(e.get("min", 0.0))
	r.max_value = float(e.get("max", 1.0))
	r.step = float(e.get("step", 0.05))
	if r.step <= 0.0:
		r.step = (r.max_value - r.min_value) / 20.0
	r.choices = e.get("choices", e.get("options", []))
	r.choice_labels = e.get("labels", [])
	r.format = StringName(e.get("format", &""))
	r.hint = String(e.get("hint", e.get("desc", "")))
	r.value = current
	r._sanitize()
	return r


func _sanitize() -> void:
	match type:
		&"bool":
			value = bool(value) if value != null else false
		&"float":
			value = clampf(float(value) if value != null else min_value, min_value, max_value)
		&"int":
			value = clampi(int(value) if value != null else int(min_value), int(min_value), int(max_value))
		&"choice":
			if choices.is_empty():
				choices = [value]
			if not (value in choices):
				value = choices[0]


func set_value(v, emit: bool = false) -> void:
	var old = value
	value = v
	_sanitize()
	queue_redraw()
	if emit and (typeof(old) != typeof(value) or old != value):
		changed.emit(key, value)


## Moves the value one step (dir = -1 / +1). Returns true if it changed.
func adjust(dir: int, scale: float = 1.0) -> bool:
	if not enabled:
		return false
	var old = value
	match type:
		&"bool":
			value = dir > 0
		&"float":
			value = clampf(snappedf(float(value) + dir * step, step), min_value, max_value)
		&"int":
			value = clampi(int(value) + dir * int(maxf(1.0, step * scale)), int(min_value), int(max_value))
		&"choice":
			var i := choices.find(value)
			value = choices[posmod(i + dir, choices.size())]
	queue_redraw()
	if old != value:
		UITheme.sfx(&"move")
		changed.emit(key, value)
		return true
	return false


func activate() -> void:
	if not enabled:
		return
	match type:
		&"bool":
			value = not bool(value)
			UITheme.sfx(&"select")
			changed.emit(key, value)
			queue_redraw()
		&"choice":
			adjust(1)


func display_text() -> String:
	match type:
		&"bool":
			return "On" if value else "Off"
		&"choice":
			var i := choices.find(value)
			if i >= 0 and i < choice_labels.size():
				return String(choice_labels[i])
			return String(value).capitalize()
		&"int":
			return str(int(value))
		_:
			var f := float(value)
			match format:
				&"percent":
					return "%d%%" % roundi(f * 100.0)
				&"seconds":
					return "%.2f s" % f
				&"x":
					return "%.2fx" % f
			if format == &"" and min_value >= 0.0 and max_value <= 1.0:
				return "%d%%" % roundi(f * 100.0)
			return ("%d" % roundi(f)) if step >= 1.0 else ("%.2f" % f)


func _value_rect() -> Rect2:
	var w := size.x * 0.44
	return Rect2(size.x - w - 18, 8, w, size.y - 16)


func _gui_input(event: InputEvent) -> void:
	if not enabled:
		return
	if event.is_action_pressed(&"ui_left", true) or event.is_action_pressed(&"ui_right", true):
		_repeat = _repeat + 1 if event.is_echo() else 0
		var scale := 1.0
		if type == &"int":
			scale = 1000.0 if _repeat > 45 else (100.0 if _repeat > 25 else (10.0 if _repeat > 8 else 1.0))
		adjust(1 if event.is_action_pressed(&"ui_right", true) else -1, scale)
		accept_event()
	elif event.is_action_pressed(&"ui_accept"):
		activate()
		accept_event()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			var vr := _value_rect()
			if type == &"bool":
				activate()
			elif type == &"float":
				if vr.grow(8).has_point(event.position):
					_dragging = true
					_set_from_x(event.position.x)
			elif vr.grow(8).has_point(event.position):
				adjust(1 if event.position.x > vr.get_center().x else -1)
			else:
				adjust(1)
		else:
			_dragging = false
		accept_event()
	elif event is InputEventMouseMotion and _dragging:
		_set_from_x(event.position.x)
		accept_event()


func _slider_rect() -> Rect2:
	var vr := _value_rect()
	return Rect2(vr.position.x, vr.get_center().y - 7, vr.size.x - 96, 14)


func _set_from_x(x: float) -> void:
	var sr := _slider_rect()
	var f := clampf((x - sr.position.x) / sr.size.x, 0.0, 1.0)
	set_value(snappedf(lerpf(min_value, max_value, f), step), true)


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	var focused := has_focus()
	UIDraw.panel(self, r, &"card_hi" if focused else &"card")
	var text_col := UITheme.PARCHMENT if enabled else UITheme.PARCHMENT_DARK
	if focused:
		text_col = UITheme.GOLD_BRIGHT
		draw_rect(Rect2(0, 6, 5, size.y - 12), UITheme.GOLD_BRIGHT)
	var lh := UITheme.line_height(UITheme.FS_BODY)
	var vr := _value_rect()
	UITheme.text(self, Vector2(22, (size.y - lh) * 0.5), UITheme.fit(label, vr.position.x - 40, UITheme.FS_BODY),
		UITheme.FS_BODY, text_col)
	var mid := vr.get_center().y
	var val_col := UITheme.PARCHMENT if enabled else UITheme.PARCHMENT_DARK
	match type:
		&"bool":
			var on := bool(value)
			var pw := 84.0
			var ph := 34.0
			var pr := Rect2(vr.end.x - pw, mid - ph * 0.5, pw, ph)
			var track := UITheme.box(Color(UITheme.good(), 0.55) if on else Color(0, 0, 0, 0.6),
				UITheme.GOLD if focused else UITheme.GOLD_DIM, 2, int(ph * 0.5))
			track.draw(get_canvas_item(), pr)
			var kx := pr.end.x - ph * 0.5 if on else pr.position.x + ph * 0.5
			draw_circle(Vector2(kx, mid), ph * 0.5 - 5, UITheme.PARCHMENT if on else UITheme.PARCHMENT_DARK, true, -1.0, true)
			if on:
				GameIcon.paint(self, &"check", Rect2(pr.position.x + 10, mid - 9, 18, 18), UITheme.PARCHMENT)
			UITheme.text(self, Vector2(vr.position.x, mid - lh * 0.5), display_text(), UITheme.FS_BODY, val_col,
				HORIZONTAL_ALIGNMENT_RIGHT, vr.size.x - pw - 16)
		&"float":
			var sr := _slider_rect()
			var f := inverse_lerp(min_value, max_value, float(value)) if max_value > min_value else 0.0
			UIDraw.bar(self, sr, f, UITheme.GOLD if focused else UITheme.GOLD_DIM)
			var kx2 := sr.position.x + sr.size.x * f
			draw_rect(Rect2(kx2 - 5, sr.position.y - 7, 10, sr.size.y + 14), UITheme.PARCHMENT if enabled else UITheme.PARCHMENT_DARK)
			draw_rect(Rect2(kx2 - 5, sr.position.y - 7, 10, sr.size.y + 14), Color(0, 0, 0, 0.7), false, 1.0)
			UITheme.text(self, Vector2(sr.end.x + 8, mid - lh * 0.5), display_text(), UITheme.FS_BODY, val_col,
				HORIZONTAL_ALIGNMENT_RIGHT, 88)
		_:
			var arrow_col := UITheme.GOLD_BRIGHT if focused else UITheme.GOLD_DIM
			var a := 10.0
			var lx := vr.position.x + a
			var rx := vr.end.x - a
			draw_colored_polygon(PackedVector2Array([Vector2(lx - a, mid), Vector2(lx + a * 0.6, mid - a), Vector2(lx + a * 0.6, mid + a)]), arrow_col)
			draw_colored_polygon(PackedVector2Array([Vector2(rx + a, mid), Vector2(rx - a * 0.6, mid - a), Vector2(rx - a * 0.6, mid + a)]), arrow_col)
			UITheme.text(self, Vector2(vr.position.x + 26, mid - lh * 0.5),
				UITheme.fit(display_text(), vr.size.x - 52, UITheme.FS_BODY, true), UITheme.FS_BODY, val_col,
				HORIZONTAL_ALIGNMENT_CENTER, vr.size.x - 52, true)
			if type == &"choice" and choices.size() > 1 and choices.size() <= 8:
				var i := choices.find(value)
				var n := choices.size()
				for j in n:
					var px := vr.get_center().x + (j - (n - 1) * 0.5) * 14.0
					draw_circle(Vector2(px, vr.end.y - 1), 3.0, UITheme.GOLD_BRIGHT if j == i else Color(UITheme.GOLD_DIM, 0.6))
