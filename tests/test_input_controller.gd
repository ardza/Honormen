extends "res://tests/test_input_base.gd"


func _has_all(sel: Array, wanted: Array) -> bool:
	for e in wanted:
		if not sel.has(e):
			return false
	return true


func _no_workers(sel: Array) -> bool:
	for e in sel:
		if e.def.get("category", &"") == &"worker":
			return false
	return true


func test_input_camera_stays_in_bounds() -> void:
	await boot()
	var size: Vector2 = Game.world.map_size
	check(player.camera != null and player.camera.current, "camera is current")
	# Reticle sits on the ground at the screen centre.
	check(player.get_cursor_world().distance_to(field) < 3.0, "reticle at the camera pivot")
	var mid: Vector2 = get_viewport().get_visible_rect().size * 0.5
	check(player.get_cursor_screen().distance_to(mid) < 2.0, "reticle at screen centre")
	var start: Vector3 = player.rig.pivot
	press(&"cam_left")
	await frames(20)
	check(player.rig.pivot.distance_to(start) > 2.0, "panning moves the camera")
	await frames(400)
	release(&"cam_left")
	press(&"cam_up")
	await frames(400)
	release(&"cam_up")
	var p: Vector3 = player.rig.pivot
	check(p.x >= 0.0 and p.x <= size.x and p.z >= 0.0 and p.z <= size.y, "pivot inside the map after long pan: %s" % p)
	player.focus_on(Vector3(size.x * 4.0, 0, -500.0))
	await frames(90)
	p = player.rig.pivot
	check(p.x >= 0.0 and p.x <= size.x and p.z >= 0.0 and p.z <= size.y, "focus_on is clamped: %s" % p)
	# Zoom limits.
	press(&"cam_zoom_in")
	await frames(150)
	release(&"cam_zoom_in")
	check(player.rig.zoom >= 17.9 and player.rig.zoom < 25.0, "zoom in clamps near 18 m (got %.1f)" % player.rig.zoom)
	press(&"cam_zoom_out")
	await frames(200)
	release(&"cam_zoom_out")
	check(player.rig.zoom <= 90.1 and player.rig.zoom > 80.0, "zoom out clamps near 90 m (got %.1f)" % player.rig.zoom)
	var yaw0: float = player.rig.yaw
	press(&"cam_rotate_right")
	await frames(15)
	release(&"cam_rotate_right")
	check(absf(angle_difference(player.rig.yaw, yaw0)) > 0.1, "orbit changes yaw")
	check_eq(player.get_view_corners().size(), 4, "view corners")
	Events.camera_focus_requested.emit(field)
	await frames(90)
	check(player.rig.pivot.distance_to(field) < 2.0, "camera_focus_requested glides to the point")
	Events.camera_shake_requested.emit(1.0, field)
	await frames(3)
	check(player.get_debug_state() != "", "debug state")


func test_input_tap_select() -> void:
	await boot()
	var a = spawn(&"levy_spearmen", 0, Vector3(0, 0, 0))
	var b = spawn(&"archers", 0, Vector3(12, 0, 0))
	var seen: Array = []
	var on_sel := func(sel: Array) -> void: seen.append(sel.size())
	Events.selection_changed.connect(on_sel)
	await aim(a.get_center())
	check_eq(player.get_hovered(), a, "magnetised to the squad under the reticle")
	await tap(&"select")
	check_eq(player.get_selection(), [a], "tap selects")
	check(not seen.is_empty(), "selection_changed emitted")
	# L1 + tap adds, L1 + tap again removes.
	await aim(b.get_center())
	press(&"modifier")
	await tap(&"select")
	check(_has_all(player.get_selection(), [a, b]) and player.get_selection().size() == 2, "modifier adds")
	await tap(&"select")
	release(&"modifier")
	check_eq(player.get_selection(), [a], "modifier toggles off")
	# Plain tap replaces.
	await tap(&"select")
	check_eq(player.get_selection(), [b], "tap replaces")
	# Circle deselects.
	await tap(&"cancel")
	check(player.get_selection().is_empty(), "cancel deselects")
	# Dead squads are pruned.
	player.select([a, b])
	a.destroy()
	await frames(3)
	check_eq(player.get_selection(), [b], "dead squad pruned from the selection")
	Events.selection_changed.disconnect(on_sel)


