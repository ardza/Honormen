extends CanvasLayer
## Graphics test panel (F1). Lets a player switch individual rendering features off while the
## game runs, to find which one a GPU driver mishandles. Works while paused.

const BUILD := "build 4"
const ITEMS := [
	[KEY_F2, "Glow"], [KEY_F3, "Ambient occlusion"], [KEY_F4, "Colour grading"],
	[KEY_F5, "Shadows"], [KEY_F6, "Distance haze"], [KEY_F7, "Anti-aliasing"],
	[KEY_F8, "Filmic tone mapping"], [KEY_F9, "Sky and environment"], [KEY_F10, "Lighting"],
	[KEY_F11, "Fog-of-war shading"],
]

var _off := {}
var _label: Label
var _saved_env: Environment = null


func _ready() -> void:
	layer = 120
	process_mode = Node.PROCESS_MODE_ALWAYS
	var panel := PanelContainer.new()
	panel.position = Vector2(40, 90)
	panel.visible = false
	add_child(panel)
	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 22)
	panel.add_child(_label)
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_title("Honormen %s - %s - %s" % [BUILD, _renderer(), RenderingServer.get_video_adapter_name()])
	if OS.get_cmdline_user_args().has("--gfx-test"):
		for it in ITEMS:
			_off[it[1]] = true
		panel.visible = true
	_refresh()


func _renderer() -> String:
	return "%s / %s" % [RenderingServer.get_current_rendering_method(), RenderingServer.get_current_rendering_driver_name()]


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	var panel: Control = _label.get_parent()
	if k.keycode == KEY_F1:
		panel.visible = not panel.visible
		return
	for it in ITEMS:
		if k.keycode == it[0]:
			_off[it[1]] = not _off.get(it[1], false)
			panel.visible = true
			apply()
			return


## Re-applies the current switches (call after a match builds a new world).
func apply() -> void:
	if _off.is_empty():
		return
	var vp := get_viewport()
	vp.msaa_3d = Viewport.MSAA_DISABLED if _is_off("Anti-aliasing") else Viewport.MSAA_2X
	vp.debug_draw = Viewport.DEBUG_DRAW_UNSHADED if _is_off("Lighting") else Viewport.DEBUG_DRAW_DISABLED
	if Game.world != null and is_instance_valid(Game.world) and Game.world.has_method("set_fog_shading"):
		Game.world.set_fog_shading(not _is_off("Fog-of-war shading"))
	for n in get_tree().root.find_children("*", "DirectionalLight3D", true, false):
		n.shadow_enabled = not _is_off("Shadows")
	for n in get_tree().root.find_children("*", "WorldEnvironment", true, false):
		var we := n as WorldEnvironment
		if we.environment != null:
			_saved_env = we.environment
		var env := _saved_env
		if env == null:
			continue
		env.glow_enabled = not _is_off("Glow")
		env.ssao_enabled = not _is_off("Ambient occlusion")
		env.adjustment_enabled = not _is_off("Colour grading")
		env.fog_enabled = not _is_off("Distance haze")
		env.tonemap_mode = Environment.TONE_MAPPER_LINEAR if _is_off("Filmic tone mapping") else Environment.TONE_MAPPER_FILMIC
		we.environment = null if _is_off("Sky and environment") else env
	_refresh()


func _is_off(item: String) -> bool:
	return _off.get(item, false)


func _refresh() -> void:
	var t := "GRAPHICS TEST  (F1 hides this)\n%s\n%s\n" % [_renderer(), RenderingServer.get_video_adapter_name()]
	for it in ITEMS:
		t += "\n%s   %s:  %s" % [OS.get_keycode_string(it[0]), it[1], "OFF" if _is_off(it[1]) else "on"]
	_label.text = t
