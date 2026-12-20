extends Control
## Radial (wheel) menu drawn at screen centre. Pure presentation: the Input
## system owns the logic and drives it through
##   Events.radial_opened(radial_id, title, items)
##   Events.radial_highlighted(index)      (-1 = none)
##   Events.radial_closed(chosen_index)    (-1 = cancelled)
## items: [{id, name, desc, icon, cost: Dictionary, enabled: bool, reason: String}]
##
## Geometry (shared with Input): item 0 is centred at 12 o'clock, items proceed
## CLOCKWISE, each spanning TAU / count. Use angle_of(index, count) /
## index_at(direction, count) to stay in sync.

const R_IN := 178.0
const R_OUT := 318.0
const R_HI := 344.0

var player = null

var _items: Array = []
var _title := ""
var _id: StringName = &""
var _hi := -1
var _open := false
var _anim := 0.0          # 0 closed .. 1 open
var _hi_anim: Array[float] = []
var _chosen := -1
var _close_t := 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func _ready() -> void:
	Events.radial_opened.connect(_on_opened)
	Events.radial_highlighted.connect(_on_highlighted)
	Events.radial_closed.connect(_on_closed)
	Events.input_device_changed.connect(func(_d: StringName) -> void: queue_redraw())


## Centre angle (radians, screen space, 0 = +X, clockwise positive) of wedge `index`.
static func angle_of(index: int, count: int) -> float:
	return -PI * 0.5 + index * TAU / maxi(count, 1)


## Wedge index for a stick/mouse direction (screen space, +Y down).
static func index_at(dir: Vector2, count: int) -> int:
	if count <= 0 or dir.length_squared() < 0.0001:
		return -1
	var a := fposmod(dir.angle() + PI * 0.5 + PI / count, TAU)
	return int(a / (TAU / count)) % count


func is_open() -> bool:
	return _open


func get_item_count() -> int:
	return _items.size()


func get_highlighted() -> int:
	return _hi


func get_radial_id() -> StringName:
	return _id


func _on_opened(radial_id: StringName, title: String, items: Array) -> void:
	_id = radial_id
	_title = title
	_items = []
	for it in items:
		if it is Dictionary:
			_items.append(it)
	_hi = -1
	_chosen = -1
	_close_t = 0.0
	_hi_anim.resize(_items.size())
	_hi_anim.fill(0.0)
	_open = true
	visible = true
	UITheme.sfx(&"open")
	queue_redraw()


func _on_highlighted(index: int) -> void:
	var v := index if (index >= 0 and index < _items.size()) else -1
	if v != _hi and v >= 0 and _open:
		UITheme.sfx(&"move")
	_hi = v
	queue_redraw()


func _on_closed(chosen_index: int) -> void:
	if not _open:
		return
	_open = false
	_chosen = chosen_index if (chosen_index >= 0 and chosen_index < _items.size()) else -1
	_close_t = 0.0
	if _chosen >= 0:
		var ok := bool(_items[_chosen].get("enabled", true))
		UITheme.sfx(&"select" if ok else &"error")
	else:
		UITheme.sfx(&"back")
	queue_redraw()


func _process(delta: float) -> void:
	if not visible:
		return
	if _open:
		_anim = minf(1.0, _anim + delta * 9.0)
	else:
		_close_t += delta
		# Hold the chosen wedge flash for a beat, then collapse.
		if _chosen < 0 or _close_t > 0.12:
			_anim = maxf(0.0, _anim - delta * 11.0)
		if _anim <= 0.0:
			visible = false
			_items = []
			_hi = -1
			return
	for i in _hi_anim.size():
		var target := 1.0 if (i == _hi and _open) or (i == _chosen and not _open) else 0.0
		_hi_anim[i] = move_toward(_hi_anim[i], target, delta * 12.0)
	queue_redraw()