func test_input_double_tap_selects_type() -> void:
	await boot()
	var a = spawn(&"levy_spearmen", 0, Vector3(0, 0, 0))
	var a2 = spawn(&"levy_spearmen", 0, Vector3(9, 0, 3))
	var other = spawn(&"archers", 0, Vector3(-9, 0, 3))
	await aim(a.get_center())
	await tap(&"select")
	await tap(&"select")
	var sel: Array = player.get_selection()
	check(_has_all(sel, [a, a2]), "double tap selects every visible squad of the type")
	check(not sel.has(other), "other types are left out")


func test_input_paint_select() -> void:
	await boot()
	var a = spawn(&"levy_spearmen", 0, Vector3(4, 0, 0))
	var b = spawn(&"archers", 0, Vector3(-4, 0, 2))
	var worker = spawn(&"peasant", 0, Vector3(0, 0, 4))
	var far = spawn(&"knights", 0, Vector3(70, 0, 0))
	var foe = spawn(&"knights", 1, Vector3(0, 0, -5))
	await aim(field)
	await hold(&"select", 1.6)
	check(player.get_paint_state().active, "holding Cross paints")
	check(player.get_paint_state().radius > 5.0, "paint circle grows")
	release(&"select")
	await frames(2)
	var sel: Array = player.get_selection()
	check(_has_all(sel, [a, b]), "painted squads selected")
	check(not sel.has(far), "squads outside the circle are not")
	check(not sel.has(foe), "enemies are never painted")
	check(not sel.has(worker), "military preferred over workers when mixed")
	check(not player.get_paint_state().active, "paint ends on release")
	# Workers alone can be painted.
	await aim(worker.get_center())
	a.destroy()
	b.destroy()
	foe.destroy()
	await frames(2)
	await hold(&"select", 0.6)
	release(&"select")
	await frames(2)
	check(player.get_selection().has(worker), "workers painted when no military is inside")


func test_input_army_select() -> void:
	await boot()
	var near = spawn(&"levy_spearmen", 0, Vector3(3, 0, 0))
	var near2 = spawn(&"knights", 0, Vector3(-3, 0, 2))
	# Far side of the map from the camera (which looks at `field`, near the player's start).
	var size: Vector2 = Game.world.map_size
	var away = Game.units.spawn_squad(&"archers", 0, Game.world.find_nearest_walkable(
			Game.world.clamp_to_map(Vector3(size.x - field.x, 0, size.y - field.z), 20.0), 30.0))
	check(away.get_center().distance_to(field) > 100.0, "far squad is far from the camera")
	spawn(&"peasant", 0, Vector3(0, 0, 5))
	await frames(2)
	await tap(&"select_army")
	var sel: Array = player.get_selection()
	check(_has_all(sel, [near, near2]), "R1 selects military on screen")
	check(not sel.has(away), "off-screen squads need the double tap")
	check(_no_workers(sel), "army select skips workers")
	await frames(20)
	await tap(&"select_army")
	await tap(&"select_army")
	sel = player.get_selection()
	check(_has_all(sel, [near, near2, away]), "double-tap R1 selects the entire army")
	check(_no_workers(sel), "entire army skips workers")
	# Keyboard: one press = whole army.
	player.deselect()
	InputHub.set_device(&"kbm")
	await tap(&"select_army")
	check(_has_all(player.get_selection(), [near, near2, away]), "Ctrl+A selects the army")


func test_input_control_groups() -> void:
	await boot()
	var a = spawn(&"levy_spearmen", 0, Vector3(0, 0, 0))
	var b = spawn(&"archers", 0, Vector3(8, 0, 0))
	var assigned: Array = []
	var on_assign := func(i: int) -> void: assigned.append(i)
	Events.control_group_assigned.connect(on_assign)
	# Hold to assign.
	player.select([a])
	await hold(&"group_1", 0.7)
	release(&"group_1")
	await frames(2)
	check_eq(player.get_control_group(0), [a], "hold assigns group 1")
	check_eq(assigned, [0], "control_group_assigned emitted")
	# L1 + tap assigns.
	player.select([b])
	press(&"modifier")
	await tap(&"group_2")
	release(&"modifier")
	await frames(1)
	check_eq(player.get_control_group(1), [b], "modifier + tap assigns group 2")
	# Tap recalls.
	await frames(15)
	await tap(&"group_1")
	check_eq(player.get_selection(), [a], "tap recalls group 1")
	await frames(15)
	await tap(&"group_2")
	check_eq(player.get_selection(), [b], "tap recalls group 2")
	# Double tap also jumps the camera.
	player.snap_camera_to(field + Vector3(40, 0, 40))
	await frames(15)
	await tap(&"group_1")
	await tap(&"group_1")
	await frames(60)
	check(player.rig.pivot.distance_to(a.get_center()) < 6.0, "double tap focuses the group")
	# Dead members drop out.
	a.destroy()
	await frames(3)
	check(player.get_control_group(0).is_empty(), "dead squads pruned from groups")
	check(player.get_control_group(3).is_empty() and player.get_control_group(9).is_empty(), "unused / invalid index is empty")
	# Keyboard: number selects immediately.
	InputHub.set_device(&"kbm")
	player.deselect()
	await tap(&"group_2")
	check_eq(player.get_selection(), [b], "number key recalls on keyboard")
	Events.control_group_assigned.disconnect(on_assign)


