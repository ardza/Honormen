class_name AICommander
extends Node
## STUB — replaced by the AI/Modes agent. One instance per AI-controlled team.

var team: int = 1
var difficulty: StringName = &"normal"

func setup(p_team: int, p_difficulty: StringName) -> void:
	team = p_team
	difficulty = p_difficulty

## Human-readable current plan (debug overlay).
func get_debug_state() -> String:
	return ""