func _wedge(center: Vector2, a0: float, a1: float, r0: float, r1: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var steps := maxi(3, int(absf(a1 - a0) / 0.09))
	for i in steps + 1:
		var a := lerpf(a0, a1, i / float(steps))
		pts.append(center + Vector2(cos(a), sin(a)) * r1)
	for i in steps + 1:
		var a := lerpf(a1, a0, i / float(steps))
		pts.append(center + Vector2(cos(a), sin(a)) * r0)
	return pts


func _draw() -> void:
	var n := _items.size()
	if n == 0:
		return
	var ease_t := 1.0 - pow(1.0 - _anim, 3.0)
	var c := size * 0.5
	var k := 0.72 + 0.28 * ease_t
	var alpha := ease_t
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.38 * alpha))
	var team_state = Game.team(Game.player_team) if Game.in_match else null
	var span := TAU / n
	var gap := 0.022 if n > 1 else 0.0
	var icon_size := clampf(R_OUT * span * 0.42, 40.0, 78.0)

	# Backing ring shadow.
	draw_arc(c, (R_IN + R_OUT) * 0.5 * k, 0, TAU, 96, Color(0, 0, 0, 0.35 * alpha), (R_OUT - R_IN + 26) * k, true)

	for i in n:
		var it: Dictionary = _items[i]
		var h: float = _hi_anim[i] if i < _hi_anim.size() else 0.0
		var enabled := bool(it.get("enabled", true))
		var a := angle_of(i, n)
		var r1 := lerpf(R_OUT, R_HI, h) * k
		var r0 := lerpf(R_IN, R_IN - 6.0, h) * k
		var pts := _wedge(c, a - span * 0.5 + gap, a + span * 0.5 - gap, r0, r1)
		var fill := UITheme.OAK.lerp(UITheme.OAK_LIGHT.lightened(0.12), h)
		if not enabled:
			fill = UITheme.IRON.lerp(UITheme.IRON_LIGHT, h * 0.6)
		if i == _chosen and not _open:
			fill = fill.lerp(UITheme.GOLD, 0.55)
		draw_colored_polygon(pts, Color(fill, 0.96 * alpha))
		pts.append(pts[0])
		var edge := UITheme.GOLD_DIM.lerp(UITheme.GOLD_BRIGHT, h)
		if not enabled:
			edge = UITheme.PARCHMENT_DARK.lerp(UITheme.PARCHMENT_DIM, h)
		draw_polyline(pts, Color(edge, alpha), 2.0 + 2.0 * h, true)
		var dir := Vector2(cos(a), sin(a))
		var ic := c + dir * (r0 + r1) * 0.5
		var isz := icon_size * (1.0 + 0.16 * h) * k
		var icol := UITheme.PARCHMENT.lerp(UITheme.GOLD_BRIGHT, h) if enabled else UITheme.PARCHMENT_DARK
		GameIcon.paint(self, StringName(it.get("icon", &"")), Rect2(ic - Vector2(isz, isz) * 0.5, Vector2(isz, isz)), Color(icol, alpha))
		if not enabled:
			# Lock badge: disabled is never signalled by colour alone.
			var bc := ic + Vector2(isz, isz) * 0.36
			draw_circle(bc, isz * 0.24, Color(UITheme.INK, 0.9 * alpha))
			GameIcon.paint(self, &"lock", Rect2(bc - Vector2(isz, isz) * 0.16, Vector2(isz, isz) * 0.32), Color(UITheme.warn(), alpha))
		elif team_state != null and it.get("cost", {}) is Dictionary and not it.get("cost", {}).is_empty() \
				and not team_state.can_afford(it.cost):
			var bc2 := ic + Vector2(isz, isz) * 0.36
			draw_circle(bc2, isz * 0.22, Color(UITheme.INK, 0.9 * alpha))
			GameIcon.paint(self, &"coin", Rect2(bc2 - Vector2(isz, isz) * 0.15, Vector2(isz, isz) * 0.3), Color(UITheme.warn(), alpha))
		# Name outside the ring.
		var name_s := String(it.get("name", ""))
		if name_s != "" and ease_t > 0.6:
			var fs := UITheme.FS_SMALL if n <= 8 else UITheme.FS_TINY
			var tw := UITheme.text_size(name_s, fs, h > 0.5).x
			var lp := c + dir * (r1 + 20.0)
			var lx := lp.x - tw * (0.5 - 0.5 * clampf(dir.x * 1.6, -1.0, 1.0))
			var ly := lp.y - UITheme.line_height(fs) * (0.5 - 0.5 * clampf(dir.y * 1.3, -1.0, 1.0))
			var ncol := UITheme.GOLD_BRIGHT if h > 0.5 else (UITheme.PARCHMENT if enabled else UITheme.PARCHMENT_DIM)
			UITheme.text(self, Vector2(lx, ly), name_s, fs, Color(ncol, alpha), HORIZONTAL_ALIGNMENT_LEFT, -1, h > 0.5, 5)

	# Centre hub.
	var hub_r := (R_IN - 14.0) * k
	draw_circle(c, hub_r, Color(UITheme.OAK_DARK, 0.97 * alpha), true, -1.0, true)
	draw_arc(c, hub_r, 0, TAU, 72, Color(UITheme.GOLD_DIM, alpha), 2.0, true)
	draw_arc(c, hub_r - 7.0, 0, TAU, 72, Color(UITheme.GOLD_DIM, 0.4 * alpha), 1.0, true)
	if ease_t < 0.6:
		return
	var tw_max := hub_r * 1.56
	var focus := _hi if _open else _chosen
	if focus < 0 or focus >= n:
		UITheme.text(self, Vector2(c.x - tw_max * 0.5, c.y - 44), UITheme.fit(_title, tw_max, UITheme.FS_LARGE, true), UITheme.FS_LARGE,
			Color(UITheme.GOLD, alpha), HORIZONTAL_ALIGNMENT_CENTER, tw_max, true)
		UIDraw.filigree(self, c + Vector2(0, 6), tw_max * 0.8, Color(UITheme.GOLD_DIM, alpha))
		var hint_w := 0.0
		var g := &"lstick" if UITheme.is_gamepad() else &"mouse_left"
		hint_w = GlyphIcon.width_of(g, 34) + 8 + UITheme.text_size("Choose", UITheme.FS_SMALL).x
		GlyphIcon.paint(self, g, Vector2(c.x - hint_w * 0.5 + GlyphIcon.width_of(g, 34) * 0.5, c.y + 42), 34, false, false, alpha)
		UITheme.text(self, Vector2(c.x - hint_w * 0.5 + GlyphIcon.width_of(g, 34) + 8, c.y + 42 - UITheme.line_height(UITheme.FS_SMALL) * 0.5),
			"Choose", UITheme.FS_SMALL, Color(UITheme.PARCHMENT_DIM, alpha))
		return
	var it: Dictionary = _items[focus]
	var enabled := bool(it.get("enabled", true))
	var cost: Dictionary = it.get("cost", {}) if it.get("cost", {}) is Dictionary else {}
	var reason := String(it.get("reason", ""))
	var desc_lines := UIDraw.wrap_text(String(it.get("desc", "")), tw_max * 0.96, UITheme.FS_TINY)
	var max_desc := 4 if (cost.is_empty() and (enabled or reason == "")) else 3
	var n_desc := mini(desc_lines.size(), max_desc)
	var lh := UITheme.line_height(UITheme.FS_TINY) + 2.0
	var total_h := 40.0 + 12.0 + n_desc * lh
	if not cost.is_empty():
		total_h += 36.0
	if reason != "" and not enabled:
		total_h += 30.0
	var y := c.y - total_h * 0.5
	UITheme.text(self, Vector2(c.x - tw_max * 0.5, y), UITheme.fit(String(it.get("name", "")), tw_max, UITheme.FS_LARGE, true),
		UITheme.FS_LARGE, Color(UITheme.GOLD_BRIGHT if enabled else UITheme.PARCHMENT_DIM, alpha), HORIZONTAL_ALIGNMENT_CENTER, tw_max, true)
	y += 42.0
	draw_line(Vector2(c.x - tw_max * 0.3, y), Vector2(c.x + tw_max * 0.3, y), Color(UITheme.GOLD_DIM, alpha), 2.0)
	y += 10.0
	for i in n_desc:
		var line: String = desc_lines[i]
		if i == n_desc - 1 and desc_lines.size() > n_desc:
			line = UITheme.fit(line + " …", tw_max * 0.96, UITheme.FS_TINY)
		UITheme.text(self, Vector2(c.x - tw_max * 0.5, y), line, UITheme.FS_TINY, Color(UITheme.PARCHMENT, alpha),
			HORIZONTAL_ALIGNMENT_CENTER, tw_max)
		y += lh
	if not cost.is_empty():
		y += 8.0
		UIDraw.cost(self, Vector2(c.x - tw_max * 0.5, y), cost, team_state, UITheme.FS_SMALL, tw_max)
		y += 28.0
	if reason != "" and not enabled:
		y += 4.0
		var rs := UITheme.fit(reason, tw_max - 34, UITheme.FS_TINY, true)
		var rw := UITheme.text_size(rs, UITheme.FS_TINY, true).x + 28
		GameIcon.paint(self, &"lock", Rect2(c.x - rw * 0.5, y + 1, 20, 20), Color(UITheme.warn(), alpha))
		UITheme.text(self, Vector2(c.x - rw * 0.5 + 28, y), rs, UITheme.FS_TINY, Color(UITheme.warn().lightened(0.2), alpha),
			HORIZONTAL_ALIGNMENT_LEFT, -1, true)
