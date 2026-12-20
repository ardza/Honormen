extends Node
## STUB — replaced by the Audio/VFX agent. Autoload "Audio": procedural SFX,
## ambience and music, driven by Events. Buses: Master, Music, SFX, UI, Ambience.

## Positional one-shot. ids are free-form (&"sword_clash", &"arrow_loose", ...); unknown ids are ignored.
func play(id: StringName, pos = null, volume_db: float = 0.0) -> void:
	pass

func play_ui(id: StringName) -> void:
	pass
