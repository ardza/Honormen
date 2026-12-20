extends RefCounted
## Worker and supply-cart order logic. Squads delegate their gather / build / repair /
## dropoff / haul orders here every physics tick; per-worker task state lives in `_st`,
## keyed by squad instance id.

const NEAR := 2.5            # metres from a footprint that counts as "at the building"
const REPATH := 2.5          # seconds between repeated move_to calls
const REPAIR_HP := 14.0      # hp per worker-second
const DOUSE_RATE := 0.25     # fire intensity removed per worker-second
const FARM_BATCH := 5.0      # food delivered per hand-in
const SOURCE_SEARCH := 45.0  # how far a gatherer looks for the next deposit / tree
const CART_LOAD_TIME := 2.0

var eco
var _st: Dictionary = {}


func _init(p_eco) -> void:
	eco = p_eco


func forget(squad) -> void:
	_st.erase(squad.get_instance_id())


# ---------------------------------------------------------------- helpers --

static func _valid(e) -> bool:
	return e != null and is_instance_valid(e) and not e.is_queued_for_deletion() and e.is_alive()


static func _is_building(e) -> bool:
	return _valid(e) and e is Building


static func _is_node(e) -> bool:
	return _valid(e) and e is ResourceNode


static func _carried_amount(squad) -> float:
	return float(squad.carried.get("amount", 0.0)) if squad.carried is Dictionary else 0.0


static func _carried_kind(squad) -> StringName:
	return squad.carried.get("kind", &"") if squad.carried is Dictionary else &""


func _signature(order: Dictionary) -> String:
	var t = order.get("node", order.get("building", order.get("to", order.get("target"))))
	var tid := 0
	if t != null and is_instance_valid(t):
		tid = t.get_instance_id()
	return "%s:%d:%s" % [order.get("type", &""), tid, str(order.get("tree_id", ""))]


func _capacity(squad) -> float:
	var ts: TeamState = Game.team(squad.team)
	var mult: float = ts.stat_mult(squad.def_id, "carry") if ts else 1.0
	return maxf(1.0, float(squad.def.get("carry", 10.0)) * mult)


func _rate(squad, key: String, fallback: float) -> float:
	var ts: TeamState = Game.team(squad.team)
	var mult: float = ts.stat_mult(squad.def_id, key) if ts else 1.0
	return float(squad.def.get(key, fallback)) * mult


func _go(squad, st: Dictionary, pos: Vector3, dt: float) -> void:
	st.move_t = float(st.get("move_t", 0.0)) - dt
	st.travel = float(st.get("travel", 0.0)) + dt
	var dest: Vector3 = st.get("dest", Vector3.INF)
	if st.move_t <= 0.0 or dest.distance_squared_to(pos) > 0.3:
		squad.move_to(pos)
		st.dest = pos
		st.move_t = REPATH


func _arrive(squad, st: Dictionary) -> void:
	st.travel = 0.0
	st.move_t = 0.0
	st.erase("dest")
	st.erase("pt")
	squad.move_to(squad.get_center())


func _at_building(squad, b, st: Dictionary) -> bool:
	var d: float = b.distance_to_footprint(squad.get_center())
	return d <= NEAR or (d <= 5.5 and float(st.get("travel", 0.0)) > 14.0)


func _at_point(squad, pos: Vector3, st: Dictionary, radius: float = 1.6) -> bool:
	var p: Vector3 = squad.get_center()
	var d := Vector2(p.x - pos.x, p.z - pos.z).length()
	return d <= radius or (d <= radius + 3.0 and float(st.get("travel", 0.0)) > 14.0)


func _set_carried(squad, kind: StringName, amount: float) -> void:
	squad.carried = {kind = kind, amount = amount}


func _deposit(squad) -> void:
	var amount := _carried_amount(squad)
	var kind := _carried_kind(squad)
	if amount > 0.0 and kind in Defs.RESOURCES:
		var ts: TeamState = Game.team(squad.team)
		if ts:
			ts.add(kind, amount)
	_set_carried(squad, &"", 0.0)


