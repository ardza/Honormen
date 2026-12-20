extends "res://tests/test_case.gd"
## Placement, construction, walls, gates, damage, fire and collapse.

const U := preload("res://src/economy/debug/test_util.gd")


func test_footprint_rotation() -> void:
	var a: Dictionary = Building.footprint(&"chapel", Vector3(40, 0, 40), 0)
	var b: Dictionary = Building.footprint(&"chapel", Vector3(40, 0, 40), 1)
	check_eq(a.cells.size(), 6, "chapel cells")
	check_eq(a.size, Vector2i(2, 3), "unrotated size")
	check_eq(b.size, Vector2i(3, 2), "rotated size")
	check_eq(Building.footprint(&"chapel", Vector3(40, 0, 40), 2).size, Vector2i(2, 3), "half turn")
	var seen := {}
	for c in b.cells:
		seen[c] = true
	check_eq(seen.size(), 6, "rotated cells unique")
	# odd footprints snap to cell centres, even ones to cell corners
	var one: Dictionary = Building.footprint(&"watchtower", Vector3(41.3, 0, 40.9), 0)
	check_near(one.pos.x, 41.0, 0.001, "odd snap x")
	var two: Dictionary = Building.footprint(&"house", Vector3(41.3, 0, 40.9), 0)
	check_near(two.pos.x, 42.0, 0.001, "even snap x")


func test_placement_validation() -> void:
	await start_match({fog = false})
	var eco = Game.economy
	var keep = eco.get_keep(0)
	check(keep != null, "keep")
	var on_keep: Dictionary = eco.can_place(&"house", 0, keep.get_center(), 0)
	check(not on_keep.ok, "cannot build on the keep")
	check_eq(on_keep.reason, "Blocked", "blocked reason")
	var oob: Dictionary = eco.can_place(&"house", 0, Vector3(-30, 0, -30), 0)
	check(not oob.ok and oob.reason != "", "out of bounds rejected")
	var spot = U.find_spot(&"house", 0, keep.get_center())
	check(spot != null, "free spot exists")
	var ok: Dictionary = eco.can_place(&"house", 0, spot, 0)
	check(ok.ok, "free spot placeable: %s" % ok.reason)
	check_eq(ok.cells.size(), 4, "house cells")
	check(eco.snap_placement(&"house", spot, 0).distance_to(ok.pos) < 0.01, "snap matches can_place pos")
	# requires / unique
	var req: Dictionary = eco.can_place(&"archery_range", 0, spot, 0)
	check(not req.ok, "range needs barracks")
	check_eq(req.reason, "Requires Barracks", "requires reason")
	check(not eco.is_unlocked(&"archery_range", 0).ok, "is_unlocked false")
	check(not eco.is_unlocked(&"keep", 0).ok, "second keep refused (unique)")
	var bspot = U.find_spot(&"barracks", 0, keep.get_center())
	eco.place_building(&"barracks", 0, bspot, 0, true)
	check(eco.is_unlocked(&"archery_range", 0).ok, "unlocked after barracks")
	# occupied cells are registered
	var h = eco.place_building(&"house", 0, spot, 0, false)
	check_eq(h.cells.size(), 4, "placed cells")
	check(not eco.can_place(&"house", 0, spot, 0).ok, "cannot stack buildings")
	check(eco.building_at(h.get_center() + Vector3(0.5, 0, 0.5)) == h, "building_at")
	check(not Game.world.is_walkable(h.cells[0]), "cells blocked in the world")
	check_near(h.hp, h.max_hp * 0.1, 0.5, "foundation hp")


