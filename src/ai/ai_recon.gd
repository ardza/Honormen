extends RefCounted
## Scouting and harassment. Uses the squads the military manager put in the
## `scout` and `raid` task forces.
##
## Scout: visits points of interest and likely enemy positions the team has not
## explored yet, then keeps an eye on the enemy base from a distance; runs from
## anything stronger.
## Raiders: light cavalry that hunt what the team has SEEN: supply carts, forward
## depots, remote gathering camps, peasants. They disengage when outmatched, hurt
## or out of supply, and respond when one of our own carts is attacked on the road.

const RAID_BUILDINGS: Array[StringName] = [&"supply_depot", &"lumber_camp", &"mining_camp", &"farm"]

var ai
var bb
var scout_target = null            # Vector3 or null
var raid_target = null             # {ref, pos} or null
var raid_state: StringName = &"idle"   # &"idle" | &"raiding" | &"returning"
var _route: Array = []
var _scout_rest_until: float = 0.0
var _scout_since: float = 0.0
var _watch_angle: float = 0.0
var _raid_rest_until: float = 0.0


func _init(p_ai, p_bb) -> void:
	ai = p_ai
	bb = p_bb


func tick() -> void:
	if bb.siege_attacker or Game.world == null:
		return
	_tick_scout()
	_tick_raid()


# ------------------------------------------------------------------- scout --

func _build_route() -> void:
	_route.clear()
	for poi in Game.world.map_data.get("points_of_interest", []):
		_route.append(poi.pos)
	var size: Vector2 = Game.world.map_size
	_route.append(Vector3(size.x * 0.5, 0.0, size.y * 0.5))
	_route.sort_custom(func(a, b): return bb.home.distance_to(a) < bb.home.distance_to(b))
	# Enemy seats last: approach them knowing the ground in between.
	for e in bb.live_enemy_teams():
		var sp = bb.start_pos_of(e)
		if sp != null:
			_route.append(sp - (sp - bb.home).normalized() * 30.0)


func _tick_scout() -> void:
	var s = ai.military.scout
	if s == null or not bb.valid(s):
		scout_target = null
		return
	var mil = ai.military
	var pos: Vector3 = s.get_center()
	if bb.time < _scout_rest_until:
		return
	# Run from anything that can hurt us.
	var danger: float = bb.enemy_strength_near(pos, 30.0)
	if danger > bb.squad_value(s) * 0.8:
		_scout_rest_until = bb.time + 18.0
		scout_target = null
		mil.set_posture(s, &"march")
		mil.go(s, bb.rally, false, true)
		return
	if scout_target != null:
		var seen: bool = Game.world.is_visible_to(bb.team, scout_target)
		if not (seen or pos.distance_to(scout_target) < 10.0 or bb.time - _scout_since > 80.0):
			mil.go(s, scout_target, false)
			return
		scout_target = null
	if _route.is_empty():
		_build_route()
	var best = null
	var best_d := INF
	for p in _route:
		if Game.world.is_explored(bb.team, p):
			continue
		var d: float = pos.distance_to(p)
		if d < best_d:
			best_d = d
			best = p
	if best == null and bb.enemy_team >= 0:
		# Everything explored: circle the enemy base at a respectful distance.
		_watch_angle += 1.1
		best = bb.enemy_home + Vector3(cos(_watch_angle), 0.0, sin(_watch_angle)) * 48.0
	if best == null:
		return
	scout_target = Game.world.clamp_to_map(best, 4.0)
	_scout_since = bb.time
	mil.set_posture(s, &"march")
	mil.go(s, scout_target, false, true)


# -------------------------------------------------------------------- raid --

