class_name GlyphIcon
extends Control
## Procedural button-prompt glyphs for both input schemes. Accepts every glyph
## id of the InputHub contract:
##   pad: cross circle square triangle l1 r1 l2 r2 l3 r3 lstick rstick
##        (+ optional direction suffix: lstick_h lstick_v lstick_all, same for rstick)
##        dpad dpad_up dpad_down dpad_left dpad_right options create touchpad
##   kbm: mouse_left mouse_right mouse_middle mouse_wheel key:<LABEL>
## Unknown ids render as a neutral cap with their text. `hold = true` adds the
## gold hold ring. Use as a Control or call GlyphIcon.paint() from any _draw().

const PAD_IDS: Array[StringName] = [
	&"cross", &"circle", &"square", &"triangle", &"l1", &"r1", &"l2", &"r2", &"l3", &"r3",
	&"lstick", &"rstick", &"lstick_h", &"lstick_v", &"lstick_all", &"rstick_h", &"rstick_v", &"rstick_all",
	&"dpad", &"dpad_up", &"dpad_down", &"dpad_left", &"dpad_right", &"options", &"create", &"touchpad",
]
const KBM_IDS: Array[StringName] = [&"mouse_left", &"mouse_right", &"mouse_middle", &"mouse_wheel"]

const BODY := Color("22252b")
const RIM := Color("7b828e")
const LIGHT := Color("f1e6cb")
const FACE_TINTS := {
	&"cross": Color("8fb0ff"), &"circle": Color("ff7a72"), &"square": Color("f2a0dc"), &"triangle": Color("66e0b4"),
}
const HOLD_COLOR := Color("ffd35a")
## Longer key names -> compact cap text.
const KEY_ALIASES := {
	"Escape": "Esc", "Control": "Ctrl", "Enter": "Enter", "Return": "Enter", "Backspace": "Bksp",
	"Delete": "Del", "PageUp": "PgUp", "PageDown": "PgDn",
}

var glyph: StringName = &"":
	set(v):
		glyph = v
		_resize()
var height: float = 44.0:
	set(v):
		height = v
		_resize()
var hold: bool = false:
	set(v):
		hold = v
		_resize()
## Monochrome face buttons (no PlayStation tints).
var mono: bool = false:
	set(v):
		mono = v
		queue_redraw()

static var _sb: Dictionary = {}


func _init(p_glyph: StringName = &"", p_height: float = 44.0, p_hold: bool = false) -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	glyph = p_glyph
	height = p_height
	hold = p_hold


func _resize() -> void:
	custom_minimum_size = Vector2(width_of(glyph, height, hold), height)
	queue_redraw()


func _draw() -> void:
	paint(self, glyph, size * 0.5, height, hold, mono)


## Width the glyph occupies at height `h` (wide caps for Space/Shift/…, pills for shoulders).
static func width_of(id: StringName, h: float, p_hold: bool = false) -> float:
	var s := String(id)
	var w := h
	if s.begins_with("key:"):
		var label := _key_label(s)
		var fs := _key_font_size(label, h)
		w = maxf(h * 0.92, UITheme.text_size(label, fs, true).x + h * 0.56)
	elif s in ["l1", "r1", "l2", "r2"]:
		w = h * 1.28
	elif s == "touchpad":
		w = h * 1.45
	elif s.begins_with("mouse_"):
		w = h * 0.78
	elif s == "options" or s == "create":
		w = h * 0.9
	elif s == "":
		w = 0.0
	elif not (id in PAD_IDS):
		w = maxf(h, UITheme.text_size(s, int(h * 0.4), true).x + h * 0.5)
	return w + (h * 0.24 if p_hold and w > 0.0 else 0.0)


