extends CanvasLayer
## Screen-space rubber band for mouse box selection. The only 2D element the
## PlayerController draws itself; everything else on screen belongs to the HUD.

var _rect_node: Control
var _rect: Rect2 = Rect2()
var _shown: bool = false


func _init() -> void:
	name = "DragBox"
	layer = 0
	_rect_node = Control.new()
	_rect_node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect_node.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect_node.draw.connect(_on_draw)
	add_child(_rect_node)


func set_box(shown: bool, from: Vector2, to: Vector2) -> void:
	var r := Rect2(from, to - from).abs()
	if shown == _shown and (not shown or r == _rect):
		return
	_shown = shown
	_rect = r
	_rect_node.queue_redraw()


func _on_draw() -> void:
	if not _shown:
		return
	_rect_node.draw_rect(_rect, Color(0.55, 0.85, 1.0, 0.12), true)
	_rect_node.draw_rect(_rect, Color(0.75, 0.92, 1.0, 0.9), false, 1.5)
