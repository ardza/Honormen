class_name UIPromptBar
extends Control
## Button-prompt strip: glyph + label per entry, re-resolved for the active
## device every draw so it flips instantly between DualSense and KBM glyphs.
## Items: [{action: StringName, label: String, hold: bool, glyph?: StringName}]
## `vertical` stacks rows bottom-up, right aligned (in-match context prompts);
## otherwise a single centred/right-aligned row (menu footers).

var vertical: bool = false
var glyph_height: float = 40.0
var font_size: int = UITheme.FS_BODY
var max_rows: int = 6
var align_right: bool = true
var chips: bool = true

var _items: Array = []
var _fade := 1.0


func _init(p_vertical: bool = false) -> void:
	vertical = p_vertical
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	Events.input_device_changed.connect(_on_device_changed)


func _on_device_changed(_device: StringName) -> void:
	_relayout()


func set_prompts(items: Array) -> void:
	_items = []
	for it in items:
		if it is Dictionary and (it.has("action") or it.has("glyph")):
			_items.append(it)
	_relayout()


func get_count() -> int:
	return _items.size()


func get_prompts() -> Array:
	return _items


## Glyph id currently shown for entry `index` (for tests / debugging).
func get_glyph(index: int) -> StringName:
	if index < 0 or index >= _items.size():
		return &""
	return _glyph_of(_items[index])


func _glyph_of(it: Dictionary) -> StringName:
	if it.has("glyph") and StringName(it.glyph) != &"":
		return StringName(it.glyph)
	return UITheme.glyph(StringName(it.get("action", &"")))


func _label_of(it: Dictionary) -> String:
	var s := String(it.get("label", ""))
	return s


func _entry_width(it: Dictionary) -> float:
	var g := _glyph_of(it)
	var w := GlyphIcon.width_of(g, glyph_height, bool(it.get("hold", false)))
	var tw := UITheme.text_size(_label_of(it), font_size).x
	if bool(it.get("hold", false)):
		tw += UITheme.text_size("Hold  ", UITheme.FS_TINY).x
	return w + (10.0 if w > 0.0 else 0.0) + tw + 28.0


func _row_h() -> float:
	return glyph_height + 12.0


func _relayout() -> void:
	var n := _items.size()
	if n == 0:
		custom_minimum_size = Vector2.ZERO
	elif vertical:
		var cols := int(ceil(n / float(max_rows)))
		var col_w := 0.0
		for it in _items:
			col_w = maxf(col_w, _entry_width(it))
		custom_minimum_size = Vector2.ZERO   # owner gives it a fixed box; rows are bottom/right aligned inside
	else:
		var w := 0.0
		for it in _items:
			w += _entry_width(it) + 14.0
		custom_minimum_size = Vector2(w, _row_h())
	queue_redraw()


func _draw_entry(it: Dictionary, pos: Vector2, w: float) -> void:
	var h := _row_h()
	if chips:
		UIDraw.panel(self, Rect2(pos, Vector2(w, h)), &"chip")
	var hold := bool(it.get("hold", false))
	var g := _glyph_of(it)
	var gw := GlyphIcon.width_of(g, glyph_height, hold)
	var x := pos.x + 12.0
	if gw > 0.0:
		GlyphIcon.paint(self, g, Vector2(x + gw * 0.5, pos.y + h * 0.5), glyph_height, hold)
		x += gw + 10.0
	var lh := UITheme.line_height(font_size)
	if hold:
		var tiny_lh := UITheme.line_height(UITheme.FS_TINY)
		UITheme.text(self, Vector2(x, pos.y + (h - tiny_lh) * 0.5 + 1), "Hold", UITheme.FS_TINY, GlyphIcon.HOLD_COLOR,
			HORIZONTAL_ALIGNMENT_LEFT, -1, true, 3)
		x += UITheme.text_size("Hold  ", UITheme.FS_TINY).x
	UITheme.text(self, Vector2(x, pos.y + (h - lh) * 0.5), _label_of(it), font_size, UITheme.PARCHMENT,
		HORIZONTAL_ALIGNMENT_LEFT, -1, false, 4)


func _draw() -> void:
	var n := _items.size()
	if n == 0:
		return
	if vertical:
		var col_w := 0.0
		for it in _items:
			col_w = maxf(col_w, _entry_width(it))
		var step := _row_h() + 6.0
		for i in n:
			var col := i / max_rows
			var row := i % max_rows
			var w := _entry_width(_items[i])
			var x := size.x - col * (col_w + 8.0) - w if align_right else col * (col_w + 8.0)
			var rows_in_col := mini(max_rows, n - col * max_rows)
			var y := size.y - (rows_in_col - row) * step + 6.0
			_draw_entry(_items[i], Vector2(x, y), w)
	else:
		var total := 0.0
		for it in _items:
			total += _entry_width(it) + 14.0
		total -= 14.0
		var x := size.x - total if align_right else (size.x - total) * 0.5
		for it in _items:
			var w := _entry_width(it)
			_draw_entry(it, Vector2(x, (size.y - _row_h()) * 0.5), w)
			x += w + 14.0
