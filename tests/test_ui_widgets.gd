extends "res://tests/test_case.gd"
## Glyph / icon controls, prompt bar, option rows, settings screen, controls reference.

func _host() -> Control:
	var c := Control.new()
	c.theme = UITheme.theme()
	c.size = Vector2(1920, 1080)
	add_child(c)
	return c


func test_glyph_icons_accept_all_ids() -> void:
	var host := _host()
	var ids: Array = GlyphIcon.PAD_IDS + GlyphIcon.KBM_IDS
	ids += [&"key:Q", &"key:Space", &"key:Shift", &"key:Ctrl", &"key:Esc", &"key:Tab", &"key:", &"", &"not_a_glyph", &"key:Ω"]
	for id in ids:
		for hold in [false, true]:
			var g := GlyphIcon.new(id, 44.0, hold)
			host.add_child(g)
			check(GlyphIcon.width_of(id, 44.0, hold) >= 0.0, "width of %s" % id)
			if id != &"":
				check(g.custom_minimum_size.x > 0.0, "glyph %s has a size" % id)
	check(GlyphIcon.width_of(&"key:Space", 44.0) > GlyphIcon.width_of(&"key:Q", 44.0), "wide caps are wider")
	check(GlyphIcon.width_of(&"l1", 44.0) > GlyphIcon.width_of(&"cross", 44.0), "shoulder pills are wider than face buttons")
	await get_tree().process_frame
	await get_tree().process_frame
	host.queue_free()


func test_game_icons_accept_all_ids() -> void:
	var host := _host()
	var ids: Array = GameIcon.IDS.duplicate()
	ids += [&"", &"totally_unknown", &"123"]
	for table in [Defs.units, Defs.buildings, Defs.techs, Defs.abilities, Defs.formations, Defs.stances]:
		for id in table:
			var icon: StringName = table[id].get("icon", &"")
			check(icon in GameIcon.IDS, "data icon '%s' (%s) has a pictogram" % [icon, id])
	for r in Defs.RESOURCES:
		check(r in GameIcon.IDS, "resource icon %s" % r)
	for id in ids:
		var g := GameIcon.new(id, 48.0)
		host.add_child(g)
		var small := GameIcon.new(id, 12.0)
		small.backing = Color.RED
		host.add_child(small)
	check_eq(GameIcon.for_def(&"archers"), &"bow")
	check_eq(GameIcon.for_def(&"wedge"), &"form_wedge")
	await get_tree().process_frame
	await get_tree().process_frame
	host.queue_free()


func test_prompt_bar_and_device_switch() -> void:
	var host := _host()
	var bar := UIPromptBar.new(true)
	host.add_child(bar)
	bar.set_prompts([{action = &"select", label = "Select", hold = false}, {action = &"command", label = "Move", hold = true},
		{glyph = &"key:F1", label = "Help"}, "garbage", {label = "no action"}])
	check_eq(bar.get_count(), 3, "valid prompt entries")
	check_eq(bar.get_glyph(2), &"key:F1", "explicit glyph wins")
	UITheme.glyph_override = {&"select": {gamepad = &"cross", kbm = &"mouse_left"}}
	UITheme.device_override = &"gamepad"
	check_eq(bar.get_glyph(0), &"cross")
	UITheme.device_override = &"kbm"
	Events.input_device_changed.emit(&"kbm")
	check_eq(bar.get_glyph(0), &"mouse_left", "glyph follows the device")
	UITheme.glyph_override = {}
	UITheme.device_override = &""
	check(UITheme.glyph(&"ui_accept", &"gamepad") != &"", "ui_accept has a pad glyph")
	check(UITheme.glyph(&"ui_cancel", &"kbm") != &"", "ui_cancel has a kbm glyph")
	bar.set_prompts([])
	check_eq(bar.get_count(), 0)
	await get_tree().process_frame
	host.queue_free()