func test_input_command_attack_enemy() -> void:
	await boot()
	var mine = spawn(&"levy_spearmen", 0, Vector3(0, 0, 0))
	var foe = spawn(&"knights", 1, Vector3(14, 0, 4))
	await frames(2)
	player.select([mine])
	await aim(foe.get_center())
	check_eq(player.get_hovered(), foe, "enemy hovered")
	check_eq(player.get_command_context().kind, &"attack", "context is attack")
	var issued: Array = []
	var on_cmd := func(info: Dictionary) -> void: issued.append(info)
	player.command_issued.connect(on_cmd)
	await tap(&"command")
	check_eq(mine.get_order().get("type"), &"attack", "attack order issued")
	check_eq(mine.get_order().get("target"), foe, "attack targets the hovered enemy")
	check_eq(issued.size(), 1, "command_issued emitted once")
	if not issued.is_empty():
		check_eq(issued[0].kind, &"attack", "command kind")
	player.command_issued.disconnect(on_cmd)


func test_input_command_gather_resource() -> void:
	await boot()
	var worker = spawn(&"peasant", 0, Vector3(0, 0, 0))
	var soldier = spawn(&"levy_spearmen", 0, Vector3(4, 0, 0))
	var node = null
	var nodes: Array = Game.economy.get_resource_nodes()
	if nodes.is_empty():
		node = load("res://src/economy/resource_node.gd").new()
		Game.economy.add_child(node)
		node.setup(&"stone", field + Vector3(10, 0, 10))
	else:
		node = nodes[0]
		for n in nodes:
			if n.get_center().distance_to(field) < node.get_center().distance_to(field):
				node = n
	await frames(2)
	player.select([worker])
	await aim(node.get_center())
	check_eq(player.get_hovered(), node, "resource hovered")
	check_eq(player.get_command_context().kind, &"gather", "worker over a resource gathers")
	await tap(&"command")
	check_eq(player.get_last_command().get("kind"), &"gather", "gather command issued")
	check_eq(player.get_last_command().get("target"), node, "gather targets the node")
	# Soldiers just walk there.
	player.select([soldier])
	await frames(2)
	check_eq(player.get_command_context().kind, &"move", "soldiers do not gather")


func test_input_command_move_ground() -> void:
	await boot()
	var mine = spawn(&"levy_spearmen", 0, Vector3(0, 0, 0))
	await frames(2)
	player.select([mine])
	var dest: Vector3 = Game.world.snap_to_ground(field + Vector3(15, 0, -12))
	await aim(dest)
	check(player.get_hovered() == null, "nothing hovered on open ground")
	check_eq(player.get_command_context().kind, &"move", "context is move")
	await tap(&"command")
	var ord: Dictionary = mine.get_order()
	check_eq(ord.get("type"), &"move", "move order issued")
	if ord.get("pos") is Vector3:
		check((ord.pos as Vector3).distance_to(dest) < 2.0, "single squad goes to the cursor")
	# Queue with the modifier held.
	press(&"modifier")
	await aim(dest + Vector3(6, 0, 6))
	await tap(&"command")
	release(&"modifier")
	check_eq(player.get_last_command().get("queued"), true, "modifier queues the order")
	# Triangle = attack-move.
	await aim(dest + Vector3(-6, 0, 3))
	await tap(&"attack_move")
	check_eq(mine.get_order().get("type"), &"attack_move", "attack-move order issued")
	# Halt.
	await tap(&"stop")
	check_eq(player.get_last_command().get("kind"), &"stop", "stop issued")


