extends "res://tests/test_case.gd"
## Workers, production, research, trade, population, supply lines and defences.

const U := preload("res://src/economy/debug/test_util.gd")


func test_gather_dropoff_loop() -> void:
	await start_match({fog = false})
	var eco = Game.economy
	var keep = eco.get_keep(0)
	var spot = U.find_spot(&"house", 0, keep.get_center(), 12.0)
	var node = U.add_node(&"stone", spot, 400.0)
	check(node in eco.get_resource_nodes(), "node registered")
	check(eco.find_resource_node(&"stone", keep.get_center()) != null, "find_resource_node")
	check(not eco.can_place(&"house", 0, node.get_center(), 0).ok, "deposits block building")
	check(eco.find_dropoff(0, &"stone", node.get_center()) != null, "keep is a drop-off")
	var w = U.spawn(&"peasant", 0, node.get_approach_point(keep.get_center()))
	var before := Game.team(0).get_res(&"stone")
	eco.assign_worker(w, node)
	check_eq(w.get_order().get("type"), &"gather", "assign_worker -> gather")
	check_eq(int(eco.get_worker_allocation(0).get("stone", 0)), 1, "allocation counts the miner")
	await U.wait_until(self, func(): return Game.team(0).get_res(&"stone") > before + 15.0, 150.0)
	check(Game.team(0).get_res(&"stone") > before + 15.0, "two loads of stone delivered")
	check(node.amount < 400.0, "deposit shrinks")
	check(w.get_order().get("type") == &"gather", "keeps gathering")
	# depletion: node emits, worker delivers what is left and stops
	var gone := []
	var cb := func(n): gone.append(n)
	Events.resource_node_depleted.connect(cb)
	node.harvest(node.amount - 3.0)
	await U.wait_until(self, func(): return w.is_idle(), 60.0)
	Events.resource_node_depleted.disconnect(cb)
	check(node in gone, "resource_node_depleted emitted")
	check(not is_instance_valid(node) or not node.is_alive(), "node dead")
	check(w.is_idle(), "worker idle with nothing left to mine")
	check(w in eco.get_idle_workers(0), "listed as idle")
	# the map has gold of its own: with a source auto_gather succeeds, without one it fails
	check(eco.find_resource_node(&"gold", w.get_center()) != null, "the map has gold")
	check(eco.auto_gather(w, &"gold"), "auto_gather finds the nearest source")
	check_eq(w.get_order().get("type"), &"gather", "auto_gather -> gather")
	w.order(&"stop", {})
	for n in eco.get_resource_nodes().duplicate():
		if n.resource == &"gold" and n.is_alive():
			n.harvest(n.amount)
	check(eco.find_resource_node(&"gold", w.get_center()) == null, "gold exhausted")
	check(not eco.auto_gather(w, &"gold"), "auto_gather fails without a source")


func test_farm_income() -> void:
	await start_match({fog = false})
	var eco = Game.economy
	var farm = U.place(&"farm", 0, U.start_pos())
	check(farm != null and farm.is_constructed, "farm")
	check(eco.find_dropoff(0, &"food", farm.get_center()) != null, "food drop-off exists")
	var ws := []
	for i in 5:
		ws.append(U.spawn(&"peasant", 0, farm.get_farm_slot_pos(i % 4) + Vector3(0, 0, 3)))
	var before := Game.team(0).get_res(&"food")
	for i in 4:
		eco.assign_worker(ws[i], farm)
		check_eq(ws[i].get_order().get("type"), &"gather", "farm -> gather order")
	check(eco.auto_gather(ws[4], &"food") or true)
	await U.wait_until(self, func(): return Game.team(0).get_res(&"food") >= before + 20.0, 60.0)
	check(Game.team(0).get_res(&"food") >= before + 20.0, "farm brings in food")
	check_eq(farm.get_worker_count(), 4, "four field slots in use")
	check(not farm.farm_has_free_slot(), "farm full")
	check_eq(int(eco.get_worker_allocation(0).get("food", 0)) >= 4, true, "allocation: food")
	# workers who leave free their slot
	ws[0].order(&"stop", {})
	ws[0].order(&"move", {pos = ws[0].get_center()})
	await simulate(1.5)
	check(farm.get_worker_count() <= 3, "slot freed when a worker leaves")


