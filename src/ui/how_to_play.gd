extends Control
## One How-to-Play primer page: title, drawn diagram, short bullet points.
## PAGES[0] is the live controls reference (handled by the main menu).

const PAGES := [
	{title = "Controls", art = &"controls", points = []},
	{title = "Holdings & Edicts", art = &"holdings", points = [
		"Villages, mills, mines and shrines pay whoever flies a banner there. Stand soldiers in the ring to raise yours.",
		"The ones between the houses start in the hands of brigands. Clear the camp: every brigand squad carries gold.",
		"Hold most of the holdings for two minutes and the land is yours: a second road to victory.",
		"Edicts on the left of the screen pay real rewards. Banners announce wagons to rob, raids and sellswords for hire.",
	]},
	{title = "Squads & Morale", art = &"morale", points = [
		"You command squads, not single men. Each soldier fights, tires and falls on his own.",
		"Morale drops from losses, flank attacks, fire and fleeing friends nearby.",
		"A wavering squad fights poorly. A broken squad routs — rally it with your Banner Lord.",
		"Veterans (gold chevrons) hold their nerve longer and hit harder.",
	]},
	{title = "Formations & Flanking", art = &"flank", points = [
		"Line for a fight, column to march, wedge to charge, loose order under arrows.",
		"Spears braced to the front stop cavalry cold. From the side or rear they do not.",
		"Pin the enemy line, then strike its flank: the morale shock breaks squads fast.",
		"Use the Orders wheel to change formation and stance without leaving the fight.",
	]},
	{title = "Supply Lines", art = &"supply", points = [
		"Troops eat and shoot from stores. Your keep and supply depots feed everything in range.",
		"Carts haul stores from the keep to forward depots. Guard them — or raid the enemy's.",
		"Unsupplied squads tire, lose heart and run out of arrows.",
		"The tactical map shows your supply range; a broken ring means the stores are empty.",
	]},
	{title = "Building & Walls", art = &"build", points = [
		"Peasants gather food, wood, stone, iron and gold, and raise every building.",
		"Open the Build wheel, pick a structure, place it. More peasants build faster.",
		"Drag palisades and stone walls in lines; gates open for friends only.",
		"Cottages raise your population limit. Camps near resources shorten the walk.",
	]},
	{title = "Siege & Fire", art = &"siege", points = [
		"Stone only falls to siege engines: rams for gates, mangonels over the walls.",
		"Wood burns. Fire arrows and fire pots set buildings, engines and forests alight.",
		"Fire spreads. Send peasants to douse it before it takes the next roof.",
		"Lose your keep and the day is lost — so is theirs.",
	]},
]

var page: int = 1:
	set(v):
		page = clampi(v, 0, PAGES.size() - 1)
		queue_redraw()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(1500, 560)


func _process(_delta: float) -> void:
	if is_visible_in_tree():
		queue_redraw()


func _draw() -> void:
	var p: Dictionary = PAGES[page]
	var art := Rect2(0, 0, 640, size.y)
	UIDraw.panel(self, art, &"panel_iron")
	UIDraw.corners(self, art.grow(-6), 18, Color(UITheme.GOLD, 0.6), 2.0)
	_draw_art(p.art, art.grow(-30))
	var x := art.end.x + 44
	var y := 14.0
	var tw := size.x - x - 10
	for pt in p.points:
		draw_colored_polygon(PackedVector2Array([Vector2(x, y + 8), Vector2(x + 9, y + 17), Vector2(x, y + 26), Vector2(x - 9, y + 17)]),
			UITheme.GOLD)
		y += UIDraw.paragraph(self, Vector2(x + 26, y), pt, tw - 26, UITheme.FS_BODY, UITheme.PARCHMENT) + 24


func _plate(c: Vector2, icon: StringName, team: int, hp: float, morale: float, mcol: Color, label: String) -> void:
	GameIcon.roundel(self, icon, c, 40, UITheme.team_color(team))
	UIDraw.bar(self, Rect2(c.x - 60, c.y + 52, 120, 12), hp, UITheme.ramp(hp))
	UIDraw.bar(self, Rect2(c.x - 60, c.y + 68, 120, 10), morale, mcol, 4)
	UITheme.text(self, Vector2(c.x - 90, c.y + 86), label, UITheme.FS_SMALL, mcol.lightened(0.25), HORIZONTAL_ALIGNMENT_CENTER, 180, true)


func _arrow(a: Vector2, b: Vector2, col: Color, w: float = 5.0) -> void:
	var d := (b - a).normalized()
	var n := Vector2(-d.y, d.x)
	draw_line(a, b - d * 14, col, w, true)
	draw_colored_polygon(PackedVector2Array([b, b - d * 22 + n * 12, b - d * 22 - n * 12]), col)


func _men(c: Vector2, cols: int, rows: int, col: Color, gap: float = 20.0) -> void:
	for r in rows:
		for i in cols:
			draw_circle(c + Vector2((i - (cols - 1) * 0.5) * gap, (r - (rows - 1) * 0.5) * gap), 7.0, col, true, -1.0, true)


