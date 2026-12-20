extends Node
## UI showcase / debug scene. Drives every UI widget with fake data so the look
## can be reviewed without the other subsystems (which may be stubs).
##
##   godot res://src/ui/ui_showcase.tscn -- --page=hud_squad
##   xvfb-run -a -s "-screen 0 1920x1080x24" godot --fixed-fps 30 --resolution 1920x1080 \
##       res://src/ui/ui_showcase.tscn -- --page=radial --frames=40 --screenshot=/abs/out.png
##
## Args: --page=NAME  --device=gamepad|kbm  --scale=F  --colorblind  --frames=N  --screenshot=PATH
## Interactive: F1 / F2 = previous / next page, F3 = toggle device glyphs.

const PAGES: Array[String] = ["icons", "glyphs", "controls", "settings", "hud_squad", "hud_multi", "hud_group",
	"hud_building", "hud_resource", "radial", "radial12", "radial2", "tactical", "pause", "pause_controls",
	"pause_settings", "end_win", "end_loss", "menu", "skirmish", "howto", "howto2", "menu_settings"]
const MatchScript := preload("res://src/core/match.gd")

## Plausible bindings so glyph prompts look real while InputHub is a stub.
const FAKE_GLYPHS := {
	&"cam_up": {gamepad = &"lstick", kbm = &"key:W"}, &"cam_left": {gamepad = &"lstick", kbm = &"key:A"},
	&"cam_down": {gamepad = &"lstick", kbm = &"key:S"}, &"cam_right": {gamepad = &"lstick", kbm = &"key:D"},
	&"cam_rotate_left": {gamepad = &"rstick_h", kbm = &"key:Q"}, &"cam_rotate_right": {gamepad = &"rstick_h", kbm = &"key:E"},
	&"cam_zoom_in": {gamepad = &"rstick_v", kbm = &"mouse_wheel"}, &"cam_zoom_out": {gamepad = &"rstick_v", kbm = &"mouse_wheel"},
	&"select": {gamepad = &"cross", kbm = &"mouse_left"}, &"cancel": {gamepad = &"circle", kbm = &"key:Esc"},
	&"command": {gamepad = &"square", kbm = &"mouse_right"}, &"attack_move": {gamepad = &"triangle", kbm = &"key:F"},
	&"modifier": {gamepad = &"l2", kbm = &"key:Shift"}, &"select_army": {gamepad = &"l3", kbm = &"key:Ctrl"},
	&"radial_command": {gamepad = &"r1", kbm = &"key:Tab"}, &"radial_build": {gamepad = &"l1", kbm = &"key:B"},
	&"group_1": {gamepad = &"dpad_left", kbm = &"key:1"}, &"group_2": {gamepad = &"dpad_up", kbm = &"key:2"},
	&"group_3": {gamepad = &"dpad_right", kbm = &"key:3"}, &"jump_to_alert": {gamepad = &"dpad_down", kbm = &"key:Space"},
	&"go_home": {gamepad = &"r3", kbm = &"key:H"}, &"next_idle_worker": {gamepad = &"create", kbm = &"key:."},
	&"tactical_map": {gamepad = &"touchpad", kbm = &"key:M"}, &"pause": {gamepad = &"options", kbm = &"key:Esc"},
	&"rotate_left": {gamepad = &"l1", kbm = &"key:Q"}, &"rotate_right": {gamepad = &"r1", kbm = &"key:E"},
	&"stop": {gamepad = &"r2", kbm = &"key:X"},
	&"ui_accept": {gamepad = &"cross", kbm = &"key:Enter"}, &"ui_cancel": {gamepad = &"circle", kbm = &"key:Esc"},
}


class FakeWorld extends World:
	var _tex: ImageTexture
	var _fog_tex: ImageTexture

	func build_textures() -> void:
		var n := FastNoiseLite.new()
		n.seed = 7
		n.frequency = 0.02
		var img := Image.create(128, 128, false, Image.FORMAT_RGB8)
		var fog := Image.create(128, 128, false, Image.FORMAT_R8)
		for y in 128:
			for x in 128:
				var v := n.get_noise_2d(x, y)
				var c := Color("4a5c33").lerp(Color("6b7a45"), v * 0.5 + 0.5)
				if v < -0.32:
					c = Color("3b6a8a")
				elif v > 0.34:
					c = Color("2f4426")
				elif absf(n.get_noise_2d(x * 2.0 + 90, y * 2.0)) < 0.03:
					c = Color("a08a5c")
				img.set_pixel(x, y, c)
				var d := Vector2(x, y).distance_to(Vector2(24, 24))
				var d2 := Vector2(x, y).distance_to(Vector2(70, 60))
				fog.set_pixel(x, y, Color(1.0 if (d < 34 or d2 < 14) else (0.5 if d < 70 else 0.0), 0, 0))
		_tex = ImageTexture.create_from_image(img)
		_fog_tex = ImageTexture.create_from_image(fog)

	func get_minimap_texture() -> Texture2D:
		return _tex

	func get_fog_texture(_team: int) -> Texture2D:
		return _fog_tex

	func is_explored(_team: int, pos: Vector3) -> bool:
		return Vector2(pos.x, pos.z).distance_to(Vector2(48, 48)) < 140.0


