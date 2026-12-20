extends RefCounted
## Economy manager: trains peasants, keeps a ledger of what every worker was
## told to do, steers the allocation toward what the build / production / research
## plans are short of, asks for drop-off camps and farms, and trades at the market.
##
## The ledger (`jobs`) is the AI's own record: Economy only reports counts
## (get_worker_allocation) and idle workers, so the AI remembers its assignments
## and reconciles them with get_idle_workers() every tick.

const BASE_WEIGHTS := [
	{&"food": 0.46, &"wood": 0.40, &"stone": 0.09, &"iron": 0.0, &"gold": 0.05},
	{&"food": 0.36, &"wood": 0.28, &"stone": 0.10, &"iron": 0.14, &"gold": 0.12},
	{&"food": 0.30, &"wood": 0.22, &"stone": 0.12, &"iron": 0.18, &"gold": 0.18},
]
const GATHER_KINDS: Array[StringName] = [&"food", &"wood", &"stone", &"iron", &"gold"]
const CAMP_DISTANCE := 24.0        # build a new drop-off when the walk is longer than this

var ai
var bb
var jobs: Dictionary = {}          # worker instance id -> {kind, target, t, until}
var target_alloc: Dictionary = {}  # resource -> wanted worker count
var current_alloc: Dictionary = {} # resource -> ledger count
var shortfall: Dictionary = {}     # resource -> amount the plans lack right now
var _blocked: Dictionary = {}      # resource -> time until gathering is retried
var _retry_at: Dictionary = {}     # worker id -> time
var _next_train: float = 0.0
var _next_trade: float = 12.0
var _next_camp_check: float = 6.0
var _berries_ok: bool = true


func _init(p_ai, p_bb) -> void:
	ai = p_ai
	bb = p_bb


func tick() -> void:
	_reconcile()
	if bb.keep == null:
		return
	_train_workers()
	_compute_targets()
	_assign()
	if bb.time >= _next_camp_check:
		_next_camp_check = bb.time + 9.0
		_check_camps()
	if bb.profile.trade and bb.time >= _next_trade:
		_next_trade = bb.time + 8.0
		_trade()


# ------------------------------------------------------------ ledger API --

func job_of(worker) -> StringName:
	var j = jobs.get(worker.get_instance_id())
	return j.kind if j != null else &""


func count_job(kind: StringName) -> int:
	var n := 0
	for id in jobs:
		if jobs[id].kind == kind:
			n += 1
	return n


func count_on(target) -> int:
	var n := 0
	for id in jobs:
		if jobs[id].get("target") == target:
			n += 1
	return n


func release(worker) -> void:
	jobs.erase(worker.get_instance_id())


func release_target(target) -> void:
	for id in jobs.keys():
		if jobs[id].get("target") == target:
			jobs.erase(id)


## Sends a worker to build or repair `building`. kind: &"build" | &"repair".
func assign_site(worker, building, kind: StringName) -> void:
	Game.economy.assign_worker(worker, building)
	jobs[worker.get_instance_id()] = {kind = kind, target = building, t = bb.time}


## Picks up to n workers for a construction/repair job near pos: idle ones first,
## then gatherers of whatever the team is least short of. Never strips the last
## food / wood gatherers.
func take_builders(n: int, pos: Vector3) -> Array:
	var cands := []
	for w in bb.workers:
		if not bb.valid(w):
			continue
		var kind := job_of(w)
		if kind == &"build" or kind == &"repair" or kind == &"flee":
			continue
		var score: float = w.get_center().distance_to(pos)
		if kind == &"":
			score -= 200.0
		elif float(shortfall.get(kind, 0.0)) > 0.0:
			score += 60.0
		if (kind == &"food" or kind == &"wood") and int(current_alloc.get(kind, 0)) <= 1:
			score += 500.0
		cands.append({w = w, score = score})
	cands.sort_custom(func(a, b): return a.score < b.score)
	var out := []
	for c in cands:
		if out.size() >= n:
			break
		out.append(c.w)
	return out


