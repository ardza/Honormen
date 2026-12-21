extends RefCounted
## Military manager. Groups the army into task forces and runs the main army's
## campaign state machine:
##
##   MUSTER  gather at the rally point in battle order; decide when to attack
##   STAGE   march together along the path to a staging point outside the enemy
##           base; wait there for the forward supply depot
##   ASSAULT fight: squads first, then buildings by priority (keep last)
##   RETREAT fall back when outmatched / broken / starving
##   REGROUP recover morale and supply, absorb reinforcements
##   DEFEND  the defence manager called the army home
##
## Task forces: main (line army + lord), siege (rams, mangonels), guard (home
## guard), raid + scout (light cavalry, driven by ai_recon.gd), reserve (squads
## trained while the army is away; they join in groups, never one at a time).

enum State { MUSTER, STAGE, ASSAULT, RETREAT, REGROUP, DEFEND }
const STATE_NAMES := ["muster", "stage", "assault", "retreat", "regroup", "defend"]
const STAGE_DIST := 56.0           # staging point: this far short of the enemy keep
const WAYPOINT_SPACING := 36.0
const ENGAGE_RADIUS := 45.0

var ai
var bb
var state: int = State.MUSTER
var state_since: float = 0.0
var role: Dictionary = {}          # squad instance id -> role name
var main: Array = []
var siege: Array = []
var guard: Array = []
var raiders: Array = []
var reserve: Array = []
var scout = null
var waypoints: PackedVector3Array = PackedVector3Array()
var wp_index: int = 0
var wp_since: float = 0.0
var staging_pos: Vector3 = Vector3.ZERO
var launch_strength: float = 0.0
var failed_assaults: int = 0
var attacks_launched: int = 0
var retreat_reason: String = ""
var last_ratio: float = 0.0        # own / estimated enemy at the last muster check
var defend_pos: Vector3 = Vector3.ZERO
var defend_until: float = 0.0
var _fallback: Vector3 = Vector3.ZERO
var _orders: Dictionary = {}       # squad id -> {pos, t, target}
var _ability_block: Dictionary = {}   # "<id>:<ability>" -> time
var _postures: Dictionary = {}     # squad id -> posture tag last applied
var _hunt_index: int = 0
var _blocked_checked: float = -100.0
var _path_blocked: bool = false


func _init(p_ai, p_bb) -> void:
	ai = p_ai
	bb = p_bb


func tick() -> void:
	_assign_roles()
	_tick_guard()
	match state:
		State.MUSTER:
			_tick_muster()
		State.STAGE:
			_tick_stage()
		State.ASSAULT:
			_tick_assault()
		State.RETREAT:
			_tick_retreat()
		State.REGROUP:
			_tick_regroup()
		State.DEFEND:
			_tick_defend()
	if bb.profile.use_abilities:
		_micro()


func state_name() -> String:
	return STATE_NAMES[state]


func _set_state(s: int) -> void:
	if s == state:
		return
	state = s
	state_since = bb.time
	bb.note("army: %s" % STATE_NAMES[s])


# ------------------------------------------------------------ order helpers --

## Move / attack-move with de-duplication so squads are not re-ordered every tick.
func go(s, pos: Vector3, attack: bool = true, force: bool = false) -> void:
	var id: int = s.get_instance_id()
	var last = _orders.get(id)
	if not force and last != null and last.target == null and (last.pos as Vector3).distance_to(pos) < 4.0:
		if bb.time - float(last.t) < 12.0 or s.get_center().distance_to(pos) < 6.0:
			return
	_release_toggles(s)
	s.order(&"attack_move" if attack else &"move", {pos = pos})
	_orders[id] = {pos = pos, t = bb.time, target = null}


func attack(s, target) -> void:
	var id: int = s.get_instance_id()
	var last = _orders.get(id)
	if last != null and last.target == target and bb.time - float(last.t) < 15.0:
		return
	_release_toggles(s)
	s.order(&"attack", {target = target})
	_orders[id] = {pos = target.get_center(), t = bb.time, target = target}


