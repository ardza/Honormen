extends "res://tests/test_case.gd"
## Units subsystem: orders, movement, formations, stances.

const Formations := preload("res://src/units/formations.gd")


func arena(offset: Vector3 = Vector3.ZERO) -> Vector3:
	var w = Game.world
	return w.find_nearest_walkable(Vector3(w.map_size.x * 0.5, 0, w.map_size.y * 0.5) + offset, 20.0)


func hdist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func test_formation_slot_counts() -> void:
	for f in Defs.formations:
		for n in range(1, 25):
			var slots := Formations.layout(f, n, 1.3)
			check_eq(slots.size(), n, "%s with %d" % [f, n])
			var seen := {}
			for v in slots:
				var key := Vector2i(roundi(v.x * 100), roundi(v.y * 100))
				check(not seen.has(key), "%s/%d duplicate slot" % [f, n])
				seen[key] = true
		check(Formations.INFO.has(f), "modifiers for %s" % f)
	# shapes
	var line := Formations.half_extents(Formations.layout(&"line", 12, 1.3))
	var col := Formations.half_extents(Formations.layout(&"column", 12, 1.3))
	var wall := Formations.half_extents(Formations.layout(&"shield_wall", 12, 1.3))
	var loose := Formations.half_extents(Formations.layout(&"loose", 12, 1.3))
	check(line.x > line.y, "line is wide")
	check(col.y > col.x, "column is deep")
	check(wall.x < line.x, "shield wall is tighter than a line")
	check(loose.x * loose.y > line.x * maxf(line.y, 0.5), "loose covers more ground")
	check_eq(Formations.layout(&"wedge", 10, 1.3)[0].x, 0.0, "wedge has a point man")
	check(Formations.info(&"column").speed > 1.0 and Formations.info(&"shield_wall").speed < 1.0, "speed modifiers")
	check(Formations.info(&"shield_wall").missile_block > 0.5, "shield wall blocks missiles")
	check(Formations.info(&"loose").missile_evade > 0.0, "loose evades missiles")
	check(Formations.info(&"spear_wall").brace, "spear wall braces")
	check(Formations.info(&"wedge").charge > 1.0, "wedge charge bonus")


func test_set_formation_and_stance() -> void:
	await start_match({fog = false})
	var s = Game.units.spawn_squad(&"levy_spearmen", 0, arena())
	s.set_formation(&"wedge")
	check_eq(s.formation, &"line", "formation not in def.formations is rejected")
	for f in Defs.unit(&"levy_spearmen").formations:
		s.set_formation(f)
		check_eq(s.formation, f, "accepts %s" % f)
		await simulate(0.2)
		check_eq(s.get_soldier_positions().size(), 12)
	s.set_stance(&"aggressive")
	check_eq(s.stance, &"aggressive")
	s.set_stance(&"nonsense")
	check_eq(s.stance, &"aggressive", "unknown stance rejected")
	# formation actually changes the footprint
	s.set_formation(&"line")
	await simulate(4.0)
	var r_line: float = s.get_radius()
	s.set_formation(&"spear_wall")
	await simulate(4.0)
	check(s.get_radius() < r_line, "spear wall is denser than line (%.1f vs %.1f)" % [s.get_radius(), r_line])


func test_move_arrival_and_facing() -> void:
	await start_match({fog = false})
	var p := arena()
	var s = Game.units.spawn_squad(&"men_at_arms", 0, p, {facing = Vector3(0, 0, -1)})
	var dest := Game.world.find_nearest_walkable(p + Vector3(16, 0, 6), 10.0) as Vector3
	s.order(&"move", {pos = dest, facing = Vector3(-1, 0, 0)})
	check_eq(s.get_order().type, &"move")
	check(not s.is_idle(), "moving squad is not idle")
	await simulate(1.0)
	check(hdist(s.get_center(), p) > 0.8, "squad set off")
	var t := 0.0
	while not s.is_idle() and t < 30.0:
		await simulate(0.5)
		t += 0.5
	check(s.is_idle(), "move order completes")
	await simulate(3.0)
	check(hdist(s.get_center(), dest) < 2.5, "arrived (%.1f m off)" % hdist(s.get_center(), dest))
	check(s.get_facing().dot(Vector3(-1, 0, 0)) > 0.9, "wheeled to the requested facing")
	check_eq(s.get_soldier_count(), 10)
	# soldiers stand in formation, not on top of each other
	var pos: PackedVector3Array = s.get_soldier_positions()
	var min_d := INF
	for i in pos.size():
		for j in range(i + 1, pos.size()):
			min_d = minf(min_d, hdist(pos[i], pos[j]))
	check(min_d > 0.5, "soldiers keep their spacing (%.2f)" % min_d)


