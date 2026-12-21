class_name World
extends Node3D
## Terrain, navigation grid, pathfinding, cover, trees, fog of war.
## World coordinates: XZ ground plane, +Y up, map spans [0, map_size] on X and Z.
##
## Implementation is split into helpers in this folder:
##   world_gen.gd    procedural map (heights, river, roads, forests, resources)
##   world_grid.gd   per-cell data, A*, components, line of sight, cover
##   world_trees.gd  trees (MultiMesh, harvesting, fire)
##   world_fog.gd    per-team fog of war
##   world_render.gd terrain / water / lighting / decoration / minimap

const Gen := preload("res://src/world/world_gen.gd")
const GridScript := preload("res://src/world/world_grid.gd")
const TreesScript := preload("res://src/world/world_trees.gd")
const FogScript := preload("res://src/world/world_fog.gd")
const RenderScript := preload("res://src/world/world_render.gd")

const CELL := 2.0   # metres per grid cell
const MAP_SIZES := {&"small": 192.0, &"medium": 256.0, &"large": 320.0}

var map_size: Vector2 = Vector2(256, 256)       # metres
var grid_size: Vector2i = Vector2i(128, 128)    # cells
## Filled by setup():
##   start_positions: Array[Vector3]  (index = team id; flat, buildable ground; 4 entries)
##   resource_sites:  Array[{kind: StringName (Defs.resource_nodes key), pos: Vector3, amount: float,
##                           zone: &"start"|&"contested", start: int (owning start or -1)}]
##   points_of_interest: Array[{kind: StringName, pos: Vector3}]
##                           kinds: &"ford" &"hill" &"chokepoint" &"forest" &"centre"
##   roads: Array[PackedVector3Array], river: PackedVector3Array, water_level: float, seed: int
var map_data: Dictionary = {}

## Helpers (public for tooling/tests; other systems should use the methods below).
var grid = null
var trees = null
var fog = null
var renderer = null
var generation_msec: int = 0
var water_level: float = 0.0


func setup(config: Dictionary) -> void:
	var t0 := Time.get_ticks_msec()
	var s: float = MAP_SIZES.get(config.get("map_size", &"medium"), 256.0)
	map_size = Vector2(s, s)
	grid_size = Vector2i(int(s / CELL), int(s / CELL))
	var gen := Gen.new()
	gen.generate(int(config.get("map_seed", 0)), s)
	water_level = gen.water_level
	grid = GridScript.new()
	grid.init_from(gen)
	var roads3: Array = []
	for line: PackedVector2Array in gen.roads:
		var l3 := PackedVector3Array()
		for k in range(0, line.size(), 4):
			l3.append(Vector3(line[k].x, gen.height_at(line[k].x, line[k].y), line[k].y))
		roads3.append(l3)
	var river3 := PackedVector3Array()
	for p in gen.river_line:
		river3.append(Vector3(p.x, water_level, p.y))
	map_data = {
		start_positions = gen.starts.duplicate(),
		resource_sites = gen.sites,
		points_of_interest = gen.pois,
		roads = roads3,
		river = river3,
		water_level = water_level,
		seed = gen.map_seed,
	}
	renderer = RenderScript.new()
	renderer.name = "Render"
	add_child(renderer)
	renderer.setup(self, gen)
	trees = TreesScript.new()
	trees.name = "Trees"
	add_child(trees)
	trees.setup(self, gen, renderer.mat_foliage)
	renderer.build_minimap()
	fog = FogScript.new()
	fog.name = "Fog"
	add_child(fog)
	fog.setup(self, config)
	renderer.set_fog_textures(fog.tex_prev, fog.tex_curr)
	generation_msec = Time.get_ticks_msec() - t0


# --- internal hooks used by the helpers ---
func notify_cell_changed(idx: int) -> void:
	if renderer != null:
		renderer.mark_cell_dirty(idx)

func scorch_cell(idx: int) -> void:
	if renderer != null:
		renderer.scorch_cell(idx)

## Debug: `false` draws the world fully lit while the fog simulation keeps running.
func set_fog_shading(on: bool) -> void:
	if renderer == null or fog == null:
		return
	if on:
		renderer.set_fog_textures(fog.tex_prev, fog.tex_curr)
	else:
		renderer.set_fog_textures(null, null)

func set_fog_blend(b: float) -> void:
	if renderer != null:
		renderer.set_fog_blend(b)


# --- terrain ---
func get_height(x: float, z: float) -> float:
	return grid.get_height(x, z)

func snap_to_ground(pos: Vector3) -> Vector3:
	return Vector3(pos.x, grid.get_height(pos.x, pos.z), pos.z)

func clamp_to_map(pos: Vector3, margin: float = 1.0) -> Vector3:
	return Vector3(clampf(pos.x, margin, map_size.x - margin), pos.y, clampf(pos.z, margin, map_size.y - margin))

## &"grass" | &"forest" | &"road" | &"ford" | &"water" | &"rock" | &"mud"
func get_terrain_type(pos: Vector3) -> StringName:
	return GridScript.TYPE_NAMES[grid.type_at(grid.cell_index(pos))]

## Movement speed multiplier of the ground at pos (road > 1, forest/ford/mud < 1).
func get_speed_mult(pos: Vector3) -> float:
	return GridScript.SPEED[grid.type_at(grid.cell_index(pos))]

## Intersects a ray with the terrain. Returns Vector3 or null.
func raycast_ground(origin: Vector3, dir: Vector3):
	return grid.raycast_ground(origin, dir)

## Relative height of from_pos over to_pos, -1..1 (+1 = about 5 m or more above).
func get_height_advantage(from_pos: Vector3, to_pos: Vector3) -> float:
	return grid.get_height_advantage(from_pos, to_pos)

