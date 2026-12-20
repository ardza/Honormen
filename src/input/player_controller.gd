class_name PlayerController
extends Node3D
## STUB — replaced by the Input agent. Camera rig + cursor + selection + command
## issuing + build placement + radial menus for the human player.

var team: int = 0
var camera: Camera3D
var mode: StringName = &"normal"   # &"normal" | &"placing" | &"wall_drag" | &"ability_target" | &"radial" | &"menu"

func setup(p_team: int) -> void:
	team = p_team
	camera = Camera3D.new()
	add_child(camera)
	var start: Vector3 = Game.world.map_data.start_positions[team]
	camera.position = start + Vector3(0, 40, 34)
	camera.look_at_from_position(camera.position, start)
	camera.current = true

func get_selection() -> Array:
	return []

func select(entities: Array, additive: bool = false) -> void:
	Events.selection_changed.emit(entities)

## Ground point under the reticle (gamepad) or mouse pointer.
func get_cursor_world() -> Vector3:
	return Vector3.ZERO

## Screen position of the cursor/reticle (for HUD overlays).
func get_cursor_screen() -> Vector2:
	return get_viewport().get_visible_rect().size * 0.5

func get_hovered():
	return null

func focus_on(pos: Vector3) -> void:
	pass

## Four ground points of the camera frustum (for the minimap view box), clockwise.
func get_view_corners() -> PackedVector3Array:
	return PackedVector3Array()

## Control group contents (index 0..3).
func get_control_group(index: int) -> Array:
	return []

## Disables gameplay input while a full-screen UI (pause, tactical map) is open.
func set_input_enabled(enabled: bool) -> void:
	pass
