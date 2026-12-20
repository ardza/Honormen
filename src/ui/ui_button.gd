class_name UIButton
extends Button
## Menu button with a strong, pulsing focus state, optional GameIcon, UI sounds,
## and hover-follows-focus so mouse and pad share one highlight.

var icon_id: StringName = &"":
	set(v):
		icon_id = v
		queue_redraw()

static var _quiet_frame: int = -1


func _init(p_text: String = "", p_icon: StringName = &"") -> void:
	text = p_text
	icon_id = p_icon
	focus_mode = Control.FOCUS_ALL
	custom_minimum_size = Vector2(0, 66)
	alignment = HORIZONTAL_ALIGNMENT_LEFT if p_icon != &"" else HORIZONTAL_ALIGNMENT_CENTER
	if p_icon != &"":
		# Leave room for the pictogram left of the caption.
		add_theme_constant_override(&"icon_max_width", 0)
		text = "      " + p_text


func _ready() -> void:
	focus_entered.connect(_on_focus)
	focus_exited.connect(queue_redraw)
	mouse_entered.connect(func() -> void:
		if not disabled and not has_focus():
			grab_focus())
	pressed.connect(func() -> void: UITheme.sfx(&"select"))
	set_process(false)


## Grabs focus without the "move" blip (for the first focus of a freshly opened page).
static func focus_quietly(c: Control) -> void:
	if c == null or not c.is_inside_tree():
		return
	_quiet_frame = Engine.get_process_frames()
	c.grab_focus()


static func is_quiet() -> bool:
	return Engine.get_process_frames() <= _quiet_frame + 1


func _on_focus() -> void:
	if not is_quiet():
		UITheme.sfx(&"move")
	set_process(true)
	queue_redraw()


func _process(_delta: float) -> void:
	if has_focus():
		queue_redraw()
	else:
		set_process(false)


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	if has_focus():
		var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.006)
		draw_rect(r.grow(-3), Color(UITheme.GOLD, 0.10 + 0.08 * pulse))
		UIDraw.corners(self, r.grow(5.0 + 2.0 * pulse), 16.0, Color(UITheme.GOLD_BRIGHT, 0.7 + 0.3 * pulse), 3.0)
	if icon_id != &"":
		var s := size.y * 0.56
		var col := UITheme.PARCHMENT_DARK if disabled else (UITheme.GOLD_BRIGHT if has_focus() else UITheme.GOLD)
		GameIcon.paint(self, icon_id, Rect2(22, (size.y - s) * 0.5, s, s), col)
