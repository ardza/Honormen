extends RefCounted
## Build placement for the PlayerController: ghost, validity, rotation, repeat
## placement and wall lines (press to start, press again to finish, chaining).

const OK_COLOR := Color(0.35, 0.95, 0.45, 0.45)
const BAD_COLOR := Color(1.0, 0.25, 0.2, 0.45)

var active: bool = false
var def_id: StringName = &""
var def: Dictionary = {}
var rot: int = 0
var pos: Vector3 = Vector3.ZERO
var ok: bool = false
var reason: String = ""
var cost: Dictionary = {}
var cells: Array = []
## True for wall pieces that are laid as a line (walls, not gates).
var is_line: bool = false
var wall_from = null                 # Vector3 once the first post is set
var wall_preview: Dictionary = {}

var _owner: Node3D
var _team: int = 0
var _ghost: Node3D = null
var _ghost_rot: int = -1
var _ghost_baked_rot: bool = false
var _ghost_mat: StandardMaterial3D
var _preview_key: String = ""
var _preview_age: float = 0.0


func _init(owner: Node3D, team: int) -> void:
	_owner = owner
	_team = team
	_ghost_mat = StandardMaterial3D.new()
	_ghost_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ghost_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost_mat.albedo_color = OK_COLOR
	_ghost_mat.cull_mode = BaseMaterial3D.CULL_DISABLED


func begin(p_def_id: StringName) -> void:
	_free_ghost()
	active = true
	def_id = p_def_id
	def = Defs.building(def_id)
	rot = 0
	ok = false
	reason = ""
	cost = def.get("cost", {})
	is_line = bool(def.get("is_wall", false)) and not bool(def.get("is_gate", false))
	wall_from = null
	wall_preview = {}
	_preview_key = ""


func end() -> void:
	active = false
	wall_from = null
	wall_preview = {}
	_free_ghost()


func rotate(dir: int) -> void:
	rot = posmod(rot + dir, 4)


func in_wall_drag() -> bool:
	return active and is_line and wall_from != null


## Footprint half extents in metres for the current rotation.
func half_extents() -> Vector2:
	var s: Vector2i = def.get("size", Vector2i.ONE)
	var h := Vector2(s.x, s.y) * World.CELL * 0.5
	return Vector2(h.y, h.x) if rot % 2 == 1 else h


func update(dt: float, cursor: Vector3) -> void:
	if not active or Game.economy == null:
		return
	var eco = Game.economy
	var snapped: Vector3 = eco.snap_placement(def_id, cursor, rot)
	var ts = Game.team(_team)
	if in_wall_drag():
		pos = snapped
		_preview_age += dt
		var from: Vector3 = wall_from
		var key := "%s|%s" % [str(Game.world.world_to_cell(from)), str(Game.world.world_to_cell(pos))]
		if key != _preview_key or _preview_age > 0.25:
			_preview_key = key
			_preview_age = 0.0
			wall_preview = eco.preview_wall_line(def_id, _team, from, pos)
		var valid: Array = wall_preview.get("valid", [])
		cost = wall_preview.get("cost", {})
		var any_valid := valid.is_empty() or valid.has(true)
		ok = any_valid
		reason = "" if any_valid else "Blocked"
		if ok and ts != null and not ts.can_afford(cost):
			ok = false
			reason = _short_of(ts, cost)
	else:
		var res: Dictionary = eco.can_place(def_id, _team, snapped, rot)
		var rp = res.get("pos", snapped)
		pos = rp if rp is Vector3 else snapped
		cells = res.get("cells", [])
		ok = bool(res.get("ok", false))
		reason = String(res.get("reason", ""))
		cost = def.get("cost", {})
		if ok and ts != null and not ts.can_afford(cost):
			ok = false
			reason = _short_of(ts, cost)
		if not ok and reason == "":
			reason = "Cannot build here"
	_update_ghost()


## {def_id, ok, reason, pos, rot_steps, cost} (+ wall extras) or {} when inactive.
func get_state() -> Dictionary:
	if not active:
		return {}
	var st := {def_id = def_id, ok = ok, reason = reason, pos = pos, rot_steps = rot, cost = cost,
		is_wall_line = is_line, wall_from = wall_from}
	if in_wall_drag():
		st.segments = wall_preview.get("positions", []).size()
	return st


