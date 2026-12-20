class_name GameIcon
extends Control
## Procedural vector-style pictograms for every icon id used by the data tables
## (units, buildings, techs, formations, stances) plus resources and misc UI
## marks. Use as a Control, or call GameIcon.paint() from any _draw().
## Unknown ids fall back to a ring with the id's first letter.

const IDS: Array[StringName] = [
	&"hammer", &"spear", &"sword", &"bow", &"crossbow", &"horse", &"lance", &"crown", &"ram", &"catapult",
	&"cart", &"shield", &"fire", &"banner", &"star", &"keep", &"house", &"wheat", &"axe", &"pick", &"coin",
	&"anvil", &"cross", &"tower", &"palisade", &"gate", &"wall",
	&"form_line", &"form_column", &"form_wedge", &"form_wall", &"form_loose",
	&"stance_aggr", &"stance_def", &"stance_hold", &"stance_skirm",
	&"food", &"wood", &"stone", &"iron", &"gold",
	&"pop", &"morale", &"supply", &"ammo", &"stop", &"hold", &"demolish", &"back",
	&"warning", &"clock", &"check", &"lock", &"info", &"eye", &"flag", &"skull",
]

const CUT := Color(0, 0, 0, 0.5)

var icon: StringName = &"":
	set(v):
		icon = v
		queue_redraw()
var color: Color = Color("f1e6cb"):
	set(v):
		color = v
		queue_redraw()
## Optional disc drawn behind the pictogram (team roundels). Alpha 0 = none.
var backing: Color = Color(0, 0, 0, 0):
	set(v):
		backing = v
		queue_redraw()

static var _ci: CanvasItem
static var _o: Vector2
static var _s: float
static var _c: Color


func _init(p_icon: StringName = &"", p_size: float = 40.0, p_color: Color = Color("f1e6cb")) -> void:
	icon = p_icon
	color = p_color
	custom_minimum_size = Vector2(p_size, p_size)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	if backing.a > 0.0:
		roundel(self, icon, r.get_center(), minf(size.x, size.y) * 0.5, backing, color)
	else:
		paint(self, icon, r, color)


## Disc in `bg` with a darker rim and the pictogram inside (unit / owner badges).
static func roundel(ci: CanvasItem, id: StringName, center: Vector2, radius: float, bg: Color,
		fg: Color = Color("f1e6cb")) -> void:
	ci.draw_circle(center, radius, bg.darkened(0.55), true, -1.0, true)
	ci.draw_circle(center, radius - maxf(1.5, radius * 0.09), bg, true, -1.0, true)
	var ir := radius * 0.68
	paint(ci, id, Rect2(center - Vector2(ir, ir), Vector2(ir, ir) * 2.0), fg)


