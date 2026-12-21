extends Control
## End-of-match screen (Events.match_ended): Victory / Defeat banner with a
## heraldic flourish, per-house statistics (TeamState.stats + rules scores),
## match time, and Play again / Main menu.

const STAT_COLUMNS := [
	["kills", "Kills"], ["losses", "Losses"], ["squads_trained", "Mustered"], ["gathered", "Gathered"],
	["buildings_built", "Built"], ["buildings_lost", "Lost"], ["buildings_razed", "Razed"], ["holdings_taken", "Holdings"],
]

var player = null

var _open := false
var _winner := -1
var _reason := ""
var _victory := false
var _anim := 0.0
var _rows: Array = []        # [{team, name, values: Array[String], score: String, winner: bool}]
var _has_scores := false
var _time := 0.0
var _summary := ""
var _buttons: HBoxContainer
var _again: UIButton
var _menu: UIButton
var _footer: UIPromptBar


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func _ready() -> void:
	_buttons = HBoxContainer.new()
	_buttons.add_theme_constant_override(&"separation", 28)
	_buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(_buttons)
	_buttons.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_buttons.offset_top = -190
	_buttons.offset_bottom = -116
	_again = UIButton.new("Play again", &"stance_aggr")
	_again.custom_minimum_size = Vector2(360, 72)
	_again.pressed.connect(play_again)
	_buttons.add_child(_again)
	_menu = UIButton.new("Main menu", &"back")
	_menu.custom_minimum_size = Vector2(360, 72)
	_menu.pressed.connect(to_menu)
	_buttons.add_child(_menu)
	_footer = UIPromptBar.new(false)
	_footer.align_right = false
	add_child(_footer)
	_footer.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_footer.offset_top = -84
	_footer.offset_bottom = -28
	_footer.set_prompts([{action = &"ui_accept", label = "Select"}])
	Events.match_ended.connect(_on_match_ended)


func is_open() -> bool:
	return _open


func is_victory() -> bool:
	return _victory


func get_row_count() -> int:
	return _rows.size()


func _on_match_ended(winner_team: int, reason: String) -> void:
	show_result(winner_team, reason)


func show_result(winner_team: int, reason: String) -> void:
	_winner = winner_team
	_reason = reason
	_victory = winner_team == Game.player_team
	_time = Game.match_time
	_collect()
	_open = true
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_anim = 0.0
	if player != null and is_instance_valid(player) and player.has_method("set_input_enabled"):
		player.set_input_enabled(false)
	UIButton.focus_quietly(_again)
	UITheme.sfx(&"open")
	queue_redraw()


func _collect() -> void:
	_rows = []
	var scores: Dictionary = {}
	if Game.rules != null and is_instance_valid(Game.rules) and Game.rules.has_method("get_scores"):
		var sc = Game.rules.get_scores()
		if sc is Dictionary:
			scores = sc
	_has_scores = not scores.is_empty()
	# One line on how the player did against the optional goals.
	_summary = ""
	var director = Game.rules.get("director") if Game.rules != null and is_instance_valid(Game.rules) else null
	if director != null:
		_summary = "Holdings at the end: %d of %d    Edicts fulfilled: %d" % [director.count_owned(Game.player_team),
			director.get_points().size(), director.get_bounties_done(Game.player_team)]
	for t in Game.teams:
		var values: Array[String] = []
		for col in STAT_COLUMNS:
			values.append(UITheme.format_amount(float(t.stats.get(col[0], 0))))
		var score := ""
		var sd = scores.get(t.id, scores.get(str(t.id), null))
		if sd is Dictionary:
			score = UITheme.format_amount(float(sd.get("total", 0)))
		elif sd != null:
			score = UITheme.format_amount(float(sd))
		_rows.append({team = t.id, name = t.name, values = values, score = score, winner = t.id == _winner})


func play_again() -> void:
	var cfg: Dictionary = Game.config.duplicate(true) if not Game.config.is_empty() else Game.default_config()
	cfg["map_seed"] = randi()
	_open = false
	Events.start_match_requested.emit(cfg)


func to_menu() -> void:
	_open = false
	Events.quit_to_menu_requested.emit()


func _process(delta: float) -> void:
	if not _open:
		return
	if _anim < 1.0:
		_anim = minf(1.0, _anim + delta * 1.6)
		_buttons.modulate.a = clampf(_anim * 3.0 - 1.6, 0.0, 1.0)
	queue_redraw()