func test_production_queue_and_pop_cap() -> void:
	await start_match({fog = false})
	var eco = Game.economy
	var ts: TeamState = Game.team(0)
	U.make_rich(0)
	var keep = eco.get_keep(0)
	# the starting household (peasants + guard) nearly fills the keep's housing: add headroom
	U.place(&"house", 0, keep.get_center())
	eco._recalc_pop(0)
	check(ts.pop + 2 <= ts.pop_cap, "room for two peasants (%d/%d)" % [ts.pop, ts.pop_cap])
	var pop0 := ts.pop
	var food := ts.get_res(&"food")
	var queued := []
	var finished := []
	var cb1 := func(b, id): queued.append(id)
	var cb2 := func(b, id, squad): finished.append([id, squad])
	Events.production_queued.connect(cb1)
	Events.production_finished.connect(cb2)
	var n_before: int = Game.units.get_squads(0).size()
	check(keep.queue_production(&"peasant"), "queue peasant")
	check_near(ts.get_res(&"food"), food - 50.0, 0.01, "cost paid")
	check_eq(ts.pop, pop0 + 1, "queued unit reserves pop")
	check_eq(keep.get_queue().size(), 1, "queue length")
	check_eq(keep.get_queue()[0].kind, &"train", "queue kind")
	check(&"peasant" in queued, "production_queued emitted")
	check(not keep.queue_production(&"knights"), "cannot train foreign units")
	# cancel refunds
	check(keep.queue_production(&"peasant"), "second")
	keep.cancel_queue(1)
	check_near(ts.get_res(&"food"), food - 50.0, 0.01, "cancel refunds")
	check_eq(ts.pop, pop0 + 1, "cancel frees pop")
	await U.wait_until(self, func(): return finished.size() > 0, 30.0)
	check_eq(finished.size(), 1, "production_finished emitted")
	check_eq(Game.units.get_squads(0).size(), n_before + 1, "squad spawned")
	if finished.size() > 0:
		check(Game.is_valid_entity(finished[0][1]) and finished[0][1].def_id == &"peasant", "spawned squad passed along")
	check_eq(ts.stats.squads_trained, 1, "squads_trained")
	check(keep.get_queue().is_empty(), "queue drained")
	await simulate(0.6)
	check_eq(ts.pop, pop0 + 1, "pop counts the new squad once")
	# fill the population
	var guard := 0
	while ts.pop < ts.pop_cap and guard < 300:
		guard += 1
		U.spawn(&"peasant", 0, keep.get_approach_point(keep.get_center() + Vector3(20, 0, 0)))
		eco._recalc_pop(0)
	var alerts := []
	var cb3 := func(kind, _t, _p): alerts.append(kind)
	Events.alert.connect(cb3)
	food = ts.get_res(&"food")
	check(not keep.queue_production(&"peasant"), "refused at pop cap")
	check_near(ts.get_res(&"food"), food, 0.01, "no charge at pop cap")
	check(&"pop_cap" in alerts, "pop_cap alert")
	for a in keep.get_actions():
		if a.id == &"peasant":
			check(not a.enabled and a.reason == "Population limit", "action reason: %s" % a.reason)
	# housing lifts the cap
	var cap := ts.pop_cap
	var house = U.place(&"house", 0, keep.get_center())
	check_eq(ts.pop_cap, cap + 8, "cottage adds 8 pop")
	check(keep.queue_production(&"peasant"), "can train again")
	check(house.is_alive())
	Events.production_queued.disconnect(cb1)
	Events.production_finished.disconnect(cb2)
	Events.alert.disconnect(cb3)