func test_input_group_move_distinct_destinations() -> void:
	await boot()
	var squads := [
		spawn(&"archers", 0, Vector3(-6, 0, 0)), spawn(&"levy_spearmen", 0, Vector3(-2, 0, 0)),
		spawn(&"men_at_arms", 0, Vector3(2, 0, 0)), spawn(&"knights", 0, Vector3(6, 0, 0)),
		spawn(&"hobelars", 0, Vector3(10, 0, 0))]
	await frames(2)
	player.select(squads)
	var dest: Vector3 = Game.world.snap_to_ground(field + Vector3(0, 0, -30))
	await aim(dest)
	# Hold Square and tilt the left stick to set the facing, then release.
	await hold(&"command", 0.3)
	press(&"cam_up")
	await frames(4)
	release(&"cam_up")
	release(&"command")
	await frames(2)
	var facing = player.get_last_command().get("facing")
	check(facing is Vector3, "facing recorded")
	if facing is Vector3:
		check((facing as Vector3).dot(player.rig.forward()) > 0.9, "stick up faces away from the camera")
	var spots: Array = []
	for s in squads:
		var ord: Dictionary = s.get_order()
		check_eq(ord.get("type"), &"move", "%s got a move order" % s.def_id)
		if ord.get("pos") is Vector3:
			spots.append(ord.pos)
	check_eq(spots.size(), squads.size(), "every squad has a destination")
	for i in spots.size():
		check((spots[i] as Vector3).distance_to(dest) < 30.0, "destination near the cursor")
		for j in range(i + 1, spots.size()):
			check((spots[i] as Vector3).distance_to(spots[j]) > 2.0, "destinations %d and %d are distinct" % [i, j])
	# Planner: ranged behind melee, cavalry on the wings.
	var Planner := load("res://src/input/formation_planner.gd")
	var fwd := Vector3(0, 0, -1)
	var plan: Array = Planner.plan(squads, dest, fwd)
	var depth := {}
	var lateral := {}
	for e in plan:
		depth[e.squad.def_id] = (e.pos - dest).dot(fwd)
		lateral[e.squad.def_id] = (e.pos - dest).dot(Vector3(1, 0, 0))
	check(depth[&"archers"] < depth[&"men_at_arms"], "ranged stand behind the melee line")
	check(absf(lateral[&"knights"]) > absf(lateral[&"men_at_arms"]), "cavalry on the wings")
	check(lateral[&"levy_spearmen"] < lateral[&"men_at_arms"], "left-to-right order kept")


func test_input_radial_sets_formation() -> void:
	await boot()
	var mine = spawn(&"levy_spearmen", 0, Vector3(0, 0, 0))
	await frames(2)
	player.select([mine])
	var opened: Array = []
	var closed: Array = []
	var highlights: Array = []
	var on_open := func(id: StringName, title: String, items: Array) -> void: opened.append({id = id, title = title, items = items})
	var on_close := func(i: int) -> void: closed.append(i)
	var on_hl := func(i: int) -> void: highlights.append(i)
	Events.radial_opened.connect(on_open)
	Events.radial_closed.connect(on_close)
	Events.radial_highlighted.connect(on_hl)
	press(&"radial_command")
	await frames(2)
	check_eq(player.mode, &"radial", "trigger opens the radial")
	check_eq(opened.size(), 1, "radial_opened emitted")
	var top: Array = opened[0].items if not opened.is_empty() else []
	check_eq(opened[0].id if not opened.is_empty() else &"", &"command", "command radial")
	var f_index := -1
	for i in top.size():
		for f in ["id", "name", "desc", "icon", "cost", "enabled", "reason"]:
			check(top[i].has(f), "item %d has %s" % [i, f])
		if top[i].id == &"formation":
			f_index = i
	check(f_index >= 0, "formation entry present")
	# Camera must not orbit while the stick aims the radial.
	var yaw0: float = player.rig.yaw
	# Flick toward Formation (item 0 = up) and keep it there: the second level opens.
	var dir: Vector2 = player._radial.direction_of(f_index)
	_aim_stick(dir)
	await frames(14)
	check_eq(opened.size(), 2, "dwelling on a sub-menu opens the second level")
	check(absf(angle_difference(player.rig.yaw, yaw0)) < 0.01, "camera rotation suspended in the radial")
	_aim_stick(Vector2.ZERO)
	await frames(3)
	var forms: Array = player.get_radial_state().get("items", [])
	var want := -1
	for i in forms.size():
		if forms[i].id == &"spear_wall":
			want = i
	check(want >= 0, "spear wall offered to spearmen")
	_aim_stick(player._radial.direction_of(want))
	await frames(3)
	check_eq(player.get_radial_state().get("highlighted"), want, "stick highlights the slice")
	check(highlights.has(want), "radial_highlighted emitted")
	release(&"radial_command")
	await frames(2)
	_aim_stick(Vector2.ZERO)
	check_eq(mine.formation, &"spear_wall", "releasing the trigger applies the formation")
	check_eq(closed, [want], "radial_closed with the chosen index")
	check_eq(player.mode, &"normal", "back to normal mode")
	# Cancel path.
	await frames(2)
	press(&"radial_command")
	await frames(2)
	await tap(&"cancel")
	check_eq(player.mode, &"normal", "Circle closes the radial")
	check_eq(closed.back(), -1, "cancel reports -1")
	release(&"radial_command")
	# One-flick stance via release on the sub-menu, then confirm while latched.
	await frames(3)
	press(&"radial_command")
	await frames(2)
	var s_index := -1
	var items: Array = player.get_radial_state().get("items", [])
	for i in items.size():
		if items[i].id == &"stance":
			s_index = i
	_aim_stick(player._radial.direction_of(s_index))
	await frames(3)
	release(&"radial_command")
	await frames(2)
	_aim_stick(Vector2.ZERO)
	await frames(8)
	check_eq(player.mode, &"radial", "releasing on a sub-menu keeps the radial open (latched)")
	var stances: Array = player.get_radial_state().get("items", [])
	var h := -1
	for i in stances.size():
		if stances[i].id == &"hold":
			h = i
	_aim_stick(player._radial.direction_of(h))
	await frames(3)
	_aim_stick(Vector2.ZERO)
	await frames(2)
	await tap(&"select")
	check_eq(mine.stance, &"hold", "latched radial confirms with Cross")
	check_eq(player.mode, &"normal", "radial closed after confirming")
	Events.radial_opened.disconnect(on_open)
	Events.radial_closed.disconnect(on_close)
	Events.radial_highlighted.disconnect(on_hl)


