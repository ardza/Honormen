extends Node3D
## Debug scene: boots a match and lays out one of every building (plus foundations,
## damaged and burning examples, walls, gates and deposits) near team 0's start.
##
##   xvfb-run -a -s "-screen 0 1920x1080x24" godot --fixed-fps 30 --resolution 1280x720 \
##       res://src/economy/debug/showcase.tscn -- --frames=90 --screenshot=/abs/out.png --view=0
##
## --view=0 overview, 1..6 close-ups. --team=N shows another team's colours.

const MatchScript := preload("res://src/core/match.gd")

var _frames := -1
var _shot := ""
var _view := 0
var _team := 0


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--frames="):
			_frames = int(a.trim_prefix("--frames="))
		elif a.begins_with("--screenshot="):
			_shot = a.trim_prefix("--screenshot=")
		elif a.begins_with("--view="):
			_view = int(a.trim_prefix("--view="))
		elif a.begins_with("--team="):
			_team = int(a.trim_prefix("--team="))
	var cfg := Game.default_config()
	cfg.map_seed = 7
	cfg.fog = false
	cfg.start_resources = &"high"
	for t in cfg.teams:
		t.is_ai = false
	var m := MatchScript.new()
	m.name = "Match"
	add_child(m)
	m.start(cfg)
	_ensure_scenery()
	_populate()
	_setup_camera()


func _ensure_scenery() -> void:
	if not get_tree().get_nodes_in_group("showcase_skip").is_empty():
		return
	var has_light := false
	for n in Game.world.get_children():
		if n is DirectionalLight3D or n is WorldEnvironment:
			has_light = true
	if has_light:
		return
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52, -38, 0)
	sun.shadow_enabled = true
	sun.light_energy = 1.25
	sun.directional_shadow_max_distance = 160.0
	add_child(sun)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color("9fc4e0")
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color("b9c7d6")
	e.ambient_light_energy = 0.55
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	add_child(env)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(400, 400)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color("6f8f45")
	gm.roughness = 1.0
	ground.material_override = gm
	ground.position = Vector3(128, -0.01, 128)
	add_child(ground)


func _place(id: StringName, x: float, z: float, rot: int = 0, prebuilt: bool = true, team: int = -1):
	return Game.economy.place_building(id, _team if team < 0 else team, Vector3(x, 0, z), rot, prebuilt)


func _populate() -> void:
	var eco = Game.economy
	if _team != 0:
		_place(&"keep", 40, 28)
	# row A: economy
	_place(&"house", 24, 26)
	_place(&"house", 30, 26, 1)
	var farm = _place(&"farm", 54, 27)
	farm._growth = 0.9
	farm._update_crops()
	_place(&"lumber_camp", 62, 26)
	_place(&"mining_camp", 68, 26)
	_place(&"market", 24, 38)
	# row B: military
	_place(&"barracks", 54, 39)
	_place(&"archery_range", 62, 39)
	_place(&"stable", 70, 39)
	# row C
	_place(&"blacksmith", 24, 50)
	_place(&"siege_workshop", 31, 51)
	var depot = _place(&"supply_depot", 38, 50)
	depot.add_supply(1000.0)
	var depot2 = _place(&"supply_depot", 44, 50)
	depot2.add_supply(-1000.0)
	depot2.add_supply(100.0)
	_place(&"chapel", 50, 51)
	_place(&"watchtower", 55, 51)
	_place(&"watchtower", 59, 51)
	# walls: palisade run with gate, stone run with gatehouse and a corner
	for x in range(20, 30, 2):
		_place(&"palisade", x + 1, 61)
	_place(&"palisade_gate", 32, 61)
	for x in range(34, 42, 2):
		_place(&"palisade", x + 1, 61)
	for z in range(54, 60, 2):
		_place(&"palisade", 21, z + 1)
	for x in range(46, 54, 2):
		_place(&"stone_wall", x + 1, 61)
	var sg = _place(&"stone_gate", 56, 61)
	for x in range(58, 66, 2):
		_place(&"stone_wall", x + 1, 61)
	for z in range(52, 60, 2):
		_place(&"stone_wall", 65, z + 1)
	_place(&"stone_wall", 67, 53)
	sg._set_gate_open(true)
	sg.gate_locked = true
	# row D: states — foundations, damage, fire
	var f1 = _place(&"house", 24, 68, 0, false)
	f1.add_build_progress(16.0 * 0.3)
	var f2 = _place(&"barracks", 31, 69, 0, false)
	f2.add_build_progress(30.0 * 0.65)
	_place(&"watchtower", 37, 69, 0, false).add_build_progress(22.0 * 0.5)
	var d1 = _place(&"house", 42, 68)
	d1.take_damage(d1.max_hp * 0.5, &"siege")
	var d2 = _place(&"house", 48, 68)
	d2.take_damage(d2.max_hp * 0.78, &"siege")
	var d3 = _place(&"stable", 55, 69)
	d3.take_damage(d3.max_hp * 0.75, &"siege")
	var burn = _place(&"house", 62, 68)
	burn.ignite(1.0)
	var w1 = _place(&"stone_wall", 67, 67)
	_place(&"stone_wall", 69, 67)
	_place(&"stone_wall", 71, 67)
	w1.take_damage(w1.max_hp * 0.75, &"siege")
	for i in 3:
		_place(&"palisade", 67 + i * 2, 71, 0, i != 1)
	# enemy colours for comparison
	_place(&"house", 76, 50, 0, true, 1)
	_place(&"watchtower", 80, 50, 0, true, 1)
	_place(&"supply_depot", 76, 56, 0, true, 1).add_supply(1000)
	# deposits
	var kinds: Array[StringName] = [&"berries", &"stone", &"iron", &"gold"]
	for i in kinds.size():
		for j in 2:
			var n = load("res://src/economy/resource_node.gd").new()
			n.eco = eco
			eco.add_child(n)
			n.setup(kinds[i], Vector3(78 + j * 6, 0, 26 + i * 6), -1.0)
			eco._register_node(n)
			if j == 1:
				n.harvest(n.amount * 0.7)
	eco.set_supply_overlay_visible(_view == 7)


func _setup_camera() -> void:
	var cam := Camera3D.new()
	add_child(cam)
	var views := [
		[Vector3(52, 62, 104), Vector3(52, 0, 46)],     # overview
		[Vector3(40, 30, 56), Vector3(42, 0, 31)],      # keep + row A
		[Vector3(62, 26, 52), Vector3(62, 0, 31)],      # farm, camps, barracks row
		[Vector3(36, 26, 72), Vector3(37, 0, 50)],      # smithy, workshop, depots, chapel
		[Vector3(44, 24, 84), Vector3(44, 0, 61)],      # walls and gates
		[Vector3(46, 26, 92), Vector3(47, 0, 68)],      # states
		[Vector3(74, 24, 58), Vector3(74, 0, 36)],      # deposits + range/stable
		[Vector3(52, 110, 120), Vector3(52, 0, 50)],    # supply overlay
	]
	var v: Array = views[clampi(_view, 0, views.size() - 1)]
	cam.fov = 45.0
	cam.look_at_from_position(v[0], v[1])
	cam.current = true


func _process(_delta: float) -> void:
	if _frames < 0:
		return
	_frames -= 1
	if _frames == 0:
		if _shot != "" and not Game.headless:
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png(_shot)
		get_tree().quit(0)