func test_column_marches_faster() -> void:
	await start_match({fog = false})
	var p := arena()
	var a = Game.units.spawn_squad(&"levy_spearmen", 0, p, {facing = Vector3(1, 0, 0)})
	var b = Game.units.spawn_squad(&"levy_spearmen", 0, p + Vector3(0, 0, 14), {facing = Vector3(1, 0, 0)})
	b.set_formation(&"column")
	a.set_formation(&"spear_wall")
	await simulate(2.0)
	var a0: Vector3 = a.get_center()
	var b0: Vector3 = b.get_center()
	a.order(&"move", {pos = a0 + Vector3(40, 0, 0)})
	b.order(&"move", {pos = b0 + Vector3(40, 0, 0)})
	await simulate(5.0)
	check(hdist(b.get_center(), b0) > hdist(a.get_center(), a0) * 1.25,
		"column %.1f m vs spear wall %.1f m" % [hdist(b.get_center(), b0), hdist(a.get_center(), a0)])


func test_order_queue_and_stop() -> void:
	await start_match({fog = false})
	var p := arena()
	var s = Game.units.spawn_squad(&"hobelars", 0, p)
	var p1 := p + Vector3(10, 0, 0)
	var p2 := p + Vector3(10, 0, 10)
	s.order(&"move", {pos = p1})
	s.order(&"move", {pos = p2}, true)
	check_eq(s.get_order_queue().size(), 1, "second order queued")
	check(hdist(s.get_order().pos, p1) < 0.1, "first order current")
	var t := 0.0
	while not s.is_idle() and t < 30.0:
		await simulate(0.5)
		t += 0.5
	check(s.is_idle(), "queue drains")
	await simulate(1.5)
	check(hdist(s.get_center(), p2) < 3.0, "ended at the last waypoint (%.1f)" % hdist(s.get_center(), p2))
	# replacing clears the queue; stop halts
	s.order(&"move", {pos = p1})
	s.order(&"move", {pos = p}, true)
	s.order(&"move", {pos = p + Vector3(-30, 0, 0)})
	check_eq(s.get_order_queue().size(), 0, "non-queued order replaces the queue")
	await simulate(1.0)
	s.order(&"stop")
	check(s.is_idle(), "stop -> idle")
	var c: Vector3 = s.get_center()
	await simulate(2.0)
	check(hdist(s.get_center(), c) < 3.0, "stopped squad stays put")
	s.order(&"hold")
	check_eq(s.stance, &"hold", "hold order sets hold stance")
	# invalid orders are ignored
	s.order(&"stop")
	s.order(&"attack", {target = null})
	check(s.is_idle(), "attack without a target ignored")
	s.order(&"move", {})
	check(s.is_idle(), "move without pos ignored")


func test_worker_helpers_and_delegation() -> void:
	await start_match({fog = false})
	var p := arena()
	var w = Game.units.spawn_squad(&"peasant", 0, p)
	await simulate(0.2)
	check(w.is_near(p, 2.0), "is_near at spawn")
	check(not w.is_near(p + Vector3(20, 0, 0), 2.0), "is_near false far away")
	var dest := p + Vector3(8, 0, 0)
	w.move_to(dest)
	check(w.is_idle(), "move_to does not change the order")
	await simulate(6.0)
	check(w.is_near(dest, 2.0), "move_to walks there")
	w.set_working(&"chop", dest + Vector3(2, 0, 0))
	await simulate(0.5)
	check_eq(w.get_soldier_states()[0], &"working", "work animation state")
	w.set_working(&"")
	await simulate(0.3)
	check(w.get_soldier_states()[0] != &"working", "work animation stops")
	# worker orders are handed to the Economy each tick; they must not crash and must be reported
	w.order(&"build", {building = null})
	check_eq(w.get_order().type, &"build", "worker order becomes current")
	await simulate(0.5)
	check(w.is_alive())
	w.order(&"stop")
	check(w.is_idle())
	check(w.carried.has("kind") and w.carried.has("amount"), "carried dictionary")


func test_stances_defensive_returns_hold_stays() -> void:
	await start_match({fog = false})
	var p := arena()
	var holder = Game.units.spawn_squad(&"men_at_arms", 0, p, {facing = Vector3(1, 0, 0)})
	holder.set_stance(&"hold")
	var bait = Game.units.spawn_squad(&"peasant", 1, p + Vector3(9, 0, 0))
	await simulate(4.0)
	check(hdist(holder.get_center(), p) < 2.0, "hold stance never leaves its post")
	holder.set_stance(&"aggressive")
	await simulate(6.0)
	check(not Game.is_valid_entity(bait) or hdist(holder.get_center(), p) > 2.0, "aggressive stance goes after the enemy")