func _draw_art(id: StringName, r: Rect2) -> void:
	var c := r.get_center()
	var t := Time.get_ticks_msec() * 0.001
	var own := UITheme.team_color_light(0)
	var foe := UITheme.team_color_light(1)
	match id:
		&"holdings":
			# Three pennons: ours, unclaimed, theirs; a ring with our men raising the middle one.
			var xs := [r.position.x + 110, c.x, r.end.x - 110]
			var cols := [own, UITheme.PARCHMENT_DIM, foe]
			var labels := ["Yours", "Unclaimed", "Theirs"]
			for i in 3:
				var base := Vector2(xs[i], c.y - 20)
				var lift := 0.0 if i != 1 else 34.0 * (0.5 + 0.5 * sin(t * 1.5))
				draw_line(base, base + Vector2(0, -120), UITheme.PARCHMENT_DARK, 4.0)
				var top := base + Vector2(0, -120 + (60.0 - lift if i == 1 else 0.0))
				draw_colored_polygon(PackedVector2Array([top, top + Vector2(62, 18), top + Vector2(0, 36)]),
					own if i == 1 else cols[i])
				UITheme.text(self, Vector2(xs[i] - 80, c.y - 8), labels[i], UITheme.FS_SMALL, cols[i], HORIZONTAL_ALIGNMENT_CENTER, 160, true)
			draw_arc(Vector2(c.x, c.y + 110), 86, 0, TAU, 48, Color(own, 0.8), 3.0, true)
			_men(Vector2(c.x, c.y + 110), 6, 2, own)
			GameIcon.paint(self, &"gold", Rect2(r.position.x + 70, c.y + 80, 44, 44), Defs.RESOURCE_COLORS[&"gold"])
			GameIcon.paint(self, &"food", Rect2(r.position.x + 122, c.y + 80, 44, 44), Defs.RESOURCE_COLORS[&"food"])
			UITheme.text(self, Vector2(r.position.x + 30, c.y + 132), "Income", UITheme.FS_SMALL, UITheme.GOLD,
				HORIZONTAL_ALIGNMENT_CENTER, 180)
			GameIcon.paint(self, &"star", Rect2(r.end.x - 142, c.y + 80, 44, 44), UITheme.GOLD_BRIGHT)
			UITheme.text(self, Vector2(r.end.x - 210, c.y + 132), "Edicts", UITheme.FS_SMALL, UITheme.GOLD,
				HORIZONTAL_ALIGNMENT_CENTER, 180)
		&"morale":
			_plate(Vector2(r.position.x + 90, c.y - 60), &"sword", 0, 0.9, 0.85, UITheme.good(), "Steady")
			_plate(Vector2(c.x, c.y - 60), &"spear", 0, 0.55, 0.3, UITheme.caution(), "Wavering")
			_plate(Vector2(r.end.x - 90, c.y - 60), &"bow", 0, 0.25, 0.08, UITheme.warn(), "Routing")
			GameIcon.paint(self, &"flag", Rect2(r.end.x - 60, c.y - 130, 34, 34), UITheme.warn())
			_arrow(Vector2(r.position.x + 150, c.y - 60), Vector2(c.x - 60, c.y - 60), UITheme.PARCHMENT_DARK, 3.0)
			_arrow(Vector2(c.x + 60, c.y - 60), Vector2(r.end.x - 150, c.y - 60), UITheme.PARCHMENT_DARK, 3.0)
			GameIcon.roundel(self, &"crown", Vector2(c.x, r.end.y - 70), 34, UITheme.team_color(0))
			draw_arc(Vector2(c.x, r.end.y - 70), 60 + 8 * sin(t * 2.0), 0, TAU, 40, Color(UITheme.GOLD, 0.7), 2.0, true)
			UITheme.text(self, Vector2(c.x + 80, r.end.y - 84), "Banner Lord rallies", UITheme.FS_SMALL, UITheme.GOLD)
		&"flank":
			_men(Vector2(c.x, c.y - 30), 9, 2, foe)
			GameIcon.paint(self, &"form_wall", Rect2(c.x - 24, c.y - 120, 48, 48), foe)
			_men(Vector2(c.x, c.y + 130), 9, 2, own)
			_arrow(Vector2(c.x, c.y + 100), Vector2(c.x, c.y + 6), own)
			UITheme.text(self, Vector2(c.x + 16, c.y + 40), "Pin", UITheme.FS_SMALL, own, HORIZONTAL_ALIGNMENT_LEFT, -1, true)
			var k := 0.5 + 0.5 * sin(t * 2.0)
			GameIcon.roundel(self, &"horse", Vector2(r.end.x - 60, c.y + 130), 30, UITheme.team_color(0))
			draw_arc(Vector2(r.end.x - 150, c.y + 100), 130, -PI * 0.5, 0.0, 20, UITheme.warn(), 5.0, true)
			_arrow(Vector2(r.end.x - 150, c.y - 30), Vector2(c.x + 110 + 10 * k, c.y - 30), UITheme.warn())
			UITheme.text(self, Vector2(r.end.x - 190, c.y - 76), "Flank!", UITheme.FS_BODY, UITheme.warn().lightened(0.2),
				HORIZONTAL_ALIGNMENT_LEFT, -1, true)
		&"supply":
			var keep := Vector2(r.position.x + 80, c.y)
			var depot := Vector2(r.end.x - 170, c.y)
			draw_circle(keep, 110, Color(UITheme.good(), 0.10))
			draw_arc(keep, 110, 0, TAU, 48, UITheme.good(), 2.0, true)
			draw_circle(depot, 130, Color(UITheme.good(), 0.10))
			draw_arc(depot, 130, 0, TAU, 48, UITheme.good(), 2.0, true)
			GameIcon.roundel(self, &"keep", keep, 36, UITheme.team_color(0))
			GameIcon.roundel(self, &"cart", depot, 30, UITheme.team_color(0))
			var f := fposmod(t * 0.25, 1.0)
			draw_dashed_line(keep + Vector2(40, 0), depot - Vector2(34, 0), UITheme.GOLD, 3.0, 12.0)
			GameIcon.paint(self, &"cart", Rect2(keep.lerp(depot, f) - Vector2(18, 44), Vector2(36, 36)), UITheme.GOLD_BRIGHT)
			_men(depot + Vector2(40, 70), 4, 2, own, 18)
			GameIcon.paint(self, &"supply", Rect2(depot.x + 84, depot.y + 52, 28, 28), UITheme.good())
			_men(Vector2(c.x - 30, r.end.y - 40), 4, 2, own.darkened(0.3), 18)
			GameIcon.paint(self, &"warning", Rect2(c.x + 14, r.end.y - 58, 30, 30), UITheme.warn())
			UITheme.text(self, Vector2(c.x + 50, r.end.y - 56), "Out of range", UITheme.FS_SMALL, UITheme.warn().lightened(0.2))
		&"build":
			var gy := c.y + 110
			draw_line(Vector2(r.position.x, gy), Vector2(r.end.x, gy), UITheme.PARCHMENT_DARK, 3.0)
			GameIcon.paint(self, &"house", Rect2(r.position.x + 10, gy - 150, 150, 150), UITheme.PARCHMENT)
			GameIcon.paint(self, &"hammer", Rect2(r.position.x + 150, gy - 190 + 10 * sin(t * 6.0), 60, 60), UITheme.GOLD_BRIGHT)
			UIDraw.bar(self, Rect2(r.position.x + 20, gy - 180, 120, 12), fposmod(t * 0.2, 1.0), UITheme.GOLD)
			for i in 4:
				GameIcon.paint(self, &"palisade", Rect2(c.x - 30 + i * 66, gy - 70, 70, 70), UITheme.PARCHMENT_DIM)
			GameIcon.paint(self, &"gate", Rect2(r.end.x - 78, gy - 96, 96, 96), UITheme.PARCHMENT)
			for i in 3:
				GameIcon.roundel(self, &"hammer", Vector2(r.position.x + 60 + i * 70, gy + 60), 24, UITheme.team_color(0))
			var res_x := c.x + 40
			for rk in Defs.RESOURCES:
				GameIcon.paint(self, rk, Rect2(res_x, gy + 40, 40, 40), Defs.RESOURCE_COLORS[rk].lightened(0.2))
				res_x += 52
		&"siege":
			var gy2 := c.y + 110
			draw_line(Vector2(r.position.x, gy2), Vector2(r.end.x, gy2), UITheme.PARCHMENT_DARK, 3.0)
			GameIcon.paint(self, &"catapult", Rect2(r.position.x + 10, gy2 - 130, 130, 130), own)
			GameIcon.paint(self, &"wall", Rect2(c.x + 20, gy2 - 120, 130, 130), UITheme.PARCHMENT_DIM)
			GameIcon.paint(self, &"house", Rect2(r.end.x - 120, gy2 - 104, 110, 110), UITheme.PARCHMENT_DIM)
			GameIcon.paint(self, &"fire", Rect2(r.end.x - 96, gy2 - 190 - 6 * sin(t * 7.0), 64, 70), UITheme.warn())
			var f2 := fposmod(t * 0.5, 1.0)
			var a := Vector2(r.position.x + 40, gy2 - 120)
			var b := Vector2(c.x + 80, gy2 - 100)
			for i in 12:
				var u := i / 11.0
				draw_circle(a.lerp(b, u) - Vector2(0, sin(u * PI) * 170), 2.5, Color(UITheme.PARCHMENT_DARK, 0.8))
			draw_circle(a.lerp(b, f2) - Vector2(0, sin(f2 * PI) * 170), 11, UITheme.PARCHMENT)
			GameIcon.paint(self, &"ram", Rect2(r.position.x + 40, gy2 + 20, 90, 90), own)
			_arrow(Vector2(r.position.x + 140, gy2 + 70), Vector2(c.x - 10, gy2 + 70), own, 4.0)
			GameIcon.paint(self, &"gate", Rect2(c.x, gy2 + 22, 90, 90), UITheme.PARCHMENT_DIM)