## Draws icon `id` fitted (square, centred) into `rect`.
static func paint(ci: CanvasItem, id: StringName, rect: Rect2, col: Color = Color("f1e6cb")) -> void:
	var side := minf(rect.size.x, rect.size.y)
	if side < 2.0:
		return
	_ci = ci
	_s = side
	_o = rect.position + (rect.size - Vector2(side, side)) * 0.5
	_c = col
	match id:
		&"hammer":
			_ln(.30, .90, .57, .40, .10)
			_ln(.36, .19, .82, .43, .24)
		&"spear":
			_ln(.16, .90, .70, .30, .07)
			_poly([.92, .06, .78, .38, .62, .22])
		&"sword":
			_ln(.30, .70, .82, .18, .10)
			_poly([.92, .08, .86, .22, .78, .14])
			_ln(.20, .54, .46, .80, .08)
			_ln(.30, .70, .17, .83, .07)
			_dot(.14, .86, .065)
		&"bow":
			_arc(.28, .5, .44, -68, 68, .08)
			_ln(.445, .09, .445, .91, .03)
			_ln(.20, .5, .84, .5, .05)
			_poly([.96, .5, .80, .41, .80, .59])
		&"crossbow":
			_ln(.5, .20, .5, .94, .10)
			_arc(.5, .64, .42, -148, -32, .08)
			_ln(.145, .415, .855, .415, .03)
			_poly([.5, .04, .42, .20, .58, .20])
			_ln(.38, .80, .62, .80, .06)
		&"horse":
			_poly([.32, .90, .80, .90, .78, .60, .70, .34, .62, .16, .56, .06, .51, .18, .40, .24, .20, .46,
				.15, .58, .24, .65, .34, .58, .46, .52, .40, .68, .32, .80])
			_dotc(.44, .32, .03, CUT)
		&"lance":
			_ln(.12, .92, .82, .16, .06)
			_poly([.92, .05, .86, .20, .78, .12])
			_dot(.27, .76, .09)
			_poly([.74, .25, .62, .38, .86, .48])
		&"crown":
			_poly([.12, .80, .12, .32, .31, .54, .50, .24, .69, .54, .88, .32, .88, .80])
			_dot(.12, .26, .055)
			_dot(.50, .17, .055)
			_dot(.88, .26, .055)
			_lnc(.12, .68, .88, .68, .035, CUT)
		&"ram":
			_ln(.10, .46, .5, .20, .06)
			_ln(.5, .20, .90, .46, .06)
			_ln(.08, .60, .80, .60, .15)
			_dot(.84, .60, .115)
			_ln(.20, .44, .20, .80, .04)
			_ln(.74, .44, .74, .50, .04)
			_ring(.28, .85, .08, .05)
			_ring(.68, .85, .08, .05)
		&"catapult":
			_ln(.08, .78, .92, .78, .08)
			_dot(.22, .84, .10)
			_dot(.78, .84, .10)
			_ln(.58, .78, .58, .44, .07)
			_ln(.34, .78, .58, .48, .05)
			_ln(.18, .24, .74, .60, .07)
			_dot(.17, .22, .10)
		&"cart":
			_poly([.08, .34, .74, .34, .68, .64, .14, .64])
			_ln(.72, .56, .96, .46, .05)
			_ring(.40, .74, .15, .06)
			_dot(.40, .74, .045)
		&"shield":
			_poly([.18, .12, .82, .12, .82, .50, .74, .70, .50, .92, .26, .70, .18, .50])
		&"fire":
			_poly([.50, .05, .66, .30, .62, .43, .74, .36, .83, .60, .72, .84, .50, .95, .28, .84, .17, .60,
				.30, .36, .40, .48, .38, .26])
			_polyc([.50, .52, .61, .70, .50, .88, .39, .70], CUT)
		&"banner":
			_ln(.22, .06, .22, .95, .06)
			_poly([.25, .12, .86, .12, .72, .31, .86, .50, .25, .50])
		&"star":
			var pts: Array = []
			for i in 10:
				var a := -PI * 0.5 + i * PI / 5.0
				var r := .46 if i % 2 == 0 else .19
				pts.append(.5 + cos(a) * r)
				pts.append(.54 + sin(a) * r)
			_poly(pts)
		&"keep":
			_box(.16, .40, .68, .52)
			_box(.16, .26, .15, .16)
			_box(.425, .26, .15, .16)
			_box(.69, .26, .15, .16)
			_polyc([.41, .92, .41, .70, .50, .60, .59, .70, .59, .92], CUT)
			_ln(.5, .26, .5, .05, .035)
			_poly([.5, .05, .72, .105, .5, .16])
		&"house":
			_poly([.06, .50, .50, .12, .94, .50])
			_box(.20, .48, .60, .42)
			_boxc(.43, .62, .14, .28, CUT)
		&"wheat":
			_ln(.5, .96, .5, .30, .05)
			for i in 4:
				var y := .26 + .14 * i
				_ln(.5, y + .13, .31, y - .03, .075)
				_ln(.5, y + .13, .69, y - .03, .075)
			_ln(.5, .30, .5, .06, .085)
		&"axe":
			_ln(.28, .94, .62, .12, .08)
			_poly([.60, .14, .84, .08, .95, .36, .78, .54, .52, .42])
		&"pick":
			_ln(.24, .94, .62, .22, .08)
			_arc(.36, .66, .52, -92, -2, .10)
		&"coin":
			_ring(.5, .5, .38, .08)
			_ln(.5, .30, .5, .70, .07)
			_ln(.36, .5, .64, .5, .07)
		&"anvil":
			_poly([.08, .26, .86, .26, .86, .40, .62, .48, .60, .64, .78, .74, .78, .88, .22, .88, .22, .74,
				.40, .64, .40, .46, .22, .44])
		&"cross":
			_box(.42, .06, .16, .88)
			_box(.20, .27, .60, .16)
		&"tower":
			_box(.32, .34, .36, .60)
			_box(.22, .22, .56, .14)
			_box(.22, .09, .13, .14)
			_box(.435, .09, .13, .14)
			_box(.65, .09, .13, .14)
			_boxc(.465, .48, .07, .20, CUT)
		&"palisade":
			for i in 4:
				var x := .10 + .21 * i
				_poly([x, .92, x, .30, x + .085, .10, x + .17, .30, x + .17, .92])
			_lnc(.10, .64, .90, .64, .04, CUT)
		&"gate":
			_box(.08, .10, .84, .16)
			_box(.08, .26, .16, .66)
			_box(.76, .26, .16, .66)
			for x in [.37, .50, .63]:
				_ln(x, .30, x, .86, .035)
				_poly([x - .04, .84, x + .04, .84, x, .93])
			_ln(.24, .46, .76, .46, .035)
			_ln(.24, .66, .76, .66, .035)
		&"wall":
			_box(.06, .38, .88, .52)
			for i in 4:
				_box(.06 + .24 * i, .22, .16, .17)
			_lnc(.06, .64, .94, .64, .03, CUT)
			for x in [.34, .66]:
				_lnc(x, .38, x, .64, .03, CUT)
			for x in [.20, .50, .80]:
				_lnc(x, .64, x, .90, .03, CUT)
		&"form_line":
			_poly([.5, .06, .40, .20, .60, .20])
			for r in 2:
				for i in 5:
					_dot(.14 + .18 * i, .44 + .24 * r, .07)
		&"form_column":
			_poly([.5, .04, .40, .17, .60, .17])
			for r in 4:
				for i in 2:
					_dot(.40 + .20 * i, .30 + .19 * r, .07)
		&"form_wedge":
			for r in 4:
				for i in r + 1:
					_dot(.5 + (i - r * .5) * .21, .16 + .22 * r, .075)
		&"form_wall":
			_ln(.08, .26, .92, .26, .10)
			for r in 2:
				for i in 6:
					_dot(.14 + .145 * i, .50 + .20 * r, .062)
		&"form_loose":
			for p in [[.20, .26], [.56, .18], [.84, .36], [.36, .52], [.68, .60], [.16, .76], [.50, .86], [.86, .80]]:
				_dot(p[0], p[1], .07)
		&"stance_aggr":
			_ln(.20, .84, .84, .16, .08)
			_ln(.80, .84, .16, .16, .08)
			_ln(.22, .60, .42, .80, .07)
			_ln(.78, .60, .58, .80, .07)
		&"stance_def":
			_pl([.18, .12, .82, .12, .82, .50, .74, .70, .50, .92, .26, .70, .18, .50, .18, .12], .075)
			_pl([.34, .36, .5, .54, .66, .36], .075)
		&"stance_hold", &"hold":
			_poly([.24, .08, .76, .08, .76, .44, .70, .60, .50, .80, .30, .60, .24, .44])
			_ln(.06, .90, .94, .90, .09)
			_ln(.10, .62, .10, .90, .07)
			_ln(.90, .62, .90, .90, .07)
		&"stance_skirm":
			_arc(.5, .58, .30, -205, 5, .08)
			_poly([.80, .82, .66, .58, .94, .58])
			_dot(.5, .58, .08)
		&"food":
			_dot(.40, .62, .25)
			_dot(.60, .62, .25)
			_ln(.5, .40, .56, .12, .055)
			_poly([.56, .24, .80, .10, .76, .30])
		&"wood":
			for p in [[.28, .70], [.72, .70], [.50, .34]]:
				_dot(p[0], p[1], .21)
				_ringc(p[0], p[1], .11, .035, CUT)
				_dotc(p[0], p[1], .03, CUT)
		&"stone":
			_poly([.10, .82, .20, .46, .44, .20, .74, .26, .90, .56, .82, .84])
			_plc([.44, .20, .52, .52, .20, .46], .03, CUT)
			_plc([.52, .52, .82, .84], .03, CUT)
		&"iron":
			_poly([.06, .88, .18, .60, .58, .60, .70, .88])
			_poly([.36, .54, .48, .26, .84, .26, .96, .54])
			_lnc(.24, .68, .54, .68, .03, CUT)
			_lnc(.54, .34, .80, .34, .03, CUT)
		&"gold":
			_dot(.5, .5, .40)
			_ringc(.5, .5, .27, .04, CUT)
			_lnc(.5, .36, .5, .64, .05, CUT)
		&"pop":
			_dot(.5, .28, .18)
			_poly([.14, .92, .17, .70, .28, .57, .5, .51, .72, .57, .83, .70, .86, .92])
		&"morale":
			_poly([.5, .90, .13, .52, .10, .34, .19, .19, .34, .14, .5, .27, .66, .14, .81, .19, .90, .34, .87, .52])
		&"supply":
			_poly([.30, .30, .20, .54, .18, .78, .30, .92, .70, .92, .82, .78, .80, .54, .70, .30])
			_poly([.34, .08, .66, .08, .58, .22, .42, .22])
			_lnc(.30, .30, .70, .30, .05, CUT)
		&"ammo":
			for x in [.24, .5, .76]:
				_ln(x, .92, x, .26, .05)
				_poly([x, .06, x - .09, .28, x + .09, .28])
				_ln(x - .07, .94, x, .80, .035)
				_ln(x + .07, .94, x, .80, .035)
		&"stop":
			_poly([.32, .10, .68, .10, .90, .32, .90, .68, .68, .90, .32, .90, .10, .68, .10, .32])
			_boxc(.28, .43, .44, .14, CUT)
		&"demolish":
			_ln(.18, .18, .82, .82, .15)
			_ln(.82, .18, .18, .82, .15)
		&"back":
			_ln(.26, .36, .70, .36, .09)
			_arc(.70, .56, .20, -90, 90, .09)
			_ln(.70, .76, .40, .76, .09)
			_poly([.06, .36, .30, .16, .30, .56])
		&"warning":
			_poly([.5, .08, .94, .88, .06, .88])
			_boxc(.46, .34, .08, .28, Color(0, 0, 0, 0.75))
			_dotc(.5, .74, .05, Color(0, 0, 0, 0.75))
		&"clock":
			_ring(.5, .5, .40, .07)
			_ln(.5, .5, .5, .24, .06)
			_ln(.5, .5, .68, .58, .06)
		&"check":
			_pl([.14, .54, .40, .80, .88, .22], .13)
		&"lock":
			_box(.20, .46, .60, .46)
			_arc(.5, .46, .20, -180, 0, .08)
			_dotc(.5, .66, .06, CUT)
		&"info":
			_ring(.5, .5, .40, .07)
			_dot(.5, .29, .055)
			_box(.455, .42, .09, .32)
		&"eye":
			_pl([.06, .5, .28, .30, .5, .24, .72, .30, .94, .5, .72, .70, .5, .76, .28, .70, .06, .5], .06)
			_dot(.5, .5, .13)
		&"flag":
			_ln(.24, .08, .24, .94, .07)
			_poly([.28, .12, .86, .30, .28, .50])
		&"skull":
			_dot(.5, .42, .32)
			_box(.34, .62, .32, .24)
			_dotc(.38, .42, .08, Color(0, 0, 0, 0.7))
			_dotc(.62, .42, .08, Color(0, 0, 0, 0.7))
		_:
			_ring(.5, .5, .40, .06)
			var letter := String(id).substr(0, 1).to_upper() if String(id) != "" else "?"
			var fs := int(maxf(_s * 0.5, 8.0))
			var f := ThemeDB.fallback_font
			var w := f.get_string_size(letter, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			ci.draw_string(f, _o + Vector2((_s - w) * 0.5, _s * 0.5 + fs * 0.36), letter,
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
	_ci = null


## Icon id for a resource kind (food/wood/stone/iron/gold) — same as the kind.
static func for_resource(kind: StringName) -> StringName:
	return kind


## Icon id for any unit / building / tech / formation / stance / ability def id.
static func for_def(def_id: StringName) -> StringName:
	var d: Dictionary = Defs.any(def_id)
	if d.is_empty():
		d = Defs.formations.get(def_id, Defs.stances.get(def_id, Defs.abilities.get(def_id, {})))
	return d.get("icon", &"")


# --- painter primitives (unit square coordinates, y down) -------------------
static func _p(x: float, y: float) -> Vector2:
	return _o + Vector2(x, y) * _s


static func _w(w: float) -> float:
	return maxf(w * _s, 1.5)


static func _ln(x1: float, y1: float, x2: float, y2: float, w: float) -> void:
	_ci.draw_line(_p(x1, y1), _p(x2, y2), _c, _w(w), true)


static func _lnc(x1: float, y1: float, x2: float, y2: float, w: float, c: Color) -> void:
	_ci.draw_line(_p(x1, y1), _p(x2, y2), Color(c, c.a * _c.a), maxf(w * _s, 1.0), true)


static func _pts(a: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(0, a.size() - 1, 2):
		out.append(_p(a[i], a[i + 1]))
	return out


static func _poly(a: Array) -> void:
	_polyc(a, _c, false)


static func _polyc(a: Array, c: Color, mul: bool = true) -> void:
	var pts := _pts(a)
	var col := Color(c, c.a * _c.a) if mul else c
	_ci.draw_colored_polygon(pts, col)
	if _s >= 20.0:
		pts.append(pts[0])
		_ci.draw_polyline(pts, col, 1.0, true)


static func _pl(a: Array, w: float) -> void:
	_ci.draw_polyline(_pts(a), _c, _w(w), true)


static func _plc(a: Array, w: float, c: Color) -> void:
	_ci.draw_polyline(_pts(a), Color(c, c.a * _c.a), maxf(w * _s, 1.0), true)


static func _dot(x: float, y: float, r: float) -> void:
	_ci.draw_circle(_p(x, y), maxf(r * _s, 1.0), _c, true, -1.0, true)


static func _dotc(x: float, y: float, r: float, c: Color) -> void:
	_ci.draw_circle(_p(x, y), maxf(r * _s, 0.8), Color(c, c.a * _c.a), true, -1.0, true)


static func _ring(x: float, y: float, r: float, w: float) -> void:
	_ci.draw_arc(_p(x, y), r * _s, 0.0, TAU, 28, _c, _w(w), true)


static func _ringc(x: float, y: float, r: float, w: float, c: Color) -> void:
	_ci.draw_arc(_p(x, y), r * _s, 0.0, TAU, 24, Color(c, c.a * _c.a), maxf(w * _s, 1.0), true)


static func _arc(x: float, y: float, r: float, deg0: float, deg1: float, w: float) -> void:
	_ci.draw_arc(_p(x, y), r * _s, deg_to_rad(deg0), deg_to_rad(deg1), 20, _c, _w(w), true)


static func _box(x: float, y: float, w: float, h: float) -> void:
	_ci.draw_rect(Rect2(_p(x, y), Vector2(w, h) * _s), _c)


static func _boxc(x: float, y: float, w: float, h: float, c: Color) -> void:
	_ci.draw_rect(Rect2(_p(x, y), Vector2(w, h) * _s), Color(c, c.a * _c.a))
