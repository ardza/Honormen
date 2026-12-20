class_name ResourceNode
extends Node3D
## STUB — replaced by the Economy agent. A mineable deposit (stone/iron/gold/berries).
## Groups: "resource_nodes", "selectable" (as command target only; team = -1).

var entity_kind: StringName = &"resource"
var kind: StringName             # Defs.resource_nodes key
var resource: StringName         # &"food" | &"stone" | &"iron" | &"gold"
var amount: float = 0.0
var team: int = -1


func setup(p_kind: StringName, pos: Vector3, p_amount: float = -1.0) -> void:
	kind = p_kind
	var d: Dictionary = Defs.resource_nodes.get(kind, {})
	resource = d.get("resource", &"stone")
	amount = p_amount if p_amount > 0.0 else d.get("amount", 1000.0)
	global_position = pos
	add_to_group("resource_nodes")

func is_alive() -> bool:
	return amount > 0.0

func get_center() -> Vector3:
	return global_position

func get_radius() -> float:
	return 2.0

func get_display_name() -> String:
	return Defs.resource_nodes.get(kind, {}).get("name", "Deposit")

func get_health_fraction() -> float:
	return 1.0

## Takes up to `want`; returns amount actually removed.
func harvest(want: float) -> float:
	var got := minf(want, amount)
	amount -= got
	return got
