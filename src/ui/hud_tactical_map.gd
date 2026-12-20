extends Control
## Full-screen tactical map (action `tactical_map`). Big MapView with legend and
## own supply radii; a map cursor moved with the left stick / D-pad / mouse.
## Cross (ui_accept) or left click jumps the camera there and closes; Circle
## (ui_cancel) or the map button closes. Disables player input while open; the
## match keeps running.

const MapView := preload("res://src/ui/hud_map_view.gd")
const CURSOR_SPEED := 620.0   # px / s at full stick

var player = null:
	set(v):
		player = v
		if map:
			map.player = v
var map: Control

var _open := false
var _cursor := Vector2.ZERO      # map-local px
var _anim := 0.0
var _map_rect := Rect2()
var _footer: UIPromptBar
var _overlay: Control


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	map = MapView.new()
	map.detailed = true
	map.show_supply = true
	add_child(map)
	_overlay = Control.new()
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_overlay)
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.draw.connect(_draw_cursor)
	_footer = UIPromptBar.new(false)
	_footer.align_right = false
	add_child(_footer)


func _ready() -> void:
	resized.connect(_layout)
	Events.alert.connect(_on_alert)
	Events.match_ended.connect(func(_w: int, _r: String) -> void: close())
	_footer.set_prompts([{glyph = &"", action = &"ui_nav", label = "Move cursor"},
		{action = &"ui_accept", label = "Jump camera here"}, {action = &"ui_cancel", label = "Close"}])
	_layout()


func _on_alert(kind: StringName, _text: String, pos: Vector3) -> void:
	if pos != Vector3.ZERO and pos.is_finite():
		map.add_ping(pos, preload("res://src/ui/hud_minimap.gd").alert_color(kind))


func _layout() -> void:
	var side := minf(size.y - 210.0, size.x - 560.0)
	side = maxf(side, 200.0)
	_map_rect = Rect2(Vector2((size.x - side - 380.0) * 0.5, 104.0), Vector2(side, side))
	map.position = _map_rect.position
	map.size = _map_rect.size
	_footer.position = Vector2(0, size.y - 78)
	_footer.size = Vector2(size.x, 56)
	queue_redraw()


func is_open() -> bool:
	return _open


## World position under the map cursor.
func get_cursor_world() -> Vector3:
	return map.map_to_world(_cursor)


func set_cursor_world(pos: Vector3) -> void:
	_cursor = map.world_to_map(pos)


func open() -> void:
	if _open:
		return
	_open = true
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_anim = 0.0
	_layout()
	if player != null and is_instance_valid(player):
		if player.has_method("set_input_enabled"):
			player.set_input_enabled(false)
		var start = null
		if player.has_method("get_view_corners"):
			var corners: PackedVector3Array = player.get_view_corners()
			if corners.size() >= 3:
				var sum := Vector3.ZERO
				for c in corners:
					sum += c
				start = sum / corners.size()
		if start == null and player.get("camera") != null and is_instance_valid(player.camera):
			start = player.camera.global_position
		if start != null:
			_cursor = map.world_to_map(start).clamp(Vector2.ZERO, map.size)
	if _cursor == Vector2.ZERO:
		_cursor = map.size * 0.5
	map.refresh()
	UITheme.sfx(&"open")


func close() -> void:
	if not _open:
		return
	_open = false
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if player != null and is_instance_valid(player) and player.has_method("set_input_enabled"):
		player.set_input_enabled(true)
	UITheme.sfx(&"back")


## Jumps the camera to the cursor and closes.
func confirm() -> void:
	var w := get_cursor_world()
	if player != null and is_instance_valid(player) and player.has_method("focus_on"):
		player.focus_on(w)
	else:
		Events.camera_focus_requested.emit(w)
	UITheme.sfx(&"select")
	close()


func _exit_tree() -> void:
	if _open and player != null and is_instance_valid(player) and player.has_method("set_input_enabled"):
		player.set_input_enabled(true)


