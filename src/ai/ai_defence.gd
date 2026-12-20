extends RefCounted
## Defence manager. Listens to Events.entity_attacked for the team's buildings,
## workers and carts, and after the difficulty's reaction delay:
##   * sends the home guard, and the main army when the guard is not enough
##     (recalling it from the field only when the base would otherwise fall),
##   * makes threatened workers run for the keep,
##   * remembers where raids come from and asks for a watchtower there.

const ZONE_RADIUS := 30.0
const CLEAR_TIME := 9.0

var ai
var bb
var zones: Array = []              # [{pos, first, last, strength}]
var _heat: Dictionary = {}         # sector index -> {n, last, pos}
var _cart_alarm = null             # Vector3 of the last cart attacked away from home
var _responding: bool = false


func _init(p_ai, p_bb) -> void:
	ai = p_ai
	bb = p_bb


func is_responding() -> bool:
	return _responding


## Event entry point: cheap, only records the incident.
func on_attacked(victim, attacker) -> void:
	if not bb.valid(victim):
		return
	var pos: Vector3 = victim.get_center()
	var kind: StringName = victim.get("entity_kind")
	var cat: StringName = victim.def.get("category", &"") if kind == &"squad" else &"building"
	var at_home: bool = pos.distance_to(bb.home) <= bb.BASE_RADIUS
	if bb.valid(bb.forward_depot) and pos.distance_to(bb.forward_depot.get_center()) < 40.0:
		at_home = at_home or kind == &"building"
	if cat == &"support" and not at_home:
		_cart_alarm = pos
		return
	if not at_home or not (kind == &"building" or cat == &"worker" or cat == &"support"):
		return               # squads in the field look after themselves
	for z in zones:
		if (z.pos as Vector3).distance_to(pos) < ZONE_RADIUS:
			z.last = bb.time
			return
	zones.append({pos = pos, first = bb.time, last = bb.time, strength = 0.0})
	if bb.valid(attacker):
		_note_origin(attacker.get_center())


## Takes (and clears) the position of a cart attacked on the road, or null.
func take_cart_alarm():
	var p = _cart_alarm
	_cart_alarm = null
	return p


func tick() -> void:
	var worst = null
	var delay: float = float(bb.profile.reaction_delay)
	for i in range(zones.size() - 1, -1, -1):
		var z: Dictionary = zones[i]
		z.strength = bb.enemy_strength_near(z.pos, ZONE_RADIUS + 8.0, false)
		if float(z.strength) <= 0.0 and bb.time - float(z.last) > CLEAR_TIME:
			zones.remove_at(i)
			continue
		if float(z.strength) > 0.0:
			z.last = bb.time
			# Follow the raiders around the base.
			var foes: Array = bb.visible_enemies_near(z.pos, ZONE_RADIUS + 8.0)
			if not foes.is_empty():
				z.pos = bb.centroid(foes)
		if bb.time - float(z.first) < delay:
			continue
		if worst == null or float(z.strength) > float(worst.strength):
			worst = z
	bb.under_attack = not zones.is_empty()
	_responding = worst != null
	if worst == null:
		return
	var mil = ai.military
	var pos: Vector3 = worst.pos
	var guard_strength: float = bb.strength_of(mil.guard)
	for s in mil.guard:
		mil.set_posture(s, &"battle")
		if not s.is_in_combat():
			mil.go(s, pos)
	var threat: float = float(worst.strength)
	if threat > guard_strength * 0.8 or mil.guard.is_empty():
		var keep_low: bool = bb.keep != null and bb.keep.get_health_fraction() < 0.6
		var near_keep: bool = pos.distance_to(bb.home) < 32.0
		var critical: bool = threat > guard_strength * 1.5 and (keep_low or near_keep)
		mil.request_defend(pos, critical)
	# Workers near the fighting run for the keep.
	if threat > 0.0:
		for w in bb.workers:
			if w.get_center().distance_to(pos) < 20.0:
				ai.economy_mgr.flee(w, bb.time + 12.0)


## Buckets attack origins into 12 sectors around the keep; repeated raids from
## one side earn a tower there.
func _note_origin(from: Vector3) -> void:
	var d: Vector3 = from - bb.home
	d.y = 0.0
	if d.length() < 4.0:
		return
	var sector := int(floor((atan2(d.z, d.x) + PI) / TAU * 12.0)) % 12
	var h: Dictionary = _heat.get(sector, {n = 0, last = -100.0, asked = false})
	if bb.time - float(h.last) < 30.0:
		return               # same raid
	h.n = int(h.n) + 1
	h.last = bb.time
	_heat[sector] = h
	if int(h.n) >= 2 and not h.asked and bb.tower_requests.size() < 2:
		h.asked = true
		bb.tower_requests.append(bb.home + d.normalized() * 22.0)
		bb.note("raids from one side: tower requested")