## Workers run for the keep (and shelter inside when it has room) until `until`.
func flee(worker, until: float) -> void:
	var id: int = worker.get_instance_id()
	var j = jobs.get(id)
	if j != null and j.kind == &"flee":
		j.until = maxf(float(j.until), until)
		return
	jobs[id] = {kind = &"flee", target = null, t = bb.time, until = until}
	if bb.keep != null and int(bb.keep.def.get("garrison", 0)) > 0 \
			and worker.get_center().distance_to(bb.home) > 10.0:
		worker.order(&"garrison", {building = bb.keep})
	else:
		worker.order(&"move", {pos = bb.ground(bb.home - bb.front_dir * 6.0)})


# -------------------------------------------------------------- internals --

func _reconcile() -> void:
	var live := {}
	for w in bb.workers:
		live[w.get_instance_id()] = w
	var idle_reported := {}
	if Game.economy != null:
		for w in Game.economy.get_idle_workers(bb.team):
			if bb.valid(w):
				idle_reported[w.get_instance_id()] = true
	for id in jobs.keys():
		var j: Dictionary = jobs[id]
		if not live.has(id):
			jobs.erase(id)
			continue
		match j.kind:
			&"flee":
				if bb.time >= float(j.until):
					jobs.erase(id)
					var w = live[id]
					if bb.keep != null and bb.keep.has_method("release_garrison") \
							and w in bb.keep.get_garrison():
						bb.keep.release_garrison()
				continue
			&"build":
				if not bb.valid(j.target) or j.target.is_constructed:
					jobs.erase(id)
					continue
			&"repair":
				if not bb.valid(j.target) or (j.target.get_health_fraction() >= 0.99 \
						and not j.target.is_burning()):
					jobs.erase(id)
					continue
			_:
				if j.get("target") != null and not bb.valid(j.target):
					jobs.erase(id)
					continue
		if idle_reported.has(id) and bb.time - float(j.t) > 3.0:
			jobs.erase(id)
	for id in _retry_at.keys():
		if not live.has(id):
			_retry_at.erase(id)


func _worker_target() -> int:
	var p: Dictionary = bb.profile
	var n := int(p.worker_start) + int(bb.time / 60.0 * float(p.worker_growth))
	return clampi(n, 0, int(p.worker_cap))


func _train_workers() -> void:
	if bb.time < _next_train or not bb.keep.is_constructed:
		return
	var queue: Array = bb.keep.get_queue()
	var queued := 0
	for q in queue:
		if q.get("id", &"") == &"peasant":
			queued += 1
	if bb.workers.size() + queued >= _worker_target() or queue.size() >= 2:
		return
	if not bb.pop_room(&"peasant"):
		return
	# Peasants come first while the economy is small; later they respect the build reservation.
	if not bb.spendable(Defs.cost_of(&"peasant"), bb.workers.size() < 12):
		return
	if not bb.keep.queue_production(&"peasant"):
		_next_train = bb.time + 4.0


func _compute_targets() -> void:
	var wanted := {}
	bb.add_cost(wanted, bb.need_build)
	bb.add_cost(wanted, bb.need_army)
	bb.add_cost(wanted, bb.need_tech)
	shortfall.clear()
	var total_short := 0.0
	for r in GATHER_KINDS:
		var s := maxf(0.0, float(wanted.get(r, 0.0)) - bb.ts.get_res(r))
		shortfall[r] = s
		total_short += s
	var weights := {}
	var base: Dictionary = BASE_WEIGHTS[clampi(bb.phase, 0, 2)]
	var sum := 0.0
	for r in GATHER_KINDS:
		var w: float = float(base[r])
		if total_short > 0.0:
			w += 0.7 * float(shortfall[r]) / total_short
		if bb.ts.get_res(r) > 900.0 and float(shortfall[r]) <= 0.0:
			w *= 0.35
		if float(_blocked.get(r, 0.0)) > bb.time:
			w = 0.0
		weights[r] = w
		sum += w
	var gatherers := 0
	current_alloc.clear()
	for w in bb.workers:
		var kind := job_of(w)
		if kind == &"build" or kind == &"repair" or kind == &"flee":
			continue
		gatherers += 1
		if kind != &"":
			current_alloc[kind] = int(current_alloc.get(kind, 0)) + 1
	target_alloc.clear()
	if sum <= 0.0 or gatherers == 0:
		return
	# Largest-remainder rounding so the counts add up to the gatherers we have.
	var rema := []
	var used := 0
	for r in GATHER_KINDS:
		var exact: float = float(weights[r]) / sum * gatherers
		var n := int(floor(exact))
		target_alloc[r] = n
		used += n
		rema.append({r = r, f = exact - n})
	rema.sort_custom(func(a, b): return a.f > b.f)
	var i := 0
	while used < gatherers and i < rema.size():
		target_alloc[rema[i].r] += 1
		used += 1
		i += 1
	# Nobody starves or runs out of timber because of rounding.
	for r in [&"food", &"wood"]:
		if gatherers >= 3 and int(target_alloc.get(r, 0)) == 0 and float(weights[r]) > 0.0:
			var donor := _largest(target_alloc)
			if donor != &"" and int(target_alloc[donor]) > 1:
				target_alloc[donor] -= 1
				target_alloc[r] = 1
	_berries_ok = Game.economy.find_resource_node(&"food", bb.home, 80.0) != null
	var slots: int = maxi(1, int(Defs.building(&"farm").get("worker_slots", 4)))
	var food_workers: int = int(target_alloc.get(&"food", 0))
	if _berries_ok:
		bb.farms_wanted = 1 if bb.time > 240.0 else 0
	else:
		bb.farms_wanted = clampi(int(ceil(float(food_workers) / slots)), 1, 6)