## Walks the carried load to a drop-off. 1 = delivered, 0 = on the way, -1 = no drop-off exists.
func _deliver(squad, st: Dictionary, dt: float, preferred = null) -> int:
	var amount := _carried_amount(squad)
	var kind := _carried_kind(squad)
	if amount <= 0.0 or not (kind in Defs.RESOURCES):
		return 1
	var drop = st.get("drop")
	if not _is_building(drop) or not drop.is_constructed:
		drop = null
		if _is_building(preferred) and preferred.is_constructed and preferred.team == squad.team \
				and kind in preferred.def.get("dropoff", []):
			drop = preferred
		if drop == null:
			drop = eco.find_dropoff(squad.team, kind, squad.get_center())
		if drop == null:
			st.erase("drop")
			return -1
		st.drop = drop
		st.drop_pt = drop.get_approach_point(squad.get_center())
		st.travel = 0.0
	if _at_building(squad, drop, st):
		_deposit(squad)
		st.erase("drop")
		_arrive(squad, st)
		return 1
	_go(squad, st, st.drop_pt, dt)
	return 0


# ------------------------------------------------------------------ entry --

func process(squad, order: Dictionary, dt: float) -> bool:
	if not _valid(squad):
		return true
	var id: int = squad.get_instance_id()
	var sig := _signature(order)
	var st = _st.get(id)
	if st == null or st.sig != sig or eco.frame - int(st.seen) > 3:
		if st != null:
			_leave(squad, st)
		st = {sig = sig, phase = &"start", seen = eco.frame}
		_st[id] = st
	st.seen = eco.frame
	var done := false
	match order.get("type", &""):
		&"gather": done = _gather(squad, order, st, dt)
		&"build": done = _build(squad, order.get("building"), st, dt)
		&"repair": done = _repair(squad, order.get("building"), st, dt)
		&"dropoff": done = _dropoff(squad, order.get("building"), st, dt)
		&"haul": done = _haul(squad, order, st, dt)
		_: done = true
	if done:
		_leave(squad, st)
		_st.erase(id)
		if squad.has_method("set_working"):
			squad.set_working(&"")
	return done


func _leave(squad, st: Dictionary) -> void:
	if st.get("mode", &"") == &"farm":
		var farm = st.get("src")
		var acc := float(st.get("acc", 0.0))
		if acc > 0.0 and _is_building(farm):
			var ts: TeamState = Game.team(squad.team)
			if ts:
				ts.add(farm.def.produces.get("kind", &"food"), acc)
		if farm != null and is_instance_valid(farm):
			farm.farm_release(squad)


# ----------------------------------------------------------------- gather --

func _gather(squad, order: Dictionary, st: Dictionary, dt: float) -> bool:
	if st.phase == &"start":
		var target = order.get("node", order.get("building", order.get("target")))
		if _is_node(target):
			st.mode = &"node"
			st.src = target
			st.res = target.resource
		elif _is_building(target) and target.def.has("produces") and target.team == squad.team:
			st.mode = &"farm"
			st.src = target
			st.res = target.def.produces.get("kind", &"food")
		elif order.has("tree_id") and int(order.tree_id) >= 0:
			st.mode = &"tree"
			st.tree = int(order.tree_id)
			st.res = &"wood"
		elif target != null and is_instance_valid(target) and target is ResourceNode:
			# deposit ran dry before we started: look for another of its kind
			st.mode = &"node"
			st.src = null
			st.res = target.resource
		else:
			return true
		var kind := _carried_kind(squad)
		if st.mode != &"farm" and _carried_amount(squad) > 0.0 and (kind != st.res or _carried_amount(squad) >= _capacity(squad) - 0.01):
			st.phase = &"deliver"
		else:
			if st.mode != &"farm" and kind != st.res:
				_set_carried(squad, &"", 0.0)
			st.phase = &"to_src"
	match st.mode:
		&"node": return _gather_node(squad, st, dt)
		&"tree": return _gather_tree(squad, st, dt)
		&"farm": return _gather_farm(squad, st, dt)
	return true


func _finish_or_deliver(squad, st: Dictionary) -> bool:
	if _carried_amount(squad) > 0.0:
		st.last = true
		st.phase = &"deliver"
		return false
	return true