## Formation + stance for a squad, applied once per posture change.
## postures: &"camp" (at home), &"march", &"battle"
func set_posture(s, posture: StringName) -> void:
	var id: int = s.get_instance_id()
	if _postures.get(id, &"") == posture:
		return
	_postures[id] = posture
	var cat: StringName = s.def.get("category", &"infantry")
	var forms: Array = s.def.get("formations", [])
	var form: StringName = forms[0] if not forms.is_empty() else &"line"
	var stance: StringName = &"defensive"
	match posture:
		&"march":
			if &"column" in forms:
				form = &"column"
		&"battle":
			match cat:
				&"infantry", &"hero":
					form = &"line"
					stance = &"aggressive" if cat == &"infantry" else &"defensive"
				&"ranged":
					form = &"line"
					stance = &"skirmish"
				&"cavalry":
					form = &"wedge"
					stance = &"aggressive"
		_:
			if cat == &"ranged":
				stance = &"skirmish"
	if form in forms:
		s.set_formation(form)
	s.set_stance(stance)


## Battle order around `centre` facing `facing`: infantry line in front, ranged
## behind it, cavalry on the flanks, the lord behind the centre, engines at the rear.
func battle_slots(squads: Array, centre: Vector3, facing: Vector3) -> Dictionary:
	var right := facing.cross(Vector3.UP).normalized()
	var rows := {&"infantry": [], &"ranged": [], &"cavalry": [], &"siege": [], &"hero": []}
	for s in squads:
		var cat: StringName = s.def.get("category", &"infantry")
		(rows[cat if rows.has(cat) else &"infantry"] as Array).append(s)
	var out := {}
	# Ranks of at most six squads so a big army stays compact.
	var inf: Array = rows[&"infantry"]
	var depth := 0.0
	var half_width := 0.0
	for row in [inf, rows[&"ranged"]]:
		var i := 0
		while i < row.size():
			var n: int = mini(6, row.size() - i)
			half_width = maxf(half_width, (n - 1) * 4.5)
			for k in n:
				out[row[i + k].get_instance_id()] = centre - facing * depth + right * ((k - (n - 1) * 0.5) * 9.0)
			i += n
			depth += 8.0
		if not row.is_empty():
			depth += 2.0
	var cav: Array = rows[&"cavalry"]
	for i in cav.size():
		var side := 1.0 if i % 2 == 0 else -1.0
		@warning_ignore("integer_division")
		var rank := float(i / 2)
		out[cav[i].get_instance_id()] = centre + right * side * (half_width + 11.0 + rank * 8.0) - facing * 3.0
	var sg: Array = rows[&"siege"]
	for i in sg.size():
		out[sg[i].get_instance_id()] = centre - facing * (depth + 6.0) + right * ((i - (sg.size() - 1) * 0.5) * 8.0)
	for h in rows[&"hero"]:
		out[h.get_instance_id()] = centre - facing * 4.0 + right * 4.5
	if Game.world != null:
		for id in out:
			out[id] = Game.world.clamp_to_map(out[id], 3.0)
	return out


func _send_in_order(squads: Array, centre: Vector3, facing: Vector3, attack_move: bool = true) -> void:
	var slots := battle_slots(squads, centre, facing)
	for s in squads:
		go(s, slots[s.get_instance_id()], attack_move)


func _field_army() -> Array:
	return main + siege


func _near_count(squads: Array, pos: Vector3, radius: float) -> int:
	var n := 0
	for s in squads:
		if s.get_center().distance_to(pos) <= radius:
			n += 1
	return n


func _average(squads: Array, what: StringName) -> float:
	if squads.is_empty():
		return 1.0
	var sum := 0.0
	for s in squads:
		match what:
			&"supply":
				sum += float(s.supply)
			&"morale":
				sum += float(s.morale) / 100.0
			_:
				sum += float(s.get_health_fraction())
	return sum / squads.size()


# ------------------------------------------------------------------- roles --

