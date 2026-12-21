extends Control
## Announcement banner (top centre): match-shaping news raised on
## Events.announcement(title, text, kind, pos) by the MatchDirector and the AI
## (events, edicts, domination, war horns). One at a time, queued, each on screen
## for a few seconds; identical news within REPEAT_GUARD seconds is dropped and the
## queue is short, so it cannot spam. When the news has a place the "jump to alert"
## glyph (D-pad down / Space) is shown: the emitter also raises a silent
## Events.alert with that position, which is what the PlayerController jumps to.

const WIDTH := 760.0
const HEIGHT := 108.0
const LIFE := 6.5
const MAX_QUEUE := 3
const REPEAT_GUARD := 20.0

var player = null

var _queue: Array = []           # [{title, text, kind, pos}]
var _cur: Dictionary = {}
var _age := 0.0
var _recent: Dictionary = {}     # "title|text" -> msec shown
var _shown_total := 0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	Events.announcement.connect(_on_announcement)
	Events.input_device_changed.connect(func(_d: StringName) -> void: queue_redraw())


func is_showing() -> bool:
	return not _cur.is_empty()


func get_current_title() -> String:
	return _cur.get("title", "")


func get_queue_size() -> int:
	return _queue.size()


func get_shown_total() -> int:
	return _shown_total


func clear() -> void:
	_queue.clear()
	_cur = {}
	queue_redraw()


func _on_announcement(title: String, text: String, kind: StringName, pos: Vector3) -> void:
	var key := title + "|" + text
	var now := Time.get_ticks_msec()
	if _recent.has(key) and now - int(_recent[key]) < int(REPEAT_GUARD * 1000.0):
		return
	_recent[key] = now
	var item := {title = title, text = text, kind = kind, pos = pos}
	if _cur.is_empty():
		_show(item)
		return
	# Warnings jump the queue; the oldest ordinary news is dropped when it is full.
	if kind == &"warn":
		_queue.push_front(item)
	else:
		_queue.append(item)
	while _queue.size() > MAX_QUEUE:
		_queue.pop_back()


func _show(item: Dictionary) -> void:
	_cur = item
	_age = 0.0
	_shown_total += 1
	UITheme.sfx(&"open")
	queue_redraw()


func _process(delta: float) -> void:
	if _cur.is_empty():
		return
	_age += delta
	# Make room sooner when more news is waiting.
	var life := LIFE if _queue.is_empty() else LIFE * 0.6
	if _age >= life:
		_cur = {}
		if not _queue.is_empty():
			_show(_queue.pop_front())
	queue_redraw()


static func _accent(kind: StringName) -> Color:
	match kind:
		&"warn":
			return UITheme.warn()
		&"good":
			return UITheme.good()
		&"edict":
			return UITheme.GOLD_BRIGHT
	return UITheme.INFO


static func _icon(kind: StringName) -> StringName:
	match kind:
		&"warn":
			return &"warning"
		&"good":
			return &"check"
		&"edict":
			return &"star"
	return &"flag"


func _draw() -> void:
	if _cur.is_empty():
		return
	var life := LIFE if _queue.is_empty() else LIFE * 0.6
	var a := clampf(_age / 0.25, 0.0, 1.0) * clampf((life - _age) / 0.6, 0.0, 1.0)
	var col := _accent(_cur.kind)
	var x0 := (size.x - WIDTH) * 0.5
	var drop := (1.0 - clampf(_age / 0.25, 0.0, 1.0)) * -24.0
	var r := Rect2(x0, drop, WIDTH, HEIGHT)
	UIDraw.panel(self, r, &"panel", a)
	draw_rect(Rect2(r.position + Vector2(3, 3), Vector2(WIDTH - 6, 5)), Color(col, a))
	GameIcon.roundel(self, _icon(_cur.kind), r.position + Vector2(48, HEIGHT * 0.5 + 3), 26, Color(col.darkened(0.45), a),
		Color(UITheme.PARCHMENT, a))
	var has_pos: bool = _cur.pos != Vector3.ZERO
	var jump := UITheme.glyph(&"jump_to_alert") if has_pos else &""
	var gw := GlyphIcon.width_of(jump, 38) if jump != &"" else 0.0
	var hint_w := (gw + 16.0 + UITheme.text_size("Go", UITheme.FS_TINY, true).x + 14.0) if gw > 0.0 else 0.0
	var tx := r.position.x + 90.0
	var tw := WIDTH - 90.0 - 18.0 - hint_w
	UITheme.text(self, Vector2(tx, r.position.y + 12), UITheme.fit(_cur.title, tw, UITheme.FS_BODY, true), UITheme.FS_BODY,
		Color(col.lerp(UITheme.PARCHMENT, 0.35), a), HORIZONTAL_ALIGNMENT_LEFT, -1, true)
	var lines := UIDraw.wrap_text(_cur.text, tw, UITheme.FS_TINY)
	var lh := UITheme.line_height(UITheme.FS_TINY)
	for i in mini(2, lines.size()):
		var s: String = lines[i]
		if i == 1 and lines.size() > 2:
			s = UITheme.fit(s + " …", tw, UITheme.FS_TINY)
		UITheme.text(self, Vector2(tx, r.position.y + 46 + i * lh), s, UITheme.FS_TINY, Color(UITheme.PARCHMENT, a))
	if gw > 0.0:
		var gc := Vector2(r.end.x - 18 - gw * 0.5, r.position.y + HEIGHT * 0.5 + 3)
		GlyphIcon.paint(self, jump, gc, 38, false, false, a)
		UITheme.text(self, Vector2(gc.x - gw * 0.5 - 8 - UITheme.text_size("Go", UITheme.FS_TINY, true).x, gc.y - lh * 0.5), "Go",
			UITheme.FS_TINY, Color(UITheme.PARCHMENT_DIM, a), HORIZONTAL_ALIGNMENT_LEFT, -1, true)