func _gather_node(squad, st: Dictionary, dt: float) -> bool:
	match st.phase:
		&"to_src":
			if not _is_node(st.get("src")):
				st.src = eco.find_resource_node(st.res, squad.get_center(), SOURCE_SEARCH)
				st.erase("pt")
				if st.src == null:
					return _finish_or_deliver(squad, st)
			var src = st.src
			if not st.has("pt"):
				st.pt = src.get_approach_point(squad.get_center())
				st.travel = 0.0
			var d: float = src.get_center().distance_to(squad.get_center())
			if d <= src.get_radius() + 1.6 or _at_point(squad, st.pt, st, 1.2):
				_arrive(squad, st)
				st.phase = &"work"
				squad.set_working(&"farm" if st.res == &"food" else &"mine", src.get_center())
			else:
				_go(squad, st, st.pt, dt)
		&"work":
			var src = st.get("src")
			var cap := _capacity(squad)
			var have := _carried_amount(squad)
			if _is_node(src):
				have += src.harvest(minf(_rate(squad, "gather_rate", 0.8) * dt, cap - have))
				_set_carried(squad, st.res, have)
			if have >= cap - 0.001:
				squad.set_working(&"")
				st.phase = &"deliver"
			elif not _is_node(src):
				squad.set_working(&"")
				st.phase = &"to_src"
		&"deliver":
			var r := _deliver(squad, st, dt)
			if r == -1:
				return true
			if r == 1:
				if st.get("last", false):
					return true
				st.phase = &"to_src"
	return false


func _tree_alive(tree_id: int) -> bool:
	return tree_id >= 0 and Game.world != null and Game.world.is_tree_alive(tree_id)


func _gather_tree(squad, st: Dictionary, dt: float) -> bool:
	match st.phase:
		&"to_src":
			if not _tree_alive(int(st.get("tree", -1))):
				var from: Vector3 = st.get("tree_pos", squad.get_center())
				st.tree = Game.world.find_nearest_tree(from, SOURCE_SEARCH)
				st.erase("pt")
				if int(st.tree) < 0:
					return _finish_or_deliver(squad, st)
			var tp: Vector3 = Game.world.get_tree_pos(int(st.tree))
			st.tree_pos = tp
			if not st.has("pt"):
				var dir: Vector3 = squad.get_center() - tp
				dir.y = 0.0
				dir = dir.normalized() if dir.length() > 0.05 else Vector3(0, 0, 1)
				st.pt = Game.world.find_nearest_walkable(tp + dir * 1.4, 6.0)
				st.travel = 0.0
			var p: Vector3 = squad.get_center()
			if Vector2(p.x - tp.x, p.z - tp.z).length() <= 2.6 or _at_point(squad, st.pt, st, 1.2):
				_arrive(squad, st)
				st.phase = &"work"
				squad.set_working(&"chop", tp)
			else:
				_go(squad, st, st.pt, dt)
		&"work":
			var cap := _capacity(squad)
			var have := _carried_amount(squad)
			var alive := _tree_alive(int(st.tree))
			if alive:
				have += float(Game.world.harvest_tree(int(st.tree), minf(_rate(squad, "gather_rate", 0.8) * dt, cap - have)))
				_set_carried(squad, &"wood", have)
			if have >= cap - 0.001:
				squad.set_working(&"")
				st.phase = &"deliver"
			elif not alive:
				squad.set_working(&"")
				st.phase = &"to_src"
		&"deliver":
			var r := _deliver(squad, st, dt)
			if r == -1:
				return true
			if r == 1:
				if st.get("last", false):
					return true
				st.phase = &"to_src"
	return false


func _gather_farm(squad, st: Dictionary, dt: float) -> bool:
	var farm = st.get("src")
	if not _is_building(farm) or not farm.is_constructed:
		return true
	var slot: int = farm.farm_claim(squad)
	if slot < 0:
		var other = eco.find_free_farm(squad.team, squad.get_center(), farm)
		if other == null:
			return true
		st.src = other
		st.phase = &"to_src"
		st.erase("pt")
		return false
	match st.phase:
		&"to_src":
			if not st.has("pt"):
				st.pt = farm.get_farm_slot_pos(slot, bool(st.get("alt", false)))
				st.travel = 0.0
			if _at_point(squad, st.pt, st, 1.0) or (float(st.get("travel", 0.0)) > 10.0 and farm.distance_to_footprint(squad.get_center()) < 1.5):
				var look: Vector3 = farm.get_farm_slot_pos(slot, not bool(st.get("alt", false)))
				_arrive(squad, st)
				st.phase = &"work"
				st.work_t = 0.0
				squad.set_working(&"farm", look)
			else:
				_go(squad, st, st.pt, dt)
		&"work":
			var ts: TeamState = Game.team(squad.team)
			var mult: float = ts.get_mult("economy.farm_rate") if ts else 1.0
			st.acc = float(st.get("acc", 0.0)) + float(farm.def.produces.get("rate", 0.5)) * mult * dt
			farm.farm_work(dt)
			if st.acc >= FARM_BATCH:
				if ts:
					ts.add(st.res, st.acc)
				st.acc = 0.0
			st.work_t = float(st.get("work_t", 0.0)) + dt
			if st.work_t > 9.0:
				# hoe the furrow back the other way
				st.alt = not bool(st.get("alt", false))
				st.phase = &"to_src"
				st.erase("pt")
				squad.set_working(&"")
	return false