class FakeEconomy extends Economy:
	var idle: Array = []

	func get_idle_workers(_team: int) -> Array:
		return idle

	func get_supply_sources(team: int) -> Array:
		var out := []
		for b in get_buildings(team):
			if b.def.get("supply_radius", 0.0) > 0.0:
				out.append(b)
		return out


class FakeBuilding extends Building:
	var fake_queue: Array = []
	var fake_burning := false
	var fake_garrison: Array = []
	var fake_workers := 0

	func get_queue() -> Array:
		return fake_queue

	func is_burning() -> bool:
		return fake_burning

	func get_garrison() -> Array:
		return fake_garrison

	func get_worker_count() -> int:
		return fake_workers


class FakePlayer extends PlayerController:
	var cursor := Vector2(1180, 520)
	var placement: Dictionary = {}
	var focus := Vector3(40, 0, 40)

	func get_cursor_screen() -> Vector2:
		return cursor

	func focus_on(pos: Vector3) -> void:
		focus = pos

	func get_view_corners() -> PackedVector3Array:
		return PackedVector3Array([focus + Vector3(-30, 0, -22), focus + Vector3(30, 0, -22), focus + Vector3(22, 0, 16),
			focus + Vector3(-22, 0, 16)])

	func get_placement_state() -> Dictionary:
		return placement

var _page := "icons"
var _frames := -1
var _shot := ""
var _root: Node = null
var _match: Node = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	UITheme.glyph_override = FAKE_GLYPHS
	UITheme.device_override = &"gamepad"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--page="):
			_page = a.trim_prefix("--page=")
		elif a.begins_with("--device="):
			UITheme.device_override = StringName(a.trim_prefix("--device="))
		elif a.begins_with("--scale="):
			InputHub.set_setting("ui_scale", float(a.trim_prefix("--scale=")))
		elif a == "--colorblind":
			InputHub.set_setting("colorblind", true)
		elif a.begins_with("--frames="):
			_frames = int(a.trim_prefix("--frames="))
		elif a.begins_with("--screenshot="):
			_shot = a.trim_prefix("--screenshot=")
	UITheme.apply_settings(get_tree())
	show_page(_page)


func _exit_tree() -> void:
	UITheme.glyph_override = {}
	UITheme.device_override = &""


func _process(_delta: float) -> void:
	if _frames < 0:
		return
	_frames -= 1
	if _frames == 0:
		if _shot != "" and not Game.headless:
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png(_shot)
		get_tree().quit(0)


func _unhandled_key_input(event: InputEvent) -> void:
	if not event.is_pressed() or event.is_echo():
		return
	var k: int = event.keycode
	if k == KEY_F1 or k == KEY_F2:
		var i := PAGES.find(_page)
		show_page(PAGES[posmod(i + (1 if k == KEY_F2 else -1), PAGES.size())])
	elif k == KEY_F3:
		UITheme.device_override = &"kbm" if UITheme.device_override == &"gamepad" else &"gamepad"
		Events.input_device_changed.emit(UITheme.device_override)


func show_page(page: String) -> void:
	_page = page
	if _root:
		_root.queue_free()
		_root = null
	if _match:
		_match.queue_free()
		_match = null
		Game.clear_match()
	_root = Node.new()
	_root.name = "Page"
	add_child(_root)
	if has_method("_page_" + page):
		call("_page_" + page)
	else:
		push_warning("unknown showcase page: " + page)


func _canvas(bg: Color = UITheme.INK) -> Control:
	var layer := CanvasLayer.new()
	_root.add_child(layer)
	var c := Control.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.theme = UITheme.theme()
	layer.add_child(c)
	var r := ColorRect.new()
	r.color = bg
	r.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.add_child(r)
	return c


