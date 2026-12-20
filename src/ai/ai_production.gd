extends RefCounted
## Production & research manager.
##
## Army composition = phase template x counter weights derived from the unit
## table (`bonus_vs`, categories) and from what the team has SEEN the enemy field.
## Keeps every production building busy within income, respects population and
## the build planner's reservation, and adds a Banner Lord, siege engines and
## supply carts when they make sense. Research is a scored priority list weighted
## by the army's own make-up.

## Unit weights per phase (0 early, 1 mid, 2 late). Siege, lord and carts are
## handled by explicit targets instead.
const TEMPLATES := [
	{&"levy_spearmen": 0.55, &"archers": 0.45},
	{&"men_at_arms": 0.28, &"levy_spearmen": 0.17, &"archers": 0.25, &"crossbowmen": 0.10, &"hobelars": 0.20},
	{&"men_at_arms": 0.28, &"levy_spearmen": 0.10, &"archers": 0.18, &"crossbowmen": 0.14,
		&"knights": 0.20, &"hobelars": 0.10},
]

## Base research priorities; `cat` = army category whose share boosts the score,
## `eco` techs depend on the worker count instead.
const TECH_PRIORITY := {
	&"tempered_blades": {base = 1.0, cat = [&"infantry", &"cavalry"]},
	&"mail_hauberks": {base = 0.9, cat = [&"infantry", &"ranged"]},
	&"bodkin_points": {base = 0.9, cat = [&"ranged"]},
	&"drill": {base = 0.8, cat = [&"infantry"]},
	&"wheelbarrows": {base = 0.85, eco = true},
	&"pitch_arrows": {base = 0.7, cat = [&"ranged", &"siege"]},
	&"guilds": {base = 0.6, eco = true},
	&"barding": {base = 0.7, cat = [&"cavalry"]},
	&"plate_harness": {base = 0.75, cat = [&"infantry", &"cavalry"]},
	&"veteran_sergeants": {base = 0.6, cat = [&"infantry", &"ranged", &"cavalry"]},
	&"counterweights": {base = 0.6, cat = [&"siege"]},
}

var ai
var bb
var weights: Dictionary = {}       # last computed composition (debug / tests)
var last_choice: StringName = &""
var _block: Dictionary = {}        # unit / tech id -> time until retried
var _pending_tech: Dictionary = {} # tech id -> time queued
var _next_research: float = 20.0
var _rally_set: Dictionary = {}    # building instance id -> rally Vector3


func _init(p_ai, p_bb) -> void:
	ai = p_ai
	bb = p_bb


func tick() -> void:
	if bb.keep == null:
		bb.need_army = {}
		bb.need_tech = {}
		return
	_set_rally_points()
	_produce()
	if bb.time >= _next_research:
		_next_research = bb.time + 5.0
		_research()


# ------------------------------------------------------------ composition --

## Desired share of each line unit. Counter logic is data driven:
##   + my bonus_vs against categories the enemy fields
##   - the enemy's bonus_vs against my category
##   + ranged units like slow, unmounted infantry to shoot at
func composition() -> Dictionary:
	var w: Dictionary = (TEMPLATES[clampi(bb.phase, 0, 2)] as Dictionary).duplicate()
	if bb.profile.counters:
		var shares: Dictionary = bb.enemy_composition()
		if not shares.is_empty():
			var enemy_units := {}
			for id in bb.enemy_seen:
				enemy_units[bb.enemy_seen[id].def_id] = true
			for u in w:
				var d: Dictionary = Defs.unit(u)
				var cat: StringName = d.get("category", &"infantry")
				var score := 0.0
				var bonus: Dictionary = d.get("bonus_vs", {})
				for c in shares:
					score += float(shares[c]) * (float(bonus.get(c, 1.0)) - 1.0)
				for eu in enemy_units:
					var eb: Dictionary = Defs.unit(eu).get("bonus_vs", {})
					var ecat: StringName = Defs.unit(eu).get("category", &"infantry")
					score -= float(shares.get(ecat, 0.0)) * (float(eb.get(cat, 1.0)) - 1.0) * 0.5
				if cat == &"ranged":
					score += float(shares.get(&"infantry", 0.0)) * 0.4
				w[u] = float(w[u]) * clampf(1.0 + 2.2 * score, 0.25, 3.5)
	var sum := 0.0
	for u in w:
		sum += float(w[u])
	for u in w:
		w[u] = float(w[u]) / maxf(sum, 0.001)
	weights = w
	return w


