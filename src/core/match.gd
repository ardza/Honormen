extends Node3D
## One running match. Instantiates every subsystem in dependency order and
## publishes them on the Game autoload. Subsystems are script-only nodes that
## build their own children in code.
##
## Config flag `sandbox = true` (tests, debug scenes) gives a real world with
## every subsystem present but no starting bases and no AI commanders.

const PATHS := {
	world = "res://src/world/world.gd",
	units = "res://src/units/unit_manager.gd",
	economy = "res://src/economy/economy.gd",
	vfx = "res://src/vfx/vfx_manager.gd",
	rules = "res://src/modes/skirmish_rules.gd",
	ai = "res://src/ai/ai_commander.gd",
	player = "res://src/input/player_controller.gd",
	hud = "res://src/ui/hud.gd",
}


func start(cfg: Dictionary) -> void:
	Game.begin_match(cfg)
	Game.world = _spawn("world", "World")
	Game.world.setup(cfg)                  # generates terrain + map_data
	Game.units = _spawn("units", "Units")
	Game.units.setup(cfg)
	Game.economy = _spawn("economy", "Economy")
	Game.economy.setup(cfg)                # spawns resource nodes from world.map_data
	Game.vfx = _spawn("vfx", "VFX")
	Game.rules = _spawn("rules", "Rules")
	Game.rules.setup(cfg)                  # starting bases, victory conditions
	for t in Game.teams:
		if t.is_ai and not cfg.get("sandbox", false):
			var ai = _spawn("ai", "AI_%d" % t.id)
			ai.setup(t.id, cfg.get("difficulty", &"normal"))
			Game.ais.append(ai)
	Game.player = _spawn("player", "Player")
	Game.player.setup(Game.player_team)
	Game.hud = _spawn("hud", "HUD")
	Game.hud.setup(Game.player)
	Events.match_started.emit(cfg)


func _spawn(key: String, node_name: String) -> Node:
	var n: Node = load(PATHS[key]).new()
	n.name = node_name
	add_child(n)
	return n
