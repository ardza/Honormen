extends Node3D
## Developer sandbox for the units subsystem: boots a match, spawns opposing
## squads near team 0's start and lets them fight.
##
##   xvfb-run -a -s "-screen 0 1920x1080x24" godot --fixed-fps 30 --resolution 1280x720 \
##       res://src/units/debug_battle.tscn -- --scenario=battle --frames=240 --screenshot=/abs/out.png
##
## Scenarios: battle (default), lineup, charge, siege, volley, duel (--a=<id> --b=<id> [--brace] [--form=<id>]).  --height=N sets the camera height.

const MatchScript := preload("res://src/core/match.gd")

var _frames := -1
var _shot := ""
var _scenario := "battle"
var _height := 38.0
var _cam: Camera3D


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--frames="):
			_frames = int(a.trim_prefix("--frames="))
		elif a.begins_with("--screenshot="):
			_shot = a.trim_prefix("--screenshot=")
		elif a.begins_with("--scenario="):
			_scenario = a.trim_prefix("--scenario=")
		elif a.begins_with("--height="):
			_height = float(a.trim_prefix("--height="))
	var cfg := Game.default_config()
	cfg.map_seed = 7
	cfg.fog = false
	var m := MatchScript.new()
	m.name = "Match"
	add_child(m)
	m.start(cfg)
	_scenery()
	var c: Vector3 = Game.world.map_data.start_positions[0] + Vector3(22, 0, 4)
	_cam = Camera3D.new()
	add_child(_cam)
	_cam.fov = 50.0
	_cam.look_at_from_position(c + Vector3(0, _height, _height * 0.85), c)
	_cam.current = true
	call("_setup_" + _scenario, c)


func _scenery() -> void:
	# The stub world draws nothing: add ground and light so the soldiers can be judged.
	if Game.world.get_child_count() > 0:
		return
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(600, 600)
	ground.mesh = pm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.36, 0.47, 0.26)
	mat.roughness = 1.0
	ground.material_override = mat
	ground.position = Vector3(128, -0.02, 128)
	add_child(ground)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52, -35, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 160.0
	add_child(sun)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.55, 0.68, 0.8)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.78, 0.85)
	env.ambient_light_energy = 0.55
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)


func _spawn(id: StringName, team: int, pos: Vector3, facing: Vector3) -> Squad:
	return Game.units.spawn_squad(id, team, pos, {facing = facing})


func _setup_lineup(c: Vector3) -> void:
	var ids: Array = Defs.units.keys()
	for i in ids.size():
		var x := (i % 6 - 2.5) * 11.0
		var z := -8.0 + (i / 6) * 16.0
		_spawn(ids[i], 0, c + Vector3(x, 0, z), Vector3(0, 0, 1))
	var forms := [[&"levy_spearmen", &"spear_wall"], [&"men_at_arms", &"shield_wall"], [&"knights", &"wedge"],
		[&"archers", &"loose"], [&"levy_spearmen", &"column"], [&"crossbowmen", &"line"]]
	for i in forms.size():
		var s := _spawn(forms[i][0], 1, c + Vector3((i - 2.5) * 11.0, 0, -22.0), Vector3(0, 0, 1))
		s.set_formation(forms[i][1])
		if forms[i][0] == &"crossbowmen":
			s.use_ability(&"pavise")


func _setup_battle(c: Vector3) -> void:
	var east := Vector3(1, 0, 0)
	var west := Vector3(-1, 0, 0)
	var blue := [[&"men_at_arms", -4], [&"levy_spearmen", 6], [&"men_at_arms", 16]]
	for e in blue:
		_spawn(e[0], 0, c + Vector3(-14, 0, e[1] - 6), east).order(&"attack_move", {pos = c + Vector3(20, 0, e[1] - 6)})
	_spawn(&"archers", 0, c + Vector3(-24, 0, -4), east).set_stance(&"hold")
	_spawn(&"archers", 0, c + Vector3(-24, 0, 8), east).set_stance(&"hold")
	_spawn(&"lord", 0, c + Vector3(-20, 0, 2), east)
	_spawn(&"knights", 0, c + Vector3(-12, 0, 20), east).order(&"attack_move", {pos = c + Vector3(22, 0, 12)})
	var red := [[&"levy_spearmen", -4], [&"men_at_arms", 6], [&"levy_spearmen", 16]]
	for e in red:
		_spawn(e[0], 1, c + Vector3(14, 0, e[1] - 6), west).order(&"attack_move", {pos = c + Vector3(-20, 0, e[1] - 6)})
	_spawn(&"crossbowmen", 1, c + Vector3(25, 0, 0), west)
	_spawn(&"archers", 1, c + Vector3(25, 0, 10), west)
	_spawn(&"hobelars", 1, c + Vector3(14, 0, -18), west).order(&"attack_move", {pos = c + Vector3(-24, 0, -4)})
	_spawn(&"mangonel", 1, c + Vector3(36, 0, 6), west)