func _assign_roles() -> void:
	var live := {}
	for s in bb.military:
		live[s.get_instance_id()] = s
	for id in role.keys():
		if not live.has(id):
			role.erase(id)
			_orders.erase(id)
			_postures.erase(id)
	if scout != null and not bb.valid(scout):
		scout = null
	var away: bool = state == State.STAGE or state == State.ASSAULT or state == State.RETREAT
	var counts := {&"guard": 0, &"raid": 0}
	for id in role:
		if counts.has(role[id]):
			counts[role[id]] += 1
	var guard_size: int = int(bb.profile.guard_size) + (1 if bb.military.size() >= 12 else 0)
	for s in bb.military:
		var id: int = s.get_instance_id()
		if role.has(id):
			continue
		var cat: StringName = s.def.get("category", &"infantry")
		var r: StringName = &"main"
		if bb.siege_attacker:
			r = &"siege" if cat == &"siege" else &"main"
		elif cat == &"siege":
			r = &"siege"
		elif cat == &"hero":
			r = &"main"
		elif s.def_id == &"hobelars" and bb.profile.scouting and (scout == null or scout.def_id != &"hobelars"):
			if scout != null:
				role[scout.get_instance_id()] = &"main"
			scout = s
			r = &"scout"
		elif s.def_id == &"hobelars" and bb.profile.harass and int(counts[&"raid"]) < int(bb.profile.raiders):
			r = &"raid"
			counts[&"raid"] += 1
		elif (cat == &"infantry" or cat == &"ranged") and int(counts[&"guard"]) < guard_size:
			r = &"guard"
			counts[&"guard"] += 1
		elif away:
			r = &"reserve"
		role[id] = r
	# A foot scout early on, until light horse is available.
	if scout == null and bb.profile.scouting and not bb.siege_attacker and bb.time > 75.0 \
			and bb.time < 420.0 and not away and bb.count_built(&"stable") == 0:
		for s in bb.military:
			if role.get(s.get_instance_id()) == &"main" and s.def_id == &"levy_spearmen" \
					and bb.military.size() >= 3:
				scout = s
				role[s.get_instance_id()] = &"scout"
				break
	elif scout != null and scout.def_id != &"hobelars" and bb.time > 480.0:
		role[scout.get_instance_id()] = &"main"
		scout = null
	if not away:
		for id in role:
			if role[id] == &"reserve":
				role[id] = &"main"
	main.clear()
	siege.clear()
	guard.clear()
	raiders.clear()
	reserve.clear()
	for s in bb.military:
		match role.get(s.get_instance_id(), &"main"):
			&"main":
				main.append(s)
			&"siege":
				siege.append(s)
			&"guard":
				guard.append(s)
			&"raid":
				raiders.append(s)
			&"reserve":
				reserve.append(s)


func _tick_guard() -> void:
	if guard.is_empty() or ai.defence.is_responding():
		return
	var post: Vector3 = bb.home + bb.front_dir * 13.0
	for s in guard:
		set_posture(s, &"camp")
	_send_in_order(guard, post, bb.front_dir)


# ------------------------------------------------------------------ muster --

func min_attack_size() -> int:
	if bb.siege_attacker:
		return 3
	return mini(int(bb.profile.min_attack) + failed_assaults, int(bb.profile.max_army) - 2)