# -------------------------------------------------------------- production --

func _queued_counts() -> Dictionary:
	var out := {}
	for b in bb.buildings:
		if not b.is_constructed or (b.def.get("trains", []) as Array).is_empty():
			continue
		for q in b.get_queue():
			if q.get("kind", &"train") == &"train":
				var id: StringName = q.get("id", &"")
				out[id] = int(out.get(id, 0)) + 1
	return out


## Free production building for a unit, or null. Uses get_actions() as the
## authority on what is currently possible when the building reports any.
func _producer_for(unit_id: StringName):
	var d: Dictionary = Defs.unit(unit_id)
	for req in d.get("requires", []):
		if bb.count_built(req) == 0:
			return null
	var best = null
	var best_q := int(bb.profile.queue_depth)
	for b in bb.built_of(d.get("trained_at", &"")):
		var q: int = (b.get_queue() as Array).size()
		if q >= best_q:
			continue
		var actions: Array = b.get_actions()
		if not actions.is_empty():
			var listed := false
			var enabled := false
			for a in actions:
				if a.get("id", &"") == unit_id:
					listed = true
					# "not enough resources / population" are handled below; anything
					# else (missing requirement, unique unit alive…) rules the unit out.
					enabled = bool(a.get("enabled", false)) or bb.ts.missing_for(d.get("cost", {})) != &"" \
							or not bb.pop_room(unit_id)
			if not listed or not enabled:
				continue
		best = b
		best_q = q
	return best


func _try_queue(unit_id: StringName, ignore_reserve: bool = false) -> bool:
	if float(_block.get(unit_id, 0.0)) > bb.time:
		return false
	var b = _producer_for(unit_id)
	if b == null or not bb.pop_room(unit_id):
		return false
	if not bb.spendable(Defs.cost_of(unit_id), ignore_reserve):
		return false
	if b.queue_production(unit_id):
		last_choice = unit_id
		return true
	_block[unit_id] = bb.time + 5.0
	return false


func _produce() -> void:
	var queued := _queued_counts()
	var have := {}
	for u in bb.unit_counts:
		have[u] = int(bb.unit_counts[u])
	for u in queued:
		have[u] = int(have.get(u, 0)) + int(queued[u])
	var upcoming := {}
	var urgent: bool = bb.under_attack
	var army := 0
	for u in have:
		var cat: StringName = Defs.unit(u).get("category", &"")
		if cat != &"worker" and cat != &"support":
			army += int(have[u])

	# --- specials: carts, lord, siege -------------------------------------
	var depots: int = bb.count_built(&"supply_depot")
	if depots > 0 and int(have.get(&"supply_cart", 0)) < mini(4, 1 + depots):
		if not _try_queue(&"supply_cart", true):
			bb.add_cost(upcoming, Defs.cost_of(&"supply_cart"))
	if int(have.get(&"lord", 0)) == 0 and army >= 5 and bb.time > 300.0:
		if not _try_queue(&"lord"):
			bb.add_cost(upcoming, Defs.cost_of(&"lord"), 0.5)
	if bb.count_built(&"siege_workshop") > 0:
		var forts: bool = bb.enemy_has_fortifications()
		var rams_wanted := 2 if bb.needs_siege else (1 if (forts or army >= 8) else 0)
		var mangonels_wanted := (1 if (forts or army >= 10) else 0) + (1 if bb.needs_siege else 0)
		if int(have.get(&"battering_ram", 0)) < rams_wanted:
			if not _try_queue(&"battering_ram", bb.needs_siege):
				bb.add_cost(upcoming, Defs.cost_of(&"battering_ram"))
		elif int(have.get(&"mangonel", 0)) < mangonels_wanted:
			if not _try_queue(&"mangonel"):
				bb.add_cost(upcoming, Defs.cost_of(&"mangonel"))

	# --- the line army ------------------------------------------------------
	if army < int(bb.profile.max_army):
		var w := composition()
		var total := 0
		for u in w:
			total += int(have.get(u, 0))
		var cands := []
		for u in w:
			var deficit: float = float(w[u]) * float(total + 1) - float(have.get(u, 0))
			cands.append({u = u, deficit = deficit})
		cands.sort_custom(func(a, b): return a.deficit > b.deficit)
		var small_army: bool = army < int(bb.profile.min_attack)
		var listed := 0
		var saving := false
		for c in cands:
			var u: StringName = c.u
			var producer = _producer_for(u)
			if producer == null:
				continue
			if listed < 3:
				bb.add_cost(upcoming, Defs.cost_of(u))
				listed += 1
			if saving and not (small_army or urgent):
				continue
			if _try_queue(u, urgent):
				have[u] = int(have.get(u, 0)) + 1
				army += 1
				if army >= int(bb.profile.max_army):
					break
			elif bb.pop_room(u) and float(c.deficit) > 0.0:
				# The unit we most want is unaffordable: save for it rather than
				# flooding the field with whatever is cheap (unless the army is tiny).
				saving = true
	bb.need_army = upcoming


