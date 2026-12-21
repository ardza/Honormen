class_name AICommander
extends Node
## Computer opponent: one instance per AI-controlled team.
##
## Plays through the same public APIs as the human player (Game.economy /
## Game.units / Game.world and squad / building methods) and only reacts to enemy
## units its team can see. A layered design around a shared blackboard:
##
##   AIBlackboard  (ai_blackboard.gd)  perception, memory of the enemy, helpers
##   Economy       (ai_economy.gd)     peasants, worker allocation, camps, market
##   Builder       (ai_builder.gd)     build order, placement, upkeep, palisade
##   Production    (ai_production.gd)  army composition + counters, research
##   Military      (ai_military.gd)    task forces, campaign state machine, micro
##   Defence       (ai_defence.gd)     reaction to attacks on the base
##   Recon         (ai_recon.gd)       scouting and raiding
##   Supply        (ai_supply.gd)      carts and depots
##   Points        (ai_points.gd)      detachment that captures / retakes holdings
##
## Managers run on staggered timers (never every frame; at most two per physics
## tick), scaled by the difficulty's `tick_scale`. Difficulty knobs live in
## ai_difficulty.gd. Hard receives a small documented resource trickle; no
## difficulty sees through the fog.
##
## Public API:
##   setup(team, difficulty)
##   step(delta)             advance the AI clock (called from _physics_process;
##                           tests set auto_run = false and drive it directly)
##   get_debug_state()       multi-line text for a debug overlay
##   get_tick_stats()        {ticks, avg_usec, max_usec} cost of manager ticks
##   is_inert()              true once the team is defeated or the match is over
##   bb, economy_mgr, builder, production, military, defence, recon, supply

const Difficulty := preload("res://src/ai/ai_difficulty.gd")
const BlackboardScript := preload("res://src/ai/ai_blackboard.gd")
const EconomyScript := preload("res://src/ai/ai_economy.gd")
const BuilderScript := preload("res://src/ai/ai_builder.gd")
const ProductionScript := preload("res://src/ai/ai_production.gd")
const MilitaryScript := preload("res://src/ai/ai_military.gd")
const DefenceScript := preload("res://src/ai/ai_defence.gd")
const ReconScript := preload("res://src/ai/ai_recon.gd")
const SupplyScript := preload("res://src/ai/ai_supply.gd")
const PointsScript := preload("res://src/ai/ai_points.gd")

var team: int = 1
var difficulty: StringName = &"normal"
var auto_run: bool = true

var bb = null
var economy_mgr = null
var builder = null
var production = null
var military = null
var defence = null
var recon = null
var supply = null
var points = null

var _schedule: Array = []          # [{name, interval, next, fn}]
var _inert: bool = false
var _ready_ok: bool = false
var _next_trickle: float = 1.0
var _ticks: int = 0
var _usec_total: int = 0
var _usec_max: int = 0


func setup(p_team: int, p_difficulty: StringName) -> void:
	team = p_team
	difficulty = p_difficulty
	var profile: Dictionary = Difficulty.get_profile(difficulty)
	bb = BlackboardScript.new()
	bb.setup(team, difficulty, profile)
	economy_mgr = EconomyScript.new(self, bb)
	builder = BuilderScript.new(self, bb)
	production = ProductionScript.new(self, bb)
	military = MilitaryScript.new(self, bb)
	defence = DefenceScript.new(self, bb)
	recon = ReconScript.new(self, bb)
	supply = SupplyScript.new(self, bb)
	points = PointsScript.new(self, bb)
	# Base intervals in seconds; offsets spread the work over different frames
	# (and over different AI teams).
	var k: float = float(profile.tick_scale)
	var phase := 0.07 * float(team % 5)
	_add_task("perception", 1.0 * k, 0.10 + phase, bb.refresh)
	_add_task("economy", 1.5 * k, 0.45 + phase, economy_mgr.tick)
	_add_task("builder", 2.0 * k, 0.80 + phase, builder.tick)
	_add_task("production", 1.5 * k, 1.15 + phase, production.tick)
	_add_task("military", 0.75 * k, 0.60 + phase, military.tick)
	_add_task("defence", 0.5 * k, 0.30 + phase, defence.tick)
	_add_task("recon", 2.0 * k, 1.40 + phase, recon.tick)
	_add_task("supply", 3.0 * k, 1.75 + phase, supply.tick)
	_add_task("points", 2.0 * k, 0.95 + phase, points.tick)
	Events.entity_attacked.connect(_on_entity_attacked)
	Events.supply_cart_lost.connect(_on_supply_cart_lost)
	Events.squad_routed.connect(_on_squad_routed)
	Events.match_ended.connect(_on_match_ended)
	_ready_ok = true


func _add_task(task_name: String, interval: float, first: float, fn: Callable) -> void:
	_schedule.append({name = task_name, interval = interval, next = first, fn = fn})


func _physics_process(delta: float) -> void:
	if auto_run:
		step(delta)


func is_inert() -> bool:
	return _inert


