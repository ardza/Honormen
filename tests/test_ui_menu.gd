extends "res://tests/test_case.gd"
## Main menu: builds, navigates, produces a valid config, emits start_match_requested.

var _got: Array = []


func _menu() -> Control:
	var m: Control = load("res://src/ui/main_menu.gd").new()
	add_child(m)
	return m


func _on_start(cfg: Dictionary) -> void:
	_got.append(cfg)


func test_menu_builds_and_navigates() -> void:
	var m := _menu()
	await get_tree().process_frame
	check_eq(m.get_page(), &"root")
	var focus := get_viewport().gui_get_focus_owner()
	check(focus != null and m.is_ancestor_of(focus), "first menu item has focus")
	for page in [&"skirmish", &"howto", &"settings", &"root"]:
		m.show_page(page)
		await get_tree().process_frame
		await get_tree().process_frame
		check_eq(m.get_page(), page)
		focus = get_viewport().gui_get_focus_owner()
		check(focus != null and m.is_ancestor_of(focus), "page %s has a focused control" % page)
	m.show_page(&"howto")
	var first: int = m.get_howto_index()
	m.flip_howto(1)
	check(m.get_howto_index() != first, "how-to pages flip")
	for i in 8:
		m.flip_howto(1)
		await get_tree().process_frame
	m.back()
	check_eq(m.get_page(), &"root")
	m.queue_free()
	await get_tree().process_frame


func test_config_from_options() -> void:
	var m := _menu()
	await get_tree().process_frame
	m.show_page(&"skirmish")
	m.set_option("map_size", &"large")
	m.set_option("difficulty", &"hard")
	m.set_option("start_resources", &"high")
	m.set_option("fog", false)
	m.set_option("opponents", 3)
	m.set_option("mode", &"siege")
	m.set_option("seed_mode", &"fixed")
	m.set_option("seed", 4242)
	var cfg: Dictionary = m.build_config()
	check_eq(cfg.map_size, &"large")
	check_eq(cfg.difficulty, &"hard")
	check_eq(cfg.start_resources, &"high")
	check_eq(cfg.fog, false)
	check_eq(cfg.mode, &"siege")
	check_eq(cfg.map_seed, 4242)
	check_eq(cfg.player_team, 0)
	check_eq(cfg.teams.size(), 4)
	check_eq(cfg.teams[0].is_ai, false)
	for i in range(1, 4):
		check_eq(cfg.teams[i].id, i)
		check_eq(cfg.teams[i].is_ai, true)
	for k in Game.default_config():
		check(cfg.has(k), "config keeps default key %s" % k)
	m.set_option("opponents", 9)
	check_eq(m.build_config().teams.size(), 4, "opponents clamped to 3")
	m.set_option("opponents", 1)
	check_eq(m.build_config().teams.size(), 2)
	m.reroll_seed()
	check_eq(m.get_option("seed_mode"), &"fixed")
	check_eq(m.build_config().map_seed, int(m.get_option("seed")))

	_got.clear()
	Events.start_match_requested.connect(_on_start)
	m.start_skirmish()
	Events.start_match_requested.disconnect(_on_start)
	check_eq(_got.size(), 1, "start_match_requested emitted once")
	if _got.size() == 1:
		check_eq(_got[0].teams.size(), 2)
		# The emitted config must be accepted by Game.begin_match.
		Game.begin_match(_got[0])
		check_eq(Game.teams.size(), 2)
		Game.clear_match()
	m.queue_free()
	await get_tree().process_frame
