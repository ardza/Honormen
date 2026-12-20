class_name Economy
extends Node3D
## STUB — replaced by the Economy agent. Owns buildings, resource nodes,
## construction, production, worker task logic, supply lines, fire, population.

const BuildingScript := preload("res://src/economy/building.gd")
const ResourceNodeScript := preload("res://src/economy/resource_node.gd")


func setup(config: Dictionary) -> void:
	for site in Game.world.map_data.get("resource_sites", []):
		var n = ResourceNodeScript.new()
		add_child(n)
		n.setup(site.kind, site.pos, site.get("amount", -1.0))

# --- placement ---
## Snaps pos to the grid for the def's (rotated) footprint.
func snap_placement(def_id: StringName, pos: Vector3, rot_steps: int = 0) -> Vector3:
	return Game.world.snap_to_ground(pos)

## {ok: bool, reason: String, cells: Array[Vector2i], pos: Vector3 (snapped)}
## Checks bounds, buildable cells, fog/explored, `requires`, unique.
func can_place(def_id: StringName, team: int, pos: Vector3, rot_steps: int = 0) -> Dictionary:
	return {ok = true, reason = "", cells = [], pos = pos}

## Raw placement: no cost, no checks. prebuilt=true skips construction.
func place_building(def_id: StringName, team: int, pos: Vector3, rot_steps: int = 0, prebuilt: bool = false):
	var b = BuildingScript.new()
	add_child(b)
	b.setup(def_id, team, Game.world.snap_to_ground(pos), rot_steps, prebuilt)
	Events.building_placed.emit(b)
	if prebuilt:
		Events.building_completed.emit(b)
	return b

## Player/AI entry point: validates, spends, lays a foundation and sends `builders`
## (worker squads) to build it. Returns the Building or null (emits Events.alert on failure
## for the player team).
func request_build(def_id: StringName, team: int, pos: Vector3, rot_steps: int = 0, builders: Array = []):
	return place_building(def_id, team, pos, rot_steps, false)

## Wall dragging: lays wall segments on the cells from `from` to `to`. Returns Array of Buildings.
func request_wall_line(def_id: StringName, team: int, from: Vector3, to: Vector3, builders: Array = []) -> Array:
	return []

## Preview for wall dragging: {cells: Array[Vector2i], positions: Array[Vector3], valid: Array[bool], cost: Dictionary}
func preview_wall_line(def_id: StringName, team: int, from: Vector3, to: Vector3) -> Dictionary:
	return {cells = [], positions = [], valid = [], cost = {}}

## Can `team` build this def at all right now? {ok, reason} (tech/requires/unique; not cost).
func is_unlocked(def_id: StringName, team: int) -> Dictionary:
	return {ok = true, reason = ""}

# --- queries ---
func get_buildings(team: int = -1) -> Array:
	var out := []
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.is_alive() and (team < 0 or b.team == team):
			out.append(b)
	return out

func query_buildings(pos: Vector3, radius: float, team: int = -1) -> Array:
	var out := []
	for b in get_buildings(team):
		if b.get_center().distance_to(pos) <= radius + b.get_radius():
			out.append(b)
	return out

## Constructed buildings of a def for a team.
func get_buildings_of(team: int, def_id: StringName, include_unfinished: bool = false) -> Array:
	var out := []
	for b in get_buildings(team):
		if b.def_id == def_id and (include_unfinished or b.is_constructed):
			out.append(b)
	return out

func get_keep(team: int):
	var k := get_buildings_of(team, &"keep", true)
	return k[0] if not k.is_empty() else null

func get_resource_nodes() -> Array:
	var out := []
	for n in get_tree().get_nodes_in_group("resource_nodes"):
		if n.is_alive():
			out.append(n)
	return out

## Nearest live deposit yielding `resource` (&"food"/&"stone"/&"iron"/&"gold"), or null.
func find_resource_node(resource: StringName, from: Vector3, max_dist: float = 9999.0):
	return null

## Nearest constructed drop-off for a resource kind, or null.
func find_dropoff(team: int, resource: StringName, from: Vector3):
	return null

# --- workers ---
## Runs one tick of a worker/cart order (see Squad.order). Returns true when the order is finished.
func process_worker_order(squad, order: Dictionary, delta: float) -> bool:
	return true

## High-level helper used by player input and AI: sends a worker to the most sensible job for
## `target` (ResourceNode -> gather, unfinished Building -> build, damaged -> repair,
## farm -> work it, tree_id via {tree_id}) .
func assign_worker(squad, target) -> void:
	pass

## Send worker to gather a resource kind from the nearest source (AI convenience). Returns success.
func auto_gather(squad, resource: StringName) -> bool:
	return false

## Worker squads of a team with no job.
func get_idle_workers(team: int) -> Array:
	return []

## {food: n, wood: n, stone: n, iron: n, gold: n, build: n, idle: n} worker counts.
func get_worker_allocation(team: int) -> Dictionary:
	return {}

# --- supply ---
## 0..1 how well supplied a position is for a team (0 = out of range of any stocked source).
func get_supply_at(team: int, pos: Vector3) -> float:
	return 1.0

## Buildings acting as supply sources for a team (keep + depots).
func get_supply_sources(team: int) -> Array:
	return []

# --- trade ---
## Gold gained per 100 units sold / gold cost per 100 units bought.
func get_trade_rates(team: int) -> Dictionary:
	return {sell = 40.0, buy = 100.0}
