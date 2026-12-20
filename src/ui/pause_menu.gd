extends Control
## Pause menu (action `pause`): Resume, Controls, Settings, Restart, Quit to
## menu. Pauses the tree through Game.set_paused; processes while paused.
## Full focus navigation; Circle / Escape / the pause button back out one level.

var player = null

var _open := false
var _page: StringName = &"main"
var _panel: PanelContainer
var _content: VBoxContainer
var _footer: UIPromptBar
var _anim := 0.0
var _confirm_action: Callable
var _last_main_focus := 0


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func _ready() -> void:
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel = PanelContainer.new()
	center.add_child(_panel)
	_content = VBoxContainer.new()
	_content.add_theme_constant_override(&"separation", 14)
	_panel.add_child(_content)
	_footer = UIPromptBar.new(false)
	_footer.align_right = false
	add_child(_footer)
	_footer.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_footer.offset_top = -84
	_footer.offset_bottom = -28
	Events.match_ended.connect(func(_w: int, _r: String) -> void: close())


func is_open() -> bool:
	return _open


func get_page() -> StringName:
	return _page


func open() -> void:
	if _open:
		return
	_open = true
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_anim = 0.0
	modulate.a = 0.0
	Game.set_paused(true)
	if player != null and is_instance_valid(player) and player.has_method("set_input_enabled"):
		player.set_input_enabled(false)
	UITheme.sfx(&"open")
	_last_main_focus = 0
	show_page(&"main")


func close() -> void:
	if not _open:
		return
	_save_settings_if_open()
	_open = false
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if f != null and is_ancestor_of(f):
		f.release_focus()
	Game.set_paused(false)
	if player != null and is_instance_valid(player) and player.has_method("set_input_enabled"):
		player.set_input_enabled(true)
	UITheme.sfx(&"back")


## Backs out one level (sub-page -> main -> closed).
func back() -> void:
	if _page == &"main":
		close()
	else:
		_save_settings_if_open()
		UITheme.sfx(&"back")
		show_page(&"main")


func _save_settings_if_open() -> void:
	if _page == &"settings":
		for c in _content.get_children():
			if c is UISettingsPanel:
				c.save()


func _exit_tree() -> void:
	if _open:
		Game.set_paused(false)


func _input(event: InputEvent) -> void:
	if not _open:
		return
	if event.is_action_pressed(&"ui_cancel") or UITheme.pressed(event, &"pause"):
		back()
		get_viewport().set_input_as_handled()
	elif not InputMap.has_action(&"pause") and event is InputEventJoypadButton and event.pressed \
			and event.button_index == JOY_BUTTON_START:
		back()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if _open and _anim < 1.0:
		_anim = minf(1.0, _anim + delta * 8.0)
		modulate.a = _anim
		queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(UITheme.INK, 0.72))


func _clear() -> void:
	for c in _content.get_children():
		_content.remove_child(c)
		c.queue_free()


func _heading(text: String) -> void:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = &"Heading"
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_content.add_child(l)
	_content.add_child(HSeparator.new())


func show_page(page: StringName) -> void:
	_page = page
	_clear()
	var prompts := [{action = &"ui_accept", label = "Select"}, {action = &"ui_cancel", label = "Back"}]
	match page:
		&"controls":
			_heading("Controls")
			_content.add_child(UIControlsRef.new())
			var b := UIButton.new("Back", &"back")
			b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			b.custom_minimum_size.x = 320
			b.pressed.connect(back)
			_content.add_child(b)
			UIButton.focus_quietly(b)
		&"settings":
			var s := UISettingsPanel.new()
			_content.add_child(s)
			s.build()
			s.closed.connect(func() -> void: show_page(&"main"))
			s.focus_first()
			prompts = [{action = &"ui_adjust", glyph = &"dpad" if UITheme.is_gamepad() else &"", label = "Adjust"},
				{action = &"ui_accept", label = "Toggle"}, {action = &"ui_cancel", label = "Back"}]
		&"confirm":
			_heading("Are you sure?")
			var l := Label.new()
			l.text = "The current battle will be lost."
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			l.custom_minimum_size = Vector2(520, 60)
			_content.add_child(l)
			var no := UIButton.new("No, keep fighting")
			no.pressed.connect(back)
			_content.add_child(no)
			var yes := UIButton.new("Yes")
			yes.pressed.connect(func() -> void:
				var act := _confirm_action
				close()
				if act.is_valid():
					act.call())
			_content.add_child(yes)
			UIButton.focus_quietly(no)
		_:
			_page = &"main"
			_heading("Paused")
			var time := Label.new()
			time.text = "%s  ·  Battle time %s" % [UITheme.team_name(Game.player_team), UITheme.format_time(Game.match_time)]
			time.theme_type_variation = &"Small"
			time.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_content.add_child(time)
			var entries := [
				["Resume", &"check", close],
				["Controls", &"info", func() -> void: _goto(&"controls", 1)],
				["Settings", &"anvil", func() -> void: _goto(&"settings", 2)],
				["Restart battle", &"stance_aggr", func() -> void: _ask(restart, 3)],
				["Quit to main menu", &"back", func() -> void: _ask(quit_to_menu, 4)],
			]
			var i := 0
			for e in entries:
				var b := UIButton.new(e[0], e[1])
				b.custom_minimum_size = Vector2(520, 70)
				b.pressed.connect(e[2])
				_content.add_child(b)
				if i == _last_main_focus:
					UIButton.focus_quietly(b)
				i += 1
	_footer.set_prompts(prompts)
	_panel.reset_size()


func _goto(page: StringName, from_index: int) -> void:
	_last_main_focus = from_index
	show_page(page)


func _ask(action: Callable, from_index: int) -> void:
	_last_main_focus = from_index
	_confirm_action = action
	show_page(&"confirm")


func restart() -> void:
	var cfg: Dictionary = Game.config.duplicate(true)
	Events.start_match_requested.emit(cfg)


func quit_to_menu() -> void:
	Events.quit_to_menu_requested.emit()