func _tick_raid() -> void:
	var mil = ai.military
	var raiders: Array = mil.raiders
	if raiders.is_empty():
		raid_state = &"idle"
		raid_target = null
		return
	var centre: Vector3 = bb.centroid(raiders)
	var own: float = bb.strength_of(raiders)
	var alarm = ai.defence.take_cart_alarm()
	match raid_state:
		&"returning":
			for s in raiders:
				mil.go(s, _idle_post(), false)
			if bb.time >= _raid_rest_until:
				raid_state = &"idle"
		&"raiding":
			var enemy: float = bb.enemy_strength_near(centre, 32.0)
			var hurt: bool = mil._average(raiders, &"health") < 0.45 or mil._average(raiders, &"supply") < 0.3
			if enemy > own * 1.2 or hurt or raid_target == null:
				_end_raid("driven off" if enemy > own * 1.2 else "spent")
				return
			var ref = raid_target.ref
			if ref != null and not bb.valid(ref):
				_end_raid("target destroyed")
				return
			for s in raiders:
				mil.set_posture(s, &"battle")
				if ref != null and Game.world.is_visible_to(bb.team, ref.get_center()):
					mil.attack(s, ref)
				else:
					mil.go(s, raid_target.pos)
			if ref == null and centre.distance_to(raid_target.pos) < 12.0 \
					and bb.visible_enemies_near(centre, 25.0).is_empty():
				_end_raid("nothing there")
		_:
			if alarm != null:
				raid_target = {ref = null, pos = alarm}
				raid_state = &"raiding"
				bb.note("raiders ride to protect a cart")
				return
			if bb.time < _raid_rest_until or raiders.size() < mini(2, int(bb.profile.raiders)):
				for s in raiders:
					mil.set_posture(s, &"camp")
					mil.go(s, _idle_post())
				return
			var t = _pick_raid_target(centre, own)
			if t != null:
				raid_target = t
				raid_state = &"raiding"
				bb.note("raid: %s" % t.what)
			else:
				for s in raiders:
					mil.go(s, _idle_post())


func _end_raid(why: String) -> void:
	raid_state = &"returning"
	raid_target = null
	_raid_rest_until = bb.time + 25.0
	bb.note("raid over: %s" % why)
	for s in ai.military.raiders:
		ai.military.set_posture(s, &"march")
		ai.military.go(s, _idle_post(), false, true)


## Raiders wait on the cart road when a forward depot exists, else on a flank of the rally point.
func _idle_post() -> Vector3:
	if bb.valid(bb.forward_depot):
		return bb.home.lerp(bb.forward_depot.get_center(), 0.5)
	return bb.rally + bb.front_dir.cross(Vector3.UP) * 16.0


func _pick_raid_target(centre: Vector3, own: float):
	var best = null
	var best_score := INF
	# Carts and peasants seen in the last minute.
	for id in bb.enemy_seen:
		var rec: Dictionary = bb.enemy_seen[id]
		if bb.time - float(rec.t) > 60.0 or not bb.valid(rec.ref):
			continue
		if rec.category != &"support" and rec.category != &"worker":
			continue
		var score: float = (rec.pos as Vector3).distance_to(centre) - (60.0 if rec.category == &"support" else 0.0)
		if _guarded(rec.pos, own):
			continue
		if score < best_score:
			best_score = score
			best = {ref = rec.ref, pos = rec.pos, what = rec.def_id}
	# Depots and outlying camps.
	for id in bb.enemy_buildings:
		var rec: Dictionary = bb.enemy_buildings[id]
		if not (rec.def_id in RAID_BUILDINGS) or not bb.valid(rec.ref):
			continue
		var seat = bb.start_pos_of(rec.team)
		if seat != null and (rec.pos as Vector3).distance_to(seat) < 36.0 and rec.def_id != &"supply_depot":
			continue             # inside the enemy base: not a raid target
		var score: float = (rec.pos as Vector3).distance_to(centre) - (40.0 if rec.def_id == &"supply_depot" else 0.0)
		if _guarded(rec.pos, own):
			continue
		if score < best_score:
			best_score = score
			best = {ref = rec.ref, pos = rec.pos, what = rec.def_id}
	return best


## Do we remember enough enemy strength around pos to make a raid foolish?
func _guarded(pos: Vector3, own: float) -> bool:
	var total := 0.0
	for id in bb.enemy_seen:
		var rec: Dictionary = bb.enemy_seen[id]
		if rec.category == &"worker" or rec.category == &"support":
			continue
		if (rec.pos as Vector3).distance_to(pos) < 30.0 and bb.time - float(rec.t) < 90.0:
			total += float(rec.value)
	for id in bb.enemy_buildings:
		var rec: Dictionary = bb.enemy_buildings[id]
		if (rec.pos as Vector3).distance_to(pos) < 34.0 and Defs.building(rec.def_id).has("attack"):
			total += 100.0
	return total > own * 0.8
