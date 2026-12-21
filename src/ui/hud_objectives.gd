extends Control
## Objectives tracker (top-left, under the top bar). Reads the MatchDirector
## through Game.rules.director and redraws a few times a second:
##   * the match objective (Game.rules.get_objective_text())
##   * holdings: one flag pip per control point in its owner's colour, income per
##     minute, and the domination countdown when a house holds enough of them
##   * the current edict (optional bounty): what to do, progress, reward, time left
##   * the running match event with its hourglass, or the time to the next one
## Hidden when the mode has no director and no objective text. Display only: it
## needs no input, so it works the same on pad and keyboard.

const WIDTH := 470.0
const PAD := 14.0

var player = null

var _poll := 0.0
var _objective := ""
var _points: Array = []          # [{team, banner, progress, kind}]
var _dom: Dictionary = {}
var _bounty: Dictionary = {}
var _event: Dictionary = {}
var _next_event := -1.0
var _income := ""
var _height := 0.0
var _flash := 0.0                # seconds of highlight after an edict changes


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	Events.bounty_started.connect(func(_t: int, _b: Dictionary) -> void: _flash = 1.5)
	Events.bounty_completed.connect(func(_t: int, _b: Dictionary) -> void: _flash = 1.5)
	Events.control_point_captured.connect(func(_p, _o: int, _n: int) -> void: _poll = 1.0)
	_refresh()


## Height the panel currently draws (0 when hidden); widgets below can stack on it.
func get_panel_height() -> float:
	return _height


func get_line_count() -> int:
	return (1 if _objective != "" else 0) + (1 if not _points.is_empty() else 0) + (1 if not _bounty.is_empty() else 0) \
			+ (1 if not _event.is_empty() else 0)


func get_bounty_title() -> String:
	return _bounty.get("title", "")


func _director():
	if not Game.in_match or Game.rules == null or not is_instance_valid(Game.rules):
		return null
	return Game.rules.get("director")


func _refresh() -> void:
	_objective = ""
	_points = []
	_dom = {}
	_bounty = {}
	_event = {}
	_next_event = -1.0
	_income = ""
	if Game.in_match and Game.rules != null and is_instance_valid(Game.rules) and Game.rules.has_method("get_objective_text"):
		_objective = Game.rules.get_objective_text()
	var d = _director()
	if d != null:
		for p in d.get_points():
			_points.append({team = p.team, banner = p.get_banner_team(), progress = p.progress, kind = p.kind,
				contested = p.contested})
		_dom = d.get_domination()
		_bounty = d.get_bounty(Game.player_team)
		_event = d.get_event()
		_next_event = d.get_next_event_in()
		var parts: PackedStringArray = []
		var rate: Dictionary = d.get_income_rate(Game.player_team)
		for r in Defs.RESOURCES:
			if float(rate.get(r, 0.0)) > 0.0:
				parts.append("+%d %s" % [int(round(float(rate[r]) * 60.0)), String(Defs.RESOURCE_NAMES[r]).to_lower()])
		_income = (" ".join(parts) + " /min") if not parts.is_empty() else ""
	queue_redraw()


func _process(delta: float) -> void:
	_poll += delta
	if _flash > 0.0:
		_flash -= delta
		queue_redraw()
	if _poll >= 0.25:
		_poll = 0.0
		_refresh()