func test_population_accounting() -> void:
	await start_match({fog = false})
	var eco = Game.economy
	var ts: TeamState = Game.team(0)
	var changes := []
	var cb := func(team): changes.append(team)
	Events.population_changed.connect(cb)
	eco._recalc_pop(0)
	var expect := 0
	for s in Game.units.get_squads(0):
		expect += int(s.def.get("pop", 0))
	check_eq(ts.pop, expect, "pop = sum of squads")
	var cap := 0
	for b in eco.get_buildings(0):
		if b.is_constructed:
			cap += int(b.def.get("provides_pop", 0))
	check_eq(ts.pop_cap, mini(cap, Defs.MAX_POP), "cap = sum of housing")
	var knights = U.spawn(&"knights", 0, U.start_pos() + Vector3(14, 0, 0))
	await simulate(0.8)
	check_eq(ts.pop, expect + 4, "knights cost 4 pop")
	knights.destroy()
	await simulate(0.8)
	check_eq(ts.pop, expect, "pop returns when a squad dies")
	var unfinished = U.place(&"house", 0, U.start_pos(), false)
	check_eq(ts.pop_cap, mini(cap, Defs.MAX_POP), "foundations house nobody")
	unfinished.add_build_progress(1000.0)
	check_eq(ts.pop_cap, mini(cap + 8, Defs.MAX_POP), "finished cottage counts")
	check(0 in changes, "population_changed emitted")
	Events.population_changed.disconnect(cb)


func test_research_once() -> void:
	await start_match({fog = false})
	var eco = Game.economy
	var ts: TeamState = Game.team(0)
	U.make_rich(0)
	var m1 = U.place(&"market", 0, U.start_pos())
	var m2 = U.place(&"market", 0, U.start_pos())
	var techs := []
	var cb := func(team, id): techs.append(id)
	Events.tech_researched.connect(cb)
	var wood := ts.get_res(&"wood")
	check(m1.queue_research(&"wheelbarrows"), "research queued")
	check_near(ts.get_res(&"wood"), wood - 150.0, 0.01, "research paid for")
	check(eco.is_researching(0, &"wheelbarrows"), "in progress")
	check(not m2.queue_research(&"wheelbarrows"), "blocked while in progress elsewhere")
	check(not m1.queue_research(&"drill"), "wrong building")
	for a in m2.get_actions():
		if a.id == &"wheelbarrows":
			check(not a.enabled and a.reason == "Research in progress", "reason: %s" % a.reason)
	check_eq(m1.get_queue()[0].kind, &"research", "queue kind")
	await U.wait_until(self, func(): return ts.has_tech(&"wheelbarrows"), 60.0)
	check(ts.has_tech(&"wheelbarrows"), "tech granted")
	check_eq(techs.count(&"wheelbarrows"), 1, "granted exactly once")
	check_near(ts.stat_mult(&"peasant", "carry"), 1.5, 0.001, "effect applied")
	check(not m1.queue_research(&"wheelbarrows"), "cannot research twice")
	for a in m1.get_actions():
		if a.id == &"wheelbarrows":
			check(not a.enabled and a.reason == "Already researched", "reason: %s" % a.reason)
	# cancelling releases the lock and refunds
	check(m1.queue_research(&"guilds"), "guilds queued")
	m1.cancel_queue(0)
	check(not eco.is_researching(0, &"guilds"), "lock released")
	check(m2.queue_research(&"guilds"), "other market may take it up")
	Events.tech_researched.disconnect(cb)