func _draw() -> void:
	if not _open and _anim <= 0.0:
		return
	var w := size.x
	var t := _anim
	var fade := clampf(t * 3.0, 0.0, 1.0)
	var accent := UITheme.GOLD_BRIGHT if _victory else UITheme.PARCHMENT_DIM
	draw_rect(Rect2(Vector2.ZERO, size), Color(UITheme.INK, 0.86 * fade))

	# Banner: a hanging pennon in the winner's (or the player's) colours, unrolling.
	var bw := 760.0
	var bh := 190.0 * clampf(t * 2.5, 0.0, 1.0)
	var bx := (w - bw) * 0.5
	var by := 70.0
	var team_col := UITheme.team_color(Game.player_team)
	var cloth := team_col.darkened(0.35) if _victory else Color("3a3632")
	if bh > 60.0:
		draw_colored_polygon(PackedVector2Array([Vector2(bx, by), Vector2(bx + bw, by), Vector2(bx + bw, by + bh),
			Vector2(bx + bw - 60, by + bh - 34), Vector2(bx + 60, by + bh - 34), Vector2(bx, by + bh)]), Color(cloth, fade))
		draw_rect(Rect2(bx, by + 10, bw, 4), Color(accent, 0.8 * fade))
		draw_rect(Rect2(bx - 18, by - 10, bw + 36, 12), Color(UITheme.GOLD_DIM if _victory else UITheme.IRON_LIGHT, fade))
		draw_circle(Vector2(bx - 18, by - 4), 10, Color(accent, fade))
		draw_circle(Vector2(bx + bw + 18, by - 4), 10, Color(accent, fade))
	var title_a := clampf(t * 3.0 - 0.6, 0.0, 1.0)
	var title := "VICTORY" if _victory else "DEFEAT"
	UITheme.text(self, Vector2(0, by + 22), title, 96, Color(accent, title_a), HORIZONTAL_ALIGNMENT_CENTER, w, true, 10)
	UIDraw.heraldry(self, Rect2(bx + 40, by + 34, 78, 96), Game.player_team, not _victory)
	UIDraw.heraldry(self, Rect2(bx + bw - 118, by + 34, 78, 96), _winner if _winner >= 0 else Game.player_team, false)

	var sub_a := clampf(t * 3.0 - 1.0, 0.0, 1.0)
	var sub := _reason
	if sub == "":
		sub = "The field is yours." if _victory else "Your banner has fallen."
	UITheme.text(self, Vector2(0, by + 214), sub, UITheme.FS_LARGE, Color(UITheme.PARCHMENT, sub_a), HORIZONTAL_ALIGNMENT_CENTER, w)
	var lasted := "Battle lasted %s" % UITheme.format_time(_time)
	if _summary != "":
		lasted += "    " + _summary
	UITheme.text(self, Vector2(0, by + 256), lasted, UITheme.FS_SMALL,
		Color(UITheme.PARCHMENT_DIM, sub_a), HORIZONTAL_ALIGNMENT_CENTER, w)
	UIDraw.filigree(self, Vector2(w * 0.5, by + 304), 620, Color(UITheme.GOLD, sub_a))

	# Statistics table.
	var ta := clampf(t * 3.0 - 1.3, 0.0, 1.0)
	if ta <= 0.0 or _rows.is_empty():
		return
	var cols := STAT_COLUMNS.size() + (1 if _has_scores else 0)
	var name_w := 380.0
	var col_w := 124.0
	var tw := name_w + cols * col_w
	var tx := (w - tw) * 0.5
	var ty := by + 336.0
	var row_h := 62.0
	UIDraw.panel(self, Rect2(tx - 24, ty - 16, tw + 48, 60 + _rows.size() * row_h + 16), &"panel", ta)
	UITheme.text(self, Vector2(tx + 70, ty), "House", UITheme.FS_SMALL, Color(UITheme.GOLD, ta), HORIZONTAL_ALIGNMENT_LEFT, -1, true)
	var headers: Array = []
	for c in STAT_COLUMNS:
		headers.append(c[1])
	if _has_scores:
		headers.append("Score")
	for i in headers.size():
		UITheme.text(self, Vector2(tx + name_w + i * col_w, ty), headers[i], UITheme.FS_SMALL, Color(UITheme.GOLD, ta),
			HORIZONTAL_ALIGNMENT_CENTER, col_w, true)
	draw_line(Vector2(tx, ty + 38), Vector2(tx + tw, ty + 38), Color(UITheme.GOLD_DIM, ta), 2.0)
	var y := ty + 48.0
	for row in _rows:
		var is_me: bool = row.team == Game.player_team
		if is_me:
			draw_rect(Rect2(tx - 10, y - 2, tw + 20, row_h - 6), Color(UITheme.GOLD, 0.10 * ta))
		UIDraw.heraldry(self, Rect2(tx + 8, y + 2, 40, 50), row.team)
		var nm: String = row.name + ("  (you)" if is_me else "")
		UITheme.text(self, Vector2(tx + 70, y + 10), UITheme.fit(nm, name_w - 120, UITheme.FS_BODY, is_me), UITheme.FS_BODY,
			Color(UITheme.team_color_light(row.team), ta), HORIZONTAL_ALIGNMENT_LEFT, -1, is_me)
		if row.winner:
			GameIcon.paint(self, &"crown", Rect2(tx + name_w - 44, y + 10, 32, 32), Color(UITheme.GOLD_BRIGHT, ta))
		var vals: Array = row.values.duplicate()
		if _has_scores:
			vals.append(row.score)
		for i in vals.size():
			UITheme.text(self, Vector2(tx + name_w + i * col_w, y + 10), vals[i], UITheme.FS_BODY, Color(UITheme.PARCHMENT, ta),
				HORIZONTAL_ALIGNMENT_CENTER, col_w, i == vals.size() - 1 and _has_scores)
		y += row_h
