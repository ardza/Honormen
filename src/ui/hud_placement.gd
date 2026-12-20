extends Control
## Placement readout (top centre) while the player is placing a building or
## dragging a wall: name, cost (shortfalls flagged), and why the spot is
## invalid. Reads player.mode and, when available, player.get_placement_state()
## -> {def_id?, ok|valid?, reason?, cost?, count?}.

const WIDTH := 620.0
const HEIGHT := 104.0

var player = null

var _def_id: StringName = &""
var _active := false
var _state: Dictionary = {}
var _timer := 0.0
var _seen_mode := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func _ready() -> void:
	Events.placement_started.connect(_on_started)
	Events.placement_ended.connect(_on_ended)
	Events.input_device_changed.connect(func(_d: StringName) -> void: queue_redraw())


func is_active() -> bool:
	return _active


func get_def_id() -> StringName:
	return _def_id


func _on_started(def_id: StringName) -> void:
	_def_id = def_id
	_active = true
	_seen_mode = false
	_state = {}
	_poll()


func _on_ended(_placed: bool) -> void:
	_active = false
	_seen_mode = false
	visible = false


func _mode() -> StringName:
	if player == null or not is_instance_valid(player):
		return &""
	var m = player.get("mode")
	return m if m != null else &""


func _process(delta: float) -> void:
	_timer += delta
	if _timer < 0.1:
		return
	_timer = 0.0
	_poll()


func _poll() -> void:
	var m := _mode()
	var placing := m == &"placing" or m == &"wall_drag"
	if placing:
		_active = true
		_seen_mode = true
	elif _active and _seen_mode:
		# The controller left placement without emitting placement_ended.
		_active = false
		_seen_mode = false
	if _active and player != null and is_instance_valid(player) and player.has_method("get_placement_state"):
		var st = player.get_placement_state()
		if st is Dictionary:
			_state = st
			if st.has("def_id") and StringName(st.def_id) != &"":
				_def_id = StringName(st.def_id)
	visible = _active and _def_id != &""
	if visible:
		queue_redraw()


func _draw() -> void:
	var d: Dictionary = Defs.building(_def_id)
	if d.is_empty():
		d = Defs.any(_def_id)
	var ok := bool(_state.get("ok", _state.get("valid", true)))
	var reason := String(_state.get("reason", ""))
	var cost: Dictionary = _state.get("cost", d.get("cost", {})) if _state.get("cost", d.get("cost", {})) is Dictionary else {}
	var count := int(_state.get("count", 0))
	var team_state = Game.team(Game.player_team) if Game.in_match else null
	var r := Rect2(Vector2.ZERO, size)
	UIDraw.panel(self, r, &"panel")
	if not ok:
		draw_rect(r.grow(-2), Color(UITheme.warn(), 0.9), false, 2.0)
	GameIcon.roundel(self, d.get("icon", &""), Vector2(52, HEIGHT * 0.5), 34, UITheme.team_color(Game.player_team))
	var title := "Place %s" % d.get("name", String(_def_id).capitalize())
	if count > 1:
		title += "  ×%d" % count
	UITheme.text(self, Vector2(102, 12), UITheme.fit(title, 330, UITheme.FS_BODY, true), UITheme.FS_BODY, UITheme.GOLD_BRIGHT,
		HORIZONTAL_ALIGNMENT_LEFT, -1, true)
	UIDraw.cost(self, Vector2(102, 48), cost, team_state, UITheme.FS_SMALL)
	# Rotate hint (walls rotate by dragging).
	if _mode() != &"wall_drag":
		var gx := size.x - 20.0
		for a in [&"rotate_right", &"rotate_left"]:
			var g := UITheme.glyph(a)
			var gw := GlyphIcon.width_of(g, 32)
			if gw > 0.0:
				GlyphIcon.paint(self, g, Vector2(gx - gw * 0.5, 30), 32)
				gx -= gw + 6
		if gx < size.x - 20.0:
			var tw := UITheme.text_size("Rotate", UITheme.FS_TINY).x
			UITheme.text(self, Vector2(gx - tw - 4, 30 - UITheme.line_height(UITheme.FS_TINY) * 0.5), "Rotate", UITheme.FS_TINY,
				UITheme.PARCHMENT_DIM)
	if not ok or reason != "":
		var msg := reason if reason != "" else "Cannot build here"
		GameIcon.paint(self, &"warning", Rect2(size.x - 54 - minf(UITheme.text_size(msg, UITheme.FS_SMALL, true).x, 300), 62, 26, 26),
			UITheme.warn())
		UITheme.text(self, Vector2(size.x - 320, 62), UITheme.fit(msg, 300, UITheme.FS_SMALL, true), UITheme.FS_SMALL,
			UITheme.warn().lightened(0.25), HORIZONTAL_ALIGNMENT_RIGHT, 300, true)
	elif team_state != null and not team_state.can_afford(cost):
		UITheme.text(self, Vector2(size.x - 320, 62), "Not enough %s" % Defs.RESOURCE_NAMES.get(team_state.missing_for(cost), "resources"),
			UITheme.FS_SMALL, UITheme.warn().lightened(0.25), HORIZONTAL_ALIGNMENT_RIGHT, 300, true)
