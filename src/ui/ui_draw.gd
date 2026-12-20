class_name UIDraw
extends RefCounted
## Immediate-mode drawing helpers shared by the HUD widgets and menus:
## panels, meters, pips, cost rows, heraldry, team marker shapes, filigree.


static func panel(ci: CanvasItem, rect: Rect2, style: StringName = &"panel", alpha: float = 1.0) -> void:
	var sb := UITheme.named_box(style)
	if alpha < 0.995:
		sb = sb.duplicate() as StyleBoxFlat
		sb.bg_color.a *= alpha
		sb.border_color.a *= alpha
		sb.shadow_color.a *= alpha
	sb.draw(ci.get_canvas_item(), rect)


## Horizontal meter. `ticks` > 0 draws segment separators (shape cue besides colour).
static func bar(ci: CanvasItem, rect: Rect2, frac: float, fill: Color, ticks: int = 0) -> void:
	frac = clampf(frac, 0.0, 1.0)
	UITheme.named_box(&"bar_bg").draw(ci.get_canvas_item(), rect)
	var inner := rect.grow(-1.0)
	if frac > 0.0:
		var fr := Rect2(inner.position, Vector2(maxf(inner.size.x * frac, 1.0), inner.size.y))
		ci.draw_rect(fr, fill)
		ci.draw_rect(Rect2(fr.position, Vector2(fr.size.x, maxf(1.0, fr.size.y * 0.35))), Color(1, 1, 1, 0.16))
	for i in range(1, ticks):
		var x := inner.position.x + inner.size.x * i / float(ticks)
		ci.draw_line(Vector2(x, inner.position.y), Vector2(x, inner.end.y), Color(0, 0, 0, 0.55), 1.0)


## Row of soldier pips: filled = alive, hollow = lost. Wraps into `rows`.
static func pips(ci: CanvasItem, pos: Vector2, count: int, max_count: int, r: float, col: Color,
		max_width: float = 9999.0) -> Vector2:
	var step := r * 2.0 + 3.0
	var per_row := maxi(1, int(max_width / step))
	for i in max_count:
		var c := pos + Vector2((i % per_row) * step + r, (i / per_row) * step + r)
		if i < count:
			ci.draw_circle(c, r, col, true, -1.0, true)
		else:
			ci.draw_arc(c, r - 1.0, 0, TAU, 12, Color(col, 0.35), 1.5, true)
	var rows := (max_count + per_row - 1) / per_row
	return Vector2(mini(max_count, per_row) * step, rows * step)


## Veterancy chevrons (0..3) stacked upward from `pos` (bottom-centre).
static func chevrons(ci: CanvasItem, pos: Vector2, count: int, w: float, col: Color) -> void:
	for i in count:
		var y := pos.y - i * w * 0.42
		ci.draw_polyline(PackedVector2Array([Vector2(pos.x - w * 0.5, y), Vector2(pos.x, y - w * 0.32),
			Vector2(pos.x + w * 0.5, y)]), col, maxf(2.0, w * 0.16), true)


## Draws "icon amount" pairs for a cost dictionary; parts the team can't afford
## use the warning colour and an underline (shape cue). Returns the row width.
static func cost(ci: CanvasItem, pos: Vector2, p_cost: Dictionary, team_state, size: int = UITheme.FS_SMALL,
		centered_width: float = -1.0) -> float:
	var w := cost_width(p_cost, size)
	var x := pos.x
	if centered_width > 0.0:
		x += (centered_width - w) * 0.5
	var ih := size * 1.15
	for r in Defs.RESOURCES:
		var v := float(p_cost.get(r, p_cost.get(String(r), 0)))
		if v <= 0.0:
			continue
		var short: bool = team_state != null and team_state.get_res(r) < v
		var col: Color = UITheme.warn() if short else UITheme.PARCHMENT
		GameIcon.paint(ci, r, Rect2(x, pos.y, ih, ih), Defs.RESOURCE_COLORS.get(r, col).lightened(0.15))
		var s := str(int(v))
		var tw := UITheme.text_size(s, size, true).x
		UITheme.text(ci, Vector2(x + ih + 5, pos.y + (ih - UITheme.line_height(size)) * 0.5), s, size, col,
			HORIZONTAL_ALIGNMENT_LEFT, -1, true)
		if short:
			ci.draw_line(Vector2(x + ih + 5, pos.y + ih + 1), Vector2(x + ih + 5 + tw, pos.y + ih + 1), col, 2.0)
		x += ih + 5 + tw + size * 0.7
	return w


static func cost_width(p_cost: Dictionary, size: int = UITheme.FS_SMALL) -> float:
	var w := 0.0
	var ih := size * 1.15
	for r in Defs.RESOURCES:
		var v := float(p_cost.get(r, p_cost.get(String(r), 0)))
		if v > 0.0:
			w += ih + 5 + UITheme.text_size(str(int(v)), size, true).x + size * 0.7
	return maxf(0.0, w - size * 0.7)


