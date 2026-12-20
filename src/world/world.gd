class_name World
extends Node3D
## STUB — replaced by the World agent. The public API below is the contract.
## World = terrain, navigation grid, cover, trees, fog of war.
## Coordinates: XZ ground plane, +Y up, map spans [0, map_size] on X and Z.

const CELL := 2.0   # metres per grid cell

var map_size: Vector2 = Vector2(256, 256)       # metres
var grid_size: Vector2i = Vector2i(128, 128)    # cells
## Filled by setup():
##   start_positions: Array[Vector3]  (index = team id; flat, buildable ground)
##   resource_sites:  Array[{kind: StringName (Defs.resource_nodes key), pos: Vector3, amount: float}]
##   points_of_interest: Array[{kind: StringName, pos: Vector3}]  (fords, hills, chokepoints — for AI)
var map_data: Dictionary = {}

var _blocked: Dictionary = {}


func setup(config: Dictionary) -> void:
	var s: float = {&"small": 192.0, &"medium": 256.0, &"large": 320.0}.get(config.get("map_size", &"medium"), 256.0)
	map_size = Vector2(s, s)
	grid_size = Vector2i(int(s / CELL), int(s / CELL))
	map_data = {
		start_positions = [Vector3(40, 0, 40), Vector3(s - 40, 0, s - 40), Vector3(s - 40, 0, 40), Vector3(40, 0, s - 40)],
		resource_sites = [],
		points_of_interest = [],
	}

# --- terrain ---
func get_height(x: float, z: float) -> float:
	return 0.0

func snap_to_ground(pos: Vector3) -> Vector3:
	return Vector3(pos.x, get_height(pos.x, pos.z), pos.z)

func clamp_to_map(pos: Vector3, margin: float = 1.0) -> Vector3:
	return Vector3(clampf(pos.x, margin, map_size.x - margin), pos.y, clampf(pos.z, margin, map_size.y - margin))

## &"grass" | &"forest" | &"road" | &"ford" | &"water" | &"rock" | &"mud"
func get_terrain_type(pos: Vector3) -> StringName:
	return &"grass"

## Movement speed multiplier of the ground at pos (road > 1, forest/ford/mud < 1).
func get_speed_mult(pos: Vector3) -> float:
	return 1.0

## Intersects a ray with the terrain. Returns Vector3 or null.
func raycast_ground(origin: Vector3, dir: Vector3):
	if absf(dir.y) < 0.0001:
		return null
	var t := -origin.y / dir.y
	return origin + dir * t if t > 0.0 else null

# --- grid ---
func world_to_cell(pos: Vector3) -> Vector2i:
	return Vector2i(int(floor(pos.x / CELL)), int(floor(pos.z / CELL)))

func cell_to_world(cell: Vector2i) -> Vector3:
	return snap_to_ground(Vector3((cell.x + 0.5) * CELL, 0, (cell.y + 0.5) * CELL))

func in_bounds(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < grid_size.x and cell.y < grid_size.y

func is_walkable(cell: Vector2i) -> bool:
	return in_bounds(cell) and not _blocked.has(cell)

## Walkable, not too steep, no tree/rock/water/structure.
func is_buildable(cell: Vector2i) -> bool:
	return is_walkable(cell)

## Structures call this when placed/destroyed. `kind`: &"building" | &"wall" | &"gate_open" | &"gate_closed".
## Blocked cells stop movement and line of sight (walls) and grant cover to adjacent cells.
## `team` matters for gates: gate cells stay walkable for paths requested with opts.team == team.
func set_cells_blocked(cells: Array, blocked: bool, kind: StringName = &"building", team: int = -1) -> void:
	for c in cells:
		if blocked:
			_blocked[c] = kind
		else:
			_blocked.erase(c)

# --- navigation ---
## Path of ground points from `from` to `to` (inclusive of destination, or the
## nearest reachable point). opts: {team: int (own gates are passable), allow_partial = true,
## size: float (unit radius; siege engines need wider gaps)}. Empty if impossible.
func find_path(from: Vector3, to: Vector3, opts: Dictionary = {}) -> PackedVector3Array:
	return PackedVector3Array([snap_to_ground(to)])

func find_nearest_walkable(pos: Vector3, max_radius: float = 20.0) -> Vector3:
	return snap_to_ground(pos)

func is_reachable(from: Vector3, to: Vector3, team: int = -1) -> bool:
	return true

## True if no wall/structure/dense terrain blocks a straight line (for ranged fire and sight).
func line_of_sight(a: Vector3, b: Vector3) -> bool:
	return true

# --- cover ---
## 0..1 protection from ranged fire at `pos` against a threat coming FROM `threat_pos`.
func get_cover(pos: Vector3, threat_pos: Vector3) -> float:
	return 0.0

## Best covered walkable spot within radius against threat_pos. Vector3 or null.
func find_cover_near(pos: Vector3, threat_pos: Vector3, radius: float = 10.0):
	return null

# --- trees (wood source, destructible, flammable) ---
func find_nearest_tree(pos: Vector3, max_dist: float = 40.0) -> int:
	return -1

func is_tree_alive(tree_id: int) -> bool:
	return false

func get_tree_pos(tree_id: int) -> Vector3:
	return Vector3.ZERO

## Removes up to `amount` wood from the tree; returns wood actually taken. Fells it at 0.
func harvest_tree(tree_id: int, amount: float) -> float:
	return 0.0

func ignite_tree(tree_id: int) -> void:
	pass

## Splinters / flattens trees (boulders, collapsing walls). Returns number destroyed.
func damage_trees_in_radius(pos: Vector3, radius: float) -> int:
	return 0

## Sets fire to flammable terrain features near pos (fire arrows, fire pots).
func ignite_area(pos: Vector3, radius: float) -> void:
	pass

# --- fog of war ---
func is_visible_to(team: int, pos: Vector3) -> bool:
	return true

func is_explored(team: int, pos: Vector3) -> bool:
	return true

## Low-res image for the minimap (terrain colours, 1 px per cell). May be null in the stub.
func get_minimap_texture() -> Texture2D:
	return null

## Fog texture for the minimap for `team` (R8: 0 unexplored, ~0.5 explored, 1 visible), or null.
func get_fog_texture(team: int) -> Texture2D:
	return null