func _tick_muster() -> void:
	var army := _field_army()
	for s in army:
		set_posture(s, &"camp")
	_send_in_order(army, bb.rally, bb.front_dir)
	if bb.enemy_team < 0 or main.is_empty():
		return
	var grace: float = 0.0 if bb.siege_attacker else float(bb.profile.grace)
	var own: float = bb.strength_of(main)
	var enemy: float = bb.estimated_enemy_strength(bb.enemy_team)
	last_ratio = own / maxf(enemy, 1.0)
	if bb.time < grace or bb.under_attack:
		return
	# The holdings detachment (ai_points.gd) counts towards the army: once the attack
	# would be on with it, call it home and launch when it has marched in.
	var points = ai.get("points")
	if points != null and not (points.party as Array).is_empty() and not bb.siege_attacker:
		var with_party: Array = main + points.party
		if with_party.size() >= min_attack_size() \
				and bb.strength_of(with_party) / maxf(enemy, 1.0) >= float(bb.profile.attack_ratio):
			points.recall(120.0)
			bb.note("holdings party called home for the attack")
		return
	if _near_count(main, bb.rally, 30.0) < int(ceil(main.size() * 0.7)):
		return           # still gathering: never trickle in
	var maxed: bool = bb.military.size() >= int(bb.profile.max_army) \
			or (bb.ts != null and bb.ts.pop >= Defs.MAX_POP - 4)
	if not bb.siege_attacker and not maxed:
		if main.size() < min_attack_size():
			return
		if last_ratio < float(bb.profile.attack_ratio):
			return
	elif bb.siege_attacker and main.size() < min_attack_size() and bb.time - state_since < 25.0:
		return
	if _average(main, &"supply") < 0.6 or _average(main, &"morale") < 0.55 \
			or _average(main, &"health") < 0.55:
		return
	# Walled in? Then wait for the siege train.
	_path_blocked = not Game.world.is_reachable(bb.rally, bb.enemy_home, bb.team)
	_blocked_checked = bb.time
	if _path_blocked and not bb.siege_attacker:
		if not bb.needs_siege:
			bb.needs_siege = true
			bb.note("enemy is walled in: need siege engines")
		if siege.is_empty():
			return
	_launch(own)


func _launch(own: float) -> void:
	_plan_route(bb.centroid(main), bb.enemy_home, 26.0 if _path_blocked else STAGE_DIST)
	launch_strength = own
	attacks_launched += 1
	bb.forward_depot_pos = null
	if bb.profile.forward_depot and not bb.siege_attacker and bb.keep != null and bb.forward_depot == null:
		var reach: float = float(bb.keep.def.get("supply_radius", 34.0))
		if staging_pos.distance_to(bb.home) > reach + 25.0:
			# Roughly two-thirds of the way: just behind the staging point.
			var back: Vector3 = bb.home - staging_pos
			back.y = 0.0
			bb.forward_depot_pos = bb.ground(staging_pos + back.normalized() * 22.0)
	bb.note("attack #%d launched (%d squads, ratio %.2f)" % [attacks_launched, main.size(), last_ratio])
	# Fair warning: scouts and smoke on the horizon. The target's player hears the war horns
	# as the army leaves its camp, a march away from their walls.
	if bb.enemy_team == Game.player_team and bb.ts != null and not bb.siege_attacker:
		var first := attacks_launched == 1
		Events.announcement.emit("War horns" if first else "They come again",
				"%s is marching on your keep with %d squads. Make ready." % [bb.ts.name, main.size() + siege.size()],
				&"warn", bb.enemy_home)
		Events.alert.emit(&"info", "", bb.enemy_home)
	_set_state(State.STAGE)


## Fills `waypoints` (every WAYPOINT_SPACING metres along the real path) ending
## at `staging_pos`, `stop_short` metres before the destination.
func _plan_route(from: Vector3, to: Vector3, stop_short: float) -> void:
	var path: PackedVector3Array = Game.world.find_path(from, to, {team = bb.team, allow_partial = true})
	var pts := PackedVector3Array([from])
	pts.append_array(path)
	if pts.size() < 2:
		pts.append(to)
	var total := 0.0
	for i in range(1, pts.size()):
		total += pts[i - 1].distance_to(pts[i])
	var stage_len := maxf(total - stop_short, total * 0.4)
	waypoints = PackedVector3Array()
	var walked := 0.0
	var next_mark := WAYPOINT_SPACING
	staging_pos = pts[pts.size() - 1]
	for i in range(1, pts.size()):
		var a := pts[i - 1]
		var b := pts[i]
		var seg := a.distance_to(b)
		while seg > 0.0 and next_mark <= walked + seg and next_mark < stage_len:
			waypoints.append(a.lerp(b, (next_mark - walked) / seg))
			next_mark += WAYPOINT_SPACING
		if walked + seg >= stage_len:
			staging_pos = a.lerp(b, clampf((stage_len - walked) / maxf(seg, 0.001), 0.0, 1.0))
			break
		walked += seg
	waypoints.append(staging_pos)
	wp_index = 0
	wp_since = bb.time


# ------------------------------------------------------------------- stage --

