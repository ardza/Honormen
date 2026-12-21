extends Control
## Corner minimap: framed MapView. Mouse click / drag moves the camera
## (player.focus_on). Alerts with a position ping here.

const MapView := preload("res://src/ui/hud_map_view.gd")
const FRAME := 8.0

var player = null:
	set(v):
		player = v
		if map:
			map.player = v
var map: Control

var _dragging := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	map = MapView.new()
	map.name = "Map"
	add_child(map)
	map.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, int(FRAME))


func _ready() -> void:
	Events.alert.connect(_on_alert)
	Events.input_device_changed.connect(func(_d: StringName) -> void: queue_redraw())


static func alert_color(kind: StringName) -> Color:
	match kind:
		&"under_attack", &"supply_cart_lost", &"squad_routed", &"holding_lost":
			return UITheme.warn()
		&"supply_low":
			return UITheme.caution()
		&"building_complete", &"unit_trained", &"research_done", &"holding_won":
			return UITheme.good()
	return UITheme.PARCHMENT


func _on_alert(kind: StringName, _text: String, pos: Vector3) -> void:
	if pos != Vector3.ZERO and pos.is_finite():
		map.add_ping(pos, alert_color(kind))


func get_ping_count() -> int:
	return map.get_ping_count()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
		if event.pressed:
			_focus(event.position)
		accept_event()
	elif event is InputEventMouseMotion and _dragging:
		_focus(event.position)
		accept_event()


func _focus(local: Vector2) -> void:
	var w: Vector3 = map.map_to_world(local - map.position)
	if player != null and is_instance_valid(player) and player.has_method("focus_on"):
		player.focus_on(w)
	else:
		Events.camera_focus_requested.emit(w)


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	UITheme.box(UITheme.OAK_DARK, UITheme.GOLD_DIM, 2, 6, 0, 8).draw(get_canvas_item(), r)
	draw_rect(r.grow(-FRAME + 1), Color(0, 0, 0, 0.9), false, 2.0)
	UIDraw.corners(self, r.grow(-3), 16, UITheme.GOLD, 2.0)
	# Tactical-map hint on the frame.
	var g := UITheme.glyph(&"tactical_map")
	if g != &"":
		var gw := GlyphIcon.width_of(g, 30)
		var c := Vector2(size.x - gw * 0.5 - 2, -18)
		var tw := UITheme.text_size("Map", UITheme.FS_TINY, true).x
		UITheme.named_box(&"chip").draw(get_canvas_item(), Rect2(c.x - gw * 0.5 - tw - 22, c.y - 19, gw + tw + 30, 38))
		GlyphIcon.paint(self, g, c, 30)
		UITheme.text(self, Vector2(c.x - gw * 0.5 - tw - 10, c.y - UITheme.line_height(UITheme.FS_TINY) * 0.5), "Map", UITheme.FS_TINY,
			UITheme.PARCHMENT, HORIZONTAL_ALIGNMENT_LEFT, -1, true)