# ------------------------------------------------------- build and repair --

func _build(squad, building, st: Dictionary, dt: float) -> bool:
	var b = st.get("b", building)
	if not _is_building(b):
		if b != building and _is_building(building):
			b = building
		else:
			return true
	st.b = b
	if b.is_constructed:
		return _after_build(squad, b, st)
	if _at_building(squad, b, st):
		if st.phase != &"work":
			_arrive(squad, st)
			st.phase = &"work"
			squad.set_working(&"build", b.get_center())
		b.contribute_build(squad, _rate(squad, "build_rate", 1.0) * dt)
		if b.is_constructed:
			return _after_build(squad, b, st)
	else:
		st.phase = &"walk"
		if not st.has("pt"):
			st.pt = b.get_approach_point(squad.get_center())
			st.travel = 0.0
		_go(squad, st, st.pt, dt)
	return false


## A finished job rolls straight into the next foundation nearby, or into working the
## building just raised (farm, lumber camp, mining camp).
func _after_build(squad, b, st: Dictionary) -> bool:
	squad.set_working(&"")
	var next = eco.find_unfinished_near(squad.team, b.get_center(), 26.0)
	if next != null:
		st.b = next
		st.phase = &"walk"
		st.erase("pt")
		st.erase("dest")
		st.travel = 0.0
		return false
	if not _valid_worker(squad):
		return true
	if b.def.has("produces") and b.farm_has_free_slot():
		squad.order(&"gather", {building = b})
		return false
	var drops: Array = b.def.get("dropoff", [])
	if drops.size() >= 1 and drops.size() <= 3 and not b.def.has("produces"):
		for res in drops:
			if _order_gather(squad, res, b.get_center(), 30.0):
				return false
	return true


func _valid_worker(squad) -> bool:
	return squad.def.get("category", &"") == &"worker"


func _repair(squad, building, st: Dictionary, dt: float) -> bool:
	if not _is_building(building):
		return true
	var b = building
	if not b.is_constructed:
		return _build(squad, b, st, dt)
	if not b.is_burning() and b.hp >= b.max_hp - 0.01:
		return true
	if _at_building(squad, b, st):
		if st.phase != &"work":
			_arrive(squad, st)
			st.phase = &"work"
			squad.set_working(&"build", b.get_center())
		if b.is_burning():
			b.douse(DOUSE_RATE * _rate(squad, "build_rate", 1.0) * dt)
		else:
			st.acc = float(st.get("acc", 0.0)) + REPAIR_HP * _rate(squad, "build_rate", 1.0) * dt
			if st.acc >= 8.0:
				var want: float = st.acc
				st.acc = 0.0
				if b.repair(want) <= 0.0 and b.hp < b.max_hp - 0.01:
					if squad.team == Game.player_team:
						Events.alert.emit(&"not_enough", "Not enough materials to repair", b.get_center())
					return true
	else:
		st.phase = &"walk"
		if not st.has("pt"):
			st.pt = b.get_approach_point(squad.get_center())
			st.travel = 0.0
		_go(squad, st, st.pt, dt)
	return false


func _dropoff(squad, building, st: Dictionary, dt: float) -> bool:
	return _deliver(squad, st, dt, building) != 0


# ------------------------------------------------------------------- carts --

