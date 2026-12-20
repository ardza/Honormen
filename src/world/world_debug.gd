extends Node3D
## Debug viewer for the World subsystem (not used by the game).
##   godot res://src/world/world_debug.tscn -- --seed=7 --size=medium --cam=x,y,z --look=x,y,z
##       --fog=0 --frames=60 --screenshot=/abs/path.png --burn=1

const WorldScript := preload("res://src/world/world.gd")

var _frames := 60
var _shot := ""
var _burn := false
var _world
var _minimap := ""


func _ready() -> void:
	var cfg := Game.default_config()
	cfg.map_seed = 7
	cfg.fog = false
	var cam_pos = null
	var look = null
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seed="):
			cfg.map_seed = int(a.trim_prefix("--seed="))
		elif a.begins_with("--size="):
			cfg.map_size = StringName(a.trim_prefix("--size="))
		elif a.begins_with("--fog="):
			cfg.fog = a.trim_prefix("--fog=") == "1"
		elif a.begins_with("--frames="):
			_frames = int(a.trim_prefix("--frames="))
		elif a.begins_with("--screenshot="):
			_shot = a.trim_prefix("--screenshot=")
		elif a.begins_with("--cam="):
			var p := a.trim_prefix("--cam=").split_floats(",")
			cam_pos = Vector3(p[0], p[1], p[2])
		elif a.begins_with("--look="):
			var p := a.trim_prefix("--look=").split_floats(",")
			look = Vector3(p[0], p[1], p[2])
		elif a.begins_with("--minimap="):
			_minimap = a.trim_prefix("--minimap=")
		elif a == "--burn=1":
			_burn = true
	_world = WorldScript.new()
	add_child(_world)
	_world.setup(cfg)
	print("generated in %d ms, trees=%d" % [_world.generation_msec, _world.get_tree_count()])
	if _minimap != "":
		_save_minimap()
	var cam := Camera3D.new()
	add_child(cam)
	var start: Vector3 = _world.map_data.start_positions[0]
	if look == null:
		look = start
	if cam_pos == null:
		cam_pos = look + Vector3(0, 40, 34)
	cam.fov = 50.0
	cam.far = 1500.0
	cam.look_at_from_position(cam_pos, look)
	cam.current = true
	if _burn:
		_world.ignite_area(look, 8.0)


func _process(_delta: float) -> void:
	_frames -= 1
	if _frames == 0:
		if _shot != "" and DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png(_shot)
		get_tree().quit(0)


## Minimap with starts (white), resource sites (kind colour) and POIs (black) marked, 4x upscaled.
func _save_minimap() -> void:
	var n: int = _world.grid_size.x
	var img := Image.create_from_data(n, n, false, Image.FORMAT_RGB8, _world.renderer._mini_bytes)
	for s in _world.map_data.start_positions:
		img.fill_rect(Rect2i(int(s.x / 2.0) - 1, int(s.z / 2.0) - 1, 3, 3), Color.WHITE)
	for s in _world.map_data.resource_sites:
		var res: StringName = Defs.resource_nodes[s.kind].resource
		img.fill_rect(Rect2i(int(s.pos.x / 2.0), int(s.pos.z / 2.0), 2, 2), Defs.RESOURCE_COLORS[res].lightened(0.3))
	for p in _world.map_data.points_of_interest:
		img.set_pixel(int(p.pos.x / 2.0), int(p.pos.z / 2.0), Color.BLACK if p.kind != &"chokepoint" else Color.MAGENTA)
	img.resize(n * 4, n * 4, Image.INTERPOLATE_NEAREST)
	img.save_png(_minimap)
