extends Control
## HUD top bar: house heraldry, five resources (count-up ticks, gain/loss marks,
## shortage flash), match clock, population, idle workers (+ button glyph), FPS.

const HEIGHT := 68.0
const SLOT_W := 172.0

var player = null

var _shown: Dictionary = {}      # resource -> displayed (animated) value
var _target: Dictionary = {}     # resource -> last known real value
var _delta_t: Dictionary = {}    # resource -> seconds left of gain/loss highlight
var _delta_sign: Dictionary = {} # resource -> +1 / -1
var _flash: Dictionary = {}      # resource -> seconds left of shortage flash
var _pop := 0
var _pop_cap := 0
var _pop_flash := 0.0
var _idle := 0
var _poll := 0.0
var _show_fps := false
var _clock_text := ""


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for r in Defs.RESOURCES:
		_shown[r] = 0.0
		_target[r] = 0.0
		_delta_t[r] = 0.0
		_delta_sign[r] = 0
		_flash[r] = 0.0


func _ready() -> void:
	Events.resources_changed.connect(_on_resources_changed)
	Events.population_changed.connect(func(_t: int) -> void: _poll_state())
	Events.alert.connect(_on_alert)
	Events.settings_changed.connect(_read_settings)
	Events.input_device_changed.connect(func(_d: StringName) -> void: queue_redraw())
	_read_settings()
	_poll_state(true)


func _read_settings() -> void:
	_show_fps = bool(UITheme.setting("show_fps", false))
	queue_redraw()


## Displayed (animated) amount of a resource — settles on the real value.
func get_shown(kind: StringName) -> float:
	return _shown.get(kind, 0.0)


func get_idle_count() -> int:
	return _idle


func _on_resources_changed(team: int) -> void:
	if team == Game.player_team:
		_poll_state()


func _on_alert(kind: StringName, text: String, _pos: Vector3) -> void:
	if kind == &"not_enough":
		var lower := text.to_lower()
		var any := false
		for r in Defs.RESOURCES:
			if lower.contains(String(Defs.RESOURCE_NAMES[r]).to_lower()):
				_flash[r] = 1.2
				any = true
		if not any:
			for r in Defs.RESOURCES:
				_flash[r] = 1.2
	elif kind == &"pop_cap":
		_pop_flash = 1.2
	queue_redraw()


func _poll_state(snap: bool = false) -> void:
	var ts = Game.team(Game.player_team) if Game.in_match else null
	if ts == null:
		return
	for r in Defs.RESOURCES:
		var v: float = ts.get_res(r)
		if snap:
			_shown[r] = v
		elif absf(v - _target[r]) >= 1.0:
			_delta_sign[r] = 1 if v > _target[r] else -1
			_delta_t[r] = 0.9
		_target[r] = v
	_pop = ts.pop
	_pop_cap = ts.pop_cap
	if Game.economy != null and is_instance_valid(Game.economy) and Game.economy.has_method("get_idle_workers"):
		_idle = Game.economy.get_idle_workers(Game.player_team).size()
	queue_redraw()


func _process(delta: float) -> void:
	_poll += delta
	if _poll >= 0.2:
		_poll = 0.0
		_poll_state()
	var animating := _show_fps
	for r in Defs.RESOURCES:
		var diff: float = _target[r] - _shown[r]
		if absf(diff) > 0.5:
			_shown[r] += diff * minf(1.0, delta * 9.0) + signf(diff) * minf(absf(diff), delta * 20.0)
			if signf(_target[r] - _shown[r]) != signf(diff):
				_shown[r] = _target[r]
			animating = true
		else:
			_shown[r] = _target[r]
		if _delta_t[r] > 0.0:
			_delta_t[r] -= delta
			animating = true
		if _flash[r] > 0.0:
			_flash[r] -= delta
			animating = true
	if _pop_flash > 0.0:
		_pop_flash -= delta
		animating = true
	var clock := UITheme.format_time(Game.match_time)
	if clock != _clock_text:
		_clock_text = clock
		animating = true
	if animating:
		queue_redraw()


