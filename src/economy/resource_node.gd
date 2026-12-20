class_name ResourceNode
extends Node3D
## A mineable deposit (stone/iron/gold/berries) that visibly shrinks as it is worked.
## Groups: "resource_nodes", "selectable" (as command target only; team = -1).

const Models := preload("res://src/economy/models.gd")
const Mats := preload("res://src/economy/eco_materials.gd")

var entity_kind: StringName = &"resource"
var kind: StringName             # Defs.resource_nodes key
var resource: StringName         # &"food" | &"stone" | &"iron" | &"gold"
var amount: float = 0.0
var max_amount: float = 0.0
var team: int = -1
var def_id: StringName
var def: Dictionary
var cells: Array = []            # Array[Vector2i] reserved against building
var blocks_movement: bool = false
var eco = null

var _mesh_inst: MeshInstance3D
var _shown_frac := -1.0
var _depleted := false


func setup(p_kind: StringName, pos: Vector3, p_amount: float = -1.0) -> void:
	kind = p_kind
	def_id = p_kind
	def = Defs.resource_nodes.get(kind, {})
	resource = def.get("resource", &"stone")
	amount = p_amount if p_amount > 0.0 else float(def.get("amount", 1000.0))
	max_amount = amount
	blocks_movement = resource != &"food"
	# 2x2 cells centred on the nearest grid corner
	var cx := int(round(pos.x / World.CELL))
	var cz := int(round(pos.z / World.CELL))
	cells = [Vector2i(cx - 1, cz - 1), Vector2i(cx, cz - 1), Vector2i(cx - 1, cz), Vector2i(cx, cz)]
	var p := Vector3(cx * World.CELL, pos.y, cz * World.CELL)
	global_position = Game.world.snap_to_ground(p) if Game.world else p
	add_to_group("resource_nodes")
	add_to_group("selectable")
	var variant := absi(cx * 7 + cz * 13)
	_mesh_inst = MeshInstance3D.new()
	_mesh_inst.mesh = Models.node_mesh(kind, variant).mesh
	_mesh_inst.material_override = Mats.building()
	_mesh_inst.rotation.y = (variant % 8) * PI * 0.25
	add_child(_mesh_inst)
	_update_visual()

func is_alive() -> bool:
	return amount > 0.0

func get_center() -> Vector3:
	return global_position

func get_radius() -> float:
	return 2.0

func get_display_name() -> String:
	return def.get("name", "Deposit")

func get_health_fraction() -> float:
	return clampf(amount / max_amount, 0.0, 1.0) if max_amount > 0.0 else 0.0

## Deposits cannot be damaged; present for the shared entity contract.
func take_damage(_amount: float, _dmg_type: StringName, _source = null, _hit_pos = null) -> void:
	pass

## Takes up to `want`; returns amount actually removed.
func harvest(want: float) -> float:
	if _depleted or want <= 0.0:
		return 0.0
	var got := minf(want, amount)
	amount -= got
	if amount <= 0.0001:
		amount = 0.0
		_deplete()
	elif absf(get_health_fraction() - _shown_frac) > 0.04:
		_update_visual()
	return got

## Walkable point beside the deposit nearest to `from`.
func get_approach_point(from: Vector3) -> Vector3:
	var dir := from - global_position
	dir.y = 0.0
	dir = dir.normalized() if dir.length() > 0.05 else Vector3(0, 0, 1)
	var p := global_position + dir * (get_radius() + 0.9 if blocks_movement else 1.2)
	if Game.world == null:
		return p
	if blocks_movement and not Game.world.is_walkable(Game.world.world_to_cell(p)):
		return Game.world.find_nearest_walkable(p, 8.0)
	return Game.world.snap_to_ground(p)

func _update_visual() -> void:
	_shown_frac = get_health_fraction()
	var s := 0.4 + 0.6 * _shown_frac
	_mesh_inst.scale = Vector3(lerpf(0.65, 1.0, _shown_frac), s, lerpf(0.65, 1.0, _shown_frac))

func _deplete() -> void:
	_depleted = true
	remove_from_group("resource_nodes")
	remove_from_group("selectable")
	if eco:
		eco._on_node_depleted(self)
	Events.resource_node_depleted.emit(self)
	if is_inside_tree():
		var tw := create_tween()
		tw.tween_property(_mesh_inst, "scale", Vector3(0.5, 0.02, 0.5), 1.2)
		tw.tween_callback(queue_free)
	else:
		queue_free()