## Draws glyph `id` centred on `center` at height `h`.
static func paint(ci: CanvasItem, id: StringName, center: Vector2, h: float, p_hold: bool = false,
		p_mono: bool = false, alpha: float = 1.0) -> void:
	var s := String(id)
	if s == "":
		return
	var gh := h * (0.8 if p_hold else 1.0)
	var gw := width_of(id, gh)
	if p_hold:
		var ring := _box_style(Color(0, 0, 0, 0), Color(HOLD_COLOR, alpha), maxi(2, int(h * 0.07)), int(h * 0.5))
		var rr := Rect2(center - Vector2(gw + h * 0.2, h) * 0.5, Vector2(gw + h * 0.2, h))
		ring.draw_center = false
		ring.draw(ci.get_canvas_item(), rr)
		# Notch at 12 o'clock: reads as a timer ring even without colour.
		ci.draw_line(center + Vector2(0, -h * 0.5 - 1), center + Vector2(0, -h * 0.5 + h * 0.13),
			Color(HOLD_COLOR, alpha), maxf(2.0, h * 0.08))
	var body := Color(BODY, alpha)
	var rim := Color(RIM, alpha)
	var light := Color(LIGHT, alpha)
	var lw := maxf(2.0, gh * 0.085)
	var r := gh * 0.5
	if FACE_TINTS.has(id):
		_disc(ci, center, r, body, rim, gh)
		var tint: Color = light if p_mono else Color(FACE_TINTS[id], alpha)
		var k := gh * 0.2
		match id:
			&"cross":
				ci.draw_line(center + Vector2(-k, -k), center + Vector2(k, k), tint, lw, true)
				ci.draw_line(center + Vector2(k, -k), center + Vector2(-k, k), tint, lw, true)
			&"circle":
				ci.draw_arc(center, gh * 0.245, 0, TAU, 32, tint, lw, true)
			&"square":
				var q := gh * 0.205
				ci.draw_polyline(PackedVector2Array([center + Vector2(-q, -q), center + Vector2(q, -q),
					center + Vector2(q, q), center + Vector2(-q, q), center + Vector2(-q, -q),
					center + Vector2(q, -q)]), tint, lw, true)
			&"triangle":
				var t := gh * 0.29
				var c2 := center + Vector2(0, gh * 0.045)
				var pts := PackedVector2Array()
				for i in 5:
					var a := -PI * 0.5 + (i % 3) * TAU / 3.0
					pts.append(c2 + Vector2(cos(a), sin(a)) * t)
				ci.draw_polyline(pts, tint, lw, true)
	elif s in ["l1", "r1", "l2", "r2"]:
		var left := s.begins_with("l")
		var trigger := s.ends_with("2")
		var ph := gh * (0.92 if trigger else 0.66)
		var rect := Rect2(center - Vector2(gw, ph) * 0.5, Vector2(gw, ph))
		var sb := _box_style(body, rim, maxi(2, int(gh * 0.055)), int(gh * 0.16))
		var big := int(gh * (0.42 if trigger else 0.3))
		var small := int(gh * 0.12)
		var cs := sb.duplicate() as StyleBoxFlat
		cs.corner_radius_top_left = big if (left or trigger) else small
		cs.corner_radius_top_right = big if (not left or trigger) else small
		cs.corner_radius_bottom_left = small
		cs.corner_radius_bottom_right = small
		if trigger:
			if left:
				cs.corner_radius_top_right = small * 2
			else:
				cs.corner_radius_top_left = small * 2
		cs.draw(ci.get_canvas_item(), rect)
		_label(ci, center, s.to_upper(), int(gh * 0.42), light)
	elif s in ["l3", "r3"] or s.begins_with("lstick") or s.begins_with("rstick"):
		var arrows := ""
		if s.contains("_"):
			arrows = s.get_slice("_", 1)
		var sr := r * (0.74 if arrows != "" else 1.0)
		ci.draw_circle(center, sr, body, true, -1.0, true)
		ci.draw_arc(center, sr - lw * 0.4, 0, TAU, 32, rim, maxf(1.5, lw * 0.7), true)
		var click := s.ends_with("3")
		ci.draw_circle(center, sr * 0.66, Color(IRON_TOP, alpha), true, -1.0, true)
		if click:
			ci.draw_arc(center, sr * 0.66, 0, TAU, 28, light, maxf(1.5, lw * 0.6), true)
		_label(ci, center, s.to_upper().substr(0, 2) if click else s.substr(0, 1).to_upper(),
			int(sr * (0.62 if click else 0.8)), light)
		if arrows != "":
			var dirs: Array = []
			if arrows == "h" or arrows == "all":
				dirs += [Vector2.LEFT, Vector2.RIGHT]
			if arrows == "v" or arrows == "all":
				dirs += [Vector2.UP, Vector2.DOWN]
			for d: Vector2 in dirs:
				_tri(ci, center + d * (r * 0.9), d, gh * 0.13, light)
	elif s.begins_with("dpad"):
		var arm := gh * 0.33
		var half := gh * 0.48
		var sbd := _box_style(body, rim, maxi(2, int(gh * 0.05)), int(gh * 0.08))
		sbd.draw(ci.get_canvas_item(), Rect2(center - Vector2(arm * 0.5, half), Vector2(arm, half * 2)))
		sbd.draw(ci.get_canvas_item(), Rect2(center - Vector2(half, arm * 0.5), Vector2(half * 2, arm)))
		ci.draw_rect(Rect2(center - Vector2(arm, arm) * 0.5 + Vector2(1, 1), Vector2(arm - 2, arm - 2)), body)
		var active := {"dpad_up": Vector2.UP, "dpad_down": Vector2.DOWN, "dpad_left": Vector2.LEFT,
			"dpad_right": Vector2.RIGHT}
		for key: String in active:
			var d: Vector2 = active[key]
			if s == key:
				var a_c: Vector2 = center + d * (half + arm * 0.5) * 0.5
				var a_sz := Vector2(arm, half - arm * 0.5) if d.x == 0 else Vector2(half - arm * 0.5, arm)
				var hl := _box_style(Color(HOLD_COLOR.lerp(light, 0.6), alpha), light, 0, int(gh * 0.07))
				hl.draw(ci.get_canvas_item(), Rect2(a_c - a_sz * 0.5, a_sz).grow(-gh * 0.02))
				_tri(ci, center + d * (half * 0.64), d, gh * 0.1, Color(BODY, alpha))
			elif s == "dpad":
				_tri(ci, center + d * (half * 0.66), d, gh * 0.085, Color(light, alpha * 0.85))
	elif s == "options" or s == "create":
		var ph2 := gh * 0.56
		var pw := gw * 0.8
		var rect2 := Rect2(center - Vector2(pw, ph2) * 0.5 + Vector2(0, gh * 0.1), Vector2(pw, ph2))
		_box_style(body, rim, maxi(2, int(gh * 0.055)), int(ph2 * 0.5)).draw(ci.get_canvas_item(), rect2)
		var cc := rect2.get_center()
		if s == "options":
			for i in 3:
				var y := cc.y + (i - 1) * ph2 * 0.24
				ci.draw_line(Vector2(cc.x - pw * 0.24, y), Vector2(cc.x + pw * 0.24, y), light, maxf(1.5, gh * 0.05), true)
		else:
			for i in 3:
				var a := deg_to_rad(-90.0 + (i - 1) * 38.0)
				var d := Vector2(cos(a), sin(a))
				var base := Vector2(cc.x, rect2.position.y)
				ci.draw_line(base + d * gh * 0.08, base + d * gh * 0.24, light, maxf(1.5, gh * 0.055), true)
			ci.draw_circle(cc, ph2 * 0.14, light, true, -1.0, true)
	elif s == "touchpad":
		var th := gh * 0.74
		var rect3 := Rect2(center - Vector2(gw, th) * 0.5, Vector2(gw, th))
		_box_style(body, rim, maxi(2, int(gh * 0.055)), int(gh * 0.16)).draw(ci.get_canvas_item(), rect3)
		ci.draw_line(Vector2(center.x, rect3.position.y + th * 0.2), Vector2(center.x, rect3.end.y - th * 0.2),
			Color(rim, alpha * 0.5), 1.5)
		ci.draw_circle(center, gh * 0.1, light, true, -1.0, true)
		ci.draw_arc(center, gh * 0.2, 0, TAU, 24, Color(light, alpha * 0.7), maxf(1.5, gh * 0.04), true)
	elif s.begins_with("mouse_"):
		var mw := gh * 0.62
		var mh := gh * 0.96
		var mr := Rect2(center - Vector2(mw, mh) * 0.5, Vector2(mw, mh))
		var rad := int(mw * 0.48)
		_box_style(body, light, maxi(2, int(gh * 0.055)), rad).draw(ci.get_canvas_item(), mr)
		var split := mr.position.y + mh * 0.42
		var part := s.trim_prefix("mouse_")
		if part == "left" or part == "right":
			var fill := StyleBoxFlat.new()
			fill.bg_color = light
			fill.anti_aliasing = true
			var qr := Rect2(mr.position + Vector2(2, 2), Vector2(mw * 0.5 - 3, mh * 0.42 - 3))
			if part == "left":
				fill.corner_radius_top_left = rad - 2
			else:
				fill.corner_radius_top_right = rad - 2
				qr.position.x = center.x + 1
			fill.draw(ci.get_canvas_item(), qr)
		ci.draw_line(Vector2(mr.position.x + 2, split), Vector2(mr.end.x - 2, split), light, maxf(1.5, gh * 0.04))
		ci.draw_line(Vector2(center.x, mr.position.y + 2), Vector2(center.x, split), light, maxf(1.5, gh * 0.04))
		var wheel_on := part == "middle" or part == "wheel"
		var wc := Vector2(center.x, mr.position.y + mh * 0.22)
		var wsz := Vector2(mw * 0.26, mh * 0.26)
		_box_style(light if wheel_on else body, light, 2, int(wsz.x * 0.5)).draw(ci.get_canvas_item(),
			Rect2(wc - wsz * 0.5, wsz))
		if part == "wheel":
			_tri(ci, Vector2(center.x, mr.end.y - mh * 0.36), Vector2.UP, gh * 0.09, light)
			_tri(ci, Vector2(center.x, mr.end.y - mh * 0.16), Vector2.DOWN, gh * 0.09, light)
	else:
		# Keycap (key:<LABEL>) or unknown id.
		var is_key := s.begins_with("key:")
		var label := _key_label(s) if is_key else s
		var fs := _key_font_size(label, gh) if is_key else int(gh * 0.4)
		var kh := gh * 0.9
		var rect4 := Rect2(center - Vector2(gw, kh) * 0.5, Vector2(gw, kh))
		var cap := _box_style(Color("d9cfb6", alpha), Color("8a7f66", alpha), 0, int(gh * 0.16))
		var cap2 := cap.duplicate() as StyleBoxFlat
		cap2.bg_color = Color("8a7f66", alpha)
		cap2.draw(ci.get_canvas_item(), rect4)
		cap.bg_color = Color("efe6d0", alpha) if is_key else Color("b8b0a0", alpha)
		cap.draw(ci.get_canvas_item(), Rect2(rect4.position, rect4.size - Vector2(0, maxf(3.0, gh * 0.1))))
		_label(ci, center - Vector2(0, gh * 0.05), label, fs, Color(UITheme.INK, alpha))


