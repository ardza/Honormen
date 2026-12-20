extends "res://tests/test_case.gd"
## HUD in a real match: every Events signal with realistic payloads.

var _alerts: Array = []
var _starts: Array = []
var _quits := 0


func _frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame


func _hud():
	return Game.hud


func _own_squads() -> Array:
	return Game.units.get_squads(Game.player_team)


func _on_alert(kind: StringName, text: String, pos: Vector3) -> void:
	_alerts.append([kind, text, pos])


func cleanup() -> void:
	if get_tree().paused:
		Game.set_paused(false)
	await super.cleanup()


func test_hud_builds_and_survives() -> void:
	await start_match()
	var hud = _hud()
	check(hud != null, "Game.hud exists")
	check(hud is CanvasLayer, "HUD is a CanvasLayer")
	for w in ["top_bar", "selection", "prompts", "radial", "minimap", "tactical_map", "alerts", "overlays", "nameplate",
			"placement", "pause_menu", "end_screen"]:
		check(hud.get(w) != null, "widget %s built" % w)
	await simulate(2.0)
	check(not hud.is_modal_open(), "nothing modal after boot")
	check_eq(hud.get_selection_card_count(), 0)
	check(not hud.is_radial_visible())


func test_selection_variants() -> void:
	await start_match()
	var hud = _hud()
	var keep = Game.economy.get_keep(Game.player_team)
	var pos: Vector3 = keep.get_center()
	var squads: Array = []
	for id in [&"archers", &"men_at_arms", &"levy_spearmen", &"knights", &"mangonel", &"supply_cart", &"lord", &"archers"]:
		squads.append(Game.units.spawn_squad(id, Game.player_team, pos + Vector3(10 + squads.size() * 3, 0, 12)))
	squads[0].morale = 20.0
	squads[1].is_routing = true
	squads[2].supply = 0.0
	squads[3].veterancy = 3
	var enemy = Game.units.spawn_squad(&"knights", 1, pos + Vector3(20, 0, 20))

	Events.selection_changed.emit([squads[0]])
	await _frames()
	check_eq(hud.get_selection_card_count(), 1, "single squad card")
	check_eq(hud.selection.get_mode(), &"squad")
	check(hud.selection.visible, "panel visible")

	Events.selection_changed.emit(squads.slice(0, 3))
	await _frames()
	check_eq(hud.get_selection_card_count(), 3, "three squad cards")

	Events.selection_changed.emit(squads)
	await _frames()
	check_eq(hud.selection.get_mode(), &"groups")
	check_eq(hud.get_selection_card_count(), 7, "8 squads of 7 types -> 7 group cards")

	Events.selection_changed.emit([enemy])
	await _frames()
	check_eq(hud.get_selection_card_count(), 1, "enemy squad can be inspected")

	Events.selection_changed.emit([keep])
	await _frames()
	check_eq(hud.selection.get_mode(), &"building")
	var site = Game.economy.place_building(&"barracks", Game.player_team, pos + Vector3(-14, 0, 6), 0, false)
	Events.selection_changed.emit([site])
	await _frames()
	check_eq(hud.get_selection_card_count(), 1)
	Events.selection_changed.emit([keep, site])
	await _frames()
	check_eq(hud.get_selection_card_count(), 2, "two building group cards")

	var node := ResourceNode.new()
	Game.economy.add_child(node)
	node.setup(&"gold", pos + Vector3(6, 0, -10))
	Events.selection_changed.emit([node])
	await _frames()
	check_eq(hud.selection.get_mode(), &"resource")

	Events.selection_changed.emit([squads[0], keep, node, null])
	await _frames()
	check_eq(hud.selection.get_mode(), &"squad", "squads win in a mixed selection")

	Events.selection_changed.emit([])
	await _frames()
	check_eq(hud.get_selection_card_count(), 0)
	check(not hud.selection.visible, "panel hidden when nothing is selected")

	# Hover nameplate: own, enemy, resource, null.
	for e in [squads[0], enemy, keep, node, null]:
		Events.hover_changed.emit(e)
		await _frames()
		check_eq(hud.nameplate.is_showing(), e != null, "nameplate visibility")
	await simulate(0.5)


