extends Control
## World-space overlays projected to the screen on ONE canvas (no per-unit
## Controls): unit plates above squads (type icon in team colour, health and
## morale bars, low-ammo / low-supply / routing markers), construction and
## production bars above own buildings, health bars on damaged buildings.
## Off-screen entities are culled; enemies hidden by fog are skipped.

const PLATE_W := 50.0

var player = null

var _squads: Array = []
var _buildings: Array = []
var _selected: Dictionary = {}    # instance id -> true
var _timer := 1.0
var _hovered = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	Events.selection_changed.connect(_on_selection_changed)
	Events.hover_changed.connect(func(e) -> void: _hovered = e)


func _on_selection_changed(sel: Array) -> void:
	_selected.clear()
	for e in sel:
		if Game.is_valid_entity(e):
			_selected[e.get_instance_id()] = true


## Number of squads / buildings currently tracked for drawing (after fog filtering).
func get_tracked_count() -> int:
	return _squads.size() + _buildings.size()


func _camera() -> Camera3D:
	if player == null or not is_instance_valid(player):
		return null
	var cam = player.get("camera")
	if cam == null or not is_instance_valid(cam) or not (cam is Camera3D) or not cam.is_inside_tree():
		return null
	return cam


func _process(delta: float) -> void:
	if not Game.in_match:
		return
	_timer += delta
	if _timer >= 0.2:
		_timer = 0.0
		_gather()
	queue_redraw()


func _gather() -> void:
	_squads = []
	_buildings = []
	var me := Game.player_team
	var world = Game.world if (Game.world != null and is_instance_valid(Game.world)) else null
	if Game.units != null and is_instance_valid(Game.units):
		for s in Game.units.get_squads():
			if not Game.is_valid_entity(s):
				continue
			if s.team != me and world != null and not world.is_visible_to(me, s.get_center()):
				continue
			_squads.append(s)
	if Game.economy != null and is_instance_valid(Game.economy):
		for b in Game.economy.get_buildings():
			if not Game.is_valid_entity(b):
				continue
			var own: bool = b.team == me
			var damaged: bool = float(b.get_health_fraction()) < 0.995
			var building: bool = b.get("is_constructed") == false
			var producing: bool = own and b.has_method("get_queue") and not b.get_queue().is_empty()
			if not (damaged or (own and building) or producing):
				continue
			if not own and world != null and not world.is_visible_to(me, b.get_center()):
				continue
			if b.def.get("is_wall", false) and not building and float(b.get_health_fraction()) > 0.6:
				continue   # lightly scratched wall segments would be visual noise
			_buildings.append(b)


func _project(cam: Camera3D, world_pos: Vector3, vp: Vector2):
	if cam.is_position_behind(world_pos):
		return null
	var p := cam.unproject_position(world_pos)
	if p.x < -60 or p.y < 40 or p.x > vp.x + 60 or p.y > vp.y + 40:
		return null
	return p