# --- pages: primitives ------------------------------------------------------
func _page_icons() -> void:
	var c := _canvas(UITheme.OAK_DARK)
	var grid := GridContainer.new()
	grid.columns = 12
	grid.position = Vector2(40, 30)
	grid.add_theme_constant_override(&"h_separation", 26)
	grid.add_theme_constant_override(&"v_separation", 14)
	c.add_child(grid)
	var ids: Array = GameIcon.IDS.duplicate()
	ids.append(&"zebra_unknown")
	for id in ids:
		var v := VBoxContainer.new()
		v.add_theme_constant_override(&"separation", 2)
		var h := HBoxContainer.new()
		h.alignment = BoxContainer.ALIGNMENT_CENTER
		h.add_child(GameIcon.new(id, 72, UITheme.PARCHMENT))
		var small := GameIcon.new(id, 30, UITheme.PARCHMENT)
		small.backing = Game.TEAM_COLORS[ids.find(id) % 4]
		small.size_flags_vertical = Control.SIZE_SHRINK_END
		h.add_child(small)
		v.add_child(h)
		var l := Label.new()
		l.text = String(id)
		l.theme_type_variation = &"Tiny"
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		v.add_child(l)
		grid.add_child(v)


func _page_glyphs() -> void:
	var c := _canvas(UITheme.OAK_DARK)
	var v := VBoxContainer.new()
	v.position = Vector2(40, 30)
	v.add_theme_constant_override(&"separation", 22)
	c.add_child(v)
	var keys: Array[StringName] = [&"key:Q", &"key:W", &"key:1", &"key:Space", &"key:Shift", &"key:Ctrl", &"key:Esc",
		&"key:Tab", &"key:Enter", &"key:F5", &"key:.", &"weird_unknown", &"key:Arrows"]
	for set_ in [[GlyphIcon.PAD_IDS, 64.0, false], [GlyphIcon.KBM_IDS + keys, 64.0, false],
			[GlyphIcon.PAD_IDS, 40.0, false], [GlyphIcon.KBM_IDS + keys, 40.0, false],
			[GlyphIcon.PAD_IDS.slice(0, 12), 48.0, true], [GlyphIcon.KBM_IDS + keys.slice(0, 6), 48.0, true],
			[GlyphIcon.PAD_IDS, 28.0, false]]:
		var h := HBoxContainer.new()
		h.add_theme_constant_override(&"separation", 14)
		for id in set_[0]:
			var g := GlyphIcon.new(id, set_[1], set_[2])
			h.add_child(g)
		v.add_child(h)
	var mono := HBoxContainer.new()
	for id in [&"cross", &"circle", &"square", &"triangle"]:
		var g := GlyphIcon.new(id, 56.0)
		g.mono = true
		mono.add_child(g)
	v.add_child(mono)
	var bar := UIPromptBar.new(false)
	bar.align_right = false
	bar.set_prompts([{action = &"ui_accept", label = "Select"}, {action = &"ui_cancel", label = "Back"},
		{action = &"command", label = "Raze", hold = true}, {action = &"ui_nav", label = "Navigate"}])
	v.add_child(bar)


func _page_controls() -> void:
	var c := _canvas(UITheme.OAK_DARK)
	var ref := UIControlsRef.new()
	ref.position = Vector2(200, 120)
	ref.size = ref.custom_minimum_size
	c.add_child(ref)


func _page_settings() -> void:
	var c := _canvas(UITheme.OAK_DARK)
	var p := PanelContainer.new()
	p.position = Vector2(460, 60)
	c.add_child(p)
	var s := UISettingsPanel.new()
	p.add_child(s)
	s.build()
	s.focus_first()


# --- pages: HUD -------------------------------------------------------------
var _hud = null
var _fp: FakePlayer = null
var _squads: Array = []
var _enemy: Array = []


func _squad(id: StringName, team: int, offset: Vector3, mods: Dictionary = {}):
	var s = Game.units.spawn_squad(id, team, Vector3(40, 0, 40) + offset)
	for k in mods:
		s.set(k, mods[k])
	return s


func _building(id: StringName, team: int, offset: Vector3, prebuilt: bool = true) -> FakeBuilding:
	var b := FakeBuilding.new()
	Game.economy.add_child(b)
	b.setup(id, team, Vector3(40, 0, 40) + offset, 0, prebuilt)
	return b


