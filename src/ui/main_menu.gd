extends Control
## Main menu: title screen, skirmish setup, how to play, settings.
## Emits Events.start_match_requested(config) built from Game.default_config().
## Controller-first: every page is focus-navigable, Circle / Escape backs out,
## the footer shows glyph prompts for the active device.
##
## Public API (also used by tests):
##   show_page(&"root" | &"skirmish" | &"howto" | &"settings"), get_page()
##   options: Dictionary, set_option(key, value), get_option(key)
##   build_config() -> Dictionary, start_skirmish(), reroll_seed()

const Backdrop := preload("res://src/ui/menu_backdrop.gd")
const HowToPlay := preload("res://src/ui/how_to_play.gd")

const OPTION_SCHEMA := [
	{key = "mode", label = "Battle", type = &"choice", choices = [&"skirmish", &"siege"],
		labels = ["Skirmish", "Hold the Keep"]},
	{key = "map_size", label = "Map size", type = &"choice", choices = [&"small", &"medium", &"large"],
		labels = ["Small", "Medium", "Large"]},
	{key = "opponents", label = "Enemy houses", type = &"int", min = 1, max = 3, step = 1},
	{key = "difficulty", label = "Difficulty", type = &"choice", choices = [&"easy", &"normal", &"hard"],
		labels = ["Easy", "Normal", "Hard"]},
	{key = "start_resources", label = "Starting stores", type = &"choice", choices = [&"low", &"standard", &"high"],
		labels = ["Meagre", "Standard", "Rich"]},
	{key = "fog", label = "Fog of war", type = &"bool"},
	{key = "seed_mode", label = "Map seed", type = &"choice", choices = [&"random", &"fixed"],
		labels = ["Random", "Chosen"]},
	{key = "seed", label = "Seed number", type = &"int", min = 0, max = 999999, step = 1},
]
const MODE_DESC := {
	&"skirmish": "Skirmish: raise a host and bring down every enemy keep.",
	&"siege": "Hold the Keep: survive the assault.",
}

var options: Dictionary = {
	mode = &"skirmish", map_size = &"medium", opponents = 1, difficulty = &"normal", start_resources = &"standard",
	fog = true, seed_mode = &"random", seed = 1066,
}

var _page: StringName = &""
var _backdrop: Control
var _title: Control
var _holder: Control
var _footer: UIPromptBar
var _rows: Dictionary = {}
var _roster: Control
var _howto: Control
var _howto_ref: Control
var _howto_title: Label
var _howto_index := 0
var _root_focus := 0
var _anim := 1.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = UITheme.theme()
	UITheme.apply_settings(get_tree())
	Events.settings_changed.connect(func() -> void: UITheme.apply_settings(get_tree()))
	_backdrop = Backdrop.new()
	add_child(_backdrop)
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_title = Control.new()
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_title)
	_title.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_title.draw.connect(_draw_title)
	_holder = Control.new()
	_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_holder)
	_holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_footer = UIPromptBar.new(false)
	add_child(_footer)
	_footer.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_footer.offset_top = -84
	_footer.offset_bottom = -28
	_footer.offset_right = -60
	show_page(&"root")


func get_page() -> StringName:
	return _page


func get_option(key: String):
	return options.get(key)


func set_option(key: String, value) -> void:
	options[key] = value
	if _rows.has(key):
		_rows[key].set_value(value)
		options[key] = _rows[key].value
	_sync_rows()


func reroll_seed() -> void:
	set_option("seed", randi_range(1, 999999))
	set_option("seed_mode", &"fixed")


## The match configuration for the current options.
func build_config() -> Dictionary:
	var cfg := Game.default_config()
	cfg.mode = options.mode
	cfg.map_size = options.map_size
	cfg.difficulty = options.difficulty
	cfg.start_resources = options.start_resources
	cfg.fog = bool(options.fog)
	cfg.map_seed = int(options.seed) if options.seed_mode == &"fixed" else randi()
	cfg.player_team = 0
	var teams: Array = [{id = 0, is_ai = false}]
	for i in clampi(int(options.opponents), 1, 3):
		teams.append({id = i + 1, is_ai = true})
	cfg.teams = teams
	return cfg


func start_skirmish() -> void:
	UITheme.sfx(&"select")
	Events.start_match_requested.emit(build_config())


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event.is_action_pressed(&"ui_cancel") and _page != &"root":
		back()
		get_viewport().set_input_as_handled()
	elif _page == &"howto":
		var d := 0
		if event is InputEventJoypadButton and event.pressed:
			d = 1 if event.button_index == JOY_BUTTON_RIGHT_SHOULDER else (-1 if event.button_index == JOY_BUTTON_LEFT_SHOULDER else 0)
		elif event is InputEventKey and event.pressed and not event.echo:
			d = 1 if event.keycode == KEY_PAGEDOWN else (-1 if event.keycode == KEY_PAGEUP else 0)
		if d != 0:
			flip_howto(d)
			get_viewport().set_input_as_handled()


