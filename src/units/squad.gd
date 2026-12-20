class_name Squad
extends Node3D
## STUB — replaced by the Units agent. The public API below is the contract.
## A Squad is the selectable/commandable unit: a group of individually
## simulated soldiers sharing orders, formation, morale and supply.
## Groups: "squads", "selectable", "team_<id>".

var entity_kind: StringName = &"squad"
var def_id: StringName
var def: Dictionary
var team: int = 0
var morale: float = 100.0        # 0..100; routs when broken
var supply: float = 1.0          # 0..1; WRITTEN by Economy's supply system, read here for penalties
var ammo: int = 0                # ranged shots left per squad pool; refilled by Economy via resupply()
var veterancy: int = 0           # 0..3
var formation: StringName = &"line"
var stance: StringName = &"defensive"
var is_routing: bool = false
var carried: Dictionary = {kind = &"", amount = 0.0}   # workers / carts; managed by Economy
var _alive := true
var _order: Dictionary = {type = &"idle"}
var _target_pos: Vector3


func setup(p_def_id: StringName, p_team: int, pos: Vector3, opts: Dictionary = {}) -> void:
	def_id = p_def_id
	def = Defs.unit(def_id)
	team = p_team
	global_position = pos
	_target_pos = pos
	ammo = def.get("ranged", {}).get("ammo", 0)
	add_to_group("squads")
	add_to_group("selectable")
	add_to_group("team_%d" % team)

func is_alive() -> bool:
	return _alive

func get_center() -> Vector3:
	return global_position

## Bounding radius of the formation (selection ring, range checks).
func get_radius() -> float:
	return 2.0

func get_soldier_count() -> int:
	return def.get("count", 1) if _alive else 0

func get_max_soldiers() -> int:
	return def.get("count", 1)

## Total remaining hp / total max hp across the squad.
func get_health_fraction() -> float:
	return 1.0 if _alive else 0.0

func get_display_name() -> String:
	return def.get("name", "Squad")

## World positions of living soldiers (selection outlines, minimap dots, VFX).
func get_soldier_positions() -> PackedVector3Array:
	return PackedVector3Array([global_position])

func get_facing() -> Vector3:
	return -global_transform.basis.z

func get_max_ammo() -> int:
	return def.get("ranged", {}).get("ammo", 0)

## Squad-level damage entry point (area effects, towers). hit_pos picks the nearest soldier(s).
func take_damage(amount: float, dmg_type: StringName, source = null, hit_pos = null) -> void:
	pass

## Kills the whole squad immediately (debug / scripted).
func destroy() -> void:
	if not _alive:
		return
	_alive = false
	Events.squad_destroyed.emit(self)
	queue_free()

# --- orders ---
## type / args:
##   &"move" {pos, facing?: Vector3}      &"attack_move" {pos}
##   &"attack" {target}                   &"stop" {}            &"hold" {}
##   &"gather" {node} | {tree_id}         &"build" {building}   &"repair" {building}
##   &"dropoff" {building}                &"garrison" {building}
##   &"ability" {id, pos?}                &"haul" {to: building}  (supply carts)
## queue=true appends to the order queue instead of replacing it.
## Worker/cart orders (gather/build/repair/dropoff/haul) are executed by calling
##   Game.economy.process_worker_order(self, order, delta) -> bool (true = finished)
## every physics tick while that order is current.
func order(type: StringName, args: Dictionary = {}, queue: bool = false) -> void:
	_order = args.duplicate()
	_order.type = type
	if args.has("pos"):
		_target_pos = args.pos

func get_order() -> Dictionary:
	return _order

func is_idle() -> bool:
	return _order.get("type", &"idle") == &"idle"

## Squad or building currently being fought, or null.
func get_combat_target():
	return null

func is_in_combat() -> bool:
	return false

func set_formation(id: StringName) -> void:
	formation = id

func set_stance(id: StringName) -> void:
	stance = id

## [{id, name, desc, icon, target, cooldown, cooldown_left, ready: bool, active: bool, reason: String}]
func get_abilities() -> Array:
	return []

func use_ability(id: StringName, pos = null) -> bool:
	return false

# --- low-level helpers for Economy's worker logic ---
## Walk to pos using pathfinding, without changing the current order.
func move_to(pos: Vector3) -> void:
	_target_pos = pos

func is_near(pos: Vector3, radius: float = 2.0) -> bool:
	return get_center().distance_to(pos) <= radius

## Plays a work animation (&"chop" | &"mine" | &"farm" | &"build" | &"") facing look_at_pos.
func set_working(kind: StringName, look_at_pos = null) -> void:
	pass

## Refill ammo / restore supply (called by Economy when in supply range).
func resupply(ammo_amount: int, supply_amount: float) -> void:
	ammo = mini(get_max_ammo(), ammo + ammo_amount)
	supply = minf(1.0, supply + supply_amount)

## Heal soldiers by total hp (chapel aura). Does not revive the dead.
func heal(amount: float) -> void:
	pass

## Hidden inside a building: no rendering, no targeting.
func set_garrisoned(building) -> void:
	pass

func _physics_process(delta: float) -> void:
	var to := _target_pos - global_position
	to.y = 0
	if to.length() > 0.2:
		global_position += to.normalized() * minf(def.get("speed", 3.0) * delta, to.length())
	elif _order.get("type") == &"move":
		_order = {type = &"idle"}
	if Game.economy and _order.get("type") in [&"gather", &"build", &"repair", &"dropoff", &"haul"]:
		if Game.economy.process_worker_order(self, _order, delta):
			_order = {type = &"idle"}