func _draw() -> void:
	_height = 0.0
	if _objective == "" and _points.is_empty():
		return
	var lh_s := UITheme.line_height(UITheme.FS_SMALL)
	var lh_t := UITheme.line_height(UITheme.FS_TINY)
	var inner := WIDTH - PAD * 2.0
	# Measure first so the panel fits what it shows.
	var obj_lines := UIDraw.wrap_text(_objective, inner - 34.0, UITheme.FS_TINY) if _objective != "" else PackedStringArray()
	var h := PAD
	h += maxf(26.0, obj_lines.size() * lh_t) + 8.0 if not obj_lines.is_empty() else 0.0
	if not _points.is_empty():
		h += 36.0 + (lh_t + 2.0 if _income != "" or int(_dom.get("team", -1)) >= 0 else 0.0) + 8.0
	if not _bounty.is_empty():
		h += lh_s + lh_t + 30.0 + 10.0
	if not _event.is_empty() or _next_event >= 0.0:
		h += lh_t + 6.0
	h += PAD - 6.0
	_height = h
	UIDraw.panel(self, Rect2(0, 0, WIDTH, h), &"panel")
	var x := PAD
	var y := PAD

	if not obj_lines.is_empty():
		GameIcon.paint(self, &"crown", Rect2(x, y - 2, 26, 26), UITheme.GOLD)
		for i in obj_lines.size():
			UITheme.text(self, Vector2(x + 34, y + i * lh_t), obj_lines[i], UITheme.FS_TINY, UITheme.PARCHMENT)
		y += maxf(26.0, obj_lines.size() * lh_t) + 8.0

	if not _points.is_empty():
		draw_line(Vector2(x, y - 4), Vector2(WIDTH - PAD, y - 4), Color(UITheme.GOLD_DIM, 0.5), 1.0)
		var mine := 0
		var px := x + 4.0
		for p in _points:
			_flag_pip(Vector2(px, y + 4), p)
			px += 34.0
			if int(p.team) == Game.player_team:
				mine += 1
		var count := "%d / %d held" % [mine, _points.size()]
		UITheme.text(self, Vector2(px + 6, y + 16 - lh_s * 0.5), count, UITheme.FS_SMALL, UITheme.PARCHMENT,
			HORIZONTAL_ALIGNMENT_LEFT, -1, true)
		y += 36.0
		var dom_team: int = int(_dom.get("team", -1))
		if dom_team >= 0:
			var ours := dom_team == Game.player_team
			var col := UITheme.good() if ours else UITheme.warn()
			var msg := ("You win in %s" if ours else UITheme.team_name(dom_team) + " wins in %s") % UITheme.format_time(float(_dom.left))
			var pulse := 0.75 + 0.25 * sin(Time.get_ticks_msec() * 0.008)
			GameIcon.paint(self, &"warning" if not ours else &"crown", Rect2(x, y - 1, 20, 20), Color(col, pulse))
			UITheme.text(self, Vector2(x + 28, y), UITheme.fit(msg, inner - 28, UITheme.FS_TINY, true), UITheme.FS_TINY, col,
				HORIZONTAL_ALIGNMENT_LEFT, -1, true)
			y += lh_t + 2.0
		elif _income != "":
			UITheme.text(self, Vector2(x + 4, y), UITheme.fit("Holdings pay " + _income, inner, UITheme.FS_TINY), UITheme.FS_TINY,
				UITheme.PARCHMENT_DIM)
			y += lh_t + 2.0
		y += 8.0

	if not _bounty.is_empty():
		draw_line(Vector2(x, y - 4), Vector2(WIDTH - PAD, y - 4), Color(UITheme.GOLD_DIM, 0.5), 1.0)
		if _flash > 0.0:
			draw_rect(Rect2(4, y - 2, WIDTH - 8, lh_s + lh_t + 30.0 + 6.0), Color(UITheme.GOLD, 0.22 * minf(1.0, _flash)))
		GameIcon.paint(self, &"star", Rect2(x, y, 24, 24), UITheme.GOLD_BRIGHT)
		var left: float = float(_bounty.get("time_left", -1.0))
		var clock := UITheme.format_time(left) if left >= 0.0 else ""
		var cw := UITheme.text_size(clock, UITheme.FS_TINY).x
		UITheme.text(self, Vector2(x + 32, y - 2), UITheme.fit("Edict: " + String(_bounty.get("title", "")), inner - 40 - cw,
			UITheme.FS_SMALL, true), UITheme.FS_SMALL, UITheme.GOLD_BRIGHT, HORIZONTAL_ALIGNMENT_LEFT, -1, true)
		if clock != "":
			UITheme.text(self, Vector2(WIDTH - PAD - cw, y + 1), clock, UITheme.FS_TINY,
				UITheme.warn() if left < 30.0 else UITheme.PARCHMENT_DIM)
		y += lh_s
		UITheme.text(self, Vector2(x + 32, y), UITheme.fit(String(_bounty.get("desc", "")), inner - 32, UITheme.FS_TINY),
			UITheme.FS_TINY, UITheme.PARCHMENT)
		y += lh_t + 4.0
		var goal: float = maxf(1.0, float(_bounty.get("goal", 1)))
		var prog: float = clampf(float(_bounty.get("progress", 0.0)), 0.0, goal)
		var bar_w := 150.0
		UIDraw.bar(self, Rect2(x + 32, y + 4, bar_w, 14), prog / goal, UITheme.GOLD, int(goal) if goal <= 6.0 else 0)
		var ptxt := "%d / %d" % [int(prog), int(goal)] if _bounty.get("type") != &"hold" else "%d s" % int(goal - prog)
		UITheme.text(self, Vector2(x + 32 + bar_w + 8, y + 11 - lh_t * 0.5), ptxt, UITheme.FS_TINY, UITheme.PARCHMENT_DIM)
		var reward: Dictionary = _bounty.get("reward", {})
		var rw := UIDraw.cost_width(reward, UITheme.FS_TINY)
		UIDraw.cost(self, Vector2(WIDTH - PAD - rw, y), reward, null, UITheme.FS_TINY)
		y += 26.0 + 10.0

	if not _event.is_empty():
		GameIcon.paint(self, &"clock", Rect2(x, y - 1, 20, 20), UITheme.INFO)
		var tl := UITheme.format_time(float(_event.get("time_left", 0.0)))
		var tw := UITheme.text_size(tl, UITheme.FS_TINY).x
		UITheme.text(self, Vector2(x + 28, y), UITheme.fit("%s: %s" % [_event.get("title", ""), _event.get("text", "")],
			inner - 36 - tw, UITheme.FS_TINY), UITheme.FS_TINY, UITheme.INFO)
		UITheme.text(self, Vector2(WIDTH - PAD - tw, y), tl, UITheme.FS_TINY, UITheme.PARCHMENT_DIM)
	elif _next_event >= 0.0:
		GameIcon.paint(self, &"clock", Rect2(x, y - 1, 20, 20), UITheme.PARCHMENT_DARK)
		UITheme.text(self, Vector2(x + 28, y), "Riders bring news in %s" % UITheme.format_time(_next_event), UITheme.FS_TINY,
			UITheme.PARCHMENT_DARK)