## Heater shield in the team's colour with a per-team charge (shape, not just colour).
static func heraldry(ci: CanvasItem, rect: Rect2, team: int, dim: bool = false) -> void:
	var col := UITheme.team_color(team)
	if dim:
		col = col.darkened(0.45)
	var o := rect.position
	var s := rect.size
	var pts := PackedVector2Array()
	for p in [[.06, .04], [.94, .04], [.94, .46], [.84, .70], [.5, .98], [.16, .70], [.06, .46]]:
		pts.append(o + Vector2(p[0], p[1]) * s)
	ci.draw_colored_polygon(pts, col)
	# Per-house field division.
	var dark := col.darkened(0.35)
	match posmod(team, 4):
		0:   # per pale
			ci.draw_colored_polygon(PackedVector2Array([o + Vector2(.5, .04) * s, o + Vector2(.94, .04) * s,
				o + Vector2(.94, .46) * s, o + Vector2(.84, .70) * s, o + Vector2(.5, .98) * s]), dark)
		1:   # chevron
			ci.draw_polyline(PackedVector2Array([o + Vector2(.14, .62) * s, o + Vector2(.5, .30) * s,
				o + Vector2(.86, .62) * s]), dark, s.x * 0.14, true)
		2:   # fess
			ci.draw_rect(Rect2(o + Vector2(.06, .30) * s, Vector2(.88, .2) * s), dark)
		3:   # bend
			ci.draw_line(o + Vector2(.14, .12) * s, o + Vector2(.80, .74) * s, dark, s.x * 0.16, true)
	pts.append(pts[0])
	ci.draw_polyline(pts, UITheme.GOLD if not dim else UITheme.GOLD_DIM, maxf(2.0, s.x * 0.045), true)
	var charge: StringName = [&"crown", &"axe", &"wheat", &"tower"][posmod(team, 4)]
	var cs := s.x * 0.42
	GameIcon.paint(ci, charge, Rect2(rect.get_center() - Vector2(cs, cs) * 0.5 - Vector2(0, s.y * 0.07),
		Vector2(cs, cs)), UITheme.PARCHMENT if not dim else UITheme.PARCHMENT_DIM)


## Map marker whose SHAPE depends on the relation to the player (colour-blind safe):
## own = disc, enemy = diamond, other = square.
static func team_marker(ci: CanvasItem, pos: Vector2, r: float, team: int, outline: bool = true) -> void:
	var col := UITheme.team_color(team)
	if team == Game.player_team:
		if outline:
			ci.draw_circle(pos, r + 1.5, Color(0, 0, 0, 0.8))
		ci.draw_circle(pos, r, col.lightened(0.25))
	elif Game.is_enemy(Game.player_team, team):
		var d := r * 1.3
		var pts := PackedVector2Array([pos + Vector2(0, -d), pos + Vector2(d, 0), pos + Vector2(0, d), pos + Vector2(-d, 0)])
		if outline:
			var o2 := PackedVector2Array()
			for p in pts:
				o2.append(pos + (p - pos) * (1.0 + 1.8 / d))
			ci.draw_colored_polygon(o2, Color(0, 0, 0, 0.8))
		ci.draw_colored_polygon(pts, col.lightened(0.15))
	else:
		if outline:
			ci.draw_rect(Rect2(pos - Vector2(r + 1.5, r + 1.5), Vector2(r + 1.5, r + 1.5) * 2), Color(0, 0, 0, 0.8))
		ci.draw_rect(Rect2(pos - Vector2(r, r), Vector2(r, r) * 2), col)


## Thin gold rule with a centre diamond and fading ends.
static func filigree(ci: CanvasItem, center: Vector2, width: float, col: Color = UITheme.GOLD) -> void:
	var half := width * 0.5
	var d := 6.0
	for side in [-1.0, 1.0]:
		var a := center + Vector2(side * (d + 6), 0)
		var b := center + Vector2(side * half, 0)
		ci.draw_polyline_colors(PackedVector2Array([a, b]), PackedColorArray([col, Color(col, 0.0)]), 2.0, true)
		ci.draw_circle(center + Vector2(side * (d + 12), 0), 2.5, col)
	ci.draw_colored_polygon(PackedVector2Array([center + Vector2(0, -d), center + Vector2(d, 0),
		center + Vector2(0, d), center + Vector2(-d, 0)]), col)


## Corner brackets (focus / frame accents).
static func corners(ci: CanvasItem, rect: Rect2, length: float, col: Color, w: float = 3.0) -> void:
	var p := rect.position
	var e := rect.end
	for c in [[p, Vector2(1, 1)], [Vector2(e.x, p.y), Vector2(-1, 1)], [e, Vector2(-1, -1)], [Vector2(p.x, e.y), Vector2(1, -1)]]:
		var o: Vector2 = c[0]
		var d: Vector2 = c[1]
		ci.draw_polyline(PackedVector2Array([o + Vector2(d.x * length, 0), o, o + Vector2(0, d.y * length)]), col, w, true)


## Word-wraps `s` into lines no wider than `width`.
static func wrap_text(s: String, width: float, size: int = UITheme.FS_BODY, bold: bool = false) -> PackedStringArray:
	var out := PackedStringArray()
	for para: String in s.split("\n"):
		var line := ""
		for word: String in para.split(" ", false):
			var t: String = word if line == "" else line + " " + word
			if line != "" and UITheme.text_size(t, size, bold).x > width:
				out.append(line)
				line = word
			else:
				line = t
		out.append(line)
	return out


## Draws wrapped text; returns the height used.
static func paragraph(ci: CanvasItem, pos: Vector2, s: String, width: float, size: int = UITheme.FS_BODY,
		col: Color = UITheme.PARCHMENT, align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT,
		max_lines: int = 99) -> float:
	var lines: PackedStringArray = wrap_text(s, width, size)
	var lh: float = UITheme.line_height(size) + 2.0
	var n: int = mini(lines.size(), max_lines)
	for i in n:
		var t: String = lines[i]
		if i == n - 1 and lines.size() > n:
			t = UITheme.fit(t + " …", width, size)
		UITheme.text(ci, pos + Vector2(0, i * lh), t, size, col, align, width)
	return n * lh