func back() -> void:
	if _page == &"settings":
		for c in _holder.get_children():
			var s := c.find_child("Settings", true, false)
			if s is UISettingsPanel:
				s.save()
	UITheme.sfx(&"back")
	show_page(&"root")


func _process(delta: float) -> void:
	if _anim < 1.0:
		_anim = minf(1.0, _anim + delta * 6.0)
		_holder.modulate.a = _anim
		_holder.position.x = (1.0 - _anim) * 40.0
	_title.queue_redraw()


func _draw_title() -> void:
	var small := _page != &"root"
	var x := 120.0
	var y := 60.0 if small else 150.0
	var fs := 64 if small else UITheme.FS_TITLE
	var f := UITheme.title_font()
	var w := f.get_string_size("HONORMEN", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var base := Vector2(x, y + f.get_ascent(fs))
	_title.draw_string_outline(f, base + Vector2(0, 4), "HONORMEN", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 14, Color(0, 0, 0, 0.6))
	_title.draw_string(f, base, "HONORMEN", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, UITheme.GOLD_BRIGHT)
	_title.draw_string(f, base + Vector2(0, 3), "HONORMEN", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(UITheme.GOLD, 0.55))
	if small:
		return
	var ly := y + f.get_height(fs) + 8
	UIDraw.filigree(_title, Vector2(x + w * 0.5, ly), w * 0.96)
	UITheme.text(_title, Vector2(x, ly + 18), "Squads  ·  Supply lines  ·  Siegecraft", UITheme.FS_LARGE, UITheme.PARCHMENT,
		HORIZONTAL_ALIGNMENT_CENTER, w, false, 6)


func show_page(page: StringName) -> void:
	for c in _holder.get_children():
		_holder.remove_child(c)
		c.queue_free()
	_rows.clear()
	_roster = null
	_howto = null
	_page = page
	_anim = 0.0
	var prompts := [{action = &"ui_accept", label = "Select"}, {action = &"ui_cancel", label = "Back"}]
	match page:
		&"skirmish":
			_build_skirmish()
			prompts = [{action = &"ui_adjust", glyph = &"dpad" if UITheme.is_gamepad() else &"", label = "Change"},
				{action = &"ui_accept", label = "Select"}, {action = &"ui_cancel", label = "Back"}]
		&"howto":
			_build_howto()
			prompts = [{glyph = &"l1" if UITheme.is_gamepad() else &"key:PgUp", label = "Previous"},
				{glyph = &"r1" if UITheme.is_gamepad() else &"key:PgDn", label = "Next"}, {action = &"ui_cancel", label = "Back"}]
		&"settings":
			_build_settings()
			prompts = [{action = &"ui_adjust", glyph = &"dpad" if UITheme.is_gamepad() else &"", label = "Adjust"},
				{action = &"ui_accept", label = "Toggle"}, {action = &"ui_cancel", label = "Back"}]
		_:
			_page = &"root"
			_build_root()
			prompts = [{action = &"ui_accept", label = "Select"}]
	_footer.set_prompts(prompts)


func _panel(pos: Vector2) -> VBoxContainer:
	var p := PanelContainer.new()
	p.position = pos
	_holder.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override(&"separation", 12)
	p.add_child(v)
	return v


func _heading(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = &"Heading"
	parent.add_child(l)
	parent.add_child(HSeparator.new())
	return l


func _build_root() -> void:
	var v := VBoxContainer.new()
	v.position = Vector2(120, 470)
	v.add_theme_constant_override(&"separation", 16)
	_holder.add_child(v)
	var entries := [
		["Skirmish", &"stance_aggr", func() -> void: _goto(&"skirmish", 0)],
		["How to Play", &"info", func() -> void: _goto(&"howto", 1)],
		["Settings", &"anvil", func() -> void: _goto(&"settings", 2)],
		["Quit", &"back", func() -> void: get_tree().quit()],
	]
	var i := 0
	for e in entries:
		var b := UIButton.new(e[0], e[1])
		b.custom_minimum_size = Vector2(480, 76)
		b.pressed.connect(e[2])
		v.add_child(b)
		if i == _root_focus:
			UIButton.focus_quietly(b)
		i += 1


func _goto(page: StringName, from_index: int) -> void:
	_root_focus = from_index
	show_page(page)


# --- skirmish setup -------------------------------------------------------
func _build_skirmish() -> void:
	var v := _panel(Vector2(120, 150))
	_heading(v, "Skirmish")
	for e in OPTION_SCHEMA:
		var row := UIOptionRow.from_schema(e, options[e.key])
		row.custom_minimum_size = Vector2(860, 58)
		row.changed.connect(_on_option_changed)
		v.add_child(row)
		_rows[e.key] = row
	var h := HBoxContainer.new()
	h.add_theme_constant_override(&"separation", 18)
	v.add_child(h)
	var start := UIButton.new("Begin battle", &"stance_aggr")
	start.custom_minimum_size = Vector2(340, 72)
	start.pressed.connect(start_skirmish)
	h.add_child(start)
	var reroll := UIButton.new("Reroll seed")
	reroll.pressed.connect(reroll_seed)
	h.add_child(reroll)
	var bk := UIButton.new("Back", &"back")
	bk.pressed.connect(back)
	h.add_child(bk)
	_roster = Control.new()
	_roster.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_roster.position = Vector2(1070, 150)
	_roster.size = Vector2(560, 700)
	_roster.draw.connect(_draw_roster)
	_holder.add_child(_roster)
	_sync_rows()
	UIButton.focus_quietly(start)


func _on_option_changed(key: String, value) -> void:
	options[key] = value
	_sync_rows()


func _sync_rows() -> void:
	if _rows.has("seed"):
		_rows["seed"].enabled = options.seed_mode == &"fixed"
	if _roster:
		_roster.queue_redraw()


func _draw_roster() -> void:
	var r := _roster
	UIDraw.panel(r, Rect2(Vector2.ZERO, r.size), &"panel")
	UITheme.text(r, Vector2(26, 18), "The Houses", UITheme.FS_LARGE, UITheme.GOLD, HORIZONTAL_ALIGNMENT_LEFT, -1, true)
	r.draw_line(Vector2(24, 64), Vector2(r.size.x - 24, 64), Color(UITheme.GOLD_DIM, 0.8), 2.0)
	var y := 84.0
	for i in clampi(int(options.opponents), 1, 3) + 1:
		UIDraw.heraldry(r, Rect2(30, y, 64, 78), i)
		UITheme.text(r, Vector2(116, y + 8), Game.TEAM_NAMES[i], UITheme.FS_BODY, Game.TEAM_COLORS[i].lerp(Color.WHITE, 0.35),
			HORIZONTAL_ALIGNMENT_LEFT, -1, true)
		var who := "You" if i == 0 else "Rival lord  ·  %s" % String(options.difficulty).capitalize()
		UITheme.text(r, Vector2(116, y + 42), who, UITheme.FS_SMALL, UITheme.PARCHMENT_DIM)
		y += 98
	y = 490.0
	r.draw_line(Vector2(24, y - 12), Vector2(r.size.x - 24, y - 12), Color(UITheme.GOLD_DIM, 0.8), 2.0)
	y += UIDraw.paragraph(r, Vector2(26, y), MODE_DESC.get(options.mode, ""), r.size.x - 52, UITheme.FS_BODY, UITheme.PARCHMENT) + 12
	var start: Dictionary = Game.START_RESOURCES.get(options.start_resources, {})
	UITheme.text(r, Vector2(26, y), "Starting stores", UITheme.FS_TINY, UITheme.PARCHMENT_DIM)
	UIDraw.cost(r, Vector2(26, y + 28), start, null, UITheme.FS_SMALL)
	var seed_text := "Seed: random" if options.seed_mode != &"fixed" else "Seed: %d" % int(options.seed)
	UITheme.text(r, Vector2(26, y + 70), "%s map  ·  %s" % [String(options.map_size).capitalize(), seed_text], UITheme.FS_SMALL,
		UITheme.PARCHMENT_DIM)


# --- how to play ----------------------------------------------------------
func _build_howto() -> void:
	var v := _panel(Vector2(120, 150))
	_howto_title = _heading(v, "")
	_howto = HowToPlay.new()
	v.add_child(_howto)
	_howto_ref = UIControlsRef.new()
	v.add_child(_howto_ref)
	var h := HBoxContainer.new()
	h.add_theme_constant_override(&"separation", 18)
	v.add_child(h)
	var prev := UIButton.new("Previous")
	prev.pressed.connect(func() -> void: flip_howto(-1))
	h.add_child(prev)
	var next := UIButton.new("Next")
	next.pressed.connect(func() -> void: flip_howto(1))
	h.add_child(next)
	var bk := UIButton.new("Back", &"back")
	bk.pressed.connect(back)
	h.add_child(bk)
	flip_howto(0)
	UIButton.focus_quietly(next)


func get_howto_index() -> int:
	return _howto_index


func flip_howto(dir: int) -> void:
	var n: int = HowToPlay.PAGES.size()
	_howto_index = posmod(_howto_index + dir, n)
	if _howto == null:
		return
	if dir != 0:
		UITheme.sfx(&"move")
	_howto_title.text = "How to Play  ·  %s   (%d / %d)" % [HowToPlay.PAGES[_howto_index].title, _howto_index + 1, n]
	_howto.visible = _howto_index != 0
	_howto_ref.visible = _howto_index == 0
	_howto.page = maxi(_howto_index, 1)


# --- settings -------------------------------------------------------------
func _build_settings() -> void:
	var v := _panel(Vector2(120, 150))
	var s := UISettingsPanel.new()
	s.name = "Settings"
	v.add_child(s)
	s.build()
	s.closed.connect(func() -> void:
		UITheme.sfx(&"back")
		show_page(&"root"))
	s.focus_first()