func test_request_build_spending_and_failure() -> void:
	await start_match({fog = false})
	var eco = Game.economy
	var ts: TeamState = Game.team(0)
	var alerts := []
	var cb := func(kind, _text, _pos): alerts.append(kind)
	Events.alert.connect(cb)
	U.make_rich(0, 1000.0)
	var spot = U.find_spot(&"house", 0, U.start_pos())
	var b = eco.request_build(&"house", 0, spot, 0, [])
	check(b != null, "house foundation laid")
	check_near(ts.get_res(&"wood"), 1000.0 - 60.0, 0.01, "wood spent")
	check(not b.is_constructed, "starts as foundation")
	# blocked spot: nothing spent
	check(eco.request_build(&"house", 0, spot, 0, []) == null, "blocked build refused")
	check_near(ts.get_res(&"wood"), 940.0, 0.01, "no charge for a refused build")
	check(&"cant_place" in alerts, "cant_place alert")
	# too poor
	ts.resources[&"wood"] = 10.0
	var spot2 = U.find_spot(&"house", 0, U.start_pos())
	check(eco.request_build(&"house", 0, spot2, 0, []) == null, "unaffordable build refused")
	check_near(ts.get_res(&"wood"), 10.0, 0.01, "nothing spent when poor")
	check(&"not_enough" in alerts, "not_enough alert")
	# locked
	ts.resources[&"wood"] = 1000.0
	check(eco.request_build(&"stable", 0, spot2, 0, []) == null, "locked build refused")
	# demolish refunds part of an unfinished building
	var before := ts.get_res(&"wood")
	b.demolish()
	check(not b.is_alive(), "demolished")
	check_near(ts.get_res(&"wood"), before + 45.0, 0.01, "75% refund")
	Events.alert.disconnect(cb)


func test_worker_builds_to_completion() -> void:
	await start_match({fog = false})
	var eco = Game.economy
	U.make_rich(0)
	var spot = U.find_spot(&"house", 0, U.start_pos())
	var worker = U.spawn(&"peasant", 0, spot + Vector3(5, 0, 5))
	var done := []
	var cb := func(b): done.append(b)
	Events.building_completed.connect(cb)
	var built_before: int = Game.team(0).stats.buildings_built
	var b = eco.request_build(&"house", 0, spot, 0, [worker])
	check(b != null, "foundation")
	check_eq(worker.get_order().get("type"), &"build", "builder ordered")
	await U.wait_until(self, func(): return b.build_progress > 0.2, 40.0)
	check(b.build_progress > 0.2 and not b.is_constructed, "construction progresses")
	check(b.hp > b.max_hp * 0.1, "hp rises with progress")
	await U.wait_until(self, func(): return b.is_constructed, 90.0)
	Events.building_completed.disconnect(cb)
	check(b.is_constructed, "construction completes")
	check_near(b.build_progress, 1.0, 0.001, "progress 1")
	check_near(b.hp, b.max_hp, 1.0, "full hp")
	check(b in done, "building_completed emitted")
	check_eq(Game.team(0).stats.buildings_built, built_before + 1, "stat bumped")
	# direct API: add_build_progress in worker-seconds
	var t = U.place(&"watchtower", 0, U.start_pos(), false)
	t.add_build_progress(11.0)
	check_near(t.build_progress, 0.5, 0.01, "half the build_time")
	t.add_build_progress(11.0)
	check(t.is_constructed, "second half completes")
	# repair costs materials
	t.take_damage(300.0, &"siege")
	var wood := Game.team(0).get_res(&"wood")
	var got: float = t.repair(100.0)
	check_near(got, 100.0, 0.01, "repair restores")
	check(Game.team(0).get_res(&"wood") < wood, "repair costs wood")


func test_wall_line() -> void:
	await start_match({fog = false})
	var eco = Game.economy
	var ts: TeamState = Game.team(0)
	U.make_rich(0, 1000.0)
	var base = U.find_spot(&"barracks", 0, U.start_pos(), 14.0)   # a clear 3x3 patch
	var a: Vector3 = base + Vector3(-2, 0, -2)
	var b: Vector3 = base + Vector3(2, 0, 2)
	var cells: Array = eco.wall_line_cells(a, b)
	check_eq(cells.size(), 5, "4-connected diagonal has no gaps")
	for i in range(1, cells.size()):
		var d: Vector2i = cells[i] - cells[i - 1]
		check_eq(absi(d.x) + absi(d.y), 1, "orthogonal step")
	var straight_to: Vector3 = a + Vector3(8, 0, 0)
	var pv: Dictionary = eco.preview_wall_line(&"palisade", 0, a, straight_to)
	check_eq(pv.cells.size(), 5, "preview cells")
	check_eq(pv.positions.size(), 5, "preview positions")
	check(not (false in pv.valid), "all valid on clear ground")
	check_near(float(pv.cost.get(&"wood", 0.0)), 40.0, 0.01, "preview cost")
	var walls: Array = eco.request_wall_line(&"palisade", 0, a, straight_to, [])
	check_eq(walls.size(), 5, "segments placed")
	check_near(ts.get_res(&"wood"), 960.0, 0.01, "paid per segment")
	var pv2: Dictionary = eco.preview_wall_line(&"palisade", 0, a, straight_to)
	check(not (true in pv2.valid), "occupied cells now invalid")
	check_near(float(pv2.cost.get(&"wood", 0.0)), 0.0, 0.01, "nothing left to pay")
	check_eq(eco.request_wall_line(&"palisade", 0, a, straight_to, []).size(), 0, "no double placement")
	# locked wall type
	check_eq(eco.request_wall_line(&"stone_wall", 0, a + Vector3(0, 0, 6), straight_to + Vector3(0, 0, 6), []).size(), 0, "stone needs a blacksmith")
	# pays only for what it can afford
	ts.resources[&"wood"] = 20.0
	var few: Array = eco.request_wall_line(&"palisade", 0, a + Vector3(0, 0, 4), straight_to + Vector3(0, 0, 4), [])
	check_eq(few.size(), 2, "only affordable segments")