func _aim_stick(v: Vector2) -> void:
	for a in [&"cam_rotate_left", &"cam_rotate_right", &"cam_zoom_in", &"cam_zoom_out"]:
		Input.action_release(a)
	if v.x > 0.01:
		Input.action_press(&"cam_rotate_right", v.x)
	elif v.x < -0.01:
		Input.action_press(&"cam_rotate_left", -v.x)
	if v.y > 0.01:
		Input.action_press(&"cam_zoom_out", v.y)
	elif v.y < -0.01:
		Input.action_press(&"cam_zoom_in", -v.y)


## A spot near the field where the economy accepts `def_id`, or null.
func _find_site(def_id: StringName):
	for ring in range(0, 12):
		for step in 8:
			var a := TAU * step / 8.0
			var p: Vector3 = Game.world.snap_to_ground(field + Vector3(cos(a), 0, sin(a)) * (ring * 6.0))
			var snapped: Vector3 = Game.economy.snap_placement(def_id, p, 0)
			if Game.economy.can_place(def_id, 0, snapped, 0).get("ok", false):
				return snapped
			if ring == 0:
				break
	return null


func test_input_build_radial_places_building() -> void:
	await boot()
	var site = _find_site(&"house")
	check(site != null, "found a buildable site")
	if site == null:
		return
	var started: Array = []
	var ended: Array = []
	var on_start := func(id: StringName) -> void: started.append(id)
	var on_end := func(placed: bool) -> void: ended.append(placed)
	Events.placement_started.connect(on_start)
	Events.placement_ended.connect(on_end)
	var before: int = Game.economy.get_buildings(0).size()
	# L2 opens the build wheel; pick Economy, then the house.
	press(&"radial_build")
	await frames(2)
	check_eq(player.get_radial_state().get("id"), &"build", "build radial open")
	var cats: Array = player.get_radial_state().get("items", [])
	var c := -1
	for i in cats.size():
		if cats[i].id == &"economy":
			c = i
	check(c >= 0, "economy category present")
	_aim_stick(player._radial.direction_of(c))
	await frames(14)
	_aim_stick(Vector2.ZERO)
	await frames(3)
	var blds: Array = player.get_radial_state().get("items", [])
	var h := -1
	for i in blds.size():
		if blds[i].id == &"house":
			h = i
			check(blds[i].enabled, "house affordable and unlocked: %s" % blds[i].reason)
			check(not blds[i].cost.is_empty(), "house lists its cost")
	check(h >= 0, "house in the economy list")
	_aim_stick(player._radial.direction_of(h))
	await frames(3)
	release(&"radial_build")
	await frames(2)
	_aim_stick(Vector2.ZERO)
	check_eq(player.mode, &"placing", "choosing a building enters placement")
	check_eq(started, [&"house"], "placement_started emitted")
	await aim(site)
	var st: Dictionary = player.get_placement_state()
	for f in ["def_id", "ok", "reason", "pos", "rot_steps", "cost"]:
		check(st.has(f), "placement state has %s" % f)
	check_eq(st.get("def_id"), &"house", "placing the house")
	check(st.get("ok", false), "site is valid: %s" % st.get("reason", ""))
	# R1 rotates.
	await tap(&"rotate_right")
	check_eq(player.get_placement_state().get("rot_steps"), 1, "R1 rotates the ghost")
	await tap(&"select")
	check_eq(Game.economy.get_buildings(0).size(), before + 1, "confirm places one building")
	check_eq(player.mode, &"normal", "placement ends after one building")
	check_eq(ended, [true], "placement_ended(true)")
	check(player.get_placement_state().is_empty(), "no placement state afterwards")
	Events.placement_started.disconnect(on_start)
	Events.placement_ended.disconnect(on_end)