func _haul(squad, order: Dictionary, st: Dictionary, dt: float) -> bool:
	var depot = order.get("to", order.get("building"))
	if not _is_building(depot) or depot.team != squad.team or depot.get_supply_max() <= 0.0:
		return true
	var cargo := float(squad.def.get("cargo", 50.0))
	if st.phase == &"start":
		st.phase = &"to_depot" if (_carried_kind(squad) == &"supply" and _carried_amount(squad) > 0.0) else &"to_source"
	match st.phase:
		&"to_source":
			var src = st.get("src")
			if not _is_building(src):
				src = eco.find_supply_origin(squad.team, squad.get_center())
				if src == null or src == depot:
					return true
				st.src = src
				st.pt = src.get_approach_point(squad.get_center())
				st.travel = 0.0
			if _at_building(squad, src, st):
				_arrive(squad, st)
				st.phase = &"load"
				st.t = 0.0
			else:
				_go(squad, st, st.pt, dt)
		&"load":
			var src = st.get("src")
			if not _is_building(src):
				st.phase = &"to_source"
				return false
			st.t = float(st.get("t", 0.0)) + dt
			if st.t >= CART_LOAD_TIME and src.supply_stock >= minf(cargo, 20.0):
				var take: float = -src.add_supply(-cargo)
				_set_carried(squad, &"supply", take)
				st.phase = &"to_depot"
				st.erase("pt")
		&"to_depot":
			if not depot.is_constructed:
				# wait beside the works until the depot is raised
				if not _at_building(squad, depot, st):
					if not st.has("pt"):
						st.pt = depot.get_approach_point(squad.get_center())
					_go(squad, st, st.pt, dt)
				return false
			if not st.has("pt"):
				st.pt = depot.get_approach_point(squad.get_center())
				st.travel = 0.0
			if _at_building(squad, depot, st):
				_arrive(squad, st)
				st.phase = &"unload"
				st.t = 0.0
			else:
				_go(squad, st, st.pt, dt)
		&"unload":
			st.t = float(st.get("t", 0.0)) + dt
			if st.t < CART_LOAD_TIME:
				return false
			var have := _carried_amount(squad)
			var given: float = depot.add_supply(have)
			have -= given
			_set_carried(squad, &"supply" if have > 0.01 else &"", maxf(0.0, have))
			if have > 0.01:
				# depot is full: automatic carts look elsewhere, manual ones wait for room
				if order.get("auto", false):
					return true
				st.t = 0.0
				return false
			if order.get("auto", false):
				return true
			st.phase = &"to_source"
			st.erase("src")
			st.erase("pt")
	return false


## Idle carts haul to the friendly depot with the lowest stock.
func automate_carts(team: int) -> void:
	var depots: Array = []
	for b in eco.get_supply_sources(team):
		if not b.def.get("supply_source", false) and b.get_supply_fraction() < 0.98:
			depots.append(b)
	if depots.is_empty() or eco.find_supply_origin(team, Vector3.ZERO) == null:
		return
	var pending := {}
	var idle: Array = []
	for cart in eco.get_carts(team):
		if cart.is_idle():
			idle.append(cart)
		else:
			var o: Dictionary = cart.get_order()
			if o.get("type", &"") == &"haul" and _is_building(o.get("to")):
				pending[o.to] = float(pending.get(o.to, 0.0)) + float(cart.def.get("cargo", 50.0))
	for cart in idle:
		var best = null
		var best_f := 0.98
		for d in depots:
			var f: float = (d.supply_stock + float(pending.get(d, 0.0))) / maxf(1.0, d.get_supply_max())
			if f < best_f:
				best_f = f
				best = d
		if best == null:
			# everything is covered: still top up whatever a held load fits into
			if _carried_amount(cart) <= 0.0:
				continue
			best = depots[0]
		pending[best] = float(pending.get(best, 0.0)) + float(cart.def.get("cargo", 50.0))
		cart.order(&"haul", {to = best, auto = true})


# ------------------------------------------------------- high-level orders --

