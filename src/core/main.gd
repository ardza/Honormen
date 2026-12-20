extends Node
## Root scene. Switches between the main menu and a running Match.
##
## Command-line user args (after `--`):
##   --autostart          skip the menu, start a default skirmish
##   --ai-vs-ai           both teams AI controlled (soak test)
##   --seed=N             map seed
##   --frames=N           quit after N process frames (exit code 0)
##   --screenshot=PATH    save a PNG just before quitting (needs a display)

const MatchScript := preload("res://src/core/match.gd")

var _menu: Node = null
var _match: Node = null
var _frames_left: int = -1
var _screenshot_path: String = ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Events.start_match_requested.connect(_start_match)
	Events.quit_to_menu_requested.connect(_show_menu)
	var args := OS.get_cmdline_user_args()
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


func _clear_match() -> void:
	if _match:
		_match.queue_free()
		_match = null
	Game.clear_match()