func test_gate_blocker_kinds() -> void:
	await start_match({fog = false})
	var gate = U.place(&"palisade_gate", 0, U.start_pos(), true, 30.0)
	check(gate != null, "gate placed")
	check_eq(gate.cells.size(), 2, "gate cells")
	await simulate(1.0)
	check(not gate.is_open, "closed with nobody near")
	check_eq(gate.get_blocker_kind(), &"gate_closed", "closed kind")
	var friend = U.spawn(&"levy_spearmen", 0, gate.get_approach_point(gate.get_center() + Vector3(0, 0, 4)))
	await U.wait_until(self, func(): return gate.is_open, 4.0)
	check(gate.is_open, "opens for friends")
	check_eq(gate.get_blocker_kind(), &"gate_open", "open kind")
	gate.toggle_gate()
	check(gate.gate_locked and not gate.is_open, "barred gate shuts")
	await simulate(1.0)
	check(not gate.is_open, "stays shut while barred")
	check(gate.do_action(&"toggle_gate"), "toggle via action")
	await U.wait_until(self, func(): return gate.is_open, 4.0)
	check(gate.is_open, "reopens when unbarred")
	var foe = U.spawn(&"levy_spearmen", 1, gate.get_center() + Vector3(0, 0, -3))
	await U.wait_until(self, func(): return not gate.is_open, 4.0)
	check(not gate.is_open, "shuts with enemies at the threshold")
	check(Game.is_valid_entity(friend) or true)
	check(Game.is_valid_entity(foe) or true)


func test_damage_by_material() -> void:
	await start_match({fog = false})
	var wood = U.place(&"barracks", 0, U.start_pos())
	var stone = U.place(&"chapel", 0, U.start_pos())
	check_near(wood.get_damage_mult(&"slash"), 0.25, 0.001)
	check_near(stone.get_damage_mult(&"pierce"), 0.05, 0.001)
	var hp: float = wood.hp
	wood.take_damage(100.0, &"slash")
	check_near(hp - wood.hp, 25.0, 0.01, "wood vs slash")
	hp = wood.hp
	wood.take_damage(100.0, &"blunt")
	check_near(hp - wood.hp, 60.0, 0.01, "wood vs blunt")
	hp = wood.hp
	wood.take_damage(100.0, &"siege")
	check_near(hp - wood.hp, 100.0, 0.01, "wood vs siege")
	hp = stone.hp
	stone.take_damage(100.0, &"pierce")
	check_near(hp - stone.hp, 5.0, 0.01, "stone vs pierce")
	hp = stone.hp
	stone.take_damage(100.0, &"blunt")
	check_near(hp - stone.hp, 25.0, 0.01, "stone vs blunt")
	hp = stone.hp
	stone.take_damage(100.0, &"fire")
	check_near(hp - stone.hp, 0.0, 0.01, "stone ignores fire")
	check(not stone.is_burning(), "stone does not burn")
	hp = stone.hp
	stone.take_damage(100.0, &"siege")
	check_near(hp - stone.hp, 100.0, 0.01, "stone vs siege")
	hp = wood.hp
	wood.take_damage(10.0, &"fire")
	check(hp - wood.hp >= 14.9, "wood vs fire x1.5")
	check(wood.is_burning(), "fire damage ignites wood")


