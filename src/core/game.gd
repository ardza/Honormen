extends Node
## Autoload "Game": match-wide state and references to the live subsystems.
## Subsystem references are null outside a match — always check Game.in_match.

const TEAM_COLORS: Array[Color] = [Color("2f6fd0"), Color("c0392b"), Color("3a9a4a"), Color("d4a017")]
const TEAM_NAMES: Array[String] = ["House Ardwyn", "House Varkoth", "House Elmere", "House Dunmoor"]
## Team id of the brigands (camps, raids, pay wagons). Hostile to every house, never listed
## in `teams`, has no TeamState: Game.team(BANDIT_TEAM) is null.
const BANDIT_TEAM := 8
const BANDIT_COLOR := Color("6b5a48")
const START_RESOURCES := {
	&"low": {food = 300, wood = 250, stone = 100, iron = 0, gold = 50},
	&"standard": {food = 500, wood = 450, stone = 250, iron = 100, gold = 150},
	&"high": {food = 1500, wood = 1500, stone = 1000, iron = 600, gold = 600},
}

var in_match: bool = false
var config: Dictionary = {}
var teams: Array[TeamState] = []
var player_team: int = 0
var match_time: float = 0.0
var winner: int = -1
var headless: bool = false

# Live subsystems (set by Match while a match runs).
var world = null       # World        res://src/world/world.gd
var units = null       # UnitManager  res://src/units/unit_manager.gd
var economy = null     # Economy      res://src/economy/economy.gd
var player = null      # PlayerController res://src/input/player_controller.gd
var hud = null         # HUD          res://src/ui/hud.gd
var vfx = null         # VFXManager   res://src/vfx/vfx_manager.gd
var rules = null       # SkirmishRules res://src/modes/skirmish_rules.gd
var ais: Array = []    # AICommander  res://src/ai/ai_commander.gd


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	headless = DisplayServer.get_name() == "headless"


func _process(delta: float) -> void:
	if in_match and not get_tree().paused:
		match_time += delta


## Default skirmish configuration; menus override fields.
func default_config() -> Dictionary:
	return {
		mode = &"skirmish",            # &"skirmish" | &"siege" (defend) — see SkirmishRules
		map_seed = randi(),
		map_size = &"medium",          # &"small" (192m) | &"medium" (256m) | &"large" (320m)
		start_resources = &"standard",
		difficulty = &"normal",        # &"easy" | &"normal" | &"hard"
		fog = true,
		sandbox = false,               # true: no starting bases, no AI commanders (tests)
		holdings = true,               # skirmish: control points, brigand camps, edicts, match events
		player_team = 0,
		teams = [
			{id = 0, is_ai = false},
			{id = 1, is_ai = true},
		],
	}


func begin_match(cfg: Dictionary) -> void:
	config = cfg
	player_team = int(cfg.get("player_team", 0))
	match_time = 0.0
	winner = -1
	teams.clear()
	var start: Dictionary = START_RESOURCES.get(cfg.get("start_resources", &"standard"), START_RESOURCES[&"standard"])
	for t in cfg.get("teams", []):
		var ts := TeamState.new()
		ts.id = int(t.get("id", teams.size()))
		ts.name = t.get("name", TEAM_NAMES[ts.id % TEAM_NAMES.size()])
		ts.color = t.get("color", TEAM_COLORS[ts.id % TEAM_COLORS.size()])
		ts.is_ai = bool(t.get("is_ai", false))
		ts.is_player = ts.id == player_team
		for k in start:
			ts.resources[StringName(k)] = float(start[k])
		teams.append(ts)
	in_match = true


func end_match(winner_team: int, reason: String) -> void:
	if winner != -1 or not in_match:
		return
	winner = winner_team
	Events.match_ended.emit(winner_team, reason)


func clear_match() -> void:
	in_match = false
	world = null
	units = null
	economy = null
	player = null
	hud = null
	vfx = null
	rules = null
	ais.clear()
	set_paused(false)


func team(id: int) -> TeamState:
	for t in teams:
		if t.id == id:
			return t
	return null


func team_color(id: int) -> Color:
	var t := team(id)
	if t == null and id == BANDIT_TEAM:
		return BANDIT_COLOR
	return t.color if t else Color.GRAY


func is_enemy(team_a: int, team_b: int) -> bool:
	return team_a != team_b and team_a >= 0 and team_b >= 0


func enemies_of(team_id: int) -> Array[int]:
	var out: Array[int] = []
	for t in teams:
		if t.id != team_id:
			out.append(t.id)
	return out


func set_paused(paused: bool) -> void:
	if get_tree().paused == paused:
		return
	get_tree().paused = paused
	Events.pause_changed.emit(paused)


## True for a live squad or building (safe on freed instances and null).
func is_valid_entity(e) -> bool:
	return e != null and is_instance_valid(e) and not e.is_queued_for_deletion() and e.is_alive()