func _draw() -> void:
	var cam := _camera()
	if cam == null:
		return
	var vp := get_viewport_rect().size
	var me := Game.player_team

	for b in _buildings:
		if not Game.is_valid_entity(b):
			continue
		var top: Vector3 = b.get_center() + Vector3(0, float(b.get_radius()) * 0.9 + 3.0, 0)
		var sp = _project(cam, top, vp)
		if sp == null:
			continue
		var p: Vector2 = sp
		var w := clampf(float(b.get_radius()) * 14.0, 54.0, 110.0)
		var y := p.y
		var own: bool = b.team == me
		if b.get("is_constructed") == false and own:
			var bp := clampf(float(b.get("build_progress")) if b.get("build_progress") != null else 0.0, 0.0, 1.0)
			GameIcon.paint(self, &"hammer", Rect2(p.x - w * 0.5 - 22, y - 5, 18, 18), UITheme.GOLD_BRIGHT)
			UIDraw.bar(self, Rect2(p.x - w * 0.5, y, w, 9), bp, UITheme.GOLD)
			y += 13
		elif own and b.has_method("get_queue"):
			var q: Array = b.get_queue()
			if not q.is_empty():
				var first: Dictionary = q[0]
				var icon: StringName = Defs.any(StringName(first.get("id", &""))).get("icon", &"")
				GameIcon.roundel(self, icon, Vector2(p.x - w * 0.5 - 14, y + 4), 12, UITheme.OAK_DARK, UITheme.GOLD_BRIGHT)
				UIDraw.bar(self, Rect2(p.x - w * 0.5, y, w, 9), clampf(float(first.get("progress", 0.0)), 0.0, 1.0), UITheme.INFO)
				if q.size() > 1:
					UITheme.text(self, Vector2(p.x + w * 0.5 + 5, y - 8), "+%d" % (q.size() - 1), UITheme.FS_TINY, UITheme.PARCHMENT,
						HORIZONTAL_ALIGNMENT_LEFT, -1, true, 4)
				y += 13
		var hp := clampf(float(b.get_health_fraction()), 0.0, 1.0)
		if hp < 0.995 and b.get("is_constructed") != false:
			UIDraw.bar(self, Rect2(p.x - w * 0.5, y, w, 7), hp, UITheme.ramp(hp))
		if b.has_method("is_burning") and b.is_burning():
			GameIcon.paint(self, &"fire", Rect2(p.x - 11, p.y - 28, 22, 22), UITheme.warn())

	for s in _squads:
		if not Game.is_valid_entity(s):
			continue
		var head: Vector3 = s.get_center() + Vector3(0, 3.4, 0)
		var sp2 = _project(cam, head, vp)
		if sp2 == null:
			continue
		var p2: Vector2 = sp2
		var own2: bool = s.team == me
		var selected: bool = _selected.has(s.get_instance_id())
		var hovered: bool = s == _hovered
		var routing: bool = s.get("is_routing") == true
		var rr := 15.0 if (selected or hovered) else 13.0
		var c := p2 + Vector2(-PLATE_W * 0.5 - 2, 0)
		if selected:
			draw_circle(c, rr + 3.0, UITheme.GOLD_BRIGHT, true, -1.0, true)
		GameIcon.roundel(self, s.def.get("icon", &""), c, rr, UITheme.team_color(s.team))
		var bx := c.x + rr + 4.0
		var hp2 := clampf(float(s.get_health_fraction()), 0.0, 1.0)
		UIDraw.bar(self, Rect2(bx, p2.y - 8, PLATE_W, 7), hp2, UITheme.ramp(hp2))
		var morale := clampf(float(s.morale) / 100.0, 0.0, 1.0)
		var mcol := UITheme.warn() if routing else (UITheme.caution() if morale < 0.35 else UITheme.INFO)
		UIDraw.bar(self, Rect2(bx, p2.y + 1, PLATE_W, 5), morale, mcol)
		var vet := int(s.get("veterancy")) if s.get("veterancy") != null else 0
		if vet > 0:
			UIDraw.chevrons(self, Vector2(c.x, c.y - rr - 3), mini(vet, 3), 12, UITheme.GOLD_BRIGHT)
		# Status markers to the right of the bars.
		var mx := bx + PLATE_W + 5.0
		if routing:
			var blink := 0.55 + 0.45 * sin(Time.get_ticks_msec() * 0.012)
			GameIcon.paint(self, &"flag", Rect2(mx, p2.y - 11, 20, 20), Color(UITheme.warn(), blink))
			mx += 22
		if own2:
			if float(s.supply) < 0.3:
				_marker(Vector2(mx + 10, p2.y - 1), &"supply", UITheme.caution() if float(s.supply) > 0.02 else UITheme.warn())
				mx += 22
			var max_ammo: int = s.get_max_ammo() if s.has_method("get_max_ammo") else 0
			if max_ammo > 0 and float(s.ammo) / max_ammo < 0.25:
				_marker(Vector2(mx + 10, p2.y - 1), &"ammo", UITheme.caution() if int(s.ammo) > 0 else UITheme.warn())


func _marker(center: Vector2, icon: StringName, col: Color) -> void:
	draw_circle(center, 11.0, Color(UITheme.INK, 0.85), true, -1.0, true)
	draw_arc(center, 11.0, 0, TAU, 20, col, 1.5, true)
	GameIcon.paint(self, icon, Rect2(center - Vector2(7, 7), Vector2(14, 14)), col)