func test_option_row_types() -> void:
	var host := _host()
	var changes: Array = []
	var b := UIOptionRow.from_schema({key = "b", label = "Bool", type = &"bool"}, null)
	var f := UIOptionRow.from_schema({key = "f", label = "Float", type = &"float", min = 0.0, max = 1.0, step = 0.25}, 0.5)
	var c := UIOptionRow.from_schema({key = "c", label = "Choice", type = &"choice", choices = [&"a", &"b", &"c"]}, &"zzz")
	var i := UIOptionRow.from_schema({key = "i", label = "Int", type = &"int", min = 1, max = 3}, 99)
	for r in [b, f, c, i]:
		host.add_child(r)
		r.changed.connect(func(k: String, v) -> void: changes.append([k, v]))
	check_eq(b.value, false)
	b.activate()
	check_eq(b.value, true)
	check_eq(c.value, &"a", "invalid choice falls back to the first")
	c.adjust(-1)
	check_eq(c.value, &"c", "choices wrap")
	check_eq(i.value, 3, "int clamped")
	check(not i.adjust(1), "int stays at max")
	i.adjust(-1)
	check_eq(i.value, 2)
	f.adjust(1)
	check_near(f.value, 0.75)
	f.adjust(1)
	f.adjust(1)
	check_near(f.value, 1.0)
	check(changes.size() >= 4, "changed signal fired")
	for r in [b, f, c, i]:
		check(r.display_text() != "", "display text")
	await get_tree().process_frame
	host.queue_free()


func test_settings_panel_from_schema() -> void:
	var host := _host()
	var s := UISettingsPanel.new()
	host.add_child(s)
	s.build([
		{key = "test_ui_volume", label = "Volume", type = &"float", min = 0.0, max = 1.0, step = 0.1, default = 0.5, section = "Audio"},
		{key = "test_ui_flag", label = "Flag", type = &"bool", default = false, section = "Display"},
		{key = "test_ui_mode", label = "Mode", type = &"choice", choices = [&"x", &"y"], default = &"x", section = "Weird Section"},
		{label = "no key — skipped"},
	])
	check_eq(s.get_row_count(), 3, "rows from schema")
	var row := s.get_row("test_ui_flag")
	check(row != null, "row lookup")
	row.activate()
	check_eq(InputHub.get_setting("test_ui_flag", false), true, "value written through InputHub")
	s.get_row("test_ui_volume").adjust(1)
	check_near(float(InputHub.get_setting("test_ui_volume", 0.0)), 0.6)
	s.reset_to_defaults()
	check_eq(s.get_row("test_ui_flag").value, UITheme.setting("test_ui_flag", false), "row shows the stored value after reset")
	s.close()
	# Default build (hub schema or fallback) covers every documented key.
	s.build()
	if not InputHub.has_method("get_settings_schema"):
		for key in ["stick_deadzone", "cam_pan_speed", "cam_rotate_speed", "cam_zoom_speed", "invert_zoom", "invert_rotate",
				"cursor_magnetism", "vibration", "vibration_strength", "edge_scroll", "hold_time", "master_volume",
				"music_volume", "sfx_volume", "fullscreen", "show_fps", "ui_scale", "colorblind"]:
			check(s.get_row(key) != null, "fallback setting row %s" % key)
	check(s.get_row_count() >= 3, "default build has rows")
	await get_tree().process_frame
	host.queue_free()
	UITheme.apply_settings(get_tree())


func test_controls_reference_covers_actions() -> void:
	var actions := UIControlsRef.all_actions()
	for a in [&"cam_left", &"cam_right", &"cam_up", &"cam_down", &"cam_rotate_left", &"cam_rotate_right", &"cam_zoom_in",
			&"cam_zoom_out", &"select", &"cancel", &"command", &"attack_move", &"modifier", &"select_army",
			&"radial_command", &"radial_build", &"group_1", &"group_2", &"group_3", &"jump_to_alert", &"go_home",
			&"next_idle_worker", &"tactical_map", &"pause", &"rotate_left", &"rotate_right", &"stop"]:
		check(a in actions, "controls reference lists %s" % a)
		check(UIControlsRef.label_for(a) != "", "friendly label for %s" % a)
	var host := _host()
	var ref := UIControlsRef.new()
	host.add_child(ref)
	await get_tree().process_frame
	await get_tree().process_frame
	host.queue_free()


func test_radial_geometry() -> void:
	var Radial := preload("res://src/ui/hud_radial.gd")
	for n in [2, 3, 8, 12]:
		for i in n:
			var a: float = Radial.angle_of(i, n)
			check_eq(Radial.index_at(Vector2(cos(a), sin(a)), n), i, "wedge %d of %d" % [i, n])
	check_eq(Radial.index_at(Vector2.UP, 8), 0, "item 0 is at 12 o'clock")
	check_eq(Radial.index_at(Vector2.RIGHT, 4), 1, "clockwise order")
	check_eq(Radial.index_at(Vector2.ZERO, 8), -1)
