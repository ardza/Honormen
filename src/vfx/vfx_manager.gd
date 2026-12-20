class_name VFXManager
extends Node3D
## STUB — replaced by the Audio/VFX agent. Listens to Events and spawns particles,
## decals, fire/smoke, debris and screen shake. Others may also call it directly:

## kinds: &"dust" &"blood" &"sparks" &"splinters" &"rubble" &"smoke_puff" &"embers" &"heal" &"rally"
func spawn(kind: StringName, pos: Vector3, scale: float = 1.0, dir: Vector3 = Vector3.UP) -> void:
	pass

## Persistent fire + smoke column attached to `node` (follows and frees with it). Returns a handle Node3D.
func attach_fire(node: Node3D, size: float = 1.0, offset: Vector3 = Vector3.ZERO) -> Node3D:
	return null

## Ground ping ring (move/attack order confirmation, alerts). color by intent.
func ping(pos: Vector3, color: Color = Color.WHITE, radius: float = 1.5) -> void:
	pass