## Terrain gradient magnitude (0 = flat, 0.8 = steepest walkable) at pos.
func get_slope(pos: Vector3) -> float:
	return grid.slope[grid.cell_index(pos)]

# --- grid ---
func world_to_cell(pos: Vector3) -> Vector2i:
	return Vector2i(int(floor(pos.x / CELL)), int(floor(pos.z / CELL)))

func cell_to_world(cell: Vector2i) -> Vector3:
	return snap_to_ground(Vector3((cell.x + 0.5) * CELL, 0, (cell.y + 0.5) * CELL))

func in_bounds(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < grid_size.x and cell.y < grid_size.y

func is_walkable(cell: Vector2i) -> bool:
	return in_bounds(cell) and grid.pass_n[cell.x + cell.y * grid_size.x] != 0

## Walkable, not too steep, no tree/rock/water/structure.
func is_buildable(cell: Vector2i) -> bool:
	return in_bounds(cell) and grid.is_buildable_idx(cell.x + cell.y * grid_size.x)

## Structures call this when placed/destroyed. `kind`: &"building" | &"wall" | &"gate_open" | &"gate_closed".
## Blocked cells stop movement and line of sight (walls) and grant cover to adjacent cells.
## `team` matters for gates: gate cells stay walkable for paths requested with opts.team == team.
func set_cells_blocked(cells: Array, blocked: bool, kind: StringName = &"building", team: int = -1) -> void:
	grid.set_blocked(cells, blocked, kind, team)

## &"" | &"building" | &"wall" | &"gate_closed" | &"gate_open" for a cell.
func get_blocker_kind(cell: Vector2i) -> StringName:
	if not in_bounds(cell):
		return &""
	return [&"", &"building", &"wall", &"gate_closed", &"gate_open"][grid.blocker[cell.x + cell.y * grid_size.x]]

# --- navigation ---
## Path of ground points from `from` to `to` (inclusive of destination, or the
## nearest reachable point). opts: {team: int (own gates are passable), allow_partial = true,
## size: float (unit radius; siege engines need wider gaps)}. Empty if impossible.
func find_path(from: Vector3, to: Vector3, opts: Dictionary = {}) -> PackedVector3Array:
	return grid.find_path(from, to, opts)

func find_nearest_walkable(pos: Vector3, max_radius: float = 20.0) -> Vector3:
	return grid.find_nearest_walkable(pos, max_radius)

func is_reachable(from: Vector3, to: Vector3, team: int = -1) -> bool:
	return grid.is_reachable(from, to, team)

## True if no wall/structure/dense terrain blocks a straight line (for ranged fire and sight).
func line_of_sight(a: Vector3, b: Vector3) -> bool:
	return grid.line_of_sight(a, b)

# --- cover ---
## 0..1 protection from ranged fire at `pos` against a threat coming FROM `threat_pos`.
func get_cover(pos: Vector3, threat_pos: Vector3) -> float:
	return grid.get_cover(pos, threat_pos)

## Best covered walkable spot within radius against threat_pos. Vector3 or null.
func find_cover_near(pos: Vector3, threat_pos: Vector3, radius: float = 10.0):
	return grid.find_cover_near(pos, threat_pos, radius)

# --- trees (wood source, destructible, flammable) ---
func find_nearest_tree(pos: Vector3, max_dist: float = 40.0) -> int:
	return trees.find_nearest(pos, max_dist)

func is_tree_alive(tree_id: int) -> bool:
	return trees.is_alive(tree_id)

func is_tree_burning(tree_id: int) -> bool:
	return trees.is_burning(tree_id)

func get_tree_pos(tree_id: int) -> Vector3:
	return trees.get_pos(tree_id)

## Wood left in a living tree (0 if felled/burning).
func get_tree_wood(tree_id: int) -> float:
	return trees.get_wood(tree_id)

func get_tree_count() -> int:
	return trees.count

## Ids of trees (any state) within radius; filter with is_tree_alive.
func get_trees_in_radius(pos: Vector3, radius: float) -> PackedInt32Array:
	return trees.ids_in_radius(pos, radius)

## Removes up to `amount` wood from the tree; returns wood actually taken. Fells it at 0.
func harvest_tree(tree_id: int, amount: float) -> float:
	return trees.harvest(tree_id, amount)

func ignite_tree(tree_id: int) -> void:
	trees.ignite(tree_id, true)

## Splinters / flattens trees (boulders, collapsing walls). Returns number destroyed.
func damage_trees_in_radius(pos: Vector3, radius: float) -> int:
	return trees.damage_in_radius(pos, radius)

## Sets fire to flammable terrain features near pos (fire arrows, fire pots).
func ignite_area(pos: Vector3, radius: float) -> void:
	trees.ignite_area(pos, radius)

# --- fog of war ---
func is_visible_to(team: int, pos: Vector3) -> bool:
	return fog.is_visible(team, pos)

func is_explored(team: int, pos: Vector3) -> bool:
	return fog.is_explored(team, pos)

func is_fog_enabled() -> bool:
	return fog.enabled

## Recomputes all teams' visibility right now instead of waiting for the next tick.
func update_fog_now() -> void:
	fog.update_now()

## Low-res image for the minimap (terrain colours, 1 px per cell); refreshed when trees fall or burn.
func get_minimap_texture() -> Texture2D:
	return renderer.minimap_tex

## Fog texture for the minimap for `team` (R8: 0 unexplored, ~0.5 explored, 1 visible).
func get_fog_texture(team: int) -> Texture2D:
	return fog.get_texture(team)