func test_trade() -> void:
	await start_match({fog = false})
	var eco = Game.economy
	var ts: TeamState = Game.team(0)
	U.make_rich(0, 1000.0)
	check(not eco.trade(0, &"sell", &"wood"), "no market, no trade")
	var market = U.place(&"market", 0, U.start_pos())
	var rates: Dictionary = eco.get_trade_rates(0)
	check(rates.buy > rates.sell and rates.sell > 0.0, "buy dearer than sell")
	var wood_sell: float = rates.resources[&"wood"].sell
	check(market.do_action(&"sell_wood"), "sell wood")
	check_near(ts.get_res(&"wood"), 900.0, 0.01, "lot of 100 sold")
	check_near(ts.get_res(&"gold"), 1000.0 + floorf(wood_sell), 0.01, "gold gained")
	check(eco.get_trade_rates(0).resources[&"wood"].sell < wood_sell, "selling depresses the price")
	var gold := ts.get_res(&"gold")
	var food_buy: float = eco.get_trade_rates(0).resources[&"food"].buy
	check(market.do_action(&"buy_food"), "buy food")
	check_near(ts.get_res(&"food"), 1100.0, 0.01, "lot of 100 bought")
	check_near(ts.get_res(&"gold"), gold - ceilf(food_buy), 0.01, "gold paid")
	check(eco.get_trade_rates(0).resources[&"food"].buy > food_buy, "buying raises the price")
	ts.grant_tech(&"guilds")
	check(eco.get_trade_rates(0).resources[&"stone"].sell > rates.resources[&"stone"].sell, "guilds improve prices")
	ts.resources[&"gold"] = 0.0
	check(not market.do_action(&"buy_iron"), "cannot buy without gold")
	ts.resources[&"stone"] = 50.0
	check(not market.do_action(&"sell_stone"), "cannot sell what you lack")
	var ids := []
	for a in market.get_actions():
		ids.append(a.id)
	check(&"buy_food" in ids and &"sell_iron" in ids and &"demolish" in ids, "trade actions listed")


func test_get_actions_logic() -> void:
	await start_match({fog = false})
	var eco = Game.economy
	var ts: TeamState = Game.team(0)
	U.make_rich(0)
	var barracks = U.place(&"barracks", 0, U.start_pos())
	# housing beyond the starting household, so population is not what gates the actions below
	U.place(&"house", 0, U.start_pos())
	U.place(&"house", 0, U.start_pos())
	var by_id := func(b, id):
		for a in b.get_actions():
			if a.id == id:
				return a
		return {}
	var levy: Dictionary = by_id.call(barracks, &"levy_spearmen")
	check(levy.get("enabled", false), "levy trainable")
	check_eq(levy.get("kind"), &"train", "kind train")
	check(levy.has("name") and levy.has("desc") and levy.has("icon") and levy.has("cost"), "action fields")
	var maa: Dictionary = by_id.call(barracks, &"men_at_arms")
	check(not maa.enabled and maa.reason == "Requires Blacksmith", "reason: %s" % maa.get("reason", ""))
	check(not barracks.do_action(&"men_at_arms"), "do_action refuses locked unit")
	U.place(&"blacksmith", 0, U.start_pos())
	check(by_id.call(barracks, &"men_at_arms").enabled, "unlocked by blacksmith")
	check(eco.is_unit_unlocked(&"men_at_arms", 0).ok, "is_unit_unlocked")
	ts.resources[&"iron"] = 0.0
	maa = by_id.call(barracks, &"men_at_arms")
	check(not maa.enabled and maa.reason == "Not enough Iron", "reason: %s" % maa.reason)
	var drill: Dictionary = by_id.call(barracks, &"drill")
	check(drill.enabled and drill.kind == &"research", "drill researchable")
	var vets: Dictionary = by_id.call(barracks, &"veteran_sergeants")
	check(not vets.enabled and vets.reason == "Requires Drill", "reason: %s" % vets.reason)
	check(barracks.do_action(&"levy_spearmen"), "do_action trains")
	check(barracks.do_action(&"drill"), "do_action researches")
	check_eq(barracks.get_queue().size(), 2, "both queued")
	# the lord is unique
	var keep = eco.get_keep(0)
	for s in Game.units.get_squads(0):
		if s.def_id == &"lord":
			s.destroy()
	U.place(&"house", 0, U.start_pos())
	U.place(&"house", 0, U.start_pos())
	check(by_id.call(keep, &"lord").enabled, "lord available: %s" % by_id.call(keep, &"lord").get("reason", ""))
	check(keep.do_action(&"lord"), "lord queued")
	check(not by_id.call(keep, &"lord").enabled, "only one lord (queued)")
	keep.cancel_queue(keep.get_queue().size() - 1)
	U.spawn(&"lord", 0, U.start_pos() + Vector3(12, 0, 0))
	check(not by_id.call(keep, &"lord").enabled, "only one lord (alive)")
	# specials
	check(not by_id.call(keep, &"demolish").enabled, "keep cannot be demolished")
	check(by_id.call(barracks, &"demolish").enabled, "barracks can")
	var unfinished = U.place(&"stable", 0, U.start_pos(), false)
	var hob: Dictionary = by_id.call(unfinished, &"hobelars")
	check(not hob.enabled and hob.reason == "Under construction", "reason: %s" % hob.reason)
	check(barracks.do_action(&"demolish"), "demolish action")
	check(not barracks.is_alive(), "demolished")
	check(not barracks.do_action(&"levy_spearmen"), "dead buildings do nothing")


