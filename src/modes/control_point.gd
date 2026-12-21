class_name ControlPoint
extends Node3D
## A holding on the map (village, sawmill, mine works, shrine) that pays a steady
## income to whichever house flies its banner there. Owned by the MatchDirector.
##
## Capture: stand fighting squads (not workers, carts, engines or routers) inside
## CAPTURE_RADIUS with no other side present. An enemy-held holding is first
## pulled down to neutral (NEUTRALISE_TIME), then raised (CAPTURE_TIME). Extra
## squads speed it up (+25% each, at most x2). Two sides present = contested,
## nothing moves. Brigands never own a holding but their presence blocks capture
## and pulls an owned holding down to neutral.
##
## Follows the shared entity contract (entity_kind = &"control_point", team = -1
## while neutral). Cannot be damaged. Extra API:
##   kind, index, home_of (team whose doorstep it is on, or -1)
##   progress (0..1 banner height), capturing_team, contested
##   get_income() -> {resource: per second}, get_income_text() -> "+1.5 food  +0.5 gold"
##   get_capture_pos() -> walkable spot beside the buildings
##   is_known_to_player() -> explored by the player's house (the model hides until then)
##   set_owner_team(team)   scripted hand-over (tests, events)

const Models := preload("res://src/economy/models.gd")
const Mats := preload("res://src/economy/eco_materials.gd")

const CAPTURE_RADIUS := 13.0
const CAPTURE_TIME := 10.0
const NEUTRALISE_TIME := 7.0
const THINK := 0.25
const POLE_H := 8.0

## model = building model reused for the look; income per second while held.
const KINDS := {
	&"village": {name = "Village", icon = &"house", model = &"house", income = {&"food": 1.5, &"gold": 0.4},
		desc = "Tithes of grain and coin."},
	&"sawmill": {name = "Sawmill", icon = &"axe", model = &"lumber_camp", income = {&"wood": 1.6},
		desc = "A steady supply of cut timber."},
	&"mine": {name = "Mine Works", icon = &"pick", model = &"mining_camp", income = {&"stone": 0.7, &"iron": 0.6},
		desc = "Stone and iron from the diggings."},
	&"shrine": {name = "Shrine", icon = &"cross", model = &"chapel", income = {&"gold": 1.0},
		desc = "Pilgrims' offerings fill your coffers."},
}

var entity_kind: StringName = &"control_point"
var kind: StringName = &"village"
var def_id: StringName = &"village"
var def: Dictionary = {}
var team: int = -1
var index: int = 0
var home_of: int = -1
var progress: float = 0.0
var capturing_team: int = -1
var contested: bool = false
var cells: Array = []

var _t := 0.0
var _flag: MeshInstance3D
var _flag_mat: StandardMaterial3D
var _ring: MeshInstance3D
var _ring_mat: StandardMaterial3D
var _shown_team := -99
var _wave := 0.0
var _fog_t := 0.0


func setup(p_kind: StringName, pos: Vector3, p_index: int = 0, p_home_of: int = -1) -> void:
	kind = p_kind if KINDS.has(p_kind) else &"village"
	def_id = kind
	def = KINDS[kind]
	index = p_index
	home_of = p_home_of
	name = "Holding_%d_%s" % [index, kind]
	var world = Game.world
	var c := Vector2i(int(round(pos.x / World.CELL)), int(round(pos.z / World.CELL)))
	cells = [c + Vector2i(-1, -1), c + Vector2i(0, -1), c + Vector2i(-1, 0), c]
	var p := Vector3(c.x * World.CELL, pos.y, c.y * World.CELL)
	global_position = world.snap_to_ground(p) if world != null else p
	if world != null:
		world.set_cells_blocked(cells, true, &"building", -1)
	add_to_group("control_points")
	_build_visual()
	_refresh_visual()


func _exit_tree() -> void:
	if Game.world != null and is_instance_valid(Game.world) and not cells.is_empty():
		Game.world.set_cells_blocked(cells, false, &"building", -1)


# ---------------------------------------------------------- entity contract --

func is_alive() -> bool:
	return true


func get_center() -> Vector3:
	return global_position


func get_radius() -> float:
	return 3.0


func get_display_name() -> String:
	return def.get("name", "Holding")


func get_health_fraction() -> float:
	return progress