func _start_hud() -> void:
	var cfg := Game.default_config()
	cfg.map_seed = 5
	cfg.teams = [{id = 0, is_ai = false}, {id = 1, is_ai = true}, {id = 2, is_ai = true}]
	_match = MatchScript.new()
	add_child(_match)
	_match.start(cfg)
	var fw := FakeWorld.new()
	_match.add_child(fw)
	fw.setup(cfg)
	fw.map_data.resource_sites = Game.world.map_data.resource_sites
	fw.build_textures()
	Game.world = fw
	var fe := FakeEconomy.new()
	_match.add_child(fe)
	Game.economy = fe
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(600, 600)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("5d7040")
	pm.material = mat
	ground.mesh = pm
	ground.position = Vector3(128, -0.05, 128)
	_match.add_child(ground)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	_match.add_child(sun)
	_fp = FakePlayer.new()
	_match.add_child(_fp)
	_fp.setup(0)
	Game.player = _fp
	_hud = Game.hud
	_hud.setup(_fp)
	var ts := Game.team(0)
	ts.resources = {&"food": 1240.0, &"wood": 86.0, &"stone": 412.0, &"iron": 35.0, &"gold": 12850.0}
	ts.pop = 46
	ts.pop_cap = 58
	for i in 3:
		fe.idle.append(i)
	Events.resources_changed.emit(0)
	for kind in [[&"gold", Vector3(30, 0, -14)], [&"stone", Vector3(-26, 0, 18)], [&"berries", Vector3(60, 0, 50)]]:
		var n := ResourceNode.new()
		fe.add_child(n)
		n.setup(kind[0], Vector3(40, 0, 40) + kind[1])
	_squads = [
		_squad(&"archers", 0, Vector3(-6, 0, 4), {veterancy = 2, morale = 28.0, ammo = 4, supply = 0.22}),
		_squad(&"men_at_arms", 0, Vector3(4, 0, 6), {veterancy = 1, morale = 82.0, formation = &"shield_wall", stance = &"hold"}),
		_squad(&"levy_spearmen", 0, Vector3(12, 0, 2), {morale = 12.0, is_routing = true, formation = &"spear_wall"}),
		_squad(&"knights", 0, Vector3(-14, 0, 10), {veterancy = 3, formation = &"wedge", stance = &"aggressive"}),
		_squad(&"crossbowmen", 0, Vector3(-2, 0, 14), {}),
		_squad(&"hobelars", 0, Vector3(18, 0, 12), {}),
		_squad(&"lord", 0, Vector3(6, 0, -4), {veterancy = 3}),
		_squad(&"mangonel", 0, Vector3(-16, 0, -2), {supply = 0.0}),
		_squad(&"levy_spearmen", 0, Vector3(22, 0, 4), {}),
		_squad(&"archers", 0, Vector3(-10, 0, 18), {}),
	]
	_squads[0].order(&"attack_move", {pos = Vector3(60, 0, 60)})
	_enemy = [_squad(&"knights", 1, Vector3(14, 0, -10), {veterancy = 1}), _squad(&"archers", 1, Vector3(22, 0, -14), {}),
		_squad(&"men_at_arms", 2, Vector3(150, 0, 20), {})]
	var site := _building(&"barracks", 0, Vector3(-22, 0, -8), false)
	site.build_progress = 0.42
	var burn := _building(&"house", 0, Vector3(26, 0, -4))
	burn.hp = burn.max_hp * 0.4
	burn.fake_burning = true
	var depot := _building(&"supply_depot", 0, Vector3(56, 0, 40))
	depot.supply_stock = 0.0
	Game.economy.get_keep(0).supply_stock = 720.0
	_building(&"watchtower", 1, Vector3(60, 0, -30))
	Events.prompts_changed.emit([{action = &"select", label = "Select"}, {action = &"command", label = "Move / Attack"},
		{action = &"attack_move", label = "Attack-move"}, {action = &"radial_command", label = "Orders"},
		{action = &"radial_build", label = "Build"}, {action = &"stop", label = "Disband", hold = true}])
	Events.alert.emit(&"building_complete", "Farmstead completed", Vector3(30, 0, 30))
	Events.alert.emit(&"research_done", "Bodkin Points researched", Vector3.ZERO)
	Events.alert.emit(&"supply_low", "Longbowmen are running out of supplies", Vector3(34, 0, 44))
	Events.entity_attacked.emit(_squads[1], _enemy[0])
	Game.match_time = 754.0


func _page_hud_squad() -> void:
	_start_hud()
	Events.selection_changed.emit([_squads[0]])
	Events.hover_changed.emit(_enemy[0])


func _page_hud_multi() -> void:
	_start_hud()
	Events.selection_changed.emit([_squads[0], _squads[1], _squads[2], _squads[3]])
	Events.alert.emit(&"not_enough", "Not enough Wood", Vector3.ZERO)
	Events.hover_changed.emit(_squads[4])