func _largest(d: Dictionary) -> StringName:
	var best: StringName = &""
	var best_n := -1
	for k in d:
		if int(d[k]) > best_n:
			best_n = int(d[k])
			best = k
	return best


func _deficit(r: StringName) -> int:
	return int(target_alloc.get(r, 0)) - int(current_alloc.get(r, 0))


func _assign() -> void:
	if target_alloc.is_empty():
		return
	# 1. everyone without a job
	for w in bb.workers:
		if not bb.valid(w) or job_of(w) != &"":
			continue
		var id: int = w.get_instance_id()
		if float(_retry_at.get(id, 0.0)) > bb.time:
			continue
		if not _assign_best(w):
			_retry_at[id] = bb.time + 5.0
	# 2. rebalance: move at most two workers per tick from the most over-staffed
	#    resource to the most under-staffed one (with hysteresis against thrash).
	for _i in 2:
		var over: StringName = &""
		var under: StringName = &""
		var over_n := 0
		var under_n := 0
		for r in GATHER_KINDS:
			var d := _deficit(r)
			if float(_blocked.get(r, 0.0)) > bb.time:
				continue
			if d > under_n:
				under_n = d
				under = r
			if -d > over_n:
				over_n = -d
				over = r
		if over == &"" or under == &"":
			break
		if over_n + under_n < 3 and int(current_alloc.get(under, 0)) > 0:
			break
		var mover = null
		var oldest := INF
		for w in bb.workers:
			var j = jobs.get(w.get_instance_id())
			if j != null and j.kind == over and bb.time - float(j.t) > 10.0 and float(j.t) < oldest:
				oldest = float(j.t)
				mover = w
		if mover == null:
			break
		if _assign_to(mover, under):
			current_alloc[over] = int(current_alloc.get(over, 0)) - 1
		else:
			break


func _assign_best(w) -> bool:
	var order := GATHER_KINDS.duplicate()
	order.sort_custom(func(a, b): return _deficit(a) > _deficit(b))
	for r in order:
		if float(_blocked.get(r, 0.0)) > bb.time:
			continue
		if int(target_alloc.get(r, 0)) <= 0 and _deficit(r) <= 0:
			continue
		if _assign_to(w, r):
			return true
	return false


## Tries to put a worker on a resource. Returns false (and backs off) when the
## Economy cannot find a source.
func _assign_to(w, r: StringName) -> bool:
	var eco = Game.economy
	var ok := false
	var target = null
	if r == &"food":
		if _berries_ok:
			ok = eco.auto_gather(w, &"food")
		if not ok:
			target = _free_farm()
			if target != null:
				eco.assign_worker(w, target)
				ok = true
			else:
				bb.farms_wanted = maxi(bb.farms_wanted, bb.count_of(&"farm") + 1)
				_blocked[r] = bb.time + 6.0
	else:
		ok = eco.auto_gather(w, r)
		if not ok:
			_blocked[r] = bb.time + 20.0
	if ok:
		jobs[w.get_instance_id()] = {kind = r, target = target, t = bb.time}
		current_alloc[r] = int(current_alloc.get(r, 0)) + 1
	return ok