func assign(squad, target) -> void:
	if not _valid(squad):
		return
	if target is Dictionary:
		if target.has("tree_id"):
			squad.order(&"gather", {tree_id = int(target.tree_id)})
		elif target.has("pos"):
			assign_at(squad, target.pos)
		return
	if target is int:
		squad.order(&"gather", {tree_id = target})
		return
	if target is Vector3:
		assign_at(squad, target)
		return
	if squad.def.has("cargo"):
		if _is_building(target) and target.team == squad.team and target.get_supply_max() > 0.0 \
				and not target.def.get("supply_source", false):
			squad.order(&"haul", {to = target})
		elif _is_building(target):
			squad.order(&"move", {pos = target.get_approach_point(squad.get_center())})
		return
	if _is_node(target):
		squad.order(&"gather", {node = target})
		return
	if not _is_building(target):
		return
	if target.team != squad.team:
		squad.order(&"attack", {target = target})
		return
	if not target.is_constructed:
		squad.order(&"build", {building = target})
	elif target.is_burning() or target.hp < target.max_hp * 0.995:
		squad.order(&"repair", {building = target})
	elif target.def.has("produces"):
		squad.order(&"gather", {building = target})
	elif _carried_amount(squad) > 0.0 and _carried_kind(squad) in target.def.get("dropoff", []):
		squad.order(&"dropoff", {building = target})
	elif int(target.def.get("garrison", 0)) > 0:
		squad.order(&"garrison", {building = target})
	else:
		squad.order(&"move", {pos = target.get_approach_point(squad.get_center())})


func assign_at(squad, pos: Vector3) -> bool:
	if not _valid(squad) or Game.world == null:
		return false
	var owner = eco.get_cell_owner(Game.world.world_to_cell(pos))
	if owner == null:
		for n in eco.get_resource_nodes():
			if n.get_center().distance_to(pos) <= n.get_radius() + 1.0:
				owner = n
				break
	if _is_node(owner):
		squad.order(&"gather", {node = owner})
		return true
	if _is_building(owner) and owner.team == squad.team:
		if not owner.is_constructed or owner.def.has("produces") or owner.is_burning() or owner.hp < owner.max_hp * 0.995:
			assign(squad, owner)
			return true
		return false
	var tree: int = Game.world.find_nearest_tree(pos, 4.0)
	if tree >= 0:
		squad.order(&"gather", {tree_id = tree})
		return true
	return false


func _order_gather(squad, resource: StringName, from: Vector3, max_dist: float) -> bool:
	if resource == &"wood":
		var tree: int = Game.world.find_nearest_tree(from, max_dist)
		if tree < 0:
			return false
		squad.order(&"gather", {tree_id = tree})
		return true
	var node = eco.find_resource_node(resource, from, max_dist)
	if node == null:
		return false
	squad.order(&"gather", {node = node})
	return true


func auto_gather(squad, resource: StringName) -> bool:
	if not _valid(squad) or Game.world == null:
		return false
	var pos: Vector3 = squad.get_center()
	if resource == &"food":
		var farm = eco.find_free_farm(squad.team, pos)
		var berries = eco.find_resource_node(&"food", pos, 70.0)
		if farm != null and (berries == null or farm.get_center().distance_to(pos) <= berries.get_center().distance_to(pos) + 20.0):
			squad.order(&"gather", {building = farm})
			return true
		if berries != null:
			squad.order(&"gather", {node = berries})
			return true
		berries = eco.find_resource_node(&"food", pos)
		if berries != null:
			squad.order(&"gather", {node = berries})
			return true
		return false
	if resource == &"wood":
		if _order_gather(squad, &"wood", pos, 60.0):
			return true
		# look around our wood drop-offs before giving up
		for b in eco.get_buildings(squad.team):
			if b.is_constructed and &"wood" in b.def.get("dropoff", []) and _order_gather(squad, &"wood", b.get_center(), 80.0):
				return true
		return _order_gather(squad, &"wood", pos, 400.0)
	return _order_gather(squad, resource, pos, 9999.0)


## Allocation bucket of a worker: resource kind, "build", "idle" or "other".
func job_of(squad) -> String:
	if squad.is_idle():
		return "idle"
	var o: Dictionary = squad.get_order()
	match o.get("type", &"idle"):
		&"build", &"repair":
			return "build"
		&"gather":
			if o.has("tree_id"):
				return "wood"
			var t = o.get("node", o.get("building", o.get("target")))
			if t != null and is_instance_valid(t):
				if t is ResourceNode:
					return String(t.resource)
				if t is Building and t.def.has("produces"):
					return String(t.def.produces.get("kind", &"food"))
			var st = _st.get(squad.get_instance_id())
			if st != null and st.has("res"):
				return String(st.res)
			return "other"
		&"dropoff":
			var kind := _carried_kind(squad)
			return String(kind) if kind in Defs.RESOURCES else "other"
	return "other"