func _tick_stage() -> void:
	if main.is_empty():
		_begin_retreat("army lost")
		return
	var centre: Vector3 = bb.centroid(main)
	var reason := _retreat_check(centre)
	if reason != "":
		_begin_retreat(reason)
		return
	var army := _field_army()
	var wp: Vector3 = waypoints[mini(wp_index, waypoints.size() - 1)]
	var heading := wp - centre
	heading.y = 0.0
	var facing: Vector3 = heading.normalized() if heading.length() > 2.0 else bb.front_dir
	var contact: bool = not bb.visible_enemies_near(centre, ENGAGE_RADIUS).is_empty()
	for s in army:
		set_posture(s, &"battle" if contact or wp_index >= waypoints.size() - 1 else &"march")
	if contact:
		for s in main:
			if s.is_in_combat():
				return   # attack-move orders are fighting it out; hold the advance
	_send_in_order(army, wp, facing)
	var arrived := _near_count(main, wp, 22.0) >= int(ceil(main.size() * 0.7))
	if wp_index < waypoints.size() - 1:
		if arrived or bb.time - wp_since > 50.0:
			wp_index += 1
			wp_since = bb.time
		return
	if not arrived and bb.time - wp_since < 70.0:
		return
	# At the staging point: wait for the forward depot (within reason), then go in.
	if bb.forward_depot_pos != null:
		var depot_ready: bool = bb.valid(bb.forward_depot) and bb.forward_depot.is_constructed
		if not depot_ready and bb.time - wp_since < float(bb.profile.depot_wait) + 40.0:
			return
	_set_state(State.ASSAULT)


# ----------------------------------------------------------------- assault --

func _retreat_check(centre: Vector3) -> String:
	var own: float = bb.strength_of(main)
	var enemy: float = bb.enemy_strength_near(centre, ENGAGE_RADIUS)
	var ratio: float = 0.22 if bb.siege_attacker else float(bb.profile.retreat_ratio)
	if enemy > 0.0 and own < ratio * enemy:
		return "outmatched"
	var routing := 0
	for s in main:
		if s.is_routing:
			routing += 1
	if routing * 10 > main.size() * 4:
		return "broken"
	if not bb.siege_attacker:
		if _average(main, &"supply") < 0.25:
			return "starving"
		if launch_strength > 0.0 and own < 0.35 * launch_strength:
			return "heavy losses"
	return ""


func _tick_assault() -> void:
	if main.is_empty():
		_begin_retreat("army lost")
		return
	var centre: Vector3 = bb.centroid(main)
	var reason := _retreat_check(centre)
	if reason != "":
		_begin_retreat(reason)
		return
	for s in _field_army():
		set_posture(s, &"battle")
	# Reinforcements come up in groups of three or more.
	if reserve.size() >= 3:
		for s in reserve:
			role[s.get_instance_id()] = &"main"
			set_posture(s, &"march")
			go(s, centre, true, true)
		bb.note("%d reinforcements sent forward" % reserve.size())
	if bb.time - _blocked_checked > 6.0:
		_blocked_checked = bb.time
		_path_blocked = not Game.world.is_reachable(centre, bb.enemy_home, bb.team)
		if not _path_blocked and bb.needs_siege:
			bb.needs_siege = false
			bb.note("breach: the way in is open")
		elif _path_blocked:
			bb.needs_siege = true

	var enemies: Array = bb.visible_enemies_near(centre, ENGAGE_RADIUS)
	var b_line = _pick_building(centre, false)
	var b_siege = _pick_building(centre, true)
	# Engines always work on structures.
	for s in siege:
		if b_siege != null:
			attack(s, b_siege)
		else:
			go(s, centre - bb.front_dir * 12.0, false)
	if not enemies.is_empty():
		var soft = null          # archers, carts, engines: prey for the horse
		for e in enemies:
			var ecat: StringName = e.def.get("category", &"")
			if ecat == &"ranged" or ecat == &"support" or ecat == &"siege":
				soft = e
				break
		var nearest = _nearest(enemies, centre)
		for s in main:
			if s.is_in_combat() or s.is_routing:
				continue
			if soft != null and s.def.get("category", &"") == &"cavalry":
				attack(s, soft)
			else:
				go(s, nearest.get_center())
		return
	if b_line != null:
		for s in main:
			if not s.is_routing:
				attack(s, b_line)
		return
	if _path_blocked and b_siege != null:
		# Only engines can hurt that wall: the line screens them.
		_send_in_order(main, bb.centroid(siege) if not siege.is_empty() else centre, bb.front_dir)
		return
	# Nothing in sight: push on to the enemy seat, then hunt for what is left.
	if centre.distance_to(bb.enemy_home) > 18.0 and bb.time - state_since < 150.0:
		_send_in_order(main, bb.enemy_home, bb.front_dir)
		return
	if _path_blocked and siege.is_empty():
		_begin_retreat("no way through the walls")
		return
	var hunt = _hunt_point()
	if hunt == null or bb.time - state_since > 420.0:
		_begin_retreat("nothing left to fight")
		return
	_send_in_order(main, hunt, bb.front_dir)