func test_selection_entity_freed() -> void:
	await start_match()
	var hud = _hud()
	var pos: Vector3 = Game.economy.get_keep(Game.player_team).get_center()
	var a = Game.units.spawn_squad(&"archers", Game.player_team, pos + Vector3(10, 0, 10))
	var b = Game.units.spawn_squad(&"knights", Game.player_team, pos + Vector3(14, 0, 10))
	var house = Game.economy.place_building(&"house", Game.player_team, pos + Vector3(-12, 0, 0), 0, true)
	Events.selection_changed.emit([a, b])
	Events.hover_changed.emit(a)
	await _frames(1)
	check_eq(hud.get_selection_card_count(), 2)
	a.destroy()
	await _frames(1)
	a = null
	await simulate(0.4)
	check_eq(hud.get_selection_card_count(), 1, "destroyed squad dropped from the panel")
	check(not hud.nameplate.is_showing(), "nameplate hidden for the destroyed squad")
	b.free()
	await simulate(0.4)
	check_eq(hud.get_selection_card_count(), 0)
	Events.selection_changed.emit([house])
	Events.hover_changed.emit(house)
	await _frames(1)
	house.free()
	await simulate(0.4)
	check_eq(hud.get_selection_card_count(), 0, "freed building dropped")
	# Stale references arriving through the signal are tolerated too.
	var c = Game.units.spawn_squad(&"archers", Game.player_team, pos + Vector3(10, 0, 14))
	var stale: Array = [c]
	c.free()
	Events.selection_changed.emit(stale)
	Events.hover_changed.emit(stale[0])
	await simulate(0.3)
	check_eq(hud.get_selection_card_count(), 0)


func test_prompts_and_device() -> void:
	await start_match()
	var hud = _hud()
	Events.prompts_changed.emit([{action = &"select", label = "Select", hold = false},
		{action = &"command", label = "Move", hold = false}, {action = &"cancel", label = "Raze", hold = true}])
	await _frames()
	check_eq(hud.get_prompt_count(), 3)
	Events.input_device_changed.emit(&"kbm")
	await _frames()
	Events.input_device_changed.emit(&"gamepad")
	await _frames()
	check_eq(hud.get_prompt_count(), 3, "prompts survive device switches")
	Events.prompts_changed.emit([])
	await _frames()
	check_eq(hud.get_prompt_count(), 0)


func _items(n: int) -> Array:
	var ids: Array = Defs.buildings.keys()
	var out := []
	for i in n:
		var d: Dictionary = Defs.building(ids[i % ids.size()])
		out.append({id = ids[i % ids.size()], name = d.name, desc = d.desc, icon = d.icon, cost = d.cost,
			enabled = i % 3 != 1, reason = "Requires a Blacksmith" if i % 3 == 1 else ""})
	return out


func test_radial() -> void:
	await start_match()
	var hud = _hud()
	for n in [2, 12]:
		Events.radial_opened.emit(&"build", "Build", _items(n))
		await _frames()
		check(hud.is_radial_visible(), "radial open with %d items" % n)
		check_eq(hud.radial.get_item_count(), n)
		for i in [0, n - 1, -1, 1, 99]:
			Events.radial_highlighted.emit(i)
			await _frames(1)
		check_eq(hud.radial.get_highlighted(), -1, "out-of-range highlight ignored")
		Events.radial_highlighted.emit(1)
		check_eq(hud.radial.get_highlighted(), 1)
		Events.radial_closed.emit(1 if n == 12 else -1)
		check(not hud.is_radial_visible(), "radial closed")
		await simulate(0.6)
	# Items missing optional keys.
	Events.radial_opened.emit(&"x", "", [{id = &"a"}, {name = "B", cost = {}}, {icon = &"nope", enabled = false}])
	Events.radial_highlighted.emit(2)
	await _frames(3)
	Events.radial_closed.emit(-1)
	Events.radial_closed.emit(-1)
	await simulate(0.4)


