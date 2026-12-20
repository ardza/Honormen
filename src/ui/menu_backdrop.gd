extends Control
## Procedural title backdrop: dusk sky, drifting parallax hills, a keep on the
## ridge, a slow-waving house banner and rising embers. One _draw, no assets.

var _t := 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(delta: float) -> void:
	if is_visible_in_tree():
		_t += delta
		queue_redraw()


func _hill(base: float, amp: float, freq: float, phase: float, col_top: Color, col_bottom: Color) -> void:
	var pts := PackedVector2Array()
	var cols := PackedColorArray()
	var n := 48
	for i in n + 1:
		var x := size.x * i / float(n)
		var u := x / 1920.0 * freq + phase
		var y := base - amp * (0.6 * sin(u) + 0.3 * sin(u * 2.3 + 1.7) + 0.1 * sin(u * 5.1 + 0.4))
		pts.append(Vector2(x, y * size.y / 1080.0))
		cols.append(col_top)
	pts.append(Vector2(size.x, size.y))
	cols.append(col_bottom)
	pts.append(Vector2(0, size.y))
	cols.append(col_bottom)
	draw_polygon(pts, cols)


func _hill_y(x: float, base: float, amp: float, freq: float, phase: float) -> float:
	var u := x / 1920.0 * freq + phase
	return (base - amp * (0.6 * sin(u) + 0.3 * sin(u * 2.3 + 1.7) + 0.1 * sin(u * 5.1 + 0.4))) * size.y / 1080.0


func _draw() -> void:
	var w := size.x
	var h := size.y
	var k := h / 1080.0
	# Sky.
	draw_polygon(PackedVector2Array([Vector2(0, 0), Vector2(w, 0), Vector2(w, h), Vector2(0, h)]),
		PackedColorArray([Color("141a2e"), Color("1b1730"), Color("c8763a"), Color("a85a34")]))
	var sun := Vector2(w * 0.63, h * 0.60)
	for i in 6:
		draw_circle(sun, (360.0 - i * 52.0) * k, Color(1.0, 0.72, 0.38, 0.05 + i * 0.012))
	draw_circle(sun, 64.0 * k, Color(1.0, 0.86, 0.6, 0.9))
	# Stars, upper sky only.
	for i in 40:
		var sx := fposmod(i * 397.3, w)
		var sy := fposmod(i * 211.7, h * 0.36)
		draw_circle(Vector2(sx, sy), 1.4, Color(1, 1, 1, 0.25 + 0.2 * sin(_t * 0.8 + i)))

	# Far hills -> near hills (slow drift = parallax).
	_hill(700, 70, 5.0, _t * 0.010, Color("5a3d4a"), Color("3a2a36"))
	var p2 := _t * 0.018 + 2.0
	_hill(790, 90, 4.0, p2, Color("3a2a35"), Color("241a22"))
	# Keep on the middle ridge.
	var kx := w * 0.40
	var ky := _hill_y(kx, 790, 90, 4.0, p2)
	var c := Color("1d151c")
	var s := 1.5 * k
	draw_rect(Rect2(kx - 60 * s, ky - 90 * s, 120 * s, 100 * s), c)
	for tx in [-78.0, 54.0]:
		draw_rect(Rect2(kx + tx * s, ky - 130 * s, 24 * s, 140 * s), c)
		for m in 2:
			draw_rect(Rect2(kx + (tx - 3 + m * 18) * s, ky - 140 * s, 12 * s, 12 * s), c)
	for m in 5:
		draw_rect(Rect2(kx + (-56 + m * 25) * s, ky - 100 * s, 13 * s, 12 * s), c)
	draw_rect(Rect2(kx - 4 * s, ky - 62 * s, 8 * s, 14 * s), Color(1.0, 0.75, 0.35, 0.9))
	draw_line(Vector2(kx, ky - 90 * s), Vector2(kx, ky - 150 * s), c, 3.0)
	var fl := sin(_t * 2.0) * 4.0
	draw_colored_polygon(PackedVector2Array([Vector2(kx, ky - 150 * s), Vector2(kx + 34 * s, ky - 143 * s + fl),
		Vector2(kx, ky - 134 * s)]), Game.TEAM_COLORS[0].darkened(0.2))
	_hill(900, 80, 3.2, _t * 0.03 + 4.0, Color("1c141a"), Color("0d090b"))

	# Hanging banner (right), cloth rippling.
	var bx := w - 330.0 * k
	var bw := 200.0 * k
	var bh := 620.0 * k
	var rows := 14
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	for i in rows + 1:
		var f := i / float(rows)
		var sway := sin(_t * 1.3 + f * 3.4) * 9.0 * f * k
		left.append(Vector2(bx + sway, f * bh))
		right.append(Vector2(bx + bw + sway * 1.15, f * bh))
	var col := Game.TEAM_COLORS[0]
	for i in rows:
		var shade := 0.32 + 0.10 * sin(_t * 1.3 + i * 0.9)
		draw_colored_polygon(PackedVector2Array([left[i], right[i], right[i + 1], left[i + 1]]), col.darkened(shade))
	var tip := (left[rows] + right[rows]) * 0.5 + Vector2(0, -70 * k)
	draw_colored_polygon(PackedVector2Array([left[rows], tip, left[rows] + Vector2(0, 80 * k)]), col.darkened(0.36))
	draw_colored_polygon(PackedVector2Array([right[rows], tip, right[rows] + Vector2(0, 80 * k)]), col.darkened(0.36))
	draw_polyline(left, Color(UITheme.GOLD, 0.8), 3.0, true)
	draw_polyline(right, Color(UITheme.GOLD, 0.8), 3.0, true)
	draw_rect(Rect2(bx - 20 * k, 0, bw + 40 * k, 10 * k), UITheme.GOLD_DIM)
	var mid := (left[5] + right[5]) * 0.5
	UIDraw.heraldry(self, Rect2(mid - Vector2(62, 40) * k, Vector2(124, 150) * k), 0)

	# Embers.
	for i in 46:
		var seed_f := i * 12.9898
		var life := fposmod(_t * (0.035 + 0.03 * fposmod(seed_f, 1.0)) + fposmod(seed_f * 0.37, 1.0), 1.0)
		var ex := fposmod(i * 173.1 + sin(_t * 0.5 + i) * 40.0 + life * 120.0, w)
		var ey := h - life * h * 0.75
		draw_circle(Vector2(ex, ey), 1.5 + 1.8 * fposmod(seed_f * 0.7, 1.0), Color(1.0, 0.62, 0.25, (1.0 - life) * 0.55))

	# Vignette + left-side shade so the menu column always reads.
	draw_polygon(PackedVector2Array([Vector2(0, 0), Vector2(w * 0.55, 0), Vector2(w * 0.55, h), Vector2(0, h)]),
		PackedColorArray([Color(0, 0, 0, 0.62), Color(0, 0, 0, 0.0), Color(0, 0, 0, 0.0), Color(0, 0, 0, 0.72)]))
	draw_polygon(PackedVector2Array([Vector2(0, h * 0.8), Vector2(w, h * 0.8), Vector2(w, h), Vector2(0, h)]),
		PackedColorArray([Color(0, 0, 0, 0), Color(0, 0, 0, 0), Color(0, 0, 0, 0.6), Color(0, 0, 0, 0.6)]))