func test_input_placement_cancel_and_repeat() -> void:
	await boot()
	var site = _find_site(&"house")
	if site == null:
		check(false, "found a buildable site")
		return
	var ended: Array = []
	var on_end := func(placed: bool) -> void: ended.append(placed)
	Events.placement_ended.connect(on_end)
	var before: int = Game.economy.get_buildings(0).size()
	player.start_placement(&"house")
	await aim(site)
	check_eq(player.mode, &"placing", "placement started")
	await tap(&"cancel")
	check_eq(player.mode, &"normal", "Circle cancels placement")
	check_eq(Game.economy.get_buildings(0).size(), before, "cancel builds nothing")
	check_eq(ended, [false], "placement_ended(false)")
	# Holding the modifier keeps placing.
	player.start_placement(&"house")
	await aim(site)
	press(&"modifier")
	await frames(1)
	await tap(&"select")
	check_eq(Game.economy.get_buildings(0).size(), before + 1, "first building placed")
	check_eq(player.mode, &"placing", "modifier keeps placement open")
	release(&"modifier")
	await frames(2)
	check_eq(player.get_placement_state().get("rot_steps"), 0, "holding L1 through a confirm does not rotate")
	await tap(&"cancel")
	check_eq(player.mode, &"normal", "cancelled after repeat placement")
	# Walls: first press sets the start post.
	player.start_placement(&"palisade")
	await aim(site + Vector3(20, 0, 0))
	await frames(2)
	if player.get_placement_state().get("ok", false):
		await tap(&"select")
		check_eq(player.mode, &"wall_drag", "first press starts the wall line")
		await tap(&"cancel")
		check_eq(player.mode, &"placing", "cancel drops the start post")
	await tap(&"cancel")
	check_eq(player.mode, &"normal", "second cancel leaves placement")
	Events.placement_ended.disconnect(on_end)


func _labels_for(prompts: Array, action: StringName) -> Array:
	var out: Array = []
	for p in prompts:
		if p.action == action:
			out.append(p.label)
	return out


func test_input_prompts_follow_context() -> void:
	await boot()
	var emitted: Array = []
	var on_prompts := func(p: Array) -> void: emitted.append(p)
	Events.prompts_changed.connect(on_prompts)
	var mine = spawn(&"levy_spearmen", 0, Vector3(0, 0, 0))
	var foe = spawn(&"knights", 1, Vector3(15, 0, 0))
	await aim(field + Vector3(0, 0, 20))
	var p: Array = player.get_prompts()
	check(_labels_for(p, &"command").is_empty(), "no command prompt with nothing selected")
	check(not _labels_for(p, &"radial_build").is_empty(), "build prompt always offered")
	for row in p:
		check(row.has("action") and row.has("label") and row.has("hold"), "prompt shape")
	player.select([mine])
	await frames(2)
	check(_labels_for(player.get_prompts(), &"command").has("Move"), "Move on open ground")
	check(not _labels_for(player.get_prompts(), &"radial_command").is_empty(), "orders prompt with squads")
	await aim(foe.get_center())
	check(_labels_for(player.get_prompts(), &"command").has("Attack"), "Attack over an enemy")
	check(emitted.size() >= 2, "prompts_changed emitted on context changes")
	player.start_placement(&"house")
	await frames(2)
	check(_labels_for(player.get_prompts(), &"select").has("Place"), "Place while placing")
	check(_labels_for(player.get_prompts(), &"cancel").has("Cancel"), "Cancel while placing")
	player.cancel_placement()
	await frames(2)
	press(&"radial_command")
	await frames(2)
	check(not _labels_for(player.get_prompts(), &"cancel").is_empty(), "radial shows cancel")
	release(&"radial_command")
	await frames(2)
	Events.prompts_changed.disconnect(on_prompts)