## Small pennon: filled in the owner's colour, hollow when neutral, half-raised while
## being captured (shape as well as colour), with a tick mark when it is ours.
func _flag_pip(pos: Vector2, p: Dictionary) -> void:
	var team: int = int(p.team)
	var banner: int = int(p.banner)
	var col := UITheme.team_color_light(banner) if banner >= 0 else UITheme.PARCHMENT_DARK
	draw_line(pos + Vector2(2, 0), pos + Vector2(2, 26), UITheme.PARCHMENT_DIM, 2.0)
	var top := lerpf(12.0, 0.0, clampf(float(p.progress), 0.0, 1.0)) if banner >= 0 else 0.0
	var pts := PackedVector2Array([pos + Vector2(3, top), pos + Vector2(24, top + 6), pos + Vector2(3, top + 13)])
	if team >= 0 or banner >= 0:
		draw_colored_polygon(pts, Color(col, 1.0 if team >= 0 else 0.6))
	pts.append(pts[0])
	draw_polyline(pts, Color(0, 0, 0, 0.8) if team >= 0 else UITheme.PARCHMENT_DIM, 1.5, true)
	if team == Game.player_team:
		draw_circle(pos + Vector2(2, 29), 3.0, UITheme.GOLD_BRIGHT)
	if bool(p.get("contested", false)):
		draw_arc(pos + Vector2(12, 8), 15.0, 0, TAU, 16, UITheme.caution(), 1.5, true)