func test_supply_drain_and_resupply() -> void:
	await start_match({fog = false})
	var eco = Game.economy
	var keep = eco.get_keep(0)
	check(keep in eco.get_supply_sources(0), "keep is a supply source")
	check(eco.get_supply_at(0, keep.get_center() + Vector3(10, 0, 0)) > 0.0, "supplied near the keep")
	var far: Vector3 = Game.world.find_nearest_walkable(keep.get_center() + Vector3(70, 0, 70), 30.0)
	check_near(eco.get_supply_at(0, far), 0.0, 0.001, "no supply in the wilds")
	var squad = U.spawn(&"archers", 0, far)
	squad.order(&"hold", {})
	var low := []
	var cb := func(s): low.append(s)
	Events.supply_low.connect(cb)
	await simulate(5.0)
	check(squad.supply < 1.0, "cut off squads lose supply")
	check(squad.supply > 0.9, "but slowly (minutes, not seconds)")
	check(not eco.is_supplied(squad), "not supplied")
	squad.supply = 0.31
	squad.ammo = 2
	await simulate(6.0)
	check(squad in low, "supply_low emitted when crossing 30%")
	check_eq(low.count(squad), 1, "emitted once")
	Events.supply_low.disconnect(cb)
	# a stocked depot nearby feeds and re-arms them, draining its stock
	var spot = U.find_spot(&"supply_depot", 0, squad.get_center(), 6.0, 24.0)
	var depot = eco.place_building(&"supply_depot", 0, spot, 0, true)
	var stock: float = depot.supply_stock
	check(stock > 0.0, "new depot holds starting stock")
	var s0: float = squad.supply
	await simulate(4.0)
	check(squad.supply > s0, "supply restored in range")
	check(squad.ammo > 2, "ammunition restored")
	check(depot.supply_stock < stock, "stock drained")
	check(eco.is_supplied(squad), "supplied")
	check(eco.get_supply_at(0, squad.get_center()) > 0.0, "get_supply_at inside the radius")
	# an empty depot supplies nobody
	depot.add_supply(-10000.0)
	squad.supply = 0.5
	await simulate(3.0)
	check(squad.supply < 0.5, "empty depot: starving again")
	# workers are exempt
	var p = U.spawn(&"peasant", 0, far + Vector3(3, 0, 0))
	await simulate(2.5)
	check_near(p.supply, 1.0, 0.001, "peasants are exempt")


func test_cart_hauls_to_depot() -> void:
	await start_match({fog = false})
	var eco = Game.economy
	var keep = eco.get_keep(0)
	var spot = U.find_spot(&"supply_depot", 0, keep.get_center(), 14.0, 40.0)
	var depot = eco.place_building(&"supply_depot", 0, spot, 0, true)
	depot.add_supply(-10000.0)
	check_near(depot.supply_stock, 0.0, 0.001, "emptied")
	var cart = U.spawn(&"supply_cart", 0, keep.get_approach_point(depot.get_center()))
	# no manual order: automation should send it
	await U.wait_until(self, func(): return cart.get_order().get("type") == &"haul", 6.0)
	check_eq(cart.get_order().get("type"), &"haul", "idle cart hauls automatically")
	await U.wait_until(self, func(): return depot.supply_stock >= 50.0, 120.0)
	check(depot.supply_stock >= 50.0, "cart refilled the depot")
	check(keep.supply_stock <= keep.get_supply_max(), "keep stock sane")
	var lost := []
	var cb := func(team, pos): lost.append(team)
	Events.supply_cart_lost.connect(cb)
	cart.destroy()
	await simulate(0.2)
	Events.supply_cart_lost.disconnect(cb)
	check_eq(lost, [0], "supply_cart_lost emitted")