func _free_farm():
	for f in bb.built_of(&"farm"):
		var slots: int = int(f.def.get("worker_slots", 4))
		if maxi(int(f.get_worker_count()), count_on(f)) < slots:
			return f
	return null


## Asks the build planner for drop-off camps when gatherers walk too far.
func _check_camps() -> void:
	bb.camp_requests.clear()
	var eco = Game.economy
	var world = Game.world
	# --- wood: follow the tree line as it recedes ---
	if int(current_alloc.get(&"wood", 0)) >= 3 and bb.count_of(&"lumber_camp") < 4:
		var ref: Vector3 = bb.home
		var camps: Array = bb.by_def.get(&"lumber_camp", [])
		if not camps.is_empty():
			ref = camps[camps.size() - 1].get_center()
		var tree: int = world.find_nearest_tree(ref, 90.0)
		if tree >= 0:
			var tpos: Vector3 = world.get_tree_pos(tree)
			if _nearest_dropoff_dist(tpos, &"wood") > CAMP_DISTANCE and _safe_spot(tpos):
				var toward: Vector3 = bb.home - tpos
				toward.y = 0.0
				bb.camp_requests.append({id = &"lumber_camp", pos = tpos + toward.normalized() * 6.0})
	# --- stone / iron / gold deposits ---
	for r in [&"stone", &"iron", &"gold"]:
		if int(target_alloc.get(r, 0)) <= 0 and float(shortfall.get(r, 0.0)) <= 0.0:
			continue
		var node = eco.find_resource_node(r, bb.home, 120.0)
		if node == null or not bb.valid(node):
			continue
		var npos: Vector3 = node.get_center()
		if _nearest_dropoff_dist(npos, r) > CAMP_DISTANCE and _safe_spot(npos) \
				and bb.count_of(&"mining_camp") < 5:
			var toward2: Vector3 = bb.home - npos
			toward2.y = 0.0
			bb.camp_requests.append({id = &"mining_camp", pos = npos + toward2.normalized() * 6.0})
			_blocked.erase(r)


func _nearest_dropoff_dist(pos: Vector3, r: StringName) -> float:
	var best := INF
	for b in bb.buildings:
		if r in b.def.get("dropoff", []):
			best = minf(best, b.get_center().distance_to(pos))
	return best


## Not on the enemy's doorstep.
func _safe_spot(pos: Vector3) -> bool:
	if bb.enemy_team < 0:
		return true
	return pos.distance_to(bb.home) < pos.distance_to(bb.enemy_home)


## Sells what piles up, buys what the plans are stuck on.
func _trade() -> void:
	var markets: Array = bb.built_of(&"market")
	if markets.is_empty():
		return
	var market = markets[0]
	var enabled := {}
	var listed := false
	for a in market.get_actions():
		listed = true
		enabled[a.get("id", &"")] = bool(a.get("enabled", false))
	# Buy the scarcest thing the plans need, if there is gold to spare.
	var short: StringName = &""
	var short_amt := 100.0
	for r in [&"food", &"wood", &"stone", &"iron"]:
		var s: float = float(shortfall.get(r, 0.0))
		if float(_blocked.get(r, 0.0)) > bb.time:
			s *= 2.0
		if s > short_amt:
			short_amt = s
			short = r
	var gold: float = bb.ts.get_res(&"gold")
	if short != &"" and gold > 160.0 + float(shortfall.get(&"gold", 0.0)):
		var buy := StringName("buy_" + String(short))
		if (not listed or enabled.get(buy, false)) and market.do_action(buy):
			bb.note("market: bought %s" % short)
			return
	# Sell a surplus when gold is what is missing (or simply low).
	if float(shortfall.get(&"gold", 0.0)) > 0.0 or gold < 150.0:
		var best: StringName = &""
		var best_amt := 500.0
		for r in [&"food", &"wood", &"stone", &"iron"]:
			var have: float = bb.ts.get_res(r)
			if float(shortfall.get(r, 0.0)) <= 0.0 and have > best_amt:
				best_amt = have
				best = r
		if best != &"":
			var sell := StringName("sell_" + String(best))
			if (not listed or enabled.get(sell, false)) and market.do_action(sell):
				bb.note("market: sold %s" % best)
