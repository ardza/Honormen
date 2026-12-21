extends RefCounted
## Holdings manager: a small detachment (the "party") that captures and retakes
## control points so the AI contests the map from the first minute instead of
## sitting at its rally point until the main attack.
##
## The party is drawn from the main army while it musters at home and goes back to
## it when the base is attacked or the army marches (so attacks keep their weight).
## It only takes on what it can beat: brigand camps are landmarks, so their
## strength comes from MatchDirector.get_guard_strength(); enemy squads count only
## while the team can see them.
##
## Knobs (ai_difficulty.gd): capture_party (squads, 0 = never), capture_start (s),
## capture_growth (one more squad per this many seconds, at most +2).

var ai
var bb
var party: Array = []
var target = null                  # ControlPoint being marched on, or null
var state: StringName = &"idle"    # &"idle" | &"capturing" | &"posted" | &"resting"
var captures_ordered: int = 0
var _rest_until: float = 0.0
var _recalled_until: float = 0.0


func _init(p_ai, p_bb) -> void:
	ai = p_ai
	bb = p_bb


func _director():
	if Game.rules == null or not is_instance_valid(Game.rules):
		return null
	return Game.rules.get("director")


func tick() -> void:
	var mil = ai.military
	for i in range(party.size() - 1, -1, -1):
		if not bb.valid(party[i]) or mil.role.get(party[i].get_instance_id(), &"") != &"capture":
			party.remove_at(i)
	var director = _director()
	var base: int = int(bb.profile.get("capture_party", 0))
	var away: bool = mil.state == mil.State.STAGE or mil.state == mil.State.ASSAULT
	if director == null or base <= 0 or bb.siege_attacker or bb.under_attack or away or bb.time < _recalled_until:
		release()
		return
	if bb.time < float(bb.profile.get("capture_start", 30.0)):
		return
	var want: int = base + mini(2, int(bb.time / float(bb.profile.get("capture_growth", 240.0))))
	_recruit(want)
	if party.is_empty():
		state = &"idle"
		return
	var centre: Vector3 = bb.centroid(party)
	var own: float = bb.strength_of(party)
	if bb.time < _rest_until:
		for s in party:
			mil.go(s, bb.rally, false)
		return
	var fighting := false
	for s in party:
		if s.is_in_combat():
			fighting = true
	var threat: float = bb.enemy_strength_near(centre, 30.0)
	if threat > own * 1.3 or (fighting and mil._average(party, &"health") < 0.4):
		state = &"resting"
		target = null
		_rest_until = bb.time + 25.0
		bb.note("holdings: party falls back")
		for s in party:
			mil.set_posture(s, &"march")
			mil.go(s, bb.rally, false, true)
		return
	if target != null and (target.team == bb.team or not _beatable(director, target, own)):
		target = null
	if target == null:
		target = _pick(director, centre, own)
		if target != null:
			captures_ordered += 1
			bb.note("holdings: march on the %s" % target.get_display_name())
	if target != null:
		state = &"capturing"
		var spot: Vector3 = target.get_capture_pos()
		for s in party:
			mil.set_posture(s, &"battle")
			if not s.is_in_combat():
				mil.go(s, spot)
		return
	# Nothing to take: stand on our most exposed holding.
	state = &"posted"
	var post = _forward_post(director)
	for s in party:
		mil.set_posture(s, &"camp")
		mil.go(s, post.get_capture_pos() if post != null else bb.rally)


## Sends the party back to the main army and keeps it there for `seconds`.
func recall(seconds: float) -> void:
	_recalled_until = bb.time + seconds
	release()


func release() -> void:
	if party.is_empty():
		return
	for s in party:
		if bb.valid(s):
			ai.military.role[s.get_instance_id()] = &"main"
	party.clear()
	target = null
	state = &"idle"


func _recruit(want: int) -> void:
	var mil = ai.military
	if party.size() >= want or mil.state == mil.State.RETREAT:
		return
	# Melee troops first; archers only fill up a party that already has a front rank.
	for pass_i in 2:
		for s in mil.main:
			if party.size() >= want:
				return
			var cat: StringName = s.def.get("category", &"")
			if cat == &"hero" or cat == &"siege" or s.is_routing or s in party:
				continue
			if pass_i == 0 and cat == &"ranged":
				continue
			if pass_i == 1 and party.is_empty():
				continue
			mil.role[s.get_instance_id()] = &"capture"
			party.append(s)


func _beatable(director, p, own: float) -> bool:
	var guard: float = float(director.get_guard_strength(p)) + bb.enemy_strength_near(p.get_center(), 26.0, false)
	return guard <= own * 0.85


func _pick(director, centre: Vector3, own: float):
	var best = null
	var best_score := INF
	for p in director.get_points():
		if p.team == bb.team or not _beatable(director, p, own):
			continue
		var score: float = p.get_center().distance_to(centre)
		if p.home_of == bb.team:
			score -= 120.0
		elif p.home_of >= 0:
			score += 60.0            # the enemy's doorstep: last
		if p.team >= 0:
			score -= 15.0            # taking from a rival is worth a longer walk
		if score < best_score:
			best_score = score
			best = p
	return best


func _forward_post(director):
	var best = null
	var best_d := INF
	for p in director.get_points():
		if p.team != bb.team:
			continue
		var d: float = p.get_center().distance_to(bb.enemy_home)
		if d < best_d:
			best_d = d
			best = p
	return best
