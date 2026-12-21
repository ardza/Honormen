class_name TeamState
extends RefCounted
## Per-team economy and tech state. Access via Game.team(id).

var id: int = 0
var name: String = "Team"
var color: Color = Color.WHITE
var is_ai: bool = false
var is_player: bool = false
var defeated: bool = false
var resources: Dictionary = {&"food": 0.0, &"wood": 0.0, &"stone": 0.0, &"iron": 0.0, &"gold": 0.0}
var pop: int = 0          # maintained by Economy
var pop_cap: int = 0      # maintained by Economy
var techs: Dictionary = {}    # tech_id -> true
var _mult: Dictionary = {}    # "scope.stat" -> float
var _add: Dictionary = {}     # "scope.stat" -> float
## Lifetime statistics for the end-of-match screen. Any system may bump these.
var stats: Dictionary = {kills = 0, losses = 0, gathered = 0.0, buildings_built = 0, buildings_lost = 0,
	buildings_razed = 0, squads_trained = 0, holdings_taken = 0, edicts = 0}


func get_res(kind: StringName) -> float:
	return resources.get(kind, 0.0)


func can_afford(cost: Dictionary) -> bool:
	for k in cost:
		if resources.get(StringName(k), 0.0) < float(cost[k]):
			return false
	return true


## First resource kind the team is short of for `cost`, or &"" if affordable.
func missing_for(cost: Dictionary) -> StringName:
	for k in cost:
		if resources.get(StringName(k), 0.0) < float(cost[k]):
			return StringName(k)
	return &""


func spend(cost: Dictionary) -> bool:
	if not can_afford(cost):
		return false
	for k in cost:
		resources[StringName(k)] = resources.get(StringName(k), 0.0) - float(cost[k])
	Events.resources_changed.emit(id)
	return true


func add(kind: StringName, amount: float) -> void:
	resources[kind] = maxf(0.0, resources.get(kind, 0.0) + amount)
	if amount > 0.0:
		stats.gathered += amount
	Events.resources_changed.emit(id)


func refund(cost: Dictionary, fraction: float = 1.0) -> void:
	for k in cost:
		resources[StringName(k)] = resources.get(StringName(k), 0.0) + float(cost[k]) * fraction
	Events.resources_changed.emit(id)


func has_tech(tech_id: StringName) -> bool:
	return techs.has(tech_id)


func grant_tech(tech_id: StringName) -> void:
	if techs.has(tech_id):
		return
	techs[tech_id] = true
	for e in Defs.tech(tech_id).get("effects", []):
		var key := String(e.get("key", ""))
		if e.has("mult"):
			_mult[key] = _mult.get(key, 1.0) * float(e["mult"])
		if e.has("add"):
			_add[key] = _add.get(key, 0.0) + float(e["add"])
	Events.tech_researched.emit(id, tech_id)


## Temporary / scripted modifier (match events): multiplies the "<scope>.<stat>" entry.
## Undo by applying the reciprocal.
func apply_mult(key: String, mult: float) -> void:
	_mult[key] = _mult.get(key, 1.0) * mult


func get_mult(key: String) -> float:
	return _mult.get(key, 1.0)


func get_add(key: String) -> float:
	return _add.get(key, 0.0)


## Combined multiplier for `stat` on a unit def: all.* x <category>.* x <id>.*
func stat_mult(def_id: StringName, stat: String) -> float:
	var cat := String(Defs.unit(def_id).get("category", ""))
	return get_mult("all." + stat) * get_mult(cat + "." + stat) * get_mult(String(def_id) + "." + stat)


func stat_add(def_id: StringName, stat: String) -> float:
	var cat := String(Defs.unit(def_id).get("category", ""))
	return get_add("all." + stat) + get_add(cat + "." + stat) + get_add(String(def_id) + "." + stat)