func test_input_disabled_is_respected() -> void:
	await boot()
	var mine = spawn(&"levy_spearmen", 0, Vector3(0, 0, 0))
	await aim(mine.get_center())
	# Start a paint, then a full-screen UI takes over.
	await hold(&"select", 0.6)
	check(player.get_paint_state().active, "paint running")
	player.set_input_enabled(false)
	check_eq(player.mode, &"menu", "disabled input reports menu mode")
	check(not player.get_paint_state().active, "held state reset when disabled")
	release(&"select")
	await frames(2)
	check(player.get_selection().is_empty(), "the interrupted paint selects nothing")
	var pivot: Vector3 = player.rig.pivot
	await tap(&"select")
	press(&"cam_right")
	await frames(10)
	release(&"cam_right")
	check(player.get_selection().is_empty(), "select ignored while disabled")
	check(player.rig.pivot.distance_to(pivot) < 0.01, "camera ignores input while disabled")
	press(&"radial_build")
	await frames(2)
	check_eq(player.mode, &"menu", "radials do not open while disabled")
	release(&"radial_build")
	check(player.get_prompts().is_empty(), "no prompts while disabled")
	player.set_input_enabled(true)
	check_eq(player.mode, &"normal", "re-enabled")
	await frames(2)
	await tap(&"select")
	check_eq(player.get_selection(), [mine], "input works again")
	# Opening the radial and pausing closes it cleanly.
	press(&"radial_command")
	await frames(2)
	check_eq(player.mode, &"radial", "radial open")
	Game.set_paused(true)
	check_eq(player.mode, &"normal", "pause closes the radial")
	release(&"radial_command")
	Game.set_paused(false)
	await frames(3)
	check_eq(player.mode, &"normal", "still normal after unpausing")


func test_input_alert_jump_and_home() -> void:
	await boot()
	var spot: Vector3 = Game.world.snap_to_ground(field + Vector3(40, 0, 25))
	Events.alert.emit(&"under_attack", "Under attack", spot)
	Events.alert.emit(&"info", "No position", Vector3.ZERO)
	check_eq(player.get_alert_positions().size(), 1, "only positioned alerts are remembered")
	await tap(&"jump_to_alert")
	await frames(60)
	check(player.rig.pivot.distance_to(spot) < 3.0, "D-pad down jumps to the alert")
	var keep = Game.economy.get_keep(0)
	if keep != null:
		await tap(&"go_home")
		await frames(60)
		check(player.rig.pivot.distance_to(keep.get_center()) < 3.0, "L3 jumps to the keep")


func test_input_keyboard_mouse_scheme() -> void:
	await boot(&"kbm")
	var mine = spawn(&"levy_spearmen", 0, Vector3(0, 0, 0))
	var foe = spawn(&"knights", 1, Vector3(14, 0, 0))
	await aim(mine.get_center())
	await tap(&"select")
	check_eq(player.get_selection(), [mine], "left click selects")
	# Attack-move: key arms it, left click issues it.
	var dest: Vector3 = Game.world.snap_to_ground(field + Vector3(0, 0, 20))
	await aim(dest)
	await tap(&"attack_move")
	check_eq(player.mode, &"ability_target", "attack-move key enters targeting")
	await tap(&"select")
	check_eq(mine.get_order().get("type"), &"attack_move", "click issues the attack-move")
	check_eq(player.mode, &"normal", "targeting ends")
	check_eq(player.get_selection(), [mine], "the confirming click does not change the selection")
	# Right click on an enemy attacks.
	await aim(foe.get_center())
	await tap(&"command")
	check_eq(mine.get_order().get("type"), &"attack", "right click attacks")
	# Clicking empty ground deselects.
	await aim(dest)
	await tap(&"select")
	check(player.get_selection().is_empty(), "click on empty ground deselects")
	# The mouse position drives the cursor when nothing overrides it.
	player.cursor_override = null
	var mm := InputEventMouseMotion.new()
	mm.position = Vector2(get_window().size) * 0.5     # parsed events are in window pixels
	mm.relative = Vector2(40, 0)
	mm.screen_relative = Vector2(40, 0)
	Input.parse_input_event(mm)
	Input.flush_buffered_events()
	await frames(2)
	check(player.get_cursor_world().distance_to(player.rig.pivot) < 4.0, "mouse at screen centre points at the pivot: %s vs %s (screen %s)" % [player.get_cursor_world(), player.rig.pivot, player.get_cursor_screen()])