func _set_rally_points() -> void:
	for b in bb.buildings:
		if not b.is_constructed or (b.def.get("trains", []) as Array).is_empty():
			continue
		var id: int = b.get_instance_id()
		var want: Vector3 = bb.rally
		if b.def_id == &"keep":
			want = bb.ground(bb.home - bb.front_dir * 9.0)   # peasants and carts muster behind the keep
		if not _rally_set.has(id) or (_rally_set[id] as Vector3).distance_to(want) > 4.0:
			_rally_set[id] = want
			b.set_rally_point(want)


# ---------------------------------------------------------------- research --

func _army_shares() -> Dictionary:
	var shares := {}
	var total := 0.0
	for s in bb.military:
		var cat: StringName = s.def.get("category", &"infantry")
		shares[cat] = float(shares.get(cat, 0.0)) + 1.0
		total += 1.0
	for k in shares:
		shares[k] = float(shares[k]) / total
	return shares


func _research() -> void:
	bb.need_tech = {}
	if bb.military.size() < 4 and bb.time < 420.0:
		return
	var in_progress := {}
	for b in bb.buildings:
		if b.is_constructed and not (b.def.get("researches", []) as Array).is_empty():
			for q in b.get_queue():
				if q.get("kind", &"") == &"research":
					in_progress[q.get("id", &"")] = true
	var shares := _army_shares()
	var best: StringName = &""
	var best_score := 0.0
	var best_building = null
	for tech_id in TECH_PRIORITY:
		if bb.ts.has_tech(tech_id) or in_progress.has(tech_id):
			continue
		if float(_block.get(tech_id, 0.0)) > bb.time:
			continue
		var td: Dictionary = Defs.tech(tech_id)
		var ok := true
		for req in td.get("requires", []):
			if not bb.ts.has_tech(req):
				ok = false
		if not ok:
			continue
		var building = null
		for b in bb.built_of(td.get("at", &"")):
			if (b.get_queue() as Array).is_empty():
				building = b
				break
		if building == null:
			continue
		var pr: Dictionary = TECH_PRIORITY[tech_id]
		var relevance := 0.0
		if pr.get("eco", false):
			relevance = clampf(float(bb.workers.size()) / 20.0, 0.0, 1.0)
		else:
			for c in pr.get("cat", []):
				relevance += float(shares.get(c, 0.0))
		var score: float = float(pr.base) * (0.4 + relevance)
		if score > best_score:
			best_score = score
			best = tech_id
			best_building = building
	if best == &"":
		return
	var cost: Dictionary = Defs.cost_of(best)
	bb.add_cost(bb.need_tech, cost, clampf(float(bb.profile.research) * 0.6, 0.0, 1.0))
	if bb.under_attack or not bb.spendable(cost):
		return
	# Lower eagerness = wants a fatter purse before spending on research.
	var slack: float = 1.0 / maxf(0.1, float(bb.profile.research))
	for k in cost:
		if bb.ts.get_res(StringName(k)) < float(cost[k]) * slack:
			return
	if best_building.queue_research(best):
		_pending_tech[best] = bb.time
		bb.note("research %s" % best)
	else:
		_block[best] = bb.time + 15.0