func _input(event: InputEvent) -> void:
	if not _open:
		return
	if event.is_action_pressed(&"ui_accept"):
		confirm()
	elif event.is_action_pressed(&"ui_cancel") or UITheme.pressed(event, &"tactical_map") or UITheme.pressed(event, &"pause"):
		close()
	elif event is InputEventMouseMotion:
		var local: Vector2 = event.position - _map_rect.position
		if Rect2(Vector2.ZERO, _map_rect.size).has_point(local):
			_cursor = local
		return
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var local2: Vector2 = event.position - _map_rect.position
		if Rect2(Vector2.ZERO, _map_rect.size).has_point(local2):
			_cursor = local2
			confirm()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		close()
	else:
		return
	get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if not _open:
		return
	_anim = minf(1.0, _anim + delta * 8.0)
	modulate.a = _anim
	var v := Vector2(UITheme.action_strength(&"ui_left", &"ui_right"), UITheme.action_strength(&"ui_up", &"ui_down"))
	if InputMap.has_action(&"cam_left"):
		var cv := Vector2(UITheme.action_strength(&"cam_left", &"cam_right"), UITheme.action_strength(&"cam_up", &"cam_down"))
		if cv.length_squared() > v.length_squared():
			v = cv
	if v.length() > 1.0:
		v = v.normalized()
	if v.length_squared() > 0.01:
		_cursor = (_cursor + v * CURSOR_SPEED * delta * (map.size.x / 760.0)).clamp(Vector2.ZERO, map.size)
	_overlay.queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(UITheme.INK, 0.95))
	# Title.
	UITheme.text(self, Vector2(0, 26), "Tactical Map", UITheme.FS_HEAD, UITheme.GOLD, HORIZONTAL_ALIGNMENT_CENTER, size.x, true)
	UIDraw.filigree(self, Vector2(size.x * 0.5, 88), 520)
	# Map frame.
	var fr := _map_rect.grow(10)
	UITheme.box(UITheme.OAK_DARK, UITheme.GOLD_DIM, 2, 6, 0, 10).draw(get_canvas_item(), fr)
	UIDraw.corners(self, fr.grow(-3), 26, UITheme.GOLD, 3.0)
	for lbl in [["N", Vector2(_map_rect.get_center().x, fr.position.y - 4)]]:
		UITheme.text(self, lbl[1] - Vector2(20, 26), lbl[0], UITheme.FS_TINY, UITheme.GOLD, HORIZONTAL_ALIGNMENT_CENTER, 40, true)

	# Legend.
	var lx := fr.end.x + 36
	var ly := _map_rect.position.y
	var lw := 330.0
	UIDraw.panel(self, Rect2(lx, ly, lw, 470), &"panel")
	UITheme.text(self, Vector2(lx + 22, ly + 14), "Legend", UITheme.FS_LARGE, UITheme.GOLD, HORIZONTAL_ALIGNMENT_LEFT, -1, true)
	draw_line(Vector2(lx + 20, ly + 58), Vector2(lx + lw - 20, ly + 58), Color(UITheme.GOLD_DIM, 0.8), 2.0)
	var rows := ["Your troops", "Enemy troops", "Buildings", "Your keep", "Resources", "Supply range", "Stores empty", "Camera view", "Alert"]
	var y := ly + 74
	for i in rows.size():
		var c := Vector2(lx + 44, y + 19)
		match i:
			0:
				UIDraw.team_marker(self, c, 8, Game.player_team)
			1:
				var foe: Array[int] = Game.enemies_of(Game.player_team)
				UIDraw.team_marker(self, c, 8, foe[0] if not foe.is_empty() else Game.player_team + 1)
			2:
				draw_rect(Rect2(c - Vector2(9, 9), Vector2(18, 18)).grow(1.5), Color(0, 0, 0, 0.75))
				draw_rect(Rect2(c - Vector2(9, 9), Vector2(18, 18)), UITheme.team_color(Game.player_team).lightened(0.1))
			3:
				draw_rect(Rect2(c - Vector2(8, 8), Vector2(16, 16)), UITheme.team_color(Game.player_team).lightened(0.1))
				draw_rect(Rect2(c - Vector2(11, 11), Vector2(22, 22)), UITheme.GOLD_BRIGHT, false, 2.0)
			4:
				draw_colored_polygon(PackedVector2Array([c + Vector2(0, -8), c + Vector2(8, 0), c + Vector2(0, 8), c + Vector2(-8, 0)]),
					Defs.RESOURCE_COLORS[&"gold"])
			5:
				draw_circle(c, 13, Color(UITheme.good(), 0.15))
				draw_arc(c, 13, 0, TAU, 24, UITheme.good(), 2.0, true)
			6:
				for k in 8:
					draw_arc(c, 13, k * TAU / 8.0, (k + 0.5) * TAU / 8.0, 4, UITheme.warn(), 2.0, true)
			7:
				draw_polyline(PackedVector2Array([c + Vector2(-9, -9), c + Vector2(9, -9), c + Vector2(14, 9), c + Vector2(-14, 9),
					c + Vector2(-9, -9)]), Color.WHITE, 2.0, true)
			8:
				draw_arc(c, 12, 0, TAU, 20, UITheme.warn(), 2.5, true)
				draw_line(c + Vector2(-5, -5), c + Vector2(5, 5), UITheme.warn(), 2.5)
				draw_line(c + Vector2(5, -5), c + Vector2(-5, 5), UITheme.warn(), 2.5)
		UITheme.text(self, Vector2(lx + 78, y + 19 - UITheme.line_height(UITheme.FS_SMALL) * 0.5), rows[i], UITheme.FS_SMALL, UITheme.PARCHMENT)
		y += 42

	# Houses.
	var hy := ly + 490
	UIDraw.panel(self, Rect2(lx, hy, lw, 44 + Game.teams.size() * 48), &"panel")
	var ty := hy + 20
	for t in Game.teams:
		UIDraw.heraldry(self, Rect2(lx + 24, ty - 2, 32, 40), t.id, t.defeated)
		UITheme.text(self, Vector2(lx + 72, ty + 6), t.name + ("  (you)" if t.id == Game.player_team else ""), UITheme.FS_SMALL,
			UITheme.PARCHMENT_DARK if t.defeated else UITheme.team_color_light(t.id), HORIZONTAL_ALIGNMENT_LEFT, -1, t.id == Game.player_team)
		ty += 48