func _page_hud_group() -> void:
	_start_hud()
	Events.selection_changed.emit(_squads)
	InputHub.set_setting("show_fps", true)
	Events.alert.emit(&"pop_cap", "Build more cottages", Vector3.ZERO)


func _page_hud_building() -> void:
	_start_hud()
	var b := _building(&"barracks", 0, Vector3(-4, 0, -12))
	b.hp = b.max_hp * 0.63
	b.fake_queue = [{id = &"men_at_arms", kind = &"train", progress = 0.64}, {id = &"levy_spearmen", kind = &"train", progress = 0.0},
		{id = &"drill", kind = &"research", progress = 0.0}, {id = &"levy_spearmen", kind = &"train", progress = 0.0}]
	Events.selection_changed.emit([b])
	Events.hover_changed.emit(Game.economy.get_resource_nodes()[0])


func _page_hud_keep() -> void:
	_start_hud()
	Events.selection_changed.emit([Game.economy.get_keep(0)])


func _page_hud_resource() -> void:
	_start_hud()
	var n = Game.economy.get_resource_nodes()[0]
	n.amount = 870.0
	Events.selection_changed.emit([n])
	_fp.mode = &"placing"
	_fp.placement = {def_id = &"stable", ok = false, reason = "Needs a Barracks first"}
	Events.placement_started.emit(&"stable")
	Events.prompts_changed.emit([{action = &"select", label = "Place"}, {action = &"cancel", label = "Cancel"}])


func _radial_items(n: int) -> Array:
	var items := []
	var ids: Array = Defs.build_menu[&"military"] + Defs.build_menu[&"economy"]
	for i in n:
		var d: Dictionary = Defs.building(ids[i % ids.size()])
		items.append({id = ids[i % ids.size()], name = d.name, desc = d.desc, icon = d.icon, cost = d.cost,
			enabled = i % 5 != 3, reason = "Requires a Blacksmith" if i % 5 == 3 else ""})
	return items


func _page_radial() -> void:
	_start_hud()
	Events.radial_opened.emit(&"build", "Build: Military", _radial_items(7))
	Events.radial_highlighted.emit(2)


func _page_radial12() -> void:
	_start_hud()
	Events.radial_opened.emit(&"build", "Build", _radial_items(12))
	Events.radial_highlighted.emit(3)


func _page_radial2() -> void:
	_start_hud()
	Events.radial_opened.emit(&"gate", "Gate", [{id = &"open", name = "Open", desc = "", icon = &"gate", cost = {}, enabled = true, reason = ""},
		{id = &"raze", name = "Raze", desc = "Tear it down.", icon = &"demolish", cost = {}, enabled = true, reason = ""}])


func _page_tactical() -> void:
	_start_hud()
	_hud.open_tactical_map()


func _page_pause() -> void:
	_start_hud()
	_hud.open_pause()


func _page_pause_controls() -> void:
	_start_hud()
	_hud.open_pause()
	_hud.pause_menu.show_page(&"controls")


func _page_pause_settings() -> void:
	_start_hud()
	_hud.open_pause()
	_hud.pause_menu.show_page(&"settings")


func _end(winner: int) -> void:
	_start_hud()
	var i := 0
	for t in Game.teams:
		t.stats = {kills = 212 - i * 60, losses = 96 + i * 44, gathered = 18450.0 - i * 5000, buildings_built = 34 - i * 9,
			buildings_lost = 3 + i * 6, buildings_razed = 17 - i * 7, squads_trained = 41 - i * 11}
		i += 1
	Game.end_match(winner, "The keep of House Varkoth has fallen." if winner == 0 else "Your keep has fallen.")


func _page_end_win() -> void:
	_end(0)


func _page_end_loss() -> void:
	_end(1)


# --- pages: menus -----------------------------------------------------------
func _menu() -> Control:
	var m: Control = load("res://src/ui/main_menu.gd").new()
	_root.add_child(m)
	return m


func _page_menu() -> void:
	_menu()


func _page_skirmish() -> void:
	var m := _menu()
	m.set_option("opponents", 3)
	m.show_page(&"skirmish")


func _page_howto() -> void:
	_menu().show_page(&"howto")


func _page_howto2() -> void:
	var m := _menu()
	m.show_page(&"howto")
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--index="):
			m.flip_howto(int(a.trim_prefix("--index=")) - m.get_howto_index())
			return
	m.flip_howto(3)


func _page_menu_settings() -> void:
	_menu().show_page(&"settings")