func _setup_charge(c: Vector3) -> void:
	var sp := _spawn(&"levy_spearmen", 0, c + Vector3(-8, 0, -6), Vector3(1, 0, 0))
	sp.use_ability(&"brace")
	_spawn(&"archers", 0, c + Vector3(-8, 0, 8), Vector3(1, 0, 0))
	var k1 := _spawn(&"knights", 1, c + Vector3(24, 0, -6), Vector3(-1, 0, 0))
	k1.order(&"attack", {target = sp})
	var k2 := _spawn(&"knights", 1, c + Vector3(24, 0, 8), Vector3(-1, 0, 0))
	k2.use_ability(&"charge", c + Vector3(-8, 0, 8))


func _setup_siege(c: Vector3) -> void:
	var b = Game.economy.place_building(&"barracks", 1, c + Vector3(14, 0, 0), 0, true)
	_spawn(&"battering_ram", 0, c + Vector3(-10, 0, 0), Vector3(1, 0, 0)).order(&"attack", {target = b})
	_spawn(&"men_at_arms", 0, c + Vector3(-8, 0, 8), Vector3(1, 0, 0)).order(&"attack", {target = b})
	_spawn(&"mangonel", 0, c + Vector3(-22, 0, -6), Vector3(1, 0, 0)).order(&"attack", {target = b})
	_spawn(&"supply_cart", 0, c + Vector3(-20, 0, 8), Vector3(1, 0, 0)).order(&"move", {pos = c + Vector3(-6, 0, 14)})
	for i in 3:
		_spawn(&"peasant", 0, c + Vector3(-14 + i * 3, 0, 14), Vector3(1, 0, 0)).set_working(&"chop", c)


## --scenario=duel --a=<unit id> --b=<unit id> [--brace] [--form=<formation for a>]
func _setup_duel(c: Vector3) -> void:
	var ida: StringName = &"levy_spearmen"
	var idb: StringName = &"knights"
	var brace := false
	var form: StringName = &""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--a="):
			ida = StringName(arg.trim_prefix("--a="))
		elif arg.begins_with("--b="):
			idb = StringName(arg.trim_prefix("--b="))
		elif arg == "--brace":
			brace = true
		elif arg.begins_with("--form="):
			form = StringName(arg.trim_prefix("--form="))
	var a := _spawn(ida, 0, c + Vector3(-12, 0, 0), Vector3(1, 0, 0))
	var b := _spawn(idb, 1, c + Vector3(14, 0, 0), Vector3(-1, 0, 0))
	if form != &"":
		a.set_formation(form)
	if brace:
		a.use_ability(&"brace")
	else:
		a.order(&"attack", {target = b})
	b.order(&"attack", {target = a})
	Events.squad_routed.connect(func(s): print("routed: ", s.name, " at ", Game.units.time))
	Events.squad_destroyed.connect(func(s): print("destroyed: ", s.name, " at ", Game.units.time))


func _setup_volley(c: Vector3) -> void:
	for i in 3:
		var a := _spawn(&"archers", 0, c + Vector3(-18, 0, (i - 1) * 12.0), Vector3(1, 0, 0))
		a.use_ability(&"volley", c + Vector3(12, 0, (i - 1) * 8.0))
	_spawn(&"men_at_arms", 1, c + Vector3(14, 0, -8), Vector3(-1, 0, 0)).set_formation(&"shield_wall")
	_spawn(&"levy_spearmen", 1, c + Vector3(14, 0, 0), Vector3(-1, 0, 0)).set_formation(&"loose")
	_spawn(&"levy_spearmen", 1, c + Vector3(14, 0, 8), Vector3(-1, 0, 0))


func _process(_delta: float) -> void:
	if _frames < 0:
		return
	_frames -= 1
	if _frames == 0:
		if _shot != "" and not Game.headless:
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png(_shot)
		for t in Game.teams:
			print("team %d: squads=%d soldiers=%d kills=%d losses=%d" % [t.id, Game.units.get_squads(t.id).size(),
				Game.units.get_soldier_count(t.id), t.stats.kills, t.stats.losses])
		get_tree().quit(0)
