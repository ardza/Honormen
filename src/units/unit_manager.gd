class_name UnitManager
extends Node3D
## STUB — replaced by the Units agent. Owns all squads, projectiles and combat queries.

const SquadScript := preload("res://src/units/squad.gd")


func setup(config: Dictionary) -> void:
	pass

## opts: {veterancy: int, count: int (override soldier count), facing: Vector3, rally: Vector3}
func spawn_squad(def_id: StringName, team: int, pos: Vector3, opts: Dictionary = {}):
	var s = SquadScript.new()
	add_child(s)
	s.setup(def_id, team, Game.world.snap_to_ground(pos), opts)
	Events.squad_spawned.emit(s)
	return s

## Living squads; team = -1 for all.
func get_squads(team: int = -1) -> Array:
	var out := []
	for s in get_tree().get_nodes_in_group("squads"):
		if s.is_alive() and (team < 0 or s.team == team):
			out.append(s)
	return out

## Living squads whose centre is within radius. team = -1 for all teams.
func query_squads(pos: Vector3, radius: float, team: int = -1) -> Array:
	var out := []
	for s in get_squads(team):
		if s.get_center().distance_to(pos) <= radius + s.get_radius():
			out.append(s)
	return out

## Living enemy squads of `team` within radius.
func query_enemies(pos: Vector3, radius: float, team: int) -> Array:
	var out := []
	for s in get_squads():
		if Game.is_enemy(team, s.team) and s.get_center().distance_to(pos) <= radius + s.get_radius():
			out.append(s)
	return out

## Launch a ballistic projectile. target: Node (squad/building) or Vector3.
## spec: {damage, type, projectile: &"arrow"|&"bolt"|&"boulder"|&"fire_pot", accuracy, splash?, fire?: bool, armor_pierce?}
func fire_projectile(from: Vector3, target, spec: Dictionary, team: int, source = null) -> void:
	pass

## Damages squads (and buildings, via Game.economy) in a radius. Friendly fire if team_filter = -1.
func apply_area_damage(pos: Vector3, radius: float, damage: float, dmg_type: StringName, source = null, team_filter: int = -1) -> void:
	pass

## Sum of a rough combat value of living squads (AI strength estimates).
func get_army_strength(team: int, pos = null, radius: float = 0.0) -> float:
	return float(get_squads(team).size())
