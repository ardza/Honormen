extends Control
## World-space labels over the control points on screen: name, what it pays, and
## a capture meter in the colour of whoever is raising their banner. Purely a
## projection of MatchDirector state; draws nothing without a camera (headless).

var player = null
var avoid: Rect2 = Rect2()       # screen rect the labels must not cover (the banner)

var _labels: Array = []          # [{pos: Vector2, name, income, team, banner, progress, contested}]


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func get_label_count() -> int:
	return _labels.size()


func _process(_delta: float) -> void:
	var had := not _labels.is_empty()
	_labels = []
	var d = null
	if Game.in_match and Game.rules != null and is_instance_valid(Game.rules):
		d = Game.rules.get("director")
	var cam := get_viewport().get_camera_3d() if get_viewport() != null else null
	if d != null and cam != null and not Game.headless:
		var view := Rect2(Vector2.ZERO, size).grow(-40.0)
		for p in d.get_points():
			if not p.is_known_to_player():
				continue
			var world_pos: Vector3 = p.get_center() + Vector3(0, 9.5, 0)
			if cam.is_position_behind(world_pos):
				continue
			var sp := cam.unproject_position(world_pos)
			if not view.has_point(sp):
				continue
			_labels.append({pos = sp, name = p.get_display_name(), income = p.get_income_text(), team = p.team,
				banner = p.get_banner_team(), progress = p.progress, contested = p.contested})
	if had or not _labels.is_empty():
		queue_redraw()


func _draw() -> void:
	for l in _labels:
		var team: int = int(l.team)
		var banner: int = int(l.banner)
		var col := UITheme.team_color_light(banner) if banner >= 0 else UITheme.PARCHMENT_DIM
		var title: String = l.name
		var owner_text := UITheme.team_name(team) if team >= 0 else ("Contested" if bool(l.contested) else "Unclaimed")
		var w := maxf(190.0, maxf(UITheme.text_size(title, UITheme.FS_SMALL, true).x,
				UITheme.text_size(l.income, UITheme.FS_TINY).x) + 28.0)
		var r := Rect2(l.pos.x - w * 0.5, l.pos.y - 78.0, w, 78.0)
		if avoid.size.x > 0.0 and avoid.intersects(Rect2(r.position + global_position, r.size)):
			continue
		UITheme.named_box(&"plate").draw(get_canvas_item(), r)
		draw_rect(Rect2(r.position, Vector2(5, r.size.y)), col)
		UITheme.text(self, Vector2(r.position.x, r.position.y + 3), title, UITheme.FS_SMALL, col, HORIZONTAL_ALIGNMENT_CENTER, w, true)
		UITheme.text(self, Vector2(r.position.x, r.position.y + 28), l.income, UITheme.FS_TINY, UITheme.PARCHMENT,
			HORIZONTAL_ALIGNMENT_CENTER, w)
		var prog: float = clampf(float(l.progress), 0.0, 1.0)
		if prog > 0.0 and prog < 1.0 or bool(l.contested):
			UIDraw.bar(self, Rect2(r.position.x + 14, r.position.y + 55, w - 28, 12), prog,
				UITheme.caution() if bool(l.contested) else col, 4)
		else:
			UITheme.text(self, Vector2(r.position.x, r.position.y + 51), owner_text, UITheme.FS_TINY,
				UITheme.PARCHMENT_DIM if team < 0 else col, HORIZONTAL_ALIGNMENT_CENTER, w)