func _nearest(entities: Array, pos: Vector3):
	var best = null
	var best_d := INF
	for e in entities:
		var d: float = e.get_center().distance_to(pos)
		if d < best_d:
			best_d = d
			best = e
	return best


## Building target by priority. Line troops: depots and towers first, then
## production, everything else, the keep last. Engines: gates/walls while the
## way is barred, then towers, then the keep.
func _pick_building(centre: Vector3, for_siege: bool):
	var best = null
	var best_score := INF
	for id in bb.enemy_buildings:
		var rec: Dictionary = bb.enemy_buildings[id]
		var b = rec.ref
		if not bb.valid(b):
			continue
		var dist: float = (rec.pos as Vector3).distance_to(centre)
		if dist > 110.0:
			continue
		var d: Dictionary = b.def
		var score := dist
		if d.get("is_wall", false):
			if not _path_blocked:
				continue
			if not for_siege and d.get("material", &"wood") == &"stone":
				continue
			score -= 25.0 if d.get("is_gate", false) else 10.0
			if not for_siege:
				score += 15.0
		elif rec.def_id == &"keep":
			score += 60.0 if for_siege else 130.0
		elif d.has("attack"):
			score -= 35.0 if for_siege else 12.0
		elif rec.def_id == &"supply_depot":
			score -= 25.0
		elif not (d.get("trains", []) as Array).is_empty():
			score -= 10.0
		if score < best_score:
			best_score = score
			best = b
	return best


## Where to look next once the enemy seat is empty: any remembered building,
## else unexplored start positions / points of interest.
func _hunt_point():
	for id in bb.enemy_buildings:
		var rec: Dictionary = bb.enemy_buildings[id]
		if bb.valid(rec.ref):
			return rec.pos
	var pts := []
	for e in bb.live_enemy_teams():
		var sp = bb.start_pos_of(e)
		if sp != null:
			pts.append(sp)
	for poi in Game.world.map_data.get("points_of_interest", []):
		pts.append(poi.pos)
	for i in pts.size():
		var p: Vector3 = pts[(i + _hunt_index) % pts.size()]
		if not Game.world.is_explored(bb.team, p) or not Game.world.is_visible_to(bb.team, p):
			_hunt_index = (i + _hunt_index) % pts.size()
			return p
	_hunt_index += 1
	return null


# ---------------------------------------------------- retreat and regroup --

func _begin_retreat(reason: String) -> void:
	retreat_reason = reason
	if state == State.ASSAULT or state == State.STAGE:
		if reason != "nothing left to fight":
			failed_assaults += 1
	_fallback = bb.rally
	var depot = bb.forward_depot
	if reason == "starving" and bb.valid(depot) and depot.is_constructed and float(depot.supply_stock) > 0.0:
		_fallback = depot.get_center() - bb.front_dir * 8.0
	bb.note("retreat: %s" % reason)
	_set_state(State.RETREAT)
	for s in _field_army() + reserve:
		set_posture(s, &"march")
		go(s, _fallback, false, true)


