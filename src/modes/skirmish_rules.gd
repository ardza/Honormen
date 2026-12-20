class_name SkirmishRules
extends Node
## STUB — replaced by the AI/Modes agent. Spawns starting bases and decides victory.

func setup(config: Dictionary) -> void:
	for t in Game.teams:
		var pos: Vector3 = Game.world.map_data.start_positions[t.id]
		Game.economy.place_building(&"keep", t.id, pos, 0, true)
		for i in 4:
			Game.units.spawn_squad(&"peasant", t.id, pos + Vector3(8 + i * 2, 0, 8))

## Score breakdown per team for the end screen: {team_id: {military, economy, total, ...}}
func get_scores() -> Dictionary:
	return {}
