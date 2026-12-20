extends "res://tests/test_case.gd"
## Adaptive music: state machine, bar-line transitions, note scheduling.

const MusicScript := preload("res://src/audio/music_director.gd")


func _fresh() -> Node:
	var m: Node = MusicScript.new()
	add_child(m)
	m.auto_advance = false
	m.setup(Audio)
	return m


func test_states_and_api() -> void:
	var was_auto: bool = Audio.music_auto
	Audio.music_auto = false
	for s in [&"menu", &"peace", &"tension", &"battle", &"victory", &"defeat"]:
		Audio.set_music_state(s)
		check_eq(Audio.get_music_state(), s, "state set")
	Audio.set_music_state(&"polka")
	check_eq(Audio.get_music_state(), &"defeat", "unknown states are ignored")
	Audio.set_music_state(&"menu")
	Audio.music_auto = was_auto


func test_transition_waits_for_bar_line() -> void:
	var m := _fresh()
	check_eq(m.get_playing_state(), &"menu")
	m.advance(0.2)
	m.set_state(&"battle")
	check_eq(m.get_state(), &"battle", "pending state reported")
	check_eq(m.get_playing_state(), &"menu", "still finishing the bar")
	for i in 200:
		m.advance(1.0 / 30.0)
		if m.get_playing_state() == &"battle":
			break
	check_eq(m.get_playing_state(), &"battle", "switched on the bar line")
	check(m.bars_played >= 1, "a bar completed first")
	m.set_state(&"victory", true)
	check_eq(m.get_playing_state(), &"victory", "immediate switch for stingers")
	m.queue_free()


func test_schedules_notes_for_20_seconds_in_every_state() -> void:
	for s in [&"menu", &"peace", &"tension", &"battle", &"victory", &"defeat"]:
		var m := _fresh()
		m.set_state(s, true)
		var n0: int = m.notes_scheduled
		for i in 600:
			m.advance(1.0 / 30.0)
		var notes: int = m.notes_scheduled - n0
		check(notes >= 8, "%s scheduled only %d notes in 20 s" % [s, notes])
		check(notes <= 900, "%s scheduled %d notes in 20 s (too dense)" % [s, notes])
		check(m.bars_played >= 3, "%s played %d bars" % [s, m.bars_played])
		m.queue_free()
	await get_tree().process_frame


func test_battle_is_denser_than_peace_and_music_varies() -> void:
	var counts := {}
	for s in [&"peace", &"battle"]:
		var m := _fresh()
		m.set_state(s, true)
		for i in 600:
			m.advance(1.0 / 30.0)
		counts[s] = m.notes_scheduled
		m.queue_free()
	check(counts[&"battle"] > counts[&"peace"] * 2, "battle (%d) drives harder than peace (%d)" % [counts[&"battle"], counts[&"peace"]])
	# consecutive phrases are not copies of each other
	var m2 := _fresh()
	m2.set_state(&"tension", true)
	var bars: Array = []
	var last_bar := -1
	for i in 2400:
		m2.advance(1.0 / 30.0)
		if m2.bars_played != last_bar:
			last_bar = m2.bars_played
			var sig := ""
			for e in m2._events:
				sig += "%s%d@%d " % [e[1], e[2], int(e[0] * 8.0)]
			bars.append(sig)
	var unique := {}
	for b in bars:
		unique[b] = true
	check(bars.size() >= 16, "enough bars sampled")
	check(unique.size() >= bars.size() / 2, "bars vary: %d unique of %d" % [unique.size(), bars.size()])
	m2.queue_free()


func test_notes_stay_in_instrument_range() -> void:
	var m := _fresh()
	for s in [&"menu", &"peace", &"tension", &"battle", &"victory", &"defeat"]:
		m.set_state(s, true)
		for i in 400:
			m.advance(1.0 / 30.0)
			for e in m._events:
				if e[1] == &"lute" or e[1] == &"harp" or e[1] == &"flute":
					check(int(e[2]) >= 36 and int(e[2]) <= 88, "%s note %d out of range in %s" % [e[1], e[2], s])
				check(float(e[3]) > 0.0 and float(e[3]) <= 1.0, "velocity range")
	m.queue_free()


func test_music_follows_match_flow() -> void:
	var was_auto: bool = Audio.music_auto
	Audio.music_auto = true
	check(not Game.in_match)
	await get_tree().create_timer(0.4).timeout
	await get_tree().process_frame
	check_eq(Audio.get_music_state(), &"menu", "menu music without a match")
	await start_match()
	Events.match_started.emit(Game.config)
	await simulate(1.0)
	check_eq(Audio.get_music_state(), &"peace", "peace at match start")
	Audio.add_combat_intensity(0.2)
	await simulate(0.6)
	check_eq(Audio.get_music_state(), &"tension", "tension when fighting starts")
	Audio.add_combat_intensity(0.7)
	await simulate(0.6)
	check_eq(Audio.get_music_state(), &"battle", "battle at high intensity")
	Events.match_ended.emit(Game.player_team, "test")
	check_eq(Audio.get_music_state(), &"victory", "victory for the player's team")
	Events.match_started.emit(Game.config)
	await simulate(0.6)
	Events.match_ended.emit(Game.player_team + 1, "test")
	check_eq(Audio.get_music_state(), &"defeat", "defeat otherwise")
	await simulate(0.6)
	check_eq(Audio.get_music_state(), &"defeat", "end state holds while the match is up")
	Audio.music_auto = was_auto