func _tick_retreat() -> void:
	var army := _field_army()
	if army.is_empty():
		_set_state(State.REGROUP)
		return
	for s in army:
		go(s, _fallback, false)
	if _near_count(army, _fallback, 30.0) >= int(ceil(army.size() * 0.6)) or bb.time - state_since > 90.0:
		_set_state(State.REGROUP)


func _tick_regroup() -> void:
	var army := _field_army()
	for s in army:
		set_posture(s, &"camp")
	_send_in_order(army, _fallback if _fallback != Vector3.ZERO else bb.rally, bb.front_dir)
	var wait: float = 15.0 if bb.siege_attacker else float(bb.profile.regroup_time)
	if bb.time - state_since < wait:
		return
	if army.is_empty() or (_average(main, &"morale") >= 0.55 and _average(main, &"supply") >= 0.5) \
			or bb.time - state_since > wait * 3.0:
		bb.forward_depot_pos = null
		_set_state(State.MUSTER)


# ------------------------------------------------------------------ defend --

## Called by the defence manager. `critical` = the base cannot hold without the
## field army, so recall it even from an assault.
func request_defend(pos: Vector3, critical: bool) -> void:
	defend_pos = pos
	defend_until = bb.time + 10.0
	match state:
		State.MUSTER, State.REGROUP, State.DEFEND:
			_set_state(State.DEFEND)
		State.STAGE, State.ASSAULT:
			if critical:
				_begin_retreat("base under attack")
		_:
			pass


func _tick_defend() -> void:
	var army := main + reserve
	for s in army:
		set_posture(s, &"battle")
		if not s.is_in_combat():
			go(s, defend_pos)
	if bb.time > defend_until and bb.visible_enemies_near(defend_pos, 35.0).is_empty():
		_set_state(State.MUSTER)


# ------------------------------------------------------------------- micro --

func _blocked(s, ability: StringName) -> bool:
	return float(_ability_block.get("%d:%s" % [s.get_instance_id(), ability], 0.0)) > bb.time


func _use(s, ability: StringName, pos = null) -> bool:
	if _blocked(s, ability):
		return false
	var ok: bool = s.use_ability(ability, pos)
	# Success or failure, leave this ability alone for a moment.
	_ability_block["%d:%s" % [s.get_instance_id(), ability]] = bb.time + (2.0 if ok else 5.0)
	return ok


func _ability_table(s) -> Dictionary:
	var out := {}
	for a in s.get_abilities():
		out[a.get("id", &"")] = a
	return out


func _toggle(s, table: Dictionary, ability: StringName, want: bool) -> void:
	var a = table.get(ability)
	if a == null:
		return
	if bool(a.get("active", false)) == want:
		return
	if want and not bool(a.get("ready", false)):
		return
	_use(s, ability)


## Drops immobilising toggles before a squad is told to move.
func _release_toggles(s) -> void:
	var abil: Array = s.def.get("abilities", [])
	if not (&"brace" in abil or &"pavise" in abil or &"shield_wall" in abil):
		return
	for a in s.get_abilities():
		if bool(a.get("active", false)) and a.get("id", &"") in [&"brace", &"pavise"]:
			s.use_ability(a.id, null)