# --- helpers ------------------------------------------------------------
const IRON_TOP := Color("3d424b")


static func _key_label(s: String) -> String:
	var label := s.trim_prefix("key:")
	return KEY_ALIASES.get(label, label)


static func _key_font_size(label: String, h: float) -> int:
	return int(h * (0.5 if label.length() <= 1 else 0.38))


static func _box_style(bg: Color, border: Color, bw: int, radius: int) -> StyleBoxFlat:
	var key := "%s|%s|%d|%d" % [bg.to_html(), border.to_html(), bw, radius]
	if _sb.has(key):
		return _sb[key]
	if _sb.size() > 256:
		_sb.clear()
	var sb := UITheme.box(bg, border, bw, radius)
	_sb[key] = sb
	return sb


static func _disc(ci: CanvasItem, center: Vector2, r: float, body: Color, rim: Color, h: float) -> void:
	ci.draw_circle(center, r, body, true, -1.0, true)
	ci.draw_arc(center, r - maxf(1.0, h * 0.03), 0, TAU, 40, rim, maxf(1.5, h * 0.05), true)


static func _label(ci: CanvasItem, center: Vector2, s: String, fs: int, col: Color) -> void:
	fs = maxi(fs, 8)
	var f := UITheme.bold_font()
	var sz := f.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pos := Vector2(center.x - sz.x * 0.5, center.y + (f.get_ascent(fs) - f.get_descent(fs)) * 0.5)
	ci.draw_string(f, pos, s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)


static func _tri(ci: CanvasItem, tip_center: Vector2, dir: Vector2, sz: float, col: Color) -> void:
	var side := Vector2(-dir.y, dir.x)
	ci.draw_colored_polygon(PackedVector2Array([tip_center + dir * sz, tip_center - dir * sz * 0.6 + side * sz,
		tip_center - dir * sz * 0.6 - side * sz]), col)
