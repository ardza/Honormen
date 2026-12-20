extends Node
## Autoload "Defs": read-only access to the data tables in res://src/data.

const _Units := preload("res://src/data/units.gd")
const _Buildings := preload("res://src/data/buildings.gd")
const _Techs := preload("res://src/data/techs.gd")

const RESOURCES: Array[StringName] = [&"food", &"wood", &"stone", &"iron", &"gold"]
const RESOURCE_NAMES := {&"food": "Food", &"wood": "Wood", &"stone": "Stone", &"iron": "Iron", &"gold": "Gold"}
const RESOURCE_COLORS := {
	&"food": Color("d9a441"), &"wood": Color("8a5a2b"), &"stone": Color("9a9a94"),
	&"iron": Color("6f7f8f"), &"gold": Color("e8c547"),
}
const DAMAGE_TYPES: Array[StringName] = [&"slash", &"pierce", &"blunt", &"siege", &"fire"]
const MAX_POP := 200

var units: Dictionary = _Units.UNITS
var abilities: Dictionary = _Units.ABILITIES
var formations: Dictionary = _Units.FORMATIONS
var stances: Dictionary = _Units.STANCES
var buildings: Dictionary = _Buildings.BUILDINGS
var build_menu: Dictionary = _Buildings.BUILD_MENU
var resource_nodes: Dictionary = _Buildings.RESOURCE_NODES
var techs: Dictionary = _Techs.TECHS


func unit(id: StringName) -> Dictionary:
	return units.get(id, {})


func building(id: StringName) -> Dictionary:
	return buildings.get(id, {})


func tech(id: StringName) -> Dictionary:
	return techs.get(id, {})


func ability(id: StringName) -> Dictionary:
	return abilities.get(id, {})


## Any def (unit, building or tech) by id; {} if unknown.
func any(id: StringName) -> Dictionary:
	if units.has(id):
		return units[id]
	if buildings.has(id):
		return buildings[id]
	return techs.get(id, {})


func cost_of(id: StringName) -> Dictionary:
	return any(id).get("cost", {})


func cost_to_text(cost: Dictionary) -> String:
	var parts: PackedStringArray = []
	for r in RESOURCES:
		var v: float = cost.get(r, cost.get(String(r), 0))
		if v > 0:
			parts.append("%d %s" % [int(v), RESOURCE_NAMES[r]])
	return ", ".join(parts)