func take_damage(_amount: float, _dmg_type: StringName, _source = null, _hit_pos = null) -> void:
	pass


# ------------------------------------------------------------------ queries --

func get_income() -> Dictionary:
	return def.get("income", {})


func get_income_text() -> String:
	var parts: PackedStringArray = []
	var inc: Dictionary = get_income()
	for r in inc:
		parts.append("+%s %s" % [String.num(float(inc[r]) * 60.0, 0), String(Defs.RESOURCE_NAMES.get(r, r)).to_lower()])
	return "  ".join(parts) + " /min"


## False while the holding still lies in ground the player's house has never seen.
func is_known_to_player() -> bool:
	if Game.world == null or not Game.config.get("fog", true):
		return true
	return Game.world.is_explored(Game.player_team, global_position)


func get_capture_pos() -> Vector3:
	var p := global_position + Vector3(0.0, 0.0, 5.0)
	if Game.world != null:
		return Game.world.find_nearest_walkable(p, 10.0)
	return p


## Who is standing on the holding: {team: squad count} of squads able to hold ground.
func get_presence() -> Dictionary:
	var out := {}
	if Game.units == null:
		return out
	for s in Game.units.query_squads(global_position, CAPTURE_RADIUS):
		if not Game.is_valid_entity(s) or s.is_routing:
			continue
		var cat: StringName = s.def.get("category", &"")
		if cat == &"worker" or cat == &"support" or cat == &"siege":
			continue
		out[s.team] = int(out.get(s.team, 0)) + 1
	return out


func set_owner_team(new_team: int) -> void:
	var old := team
	team = new_team
	capturing_team = new_team
	progress = 1.0 if new_team >= 0 else 0.0
	contested = false
	if old != new_team:
		_refresh_visual()
		Events.control_point_captured.emit(self, old, new_team)


# -------------------------------------------------------------------- tick --

func _physics_process(delta: float) -> void:
	_t += delta
	if _t < THINK:
		return
	var dt := _t
	_t = 0.0
	if Game.in_match and Game.winner == -1:
		step(dt)


## Advances the capture state by dt seconds (public for tests).
func step(dt: float) -> void:
	var present := get_presence()
	var bandits: int = int(present.get(Game.BANDIT_TEAM, 0))
	present.erase(Game.BANDIT_TEAM)
	var was_contested := contested
	contested = present.size() > 1 or (bandits > 0 and not present.is_empty())
	if contested:
		if not was_contested:
			_refresh_visual()
		return
	if present.is_empty():
		if bandits > 0 and team >= 0:
			_lower(dt / NEUTRALISE_TIME)        # sacked by brigands
		elif team >= 0:
			progress = minf(1.0, progress + dt / (CAPTURE_TIME * 2.0))
		elif progress > 0.0 and bandits == 0:
			progress = maxf(0.0, progress - dt / (CAPTURE_TIME * 2.0))
			if progress <= 0.0:
				capturing_team = -1
		_refresh_visual()
		return
	var t: int = present.keys()[0]
	var speed := minf(2.0, 1.0 + 0.25 * float(int(present[t]) - 1))
	if team == t:
		progress = minf(1.0, progress + dt * speed / CAPTURE_TIME)
	elif team >= 0:
		_lower(dt * speed / NEUTRALISE_TIME)
	elif capturing_team != t and progress > 0.0:
		progress = maxf(0.0, progress - dt * speed / NEUTRALISE_TIME)
	else:
		capturing_team = t
		progress += dt * speed / CAPTURE_TIME
		if progress >= 1.0:
			set_owner_team(t)
	_refresh_visual()


func _lower(amount: float) -> void:
	progress = maxf(0.0, progress - amount)
	if progress <= 0.0:
		set_owner_team(-1)


# ----------------------------------------------------------------- visuals --