func _draw_cursor() -> void:
	var ci := _overlay
	var p := _map_rect.position + _cursor
	var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.006)
	var r := 18.0 + 3.0 * pulse
	ci.draw_arc(p, r, 0, TAU, 32, Color(0, 0, 0, 0.7), 5.0, true)
	ci.draw_arc(p, r, 0, TAU, 32, UITheme.GOLD_BRIGHT, 2.5, true)
	for d in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
		ci.draw_line(p + d * (r - 7), p + d * (r + 9), Color(0, 0, 0, 0.7), 5.0)
		ci.draw_line(p + d * (r - 6), p + d * (r + 8), UITheme.GOLD_BRIGHT, 2.5)
	ci.draw_circle(p, 2.5, UITheme.GOLD_BRIGHT)
	var g := UITheme.glyph(&"ui_accept")
	var gw := GlyphIcon.width_of(g, 32)
	var side := -1.0 if _cursor.x > _map_rect.size.x - 150 else 1.0
	var gx := p.x + side * (r + 20 + gw * 0.5)
	GlyphIcon.paint(ci, g, Vector2(gx, p.y), 32)
	var tw := UITheme.text_size("Jump", UITheme.FS_TINY, true).x
	var tx := gx + gw * 0.5 + 8 if side > 0 else gx - gw * 0.5 - 8 - tw
	UITheme.text(ci, Vector2(tx, p.y - UITheme.line_height(UITheme.FS_TINY) * 0.5), "Jump", UITheme.FS_TINY, UITheme.PARCHMENT,
		HORIZONTAL_ALIGNMENT_LEFT, -1, true, 5)