func _micro() -> void:
	var fighting: bool = state == State.ASSAULT or state == State.DEFEND or state == State.STAGE \
			or bb.under_attack
	# One wide query around the army serves every squad standing with it.
	var hub: Vector3 = bb.centroid(main)
	var pool = null
	for s in bb.military:
		var abil: Array = s.def.get("abilities", [])
		if abil.is_empty() or s.is_routing and s.def_id != &"lord":
			continue
		if not fighting and not s.is_in_combat():
			continue
		var pos: Vector3 = s.get_center()
		var enemies: Array = []
		if pos.distance_to(hub) <= 45.0:
			if pool == null:
				pool = bb.visible_enemies_near(hub, 93.0)
			for e in pool:
				if e.get_center().distance_to(pos) <= 48.0:
					enemies.append(e)
		else:
			enemies = bb.visible_enemies_near(pos, 46.0)
		var table := _ability_table(s)
		if table.is_empty():
			continue
		var near_cav := false
		var near_melee := false
		var ranged_threat := false
		for e in enemies:
			var d: float = e.get_center().distance_to(pos)
			var ecat: StringName = e.def.get("category", &"")
			if ecat == &"cavalry" and d < 24.0:
				near_cav = true
			if ecat != &"ranged" and ecat != &"siege" and ecat != &"support" and d < 13.0:
				near_melee = true
			if ecat == &"ranged" and d < float(e.def.get("ranged", {}).get("range", 30.0)) + 4.0:
				ranged_threat = true
		for ability in abil:
			if not table.has(ability):
				continue
			match ability:
				&"brace":
					_toggle(s, table, ability, near_cav)
				&"shield_wall":
					_toggle(s, table, ability, ranged_threat and not near_melee)
				&"pavise":
					_toggle(s, table, ability, ranged_threat and not near_melee and not _is_moving(s))
				&"volley":
					if table[ability].get("ready", false) and not enemies.is_empty():
						var spot = _volley_spot(s, enemies)
						if spot != null:
							_use(s, ability, spot)
				&"fire_arrows":
					var tgt = s.get_combat_target()
					var burnable: bool = enemies.is_empty() and tgt != null and bb.valid(tgt) \
							and tgt.get("entity_kind") == &"building" and tgt.def.get("material", &"") == &"wood"
					_toggle(s, table, ability, burnable)
				&"charge":
					if table[ability].get("ready", false):
						var prey = _charge_target(s, enemies)
						if prey != null:
							_use(s, ability, prey.get_center())
				&"rally":
					if table[ability].get("ready", false) and _friends(pos, 24.0, true) >= 1:
						_use(s, ability)
				&"inspire":
					if table[ability].get("ready", false) and not enemies.is_empty() \
							and _friends(pos, 22.0, false) >= 3:
						_use(s, ability)
				&"fire_pot":
					if table[ability].get("ready", false):
						var t2 = s.get_combat_target()
						if t2 != null and bb.valid(t2) and t2.get("entity_kind") == &"building" \
								and t2.def.get("material", &"") == &"wood":
							_use(s, ability, t2.get_center())


func _is_moving(s) -> bool:
	var o: Dictionary = s.get_order()
	var t: StringName = o.get("type", &"idle")
	return t == &"move" or t == &"attack_move"


## Densest group of enemies in range, if it is worth a volley.
func _volley_spot(s, enemies: Array):
	var rng: float = float(s.def.get("ranged", {}).get("range", 30.0))
	var radius: float = float(Defs.ability(&"volley").get("radius", 7.0))
	var best = null
	var best_n := 7      # at least 8 soldiers under the volley
	var pos: Vector3 = s.get_center()
	for e in enemies:
		var c: Vector3 = e.get_center()
		if c.distance_to(pos) > rng:
			continue
		var n := 0
		for o in enemies:
			if o.get_center().distance_to(c) <= radius + 2.0:
				n += int(o.get_soldier_count())
		if n > best_n:
			best_n = n
			best = c
	return best


## Cavalry charges archers, engines, carts and squads already pinned in melee —
## never the front of fresh spearmen.
func _charge_target(s, enemies: Array):
	var pos: Vector3 = s.get_center()
	var best = null
	var best_score := 0.0
	for e in enemies:
		var d: float = e.get_center().distance_to(pos)
		if d < 10.0 or d > 38.0:
			continue
		var ecat: StringName = e.def.get("category", &"")
		var anti_cav: bool = float(e.def.get("bonus_vs", {}).get(&"cavalry", 1.0)) > 1.4
		var score := 0.0
		if ecat == &"ranged" or ecat == &"siege" or ecat == &"support":
			score = 3.0
		elif e.is_routing:
			score = 2.5
		elif e.is_in_combat() and not anti_cav:
			score = 2.0          # flank charge
		elif not anti_cav and ecat != &"cavalry":
			score = 1.0
		if score > best_score:
			best_score = score
			best = e
	return best


func _friends(pos: Vector3, radius: float, routing_only: bool) -> int:
	var n := 0
	for s in bb.military:
		if s.get_center().distance_to(pos) > radius:
			continue
		if routing_only:
			if s.is_routing:
				n += 1
		elif s.is_in_combat():
			n += 1
	return n