## Draws footprint / wall preview / tower range into the overlay.
func draw(overlay) -> void:
	if not active:
		return
	var col := OK_COLOR if ok else BAD_COLOR
	var line_col := Color(col.r, col.g, col.b, 0.95)
	if in_wall_drag():
		var from: Vector3 = wall_from
		var positions: Array = wall_preview.get("positions", [])
		var valid: Array = wall_preview.get("valid", [])
		var half := Vector3(World.CELL * 0.5, 1.4, World.CELL * 0.5)
		for i in positions.size():
			var good: bool = i >= valid.size() or bool(valid[i])
			overlay.box(positions[i], half, OK_COLOR if good else BAD_COLOR)
		overlay.line(from, pos, line_col, 0.3, positions.is_empty())
		overlay.decal(from, 1.3, line_col, overlay.Style.BUILD)
		overlay.decal(pos, 1.3, line_col, overlay.Style.BUILD)
		return
	var half2 := half_extents()
	overlay.rect_fill(pos, half2, Color(col.r, col.g, col.b, 0.22))
	overlay.rect(pos, half2, line_col, 0.2)
	# Front marker so rotation reads at a glance.
	var front := Vector3(0, 0, 1).rotated(Vector3.UP, -rot * PI * 0.5)
	var depth := half2.y if rot % 2 == 0 else half2.x
	overlay.arrow(pos + front * depth, front, 1.8, line_col, 0.35)
	var atk: Dictionary = def.get("attack", {})
	if atk.has("range"):
		overlay.circle(pos, float(atk.range), Color(1, 1, 1, 0.35), 0.2, true)
	var supply := float(def.get("supply_radius", 0.0))
	if supply > 0.0:
		overlay.circle(pos, supply, Color(0.95, 0.8, 0.3, 0.35), 0.2, true)
	var aura: Dictionary = def.get("aura", {})
	if aura.has("radius"):
		overlay.circle(pos, float(aura.radius), Color(0.7, 0.85, 1.0, 0.35), 0.2, true)


func _short_of(ts, c: Dictionary) -> String:
	var missing: StringName = ts.missing_for(c)
	return "Not enough %s" % Defs.RESOURCE_NAMES.get(missing, String(missing))


func _update_ghost() -> void:
	if in_wall_drag():
		if _ghost != null:
			_ghost.visible = false
		return
	if _ghost == null or (_ghost_baked_rot and _ghost_rot != rot):
		_build_ghost()
	if _ghost == null:
		return
	_ghost.visible = true
	_ghost.global_position = pos
	if not _ghost_baked_rot:
		_ghost.rotation = Vector3(0.0, -rot * PI * 0.5, 0.0)
	_ghost_mat.albedo_color = OK_COLOR if ok else BAD_COLOR


func _build_ghost() -> void:
	_free_ghost()
	_ghost_rot = rot
	_ghost_baked_rot = false
	var made = null
	if Game.economy != null and Game.economy.has_method("make_ghost_mesh"):
		made = Game.economy.make_ghost_mesh(def_id, rot)
		_ghost_baked_rot = made != null
	if made is Node3D:
		_ghost = made
	elif made is Mesh:
		var mi := MeshInstance3D.new()
		mi.mesh = made
		_ghost = mi
	else:
		_ghost_baked_rot = false
		var s: Vector2i = def.get("size", Vector2i.ONE)
		var height := 3.0 if def.get("is_wall", false) else clampf(1.6 + 0.7 * maxf(s.x, s.y), 2.2, 5.0)
		var box := BoxMesh.new()
		box.size = Vector3(s.x * World.CELL - 0.2, height, s.y * World.CELL - 0.2)
		var mi2 := MeshInstance3D.new()
		mi2.mesh = box
		mi2.position = Vector3(0.0, height * 0.5, 0.0)
		_ghost = Node3D.new()
		_ghost.add_child(mi2)
	_ghost.name = "PlacementGhost"
	_tint(_ghost)
	if _ghost.get_parent() == null:
		_owner.add_child(_ghost)


func _tint(node: Node) -> void:
	if node is GeometryInstance3D:
		node.material_override = _ghost_mat
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for c in node.get_children():
		_tint(c)


func _free_ghost() -> void:
	if _ghost != null and is_instance_valid(_ghost):
		_ghost.queue_free()
	_ghost = null
