class_name Building
extends Node3D
## STUB — replaced by the Economy agent. The public API below is the contract.
## Groups: "buildings", "selectable", "team_<id>".

var entity_kind: StringName = &"building"
var def_id: StringName
var def: Dictionary
var team: int = 0
var hp: float = 1.0
var max_hp: float = 1.0
var is_constructed: bool = false
var build_progress: float = 0.0      # 0..1
var cells: Array = []                # Array[Vector2i] occupied
var rot_steps: int = 0               # quarter turns
var is_open: bool = false            # gates
var rally_point = null               # Vector3 or null
var supply_stock: float = 0.0        # depots / keep
var _alive := true


func setup(p_def_id: StringName, p_team: int, pos: Vector3, p_rot_steps: int = 0, prebuilt: bool = false) -> void:
	def_id = p_def_id
	def = Defs.building(def_id)
	team = p_team
	rot_steps = p_rot_steps
	global_position = pos
	max_hp = def.get("hp", 100.0)
	hp = max_hp if prebuilt else max_hp * 0.1
	is_constructed = prebuilt
	build_progress = 1.0 if prebuilt else 0.0
	add_to_group("buildings")
	add_to_group("selectable")
	add_to_group("team_%d" % team)

func is_alive() -> bool:
	return _alive

func get_center() -> Vector3:
	return global_position

func get_radius() -> float:
	var s: Vector2i = def.get("size", Vector2i.ONE)
	return maxf(s.x, s.y) * World.CELL * 0.5

func get_display_name() -> String:
	return def.get("name", "Building")

func get_health_fraction() -> float:
	return hp / max_hp

func take_damage(amount: float, dmg_type: StringName, source = null, hit_pos = null) -> void:
	pass

## Called by builders: `work` is worker-seconds. Completes at build_progress 1.
func add_build_progress(work: float) -> void:
	pass

## Restore hp (repair). Returns hp actually restored.
func repair(amount: float) -> float:
	return 0.0

## Demolish immediately (player command); partial refund when unfinished.
func demolish() -> void:
	pass

## Nearest walkable ground point beside the footprint, as seen from `from`.
func get_approach_point(from: Vector3) -> Vector3:
	return global_position

# --- production / research ---
## Spends resources and pop. Returns false (and emits Events.alert) on failure.
func queue_production(unit_id: StringName) -> bool:
	return false

func queue_research(tech_id: StringName) -> bool:
	return false

## Cancels a queue entry with full refund.
func cancel_queue(index: int) -> void:
	pass

## [{id, kind: &"train"|&"research", progress: 0..1}]
func get_queue() -> Array:
	return []

func set_rally_point(pos: Vector3) -> void:
	rally_point = pos

## Everything this building can do right now, for menus and the AI:
## [{id, kind: &"train"|&"research"|&"special", name, desc, icon, cost: Dictionary,
##   enabled: bool, reason: String}]
## specials: &"toggle_gate", &"demolish", &"release_garrison", &"buy_<res>", &"sell_<res>"
func get_actions() -> Array:
	return []

## Executes an action id from get_actions(). Returns success.
func do_action(action_id: StringName) -> bool:
	return false

# --- misc ---
func ignite(intensity: float = 1.0) -> void:
	pass

func is_burning() -> bool:
	return false

func toggle_gate() -> void:
	pass

## Called by a squad that reached this building on a &"garrison" order. Returns false if full/not allowed.
func garrison_squad(squad) -> bool:
	return false

func get_garrison() -> Array:
	return []

func release_garrison() -> void:
	pass

## Workers currently assigned (farms).
func get_worker_count() -> int:
	return 0
