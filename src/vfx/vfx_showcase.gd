extends Node3D
## Debug showcase for the Audio/VFX subsystem. Enabled with the user argument
##   --vfx-showcase[=all|combat|impact|fire|build|rings|decals]
## e.g.  godot -- --autostart --vfx-showcase=fire --frames=90 --screenshot=/tmp/fire.png
## It emits the Events signals / calls the VFX API around team 0's start
## position (where the camera looks), re-triggering every `PERIOD` seconds so a
## screenshot at any frame count catches the effects mid-flight.

const PERIOD := 1.2

var what: String = "all"
var _vfx: Node3D = null
var _origin: Vector3 = Vector3(40, 0, 40)
var _t: float = 0.0
var _round: int = 0
var _fires_made: bool = false
var _dummies: Array = []


func setup(vfx: Node3D) -> void:
	_vfx = vfx
	if what == "":
		what = "all"
	if Game.world != null:
		var starts: Array = Game.world.map_data.get("start_positions", [])
		if not starts.is_empty():
			_origin = starts[clampi(Game.player_team, 0, starts.size() - 1)]
		if Game.world.get_child_count() == 0:
			_build_backdrop()
	_t = PERIOD - 0.5


## The stub world draws nothing: add a ground plane, a sun and scale references.
func _build_backdrop() -> void:
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(400, 400)
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.33, 0.45, 0.22)
	gm.roughness = 1.0
	pm.material = gm
	ground.mesh = pm
	ground.position = Vector3(_origin.x, -0.02, _origin.z)
	add_child(ground)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 35, 0)
	sun.light_energy = 1.1
	add_child(sun)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.55, 0.68, 0.8)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.6, 0.65, 0.7)
	e.ambient_light_energy = 0.6
	env.environment = e
	add_child(env)
	# soldier-sized posts every 6 m as a scale reference
	var cm := CapsuleMesh.new()
	cm.radius = 0.3
	cm.height = 1.8
	var sm := StandardMaterial3D.new()
	sm.albedo_color = Color(0.2, 0.3, 0.6)
	cm.material = sm
	for ix in range(-3, 4):
		var mi := MeshInstance3D.new()
		mi.mesh = cm
		mi.position = _origin + Vector3(ix * 6.0, 0.9, 13.0)
		add_child(mi)


func _spot(col: int, row: int) -> Vector3:
	return _origin + Vector3(col * 7.0, 0.0, row * 7.0)


func _process(delta: float) -> void:
	_t += delta
	if _t < PERIOD:
		return
	_t = 0.0
	_round += 1
	if what == "all" or what == "combat":
		_combat()
	if what == "all" or what == "impact":
		_impact()
	if what == "all" or what == "fire":
		_fire()
	if what == "all" or what == "build":
		_build()
	if what == "all" or what == "rings":
		_rings()
	if what == "decals" and _round == 1:
		_vfx.add_decal(&"scorch", _spot(-2, 0), 2.8)
		_vfx.add_decal(&"crater", _spot(0, 0), 2.6)
		_vfx.add_decal(&"trample", _spot(2, 0), 4.0)


func _combat() -> void:
	# a melee line: many hits spread along a front
	for i in 14:
		var p := _spot(-3, -1) + Vector3(randf_range(-5, 5), 0, randf_range(-1.5, 1.5))
		Events.melee_hit.emit(p, [&"slash", &"pierce", &"blunt"][i % 3], i % 4 == 0)
	for i in 6:
		Events.projectile_fired.emit(_spot(-3, 1) + Vector3(i, 1, 0), &"arrow", 0)
		Events.projectile_impact.emit(_spot(-1, -1) + Vector3(randf_range(-3, 3), 0, randf_range(-3, 3)), &"arrow", i % 2 == 0)
	Events.soldier_killed.emit(null, _spot(-3, -1) + Vector3(2, 0, 1), null)
	_vfx.spawn(&"sparks", _spot(-2, 0) + Vector3(0, 1, 0))
	_vfx.spawn(&"blood", _spot(-1, 0) + Vector3(0, 1, 0))
	_vfx.spawn(&"dust", _spot(0, 0))
	_vfx.spawn(&"splinters", _spot(1, 0) + Vector3(0, 1, 0))
	_vfx.spawn(&"rubble", _spot(2, 0) + Vector3(0, 1, 0))
	_vfx.spawn(&"smoke_puff", _spot(3, 0) + Vector3(0, 1, 0))
	_vfx.spawn(&"embers", _spot(-2, 1))
	_vfx.spawn(&"heal", _spot(-1, 1))
	_vfx.spawn(&"rally", _spot(0, 1))
	_vfx.spawn(&"leaves", _spot(1, 1) + Vector3(0, 2, 0))
	_vfx.spawn(&"motes_gold", _spot(2, 1) + Vector3(0, 1, 0))


func _impact() -> void:
	match _round % 3:
		0:
			Events.projectile_impact.emit(_spot(-2, -2), &"boulder", true)
			Events.charge_impact.emit(_spot(2, -2), 1.2)
		1:
			Events.structure_collapsed.emit(_spot(0, -2), 6.0)
			Events.tree_felled.emit(_spot(3, -2))
		2:
			Events.projectile_impact.emit(_spot(-3, -2), &"fire_pot", true)
			Events.projectile_fired.emit(_spot(-3, -2), &"boulder", 0)


func _fire() -> void:
	if _fires_made:
		return
	_fires_made = true
	for i in 3:
		var n := Node3D.new()
		add_child(n)
		n.global_position = _spot(-2 + i * 2, 2)
		_dummies.append(n)
		_vfx.attach_fire(n, 0.7 + 0.7 * i)
		Events.fire_started.emit(n.global_position)
	Events.fire_started.emit(_spot(3, 2))            # generic ground fire
	var c := Node3D.new()
	add_child(c)
	c.global_position = _spot(-3, 2)
	_vfx.attach_smoke(c, Vector3(0, 3, 0), 1.0)


func _build() -> void:
	var eco = Game.economy
	if eco == null:
		return
	var keep = eco.get_keep(Game.player_team) if eco.has_method("get_keep") else null
	if keep != null:
		if _round % 2 == 0:
			Events.building_completed.emit(keep)
		else:
			Events.building_damaged.emit(keep, 30.0)
			Events.building_placed.emit(keep)


func _rings() -> void:
	_vfx.ping(_spot(-2, -3), Color(0.4, 1.0, 0.5), 1.5)
	_vfx.ping(_spot(0, -3), Color(1.0, 0.3, 0.25), 2.5)
	Events.alert.emit(&"under_attack", "showcase", _spot(2, -3))
	var squads: Array = Game.units.get_squads(Game.player_team) if Game.units != null else []
	if not squads.is_empty():
		if _round % 2 == 0:
			Events.squad_rallied.emit(squads[0])
			Events.ability_used.emit(squads[0], &"inspire")
		else:
			Events.squad_promoted.emit(squads[0], 1)