func _build_visual() -> void:
	var model := MeshInstance3D.new()
	model.mesh = Models.building_mesh(def.get("model", &"house"), Color("9a8f7a")).mesh
	model.material_override = Mats.building()
	add_child(model)
	if kind == &"village":
		# A second and third cottage make it read as a hamlet rather than a lone house.
		for off in [Vector3(-5.5, 0, 3.5), Vector3(4.5, 0, -5.0)]:
			var extra := MeshInstance3D.new()
			extra.mesh = model.mesh
			extra.material_override = Mats.building()
			extra.position = off
			extra.rotation.y = off.x
			extra.scale = Vector3.ONE * 0.85
			if Game.world != null:
				extra.position.y = Game.world.get_height(global_position.x + off.x, global_position.z + off.z) - global_position.y
			add_child(extra)
	# Banner pole beside the buildings.
	var pole_root := Node3D.new()
	pole_root.position = Vector3(3.4, 0.0, 3.4)
	if Game.world != null:
		pole_root.position.y = Game.world.get_height(global_position.x + 3.4, global_position.z + 3.4) - global_position.y
	add_child(pole_root)
	var pole := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 0.09
	pm.bottom_radius = 0.14
	pm.height = POLE_H
	pm.radial_segments = 6
	pole.mesh = pm
	pole.position.y = POLE_H * 0.5
	var pole_mat := StandardMaterial3D.new()
	pole_mat.albedo_color = Color("4a3524")
	pole.material_override = pole_mat
	pole_root.add_child(pole)
	var base := MeshInstance3D.new()
	var bm := CylinderMesh.new()
	bm.top_radius = 0.7
	bm.bottom_radius = 0.9
	bm.height = 0.5
	bm.radial_segments = 8
	base.mesh = bm
	base.position.y = 0.25
	var base_mat := StandardMaterial3D.new()
	base_mat.albedo_color = Color("807a70")
	base.material_override = base_mat
	pole_root.add_child(base)
	_flag = MeshInstance3D.new()
	var fm := BoxMesh.new()
	fm.size = Vector3(3.0, 1.8, 0.06)
	_flag.mesh = fm
	_flag_mat = StandardMaterial3D.new()
	_flag_mat.roughness = 0.9
	_flag_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_flag.material_override = _flag_mat
	_flag.position = Vector3(1.6, POLE_H - 1.0, 0.0)
	pole_root.add_child(_flag)
	# Ground ring marking the capture radius: a strip that follows the terrain.
	_ring = MeshInstance3D.new()
	_ring.mesh = _ring_mesh()
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring_mat = Mats.ring(Color(1, 1, 1, 0.5))
	_ring.material_override = _ring_mat
	add_child(_ring)


func _ring_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segs := 64
	var prev_in := Vector3.ZERO
	var prev_out := Vector3.ZERO
	for i in segs + 1:
		var a := TAU * float(i) / float(segs)
		var dir := Vector3(cos(a), 0.0, sin(a))
		var p_in := dir * (CAPTURE_RADIUS - 0.45)
		var p_out := dir * CAPTURE_RADIUS
		if Game.world != null:
			p_in.y = Game.world.get_height(global_position.x + p_in.x, global_position.z + p_in.z) - global_position.y
			p_out.y = Game.world.get_height(global_position.x + p_out.x, global_position.z + p_out.z) - global_position.y
		p_in.y += 0.18
		p_out.y += 0.18
		if i > 0:
			for v in [prev_in, prev_out, p_out, prev_in, p_out, p_in]:
				st.add_vertex(v)
		prev_in = p_in
		prev_out = p_out
	return st.commit()


## Colour the banner flies: the owner's, or the claimant's while it is being raised.
func get_banner_team() -> int:
	return team if team >= 0 else (capturing_team if progress > 0.0 else -1)


func _refresh_visual() -> void:
	if _flag == null:
		return
	# The banner climbs the pole with capture progress.
	_flag.position.y = lerpf(1.6, POLE_H - 1.0, clampf(progress, 0.0, 1.0))
	var shown := get_banner_team()
	var key := shown * 2 + (1 if contested else 0)
	if key == _shown_team:
		return
	_shown_team = key
	var col: Color = Game.team_color(shown) if shown >= 0 else Color("d8d0bc")
	_flag_mat.albedo_color = col
	var rc := col.lightened(0.3)
	rc.a = 0.75 if contested else 0.5
	_ring_mat.albedo_color = Color(1.0, 0.85, 0.3, 0.8) if contested else rc


func _process(delta: float) -> void:
	if _flag == null or Game.headless:
		return
	# Stay out of sight until the player's house has been there (fog of war).
	_fog_t -= delta
	if _fog_t <= 0.0:
		_fog_t = 0.5
		visible = is_known_to_player()
	_wave += delta
	_flag.rotation.y = sin(_wave * 1.7 + float(index)) * 0.18