func test_fire_spreads_and_is_put_out() -> void:
	await start_match({fog = false})
	var eco = Game.economy
	U.make_rich(0)
	var base = U.find_spot(&"market", 0, U.start_pos(), 16.0)   # clear 6x6 m patch
	var a = eco.place_building(&"house", 0, base + Vector3(-2, 0, 0), 0, true)
	var b = eco.place_building(&"house", 0, base + Vector3(2, 0, 0), 0, true)
	var started := []
	var out := []
	var cb1 := func(p): started.append(p)
	var cb2 := func(p): out.append(p)
	Events.fire_started.connect(cb1)
	Events.fire_extinguished.connect(cb2)
	a.ignite(1.0)
	check(a.is_burning(), "ignited")
	check_eq(started.size(), 1, "fire_started emitted")
	var hp: float = a.hp
	await U.wait_until(self, func(): return b.is_burning(), 45.0)
	check(b.is_burning(), "fire spreads to the neighbouring house")
	check(a.hp < hp, "burning costs hp")
	# a worker ordered to repair beats the flames out
	var w = U.spawn(&"peasant", 0, b.get_approach_point(b.get_center() + Vector3(6, 0, 0)))
	w.order(&"repair", {building = b})
	await U.wait_until(self, func(): return not b.is_burning() or not b.is_alive(), 40.0)
	check(b.is_alive() and not b.is_burning(), "worker extinguished the fire")
	check(out.size() >= 1, "fire_extinguished emitted")
	Events.fire_started.disconnect(cb1)
	Events.fire_extinguished.disconnect(cb2)


func test_destruction_frees_cells() -> void:
	await start_match({fog = false})
	var eco = Game.economy
	var spot = U.find_spot(&"house", 0, U.start_pos())
	var h = eco.place_building(&"house", 0, spot, 0, true)
	var cells: Array = h.cells.duplicate()
	var enemy = U.spawn(&"battering_ram", 1, spot + Vector3(30, 0, 30))
	var destroyed := []
	var collapsed := []
	var damaged := []
	var cb1 := func(b): destroyed.append(b)
	var cb2 := func(p, s): collapsed.append([p, s])
	var cb3 := func(b, amt): damaged.append(amt)
	Events.building_destroyed.connect(cb1)
	Events.structure_collapsed.connect(cb2)
	Events.building_damaged.connect(cb3)
	var cap_before: int = Game.team(0).pop_cap
	h.take_damage(h.max_hp * 0.5, &"siege", enemy)
	check(h.is_alive() and damaged.size() == 1, "building_damaged emitted")
	check_near(h.get_health_fraction(), 0.5, 0.01, "half health")
	h.take_damage(h.max_hp, &"siege", enemy)
	check(not h.is_alive(), "destroyed")
	check(not Game.is_valid_entity(h), "no longer a valid entity")
	check(h in destroyed, "building_destroyed emitted")
	check_eq(collapsed.size(), 1, "structure_collapsed emitted")
	for c in cells:
		check(Game.world.is_walkable(c), "cell freed")
		check(eco.get_cell_owner(c) == null, "cell owner cleared")
	check(eco.can_place(&"house", 0, spot, 0).ok, "can rebuild on the rubble")
	check(not (h in eco.get_buildings(0)), "removed from queries")
	check_eq(Game.team(0).stats.buildings_lost, 1, "buildings_lost")
	check_eq(Game.team(1).stats.buildings_razed, 1, "attacker credited")
	check_eq(Game.team(0).pop_cap, cap_before - 8, "housing lost")
	Events.building_destroyed.disconnect(cb1)
	Events.structure_collapsed.disconnect(cb2)
	Events.building_damaged.disconnect(cb3)
	# walls leave a walkable breach and neighbours reconnect
	var base = U.find_spot(&"barracks", 0, U.start_pos(), 14.0)
	var walls := []
	for i in 3:
		walls.append(eco.place_building(&"palisade", 0, base + Vector3(-2 + i * 2, 0, 0), 0, true))
	check(not Game.world.is_walkable(walls[1].cells[0]), "wall blocks")
	walls[1].take_damage(99999.0, &"siege")
	check(Game.world.is_walkable(walls[1].cells[0]), "breach is walkable")
	check(walls[0].is_alive() and walls[2].is_alive(), "neighbours stand")
