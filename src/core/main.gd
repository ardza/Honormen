extends Node
## Root scene. Switches between the main menu and a running Match.
##
## Command-line user args (after `--`):
##   --autostart          skip the menu, start a default skirmish
##   --ai-vs-ai           both teams AI controlled (soak test)
##   --seed=N             map seed
##   --frames=N           quit after N process frames (exit code 0)
##   --screenshot=PATH    save a PNG just before quitting (needs a display)
##   --warp               skip rendering until the last 10 frames (fast-forward for screenshots)
##   --focus=battle|home|enemy|army|holding|shrine   aim the camera before the screenshot
##   --zoom=N             camera zoom (metres) for the screenshot
##   --report=N           print a state summary every N frames (and at the end)
##   --demo=build|orders  open a radial menu for the screenshot
##   --nofog              disable fog of war

const MatchScript := preload("res://src/core/match.gd")

var _menu: Node = null
var _match: Node = null
var _frames_left: int = -1
var _screenshot_path: String = ""
var _warp: bool = false
var _demo: String = ""
var _report: int = 0
var _shot_size: Vector2i = Vector2i.ZERO
var _force_pad: bool = false
var _focus: String = ""
var _zoom: float = 0.0
var _gfx_debug: Node = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Events.start_match_requested.connect(_start_match)
	Events.quit_to_menu_requested.connect(_show_menu)
	_gfx_debug = preload("res://src/core/gfx_debug.gd").new()
	add_child(_gfx_debug)
	var args := OS.get_cmdline_user_args()
	if args.has("--safe-gfx"):
		get_viewport().msaa_3d = Viewport.MSAA_DISABLED
	var cfg := Game.default_config()
	var autostart := false
	for a in args:
		if a == "--autostart":
			autostart = true
		elif a == "--ai-vs-ai":
			autostart = true
			for t in cfg.teams:
				t.is_ai = true
		elif a.begins_with("--seed="):
			cfg.map_seed = int(a.trim_prefix("--seed="))
		elif a.begins_with("--frames="):
			_frames_left = int(a.trim_prefix("--frames="))
		elif a == "--warp":
			_warp = true
		elif a.begins_with("--shot-size="):
			var wh := a.trim_prefix("--shot-size=").split("x")
			_shot_size = Vector2i(int(wh[0]), int(wh[1]))
		elif a.begins_with("--report="):
			_report = int(a.trim_prefix("--report="))
		elif a.begins_with("--demo="):
			_demo = a.trim_prefix("--demo=")
		elif a == "--pad":
			_force_pad = true
		elif a == "--nofog":
			cfg.fog = false
		elif a.begins_with("--focus="):
			_focus = a.trim_prefix("--focus=")
		elif a.begins_with("--zoom="):
			_zoom = float(a.trim_prefix("--zoom="))
		elif a.begins_with("--screenshot="):
			_screenshot_path = a.trim_prefix("--screenshot=")
	if autostart:
		_start_match(cfg)
	else:
		_show_menu()


func _process(_delta: float) -> void:
	if _frames_left < 0:
		return
	_frames_left -= 1
	if _force_pad and InputHub.has_method("set_device") and not InputHub.is_gamepad():
		InputHub.set_device(&"gamepad")
	if _frames_left == 8 and _demo != "" and Game.player:
		match _demo:
			"build":
				Input.action_press(&"radial_build")
			"orders":
				Game.player.select_army(false)
				Input.action_press(&"radial_command")
	if _warp and not Game.headless:
		# Software renderers manage ~1 fps on the full scene; while fast-forwarding, draw nothing
		# in a tiny window, then restore the scene and size for the final frames.
		var fast := _frames_left > 10
		get_viewport().disable_3d = fast
		if Game.hud:
			Game.hud.visible = not fast
		if not fast and _shot_size != Vector2i.ZERO and get_window().size != _shot_size:
			get_window().size = _shot_size
	if _frames_left == 10:
		_aim_camera()
	if _frames_left == 0 or (_report > 0 and _frames_left % _report == 0):
		_print_report()
	if _frames_left == 0:
		if _screenshot_path != "" and not Game.headless:
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png(_screenshot_path)
		get_tree().quit(0)


func _show_menu() -> void:
	_clear_match()
	if _menu == null:
		_menu = load("res://src/ui/main_menu.gd").new()
		_menu.name = "MainMenu"
		add_child(_menu)


func _start_match(cfg: Dictionary) -> void:
	_clear_match()
	if _menu:
		_menu.queue_free()
		_menu = null
	_match = MatchScript.new()
	_match.name = "Match"
	add_child(_match)
	_match.start(cfg)
	_gfx_debug.apply.call_deferred()


func _clear_match() -> void:
	if _match:
		_match.queue_free()
		_match = null
	Game.clear_match()


func _aim_camera() -> void:
	if not Game.in_match or Game.player == null or not Game.player.has_method("snap_camera_to"):
		return
	var pos = null
	match _focus:
		"battle":
			for s in Game.units.get_squads():
				if s.is_in_combat():
					pos = s.get_center()
					break
		"army":
			var best := 0
			for s in Game.units.get_squads(Game.player_team):
				var n: int = Game.units.query_squads(s.get_center(), 25.0, Game.player_team).size()
				if s.def.get("category") != &"worker" and n > best:
					best = n
					pos = s.get_center()
		"enemy":
			var k = Game.economy.get_keep(1)
			if k:
				pos = k.get_center()
		"holding", "shrine":
			var director = Game.rules.get("director") if Game.rules != null else null
			if director != null:
				for p in director.get_points():
					if (_focus == "shrine" and p.kind == &"shrine") or (_focus == "holding" and p.home_of == Game.player_team):
						pos = p.get_center()
		"home":
			var k = Game.economy.get_keep(Game.player_team)
			if k:
				pos = k.get_center()
	if pos != null:
		Game.player.snap_camera_to(pos)
	if _zoom > 0.0 and Game.player.get("rig") != null:
		Game.player.rig.set_zoom(_zoom)


func _print_report() -> void:
	if not Game.in_match or Game.units == null:
		return
	print("--- t=%d s  winner=%d" % [int(Game.match_time), Game.winner])
	for t in Game.teams:
		var counts := {}
		var men := 0
		for s in Game.units.get_squads(t.id):
			counts[s.def_id] = int(counts.get(s.def_id, 0)) + 1
			men += s.get_soldier_count()
		var res := []
		for r in Defs.RESOURCES:
			res.append(int(t.get_res(r)))
		print("team %d pop %d/%d res %s buildings %d men %d squads %s techs %d stats %s" % [t.id, t.pop, t.pop_cap, str(res),
			Game.economy.get_buildings(t.id).size(), men, str(counts), t.techs.size(), str(t.stats)])
	if Game.rules != null and Game.rules.has_method("get_report") and Game.rules.get_report() != "":
		print(Game.rules.get_report())
	for ai in Game.ais:
		print(ai.get_debug_state())