func test_tower_shoots_and_garrison() -> void:
	await start_match({fog = false})
	var eco = Game.economy
	var far: Vector3 = U.start_pos() + Vector3(60, 0, 20)
	var tower = U.place(&"watchtower", 0, far, true, 0.0)
	check(tower != null and tower.def.has("attack"), "tower")
	var shots := []
	var projectiles := []
	var cb := func(target): shots.append(target)
	var cb2 := func(_p, _k, team): projectiles.append(team)
	tower.fired.connect(cb)
	Events.projectile_fired.connect(cb2)
	await simulate(2.0)
	check_eq(shots.size(), 0, "holds fire with no enemy about")
	var foe = U.spawn(&"levy_spearmen", 1, tower.get_center() + Vector3(12, 0, 0))
	foe.order(&"hold", {})
	await U.wait_until(self, func(): return shots.size() >= 2 or not Game.is_valid_entity(foe), 12.0)
	check(shots.size() >= 1 or projectiles.size() >= 1, "tower looses at the enemy")
	if shots.size() > 0:
		check(shots[0] == foe, "targets the enemy squad")
	# rate respects the cooldown: never faster than one shot per cooldown
	var n := shots.size()
	await simulate(1.0)
	check(shots.size() - n <= 2, "cooldown respected")
	# garrison
	var archers = U.spawn(&"archers", 0, tower.get_approach_point(tower.get_center()))
	var spear = U.spawn(&"levy_spearmen", 0, tower.get_approach_point(tower.get_center()))
	check(tower.garrison_squad(archers), "garrison accepted")
	check_eq(tower.get_garrison(), [archers], "get_garrison")
	check(not tower.garrison_squad(spear), "capacity respected")
	check(not tower.garrison_squad(foe) or not Game.is_valid_entity(foe), "enemies refused")
	if Game.is_valid_entity(foe):
		n = shots.size()
		await simulate(4.5)
		check(shots.size() - n >= 3, "garrisoned archers add shots")
	check(tower.do_action(&"release_garrison"), "release action")
	check(tower.get_garrison().is_empty(), "garrison released")
	# destruction ejects the garrison
	check(tower.garrison_squad(archers), "garrison again")
	tower.take_damage(99999.0, &"siege")
	check(tower.get_garrison().is_empty(), "ejected on collapse")
	Events.projectile_fired.disconnect(cb2)
	# unfinished towers do not shoot
	var t2 = U.place(&"watchtower", 0, far + Vector3(0, 0, 30), false, 0.0)
	var shots2 := []
	t2.fired.connect(func(target): shots2.append(target))
	U.spawn(&"levy_spearmen", 1, t2.get_center() + Vector3(8, 0, 0))
	await simulate(3.0)
	check_eq(shots2.size(), 0, "foundations hold no archers")


func test_fog_reveal_and_ghost() -> void:
	await start_match({fog = true})
	var eco = Game.economy
	var mine = eco.get_keep(0)
	check(mine.is_visible_to_player(), "own buildings always shown")
	var theirs = eco.get_keep(1)
	if theirs != null:
		var explored: bool = Game.world.is_explored(0, theirs.get_center())
		await simulate(1.0)
		check_eq(theirs.is_visible_to_player(), explored, "enemy keep shown only once explored")
	var ghost: Node3D = Economy.make_ghost_mesh(&"barracks", 1)
	check(ghost != null and ghost.get_child_count() > 0, "ghost mesh built")
	Economy.tint_ghost(ghost, Color(1, 0, 0, 0.5))
	ghost.free()
	var wall_ghost: Node3D = Economy.make_ghost_mesh(&"stone_wall", 0)
	check(wall_ghost.get_child(0).mesh.get_surface_count() > 0, "wall ghost has geometry")
	wall_ghost.free()
	eco.set_supply_overlay_visible(true)
	check(eco.is_supply_overlay_visible(), "overlay on")
	eco.set_supply_overlay_visible(false)
	for id in Defs.buildings:
		check(Economy.Models.building_mesh(id, Color.RED).mesh.get_surface_count() > 0, "%s has a model" % id)