func _draw() -> void:
	var w := size.x
	var sb := UITheme.theme().get_stylebox(&"panel", &"BarPanel")
	sb.draw(get_canvas_item(), Rect2(0, 0, w, HEIGHT))
	var mid := (HEIGHT - 4) * 0.5
	var lh := UITheme.line_height(UITheme.FS_LARGE)
	var x := 18.0

	# House heraldry + name.
	UIDraw.heraldry(self, Rect2(x, 8, 42, 50), Game.player_team)
	x += 54
	var hname := UITheme.team_name(Game.player_team)
	UITheme.text(self, Vector2(x, mid - UITheme.line_height(UITheme.FS_SMALL) * 0.5), hname, UITheme.FS_SMALL,
		UITheme.team_color_light(Game.player_team), HORIZONTAL_ALIGNMENT_LEFT, -1, true)
	x += UITheme.text_size(hname, UITheme.FS_SMALL, true).x + 26
	draw_line(Vector2(x - 12, 14), Vector2(x - 12, HEIGHT - 18), Color(UITheme.GOLD_DIM, 0.7), 2.0)

	# Resources. Slots shrink (and step the type down) on narrow / high UI-scale layouts.
	var clock_w := UITheme.text_size("00:00", UITheme.FS_LARGE, true).x + 44
	var slot := clampf((w - x - 480.0 - clock_w) / maxf(1.0, float(Defs.RESOURCES.size())), 112.0, SLOT_W)
	var fs := UITheme.FS_LARGE if slot >= 150.0 else UITheme.FS_BODY
	var isz := 38.0 if slot >= 150.0 else 30.0
	var rlh := UITheme.line_height(fs)
	for r in Defs.RESOURCES:
		var flash: float = _flash[r]
		var col := UITheme.PARCHMENT
		if flash > 0.0:
			var k := 0.5 + 0.5 * sin(flash * 22.0)
			draw_rect(Rect2(x - 6, 6, slot - 8, HEIGHT - 18), Color(UITheme.warn(), 0.22 + 0.25 * k))
			draw_rect(Rect2(x - 6, 6, slot - 8, HEIGHT - 18), Color(UITheme.warn(), 0.9), false, 2.0)
			col = UITheme.warn().lightened(0.4)
		elif _delta_t[r] > 0.0:
			col = UITheme.PARCHMENT.lerp(UITheme.good() if _delta_sign[r] > 0 else UITheme.warn(), minf(1.0, _delta_t[r] * 2.0))
		GameIcon.paint(self, r, Rect2(x, mid - isz * 0.5, isz, isz), Defs.RESOURCE_COLORS[r].lightened(0.2))
		var amount := UITheme.format_amount(_shown[r])
		UITheme.text(self, Vector2(x + isz + 8, mid - rlh * 0.5), amount, fs, col, HORIZONTAL_ALIGNMENT_LEFT, -1, true, 3)
		if _delta_t[r] > 0.0 and flash <= 0.0:
			# Up / down tick mark: direction by shape, not colour alone.
			var tx := x + isz + 8 + UITheme.text_size(amount, fs, true).x + 12
			var s: float = _delta_sign[r]
			var a := minf(1.0, _delta_t[r] * 2.5)
			draw_colored_polygon(PackedVector2Array([Vector2(tx, mid - 7 * s), Vector2(tx + 7, mid + 5 * s),
				Vector2(tx - 7, mid + 5 * s)]), Color(col, a))
		x += slot

	# Clock (centre, or after the resources on narrow layouts).
	var cx := maxf(w * 0.5 - clock_w * 0.5, x + 10)
	GameIcon.paint(self, &"clock", Rect2(cx, mid - 15, 30, 30), UITheme.GOLD)
	UITheme.text(self, Vector2(cx + 40, mid - lh * 0.5), _clock_text, UITheme.FS_LARGE, UITheme.PARCHMENT,
		HORIZONTAL_ALIGNMENT_LEFT, -1, true, 3)

	# Right cluster (laid out right-to-left): FPS, idle workers, population.
	var rx := w - 20.0
	if _show_fps:
		var fps := "%d FPS" % int(Engine.get_frames_per_second())
		var fw := UITheme.text_size("000 FPS", UITheme.FS_SMALL).x
		UITheme.text(self, Vector2(rx - fw, mid - UITheme.line_height(UITheme.FS_SMALL) * 0.5), fps, UITheme.FS_SMALL,
			UITheme.PARCHMENT_DIM, HORIZONTAL_ALIGNMENT_RIGHT, fw)
		rx -= fw + 26

	var idle_col := UITheme.caution() if _idle > 0 else UITheme.PARCHMENT_DARK
	var g := UITheme.glyph(&"next_idle_worker")
	var gw := GlyphIcon.width_of(g, 38)
	if gw > 0.0:
		GlyphIcon.paint(self, g, Vector2(rx - gw * 0.5, mid), 38, false, false, 1.0 if _idle > 0 else 0.45)
		rx -= gw + 10
	var idle_text := "%d idle" % _idle
	var iw := UITheme.text_size(idle_text, UITheme.FS_BODY, true).x
	UITheme.text(self, Vector2(rx - iw, mid - UITheme.line_height(UITheme.FS_BODY) * 0.5), idle_text, UITheme.FS_BODY,
		idle_col, HORIZONTAL_ALIGNMENT_LEFT, -1, true, 3)
	rx -= iw + 8
	GameIcon.paint(self, &"hammer", Rect2(rx - 30, mid - 15, 30, 30), idle_col)
	if _idle > 0:
		var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.005)
		draw_circle(Vector2(rx - 32, mid - 14), 5.0, Color(UITheme.caution(), 0.5 + 0.5 * pulse))
	rx -= 30 + 30
	draw_line(Vector2(rx + 14, 14), Vector2(rx + 14, HEIGHT - 18), Color(UITheme.GOLD_DIM, 0.7), 2.0)

	var capped := _pop_cap > 0 and _pop >= _pop_cap
	var pop_col := UITheme.warn().lightened(0.25) if (capped or _pop_flash > 0.0) else UITheme.PARCHMENT
	var pop_text := "%d / %d" % [_pop, _pop_cap]
	var pw := UITheme.text_size(pop_text, UITheme.FS_LARGE, true).x
	if _pop_flash > 0.0:
		draw_rect(Rect2(rx - pw - 52, 6, pw + 60, HEIGHT - 18), Color(UITheme.warn(), 0.25 + 0.2 * sin(_pop_flash * 22.0)))
	UITheme.text(self, Vector2(rx - pw, mid - lh * 0.5), pop_text, UITheme.FS_LARGE, pop_col, HORIZONTAL_ALIGNMENT_LEFT, -1, true, 3)
	if capped:
		draw_line(Vector2(rx - pw, mid + lh * 0.5 - 2), Vector2(rx, mid + lh * 0.5 - 2), pop_col, 2.0)
	GameIcon.paint(self, &"pop", Rect2(rx - pw - 44, mid - 17, 34, 34), pop_col)