func test_alerts() -> void:
	await start_match()
	var hud = _hud()
	hud.alerts.clear()
	var pos: Vector3 = Game.economy.get_keep(Game.player_team).get_center()
	var kinds := [&"under_attack", &"building_complete", &"unit_trained", &"research_done", &"supply_low", &"not_enough",
		&"cant_place", &"pop_cap", &"info", &"some_future_kind"]
	var n := 0
	for k in kinds:
		Events.alert.emit(k, "Alert %s for Wood" % k, pos if n % 2 == 0 else Vector3.ZERO)
		n += 1
		await _frames(1)
	check(hud.get_alert_count() >= 1 and hud.get_alert_count() <= 5, "toasts are capped")
	check(hud.minimap.get_ping_count() >= 1, "positioned alerts ping the minimap")
	hud.alerts.clear()
	Events.alert.emit(&"info", "Same text", Vector3.ZERO)
	Events.alert.emit(&"info", "Same text", Vector3.ZERO)
	check_eq(hud.get_alert_count(), 1, "identical alerts de-duplicated")

	# under_attack derived from entity_attacked, throttled per region.
	hud.alerts.clear()
	_alerts.clear()
	Events.alert.connect(_on_alert)
	var far := pos + Vector3(90, 0, 90)
	var victim = Game.units.spawn_squad(&"archers", Game.player_team, far)
	var attacker = Game.units.spawn_squad(&"knights", 1, far + Vector3(5, 0, 0))
	Events.entity_attacked.emit(victim, attacker)
	Events.entity_attacked.emit(victim, attacker)
	Events.entity_attacked.emit(attacker, victim)
	var under := _alerts.filter(func(a: Array) -> bool: return a[0] == &"under_attack")
	check(under.size() >= 1, "under_attack alert derived from entity_attacked")
	if under.size() >= 1:
		check(String(under[0][1]).contains("under attack"), "alert text")
		check(under[0][2].distance_to(far) < 5.0, "alert position")
	check_eq(hud.get_alert_count(), 1)
	Events.alert.disconnect(_on_alert)

	# Local toasts.
	hud.alerts.clear()
	Events.squad_routed.emit(victim)
	Events.squad_routed.emit(attacker)
	check_eq(hud.get_alert_count(), 1, "only own routs are toasted")
	Events.supply_low.emit(victim)
	Events.supply_cart_lost.emit(Game.player_team, far)
	Events.supply_cart_lost.emit(1, far)
	Events.tech_researched.emit(1, &"drill")
	check_eq(hud.get_alert_count(), 3)
	await simulate(0.5)


func test_placement_and_misc_signals() -> void:
	await start_match()
	var hud = _hud()
	Events.placement_started.emit(&"barracks")
	await _frames()
	check(hud.placement.is_active(), "placement readout active")
	check_eq(hud.placement.get_def_id(), &"barracks")
	check(hud.placement.visible)
	Events.placement_ended.emit(false)
	await _frames()
	check(not hud.placement.visible, "readout hidden after placement")
	Events.placement_started.emit(&"palisade")
	Events.placement_ended.emit(true)
	Events.placement_started.emit(&"unknown_building_id")
	await _frames()
	Events.placement_ended.emit(false)
	# Signals the HUD listens to or must tolerate.
	Events.resources_changed.emit(Game.player_team)
	Events.population_changed.emit(Game.player_team)
	Events.settings_changed.emit()
	Events.control_group_assigned.emit(1)
	Game.team(Game.player_team).add(&"wood", 250.0)
	await simulate(1.0)
	check_near(hud.top_bar.get_shown(&"wood"), Game.team(Game.player_team).get_res(&"wood"), 1.0, "resource counter settles")


func test_tactical_map() -> void:
	await start_match()
	var hud = _hud()
	hud.open_tactical_map()
	await _frames()
	check(hud.is_tactical_map_open(), "map open")
	check(hud.is_modal_open())
	check(not get_tree().paused, "tactical map does not pause")
	hud.tactical_map.set_cursor_world(Vector3(100, 0, 60))
	var w: Vector3 = hud.tactical_map.get_cursor_world()
	check_near(w.x, 100.0, 1.0, "cursor x")
	check_near(w.z, 60.0, 1.0, "cursor z")
	await simulate(0.3)
	hud.tactical_map.confirm()
	check(not hud.is_tactical_map_open(), "confirm closes the map")
	hud.toggle_tactical_map()
	check(hud.is_tactical_map_open())
	hud.toggle_tactical_map()
	check(not hud.is_tactical_map_open())