## Advances the AI by delta seconds of game time. Runs at most two due managers.
func step(delta: float) -> void:
	if _inert or not _ready_ok:
		return
	var ts := Game.team(team)
	if not Game.in_match or Game.winner != -1 or ts == null or ts.defeated \
			or Game.economy == null or Game.units == null or Game.world == null:
		if not Game.in_match or Game.winner != -1 or (ts != null and ts.defeated):
			_inert = true
		return
	bb.time += delta
	if bb.time >= _next_trickle:
		_next_trickle = bb.time + 1.0
		var trickle: Dictionary = bb.profile.trickle
		for r in trickle:
			ts.add(r, float(trickle[r]))
	bb.prune()
	for arr: Array in [military.main, military.siege, military.guard, military.raiders, military.reserve, supply.depots, points.party]:
		for i in range(arr.size() - 1, -1, -1):
			if not Game.is_valid_entity(arr[i]):
				arr.remove_at(i)
	if not Game.is_valid_entity(military.scout):
		military.scout = null
	var ran := 0
	for task in _schedule:
		if bb.time < float(task.next):
			continue
		task.next = bb.time + float(task.interval)
		var t0 := Time.get_ticks_usec()
		(task.fn as Callable).call()
		var dt := Time.get_ticks_usec() - t0
		_ticks += 1
		_usec_total += dt
		_usec_max = maxi(_usec_max, dt)
		ran += 1
		if ran >= 2:
			break


func get_tick_stats() -> Dictionary:
	@warning_ignore("integer_division")
	var avg := _usec_total / maxi(_ticks, 1)
	return {ticks = _ticks, avg_usec = avg, max_usec = _usec_max}


# ------------------------------------------------------------------ events --

func _on_entity_attacked(victim, attacker) -> void:
	if _inert or bb == null or not Game.is_valid_entity(victim) or victim.team != team:
		return
	defence.on_attacked(victim, attacker)


func _on_supply_cart_lost(p_team: int, pos: Vector3) -> void:
	if not _inert and p_team == team:
		supply.on_cart_lost(pos)


func _on_squad_routed(squad) -> void:
	if _inert or not Game.is_valid_entity(squad) or squad.team != team:
		return
	# A routed raider or scout ends its errand; the main army's retreat check
	# counts routers on its own tick.
	if military.role.get(squad.get_instance_id(), &"") == &"raid" and recon.raid_state == &"raiding":
		recon._end_raid("raiders broke")


func _on_match_ended(_winner: int, _reason: String) -> void:
	_inert = true


# ------------------------------------------------------------------- debug --

## Human-readable current plan (debug overlay).
func get_debug_state() -> String:
	if bb == null:
		return ""
	var ts := Game.team(team)
	var lines: PackedStringArray = []
	lines.append("AI team %d (%s)%s  t=%d:%02d  phase %d" % [team, difficulty, " INERT" if _inert else "",
			int(bb.time / 60.0), int(bb.time) % 60, bb.phase])
	if ts != null:
		lines.append("res f%d w%d s%d i%d g%d  pop %d/%d" % [int(ts.get_res(&"food")), int(ts.get_res(&"wood")),
				int(ts.get_res(&"stone")), int(ts.get_res(&"iron")), int(ts.get_res(&"gold")), ts.pop, ts.pop_cap])
	lines.append("workers %d  alloc %s -> %s" % [bb.workers.size(), _fmt(economy_mgr.current_alloc),
			_fmt(economy_mgr.target_alloc)])
	var goal: Dictionary = builder.current_goal
	lines.append("build: %s  sites %d  next unit: %s" % [goal.get("id", "-"), builder.open_sites(),
			production.last_choice])
	lines.append("army: %s  main %d siege %d guard %d raid %d reserve %d  ratio %.2f" % [military.state_name(),
			military.main.size(), military.siege.size(), military.guard.size(), military.raiders.size(),
			military.reserve.size(), military.last_ratio])
	var target := Game.team(bb.enemy_team) if bb.enemy_team >= 0 else null
	lines.append("enemy: %s  seen %d squads / %d buildings%s%s" % [target.name if target else "-",
			bb.enemy_seen.size(), bb.enemy_buildings.size(), "  UNDER ATTACK" if bb.under_attack else "",
			"  NEEDS SIEGE" if bb.needs_siege else ""])
	lines.append("holdings: %s  party %d  target %s" % [points.state, points.party.size(),
			points.target.get_display_name() if points.target != null else "-"])
	lines.append("supply: depots %d carts %d lowest %.0f%%  raid %s" % [supply.depots.size(), bb.carts.size(),
			supply.lowest_stock * 100.0, recon.raid_state])
	for n in bb.notes:
		lines.append("  " + n)
	return "\n".join(lines)


func _fmt(d: Dictionary) -> String:
	var parts: PackedStringArray = []
	for r in bb.RES:
		if int(d.get(r, 0)) > 0:
			parts.append("%s%d" % [String(r).substr(0, 1), int(d[r])])
	return " ".join(parts) if not parts.is_empty() else "-"