class FakeAbilitySquad extends Node3D:
	var entity_kind: StringName = &"squad"
	var def_id: StringName = &"archers"
	var def: Dictionary = Defs.unit(&"archers")
	var team: int = 0
	var morale: float = 100.0
	var formation: StringName = &"line"
	var stance: StringName = &"defensive"
	var used: Array = []
	func is_alive() -> bool:
		return true
	func get_center() -> Vector3:
		return global_position
	func get_radius() -> float:
		return 2.0
	func get_display_name() -> String:
		return "Fake"
	func get_health_fraction() -> float:
		return 0.6
	var supply: float = 1.0
	var ammo: int = 10
	var veterancy: int = 0
	var is_routing: bool = false
	func get_soldier_count() -> int:
		return 6
	func get_max_soldiers() -> int:
		return 10
	func get_max_ammo() -> int:
		return 24
	func is_idle() -> bool:
		return true
	func is_in_combat() -> bool:
		return false
	func get_soldier_positions() -> PackedVector3Array:
		return PackedVector3Array([global_position])
	func get_order() -> Dictionary:
		return {type = &"idle"}
	func order(_type: StringName, _args: Dictionary = {}, _queue: bool = false) -> void:
		pass
	func set_formation(id: StringName) -> void:
		formation = id
	func set_stance(id: StringName) -> void:
		stance = id
	func get_abilities() -> Array:
		return [
			{id = &"volley", name = "Volley", desc = "", icon = &"bow", target = &"point", cooldown = 25.0,
				cooldown_left = 0.0, ready = true, active = false, reason = ""},
			{id = &"fire_arrows", name = "Fire Arrows", desc = "", icon = &"fire", target = &"toggle", cooldown = 1.0,
				cooldown_left = 0.0, ready = false, active = false, reason = "Needs Pitch & Tow"}]
	func use_ability(id: StringName, pos = null) -> bool:
		used.append({id = id, pos = pos})
		return true


func test_input_ability_targeting() -> void:
	await boot()
	var fake := FakeAbilitySquad.new()
	_match.add_child(fake)
	fake.global_position = field
	await frames(2)
	player.select([fake])
	press(&"radial_command")
	await frames(2)
	var items: Array = player.get_radial_state().get("items", [])
	var v := -1
	var fa := -1
	for i in items.size():
		if items[i].id == &"volley":
			v = i
		elif items[i].id == &"fire_arrows":
			fa = i
	check(v >= 0 and fa >= 0, "abilities listed in the orders wheel")
	if v < 0 or fa < 0:
		release(&"radial_command")
		return
	check(items[v].enabled, "ready ability enabled")
	check(not items[fa].enabled and items[fa].reason != "", "unready ability greyed with a reason")
	_aim_stick(player._radial.direction_of(v))
	await frames(3)
	release(&"radial_command")
	await frames(2)
	_aim_stick(Vector2.ZERO)
	check_eq(player.mode, &"ability_target", "point ability enters targeting")
	var spot: Vector3 = Game.world.snap_to_ground(field + Vector3(12, 0, -8))
	await aim(spot)
	await tap(&"cancel")
	check_eq(player.mode, &"normal", "Circle cancels targeting")
	check(fake.used.is_empty(), "cancel uses nothing")
	# Again, and confirm this time.
	await frames(2)
	press(&"radial_command")
	await frames(2)
	_aim_stick(player._radial.direction_of(v))
	await frames(3)
	release(&"radial_command")
	await frames(2)
	_aim_stick(Vector2.ZERO)
	await aim(spot)
	await tap(&"select")
	check_eq(fake.used.size(), 1, "confirm uses the ability once")
	if not fake.used.is_empty():
		check_eq(fake.used[0].id, &"volley", "the chosen ability")
		check(fake.used[0].pos is Vector3 and (fake.used[0].pos as Vector3).distance_to(spot) < 1.0, "at the cursor")
	check_eq(player.mode, &"normal", "targeting ends after use")
	fake.queue_free()