func test_pause_menu() -> void:
	await start_match()
	var hud = _hud()
	check(not get_tree().paused)
	hud.open_pause()
	check(hud.is_pause_open(), "pause open")
	check(get_tree().paused, "tree paused")
	await _frames()
	var focus := get_viewport().gui_get_focus_owner()
	check(focus != null and hud.pause_menu.is_ancestor_of(focus), "a pause button has focus")
	for page in [&"controls", &"settings", &"confirm", &"main"]:
		hud.pause_menu.show_page(page)
		await _frames()
		check_eq(hud.pause_menu.get_page(), page)
		focus = get_viewport().gui_get_focus_owner()
		check(focus != null and hud.pause_menu.is_ancestor_of(focus), "pause page %s keeps focus" % page)
	hud.pause_menu.show_page(&"settings")
	hud.pause_menu.back()
	check_eq(hud.pause_menu.get_page(), &"main", "back returns to the main page")
	check(hud.is_pause_open())
	hud.pause_menu.back()
	check(not hud.is_pause_open(), "back from main closes")
	check(not get_tree().paused, "tree resumed")
	hud.toggle_pause()
	check(get_tree().paused)
	hud.toggle_pause()
	check(not get_tree().paused)

	_quits = 0
	_starts.clear()
	var on_quit := func() -> void: _quits += 1
	var on_start := func(cfg: Dictionary) -> void: _starts.append(cfg)
	Events.quit_to_menu_requested.connect(on_quit)
	Events.start_match_requested.connect(on_start)
	hud.open_pause()
	hud.pause_menu.quit_to_menu()
	hud.pause_menu.restart()
	Events.quit_to_menu_requested.disconnect(on_quit)
	Events.start_match_requested.disconnect(on_start)
	check_eq(_quits, 1, "quit to menu requested")
	check_eq(_starts.size(), 1, "restart requested")
	hud.close_pause()
	check(not get_tree().paused)


func test_end_screen_win_and_loss() -> void:
	for winner in [0, 1]:
		await start_match()
		var hud = _hud()
		Game.team(0).stats.kills = 12
		hud.open_pause()
		Events.match_ended.emit(winner, "The keep has fallen.")
		await _frames()
		check(hud.is_end_screen_visible(), "end screen shown")
		check(not hud.is_pause_open(), "pause menu closed by the end screen")
		check(not get_tree().paused, "not paused on the end screen")
		check_eq(hud.end_screen.is_victory(), winner == Game.player_team)
		check_eq(hud.end_screen.get_row_count(), Game.teams.size(), "one stats row per team")
		hud.open_pause()
		check(not hud.is_pause_open(), "cannot pause on the end screen")
		await simulate(1.5)
		_starts.clear()
		var on_start := func(cfg: Dictionary) -> void: _starts.append(cfg)
		Events.start_match_requested.connect(on_start)
		hud.end_screen.play_again()
		Events.start_match_requested.disconnect(on_start)
		check_eq(_starts.size(), 1, "play again requests a match")
		if _starts.size() == 1:
			check_eq(_starts[0].get("map_size"), Game.config.get("map_size"), "same settings")
			check(_starts[0].has("map_seed") and _starts[0].has("teams"), "valid config")
		await cleanup()


func test_hud_without_player() -> void:
	# HUD must tolerate a null / freed player and no match at all.
	var hud: CanvasLayer = load("res://src/ui/hud.gd").new()
	add_child(hud)
	hud.setup(null)
	Events.selection_changed.emit([])
	Events.prompts_changed.emit([{action = &"select", label = "Select", hold = false}])
	Events.alert.emit(&"info", "Hello", Vector3.ZERO)
	Events.radial_opened.emit(&"r", "Title", _items(4))
	Events.radial_closed.emit(-1)
	hud.open_tactical_map()
	await _frames(3)
	hud.close_tactical_map()
	hud.open_pause()
	check(get_tree().paused)
	await _frames(3)
	hud.close_pause()
	check(not get_tree().paused)
	check_eq(hud.get_prompt_count(), 1)
	hud.queue_free()
	await _frames()
