extends Control
## Shared map renderer for the minimap and the tactical map. North-up; world
## XZ [0, map_size] maps onto the control's rect. Layers: terrain texture (flat
## fallback), fog texture (shader), then markers drawn on one canvas:
## resource sites, holdings (control points: pennon in the owner's colour, always
## shown: they are landmarks), buildings, squads, supply radii (detailed), the
## running match event, camera view polygon, alert pings.

const FOG_SHADER := "shader_type canvas_item;
uniform float strength = 0.9;
void fragment() {
	float v = texture(TEXTURE, UV).r;
	// 0 unexplored -> opaque dark, ~0.5 explored -> veil, 1 visible -> clear
	float a = v < 0.25 ? strength : mix(strength * 0.5, 0.0, clamp((v - 0.5) * 2.0, 0.0, 1.0));
	COLOR = vec4(0.03, 0.025, 0.02, a);
}"
const PING_LIFE := 5.0

var player = null
var detailed: bool = false       # tactical map: larger markers, supply radii
var show_supply: bool = false

var _fog: TextureRect
var _markers: Control
var _pings: Array = []           # [{pos: Vector3, t: float, color: Color}]
var _timer := 0.0
var _terrain: Texture2D = null
var _squads: Array = []
var _buildings: Array = []
var _nodes: Array = []
var _supply: Array = []
var _points: Array = []
var _event_pos: Vector3 = Vector3.ZERO


func _init() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fog = TextureRect.new()
	_fog.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_fog.stretch_mode = TextureRect.STRETCH_SCALE
	_fog.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fog.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	var sh := Shader.new()
	sh.code = FOG_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = sh
	_fog.material = mat
	_fog.visible = false
	add_child(_fog)
	_fog.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_markers = Control.new()
	_markers.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_markers)
	_markers.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_markers.draw.connect(_draw_markers)


func map_size() -> Vector2:
	if Game.world != null and is_instance_valid(Game.world):
		var ms = Game.world.get("map_size")
		if ms is Vector2 and ms.x > 0.0 and ms.y > 0.0:
			return ms
	return Vector2(256, 256)


func world_to_map(pos: Vector3) -> Vector2:
	var ms := map_size()
	return Vector2(pos.x / ms.x, pos.z / ms.y) * size


func map_to_world(p: Vector2) -> Vector3:
	var ms := map_size()
	var sz := size.max(Vector2.ONE)
	var w := Vector3(clampf(p.x / sz.x, 0.0, 1.0) * ms.x, 0.0, clampf(p.y / sz.y, 0.0, 1.0) * ms.y)
	if Game.world != null and is_instance_valid(Game.world) and Game.world.has_method("snap_to_ground"):
		w = Game.world.snap_to_ground(w)
	return w


func add_ping(pos: Vector3, color: Color) -> void:
	_pings.append({pos = pos, t = 0.0, color = color})
	if _pings.size() > 8:
		_pings.pop_front()


func get_ping_count() -> int:
	return _pings.size()


func refresh() -> void:
	_gather()
	queue_redraw()
	_markers.queue_redraw()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	for p in _pings:
		p.t += delta
	_pings = _pings.filter(func(p: Dictionary) -> bool: return p.t < PING_LIFE)
	_timer += delta
	if _timer >= 0.1:
		_timer = 0.0
		_gather()
		_markers.queue_redraw()
	elif not _pings.is_empty() or detailed:
		_markers.queue_redraw()


func _gather() -> void:
	_squads = []
	_buildings = []
	_nodes = []
	_supply = []
	_points = []
	_event_pos = Vector3.ZERO
	if not Game.in_match:
		return
	if Game.rules != null and is_instance_valid(Game.rules) and Game.rules.get("director") != null:
		_points = Game.rules.director.get_points()
		_event_pos = Game.rules.director.get_event().get("pos", Vector3.ZERO)
	var world = Game.world if (Game.world != null and is_instance_valid(Game.world)) else null
	if world != null:
		var tex = world.get_minimap_texture() if world.has_method("get_minimap_texture") else null
		if tex != _terrain:
			_terrain = tex
			queue_redraw()
		var fog = world.get_fog_texture(Game.player_team) if world.has_method("get_fog_texture") else null
		_fog.texture = fog
		_fog.visible = fog != null
	var me := Game.player_team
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
			if b.team != me and world != null and not world.is_explored(me, b.get_center()):
				continue
			_buildings.append(b)
		for n in Game.economy.get_resource_nodes():
			if Game.is_valid_entity(n) and (world == null or world.is_explored(me, n.get_center())):
				_nodes.append(n)
		if show_supply:
			var src: Array = Game.economy.get_supply_sources(me) if Game.economy.has_method("get_supply_sources") else []
			if src.is_empty():
				for b in _buildings:
					if b.team == me and float(b.def.get("supply_radius", 0.0)) > 0.0 and b.get("is_constructed") != false:
						src.append(b)
			for b in src:
				if Game.is_valid_entity(b):
					_supply.append(b)


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	if _terrain != null:
		draw_texture_rect(_terrain, r, false)
	else:
		# Flat vellum-green fallback with a faint survey grid.
		draw_rect(r, Color("3c4a2c"))
		var cells := 8
		for i in range(1, cells):
			var t := i / float(cells)
			draw_line(Vector2(t * size.x, 0), Vector2(t * size.x, size.y), Color(0, 0, 0, 0.12), 1.0)
			draw_line(Vector2(0, t * size.y), Vector2(size.x, t * size.y), Color(0, 0, 0, 0.12), 1.0)


func _draw_markers() -> void:
	var ci := _markers
	var ms := map_size()
	var scale := size.x / maxf(ms.x, 1.0)
	var me := Game.player_team

	# Supply radii under everything else.
	for b in _supply:
		if not Game.is_valid_entity(b):
			continue
		var radius := float(b.def.get("supply_radius", 0.0)) * scale
		if radius <= 0.0:
			continue
		var stock_max := float(b.def.get("supply_stock", 0.0))
		var frac := 1.0
		if stock_max > 0.0 and b.get("supply_stock") != null:
			frac = clampf(float(b.supply_stock) / stock_max, 0.0, 1.0)
		var col := UITheme.ramp(frac)
		var c := world_to_map(b.get_center())
		ci.draw_circle(c, radius, Color(col, 0.10))
		if frac <= 0.02:
			# Empty stores: broken ring (shape cue as well as colour).
			for i in 12:
				ci.draw_arc(c, radius, i * TAU / 12.0, (i + 0.5) * TAU / 12.0, 6, Color(col, 0.9), 2.0, true)
		else:
			ci.draw_arc(c, radius, 0, TAU, 64, Color(col, 0.85), 2.0, true)

	for n in _nodes:
		if not Game.is_valid_entity(n):
			continue
		var p := world_to_map(n.get_center())
		var res = n.get("resource")
		var col: Color = Defs.RESOURCE_COLORS.get(res, UITheme.PARCHMENT_DIM).lightened(0.2)
		var d := 5.0 if detailed else 3.5
		ci.draw_colored_polygon(PackedVector2Array([p + Vector2(0, -d - 1.5), p + Vector2(d + 1.5, 0), p + Vector2(0, d + 1.5),
			p + Vector2(-d - 1.5, 0)]), Color(0, 0, 0, 0.7))
		ci.draw_colored_polygon(PackedVector2Array([p + Vector2(0, -d), p + Vector2(d, 0), p + Vector2(0, d), p + Vector2(-d, 0)]), col)
		if detailed and res != null:
			GameIcon.paint(ci, res, Rect2(p + Vector2(7, -9), Vector2(18, 18)), col)

	for cp in _points:
		if not is_instance_valid(cp):
			continue
		var p := world_to_map(cp.get_center())
		var banner: int = cp.get_banner_team()
		var col := UITheme.team_color(banner).lightened(0.15) if banner >= 0 else UITheme.PARCHMENT
		var k := 1.5 if detailed else 1.0
		# Capture ring, then a pennon on a pole: reads as "flag", not as a building square.
		ci.draw_arc(p, 8.0 * k, 0, TAU, 20, Color(0, 0, 0, 0.75), 3.5, true)
		ci.draw_arc(p, 8.0 * k, 0, TAU, 20, Color(col, 0.55), 1.5, true)
		if cp.team < 0 and cp.progress > 0.0:
			ci.draw_arc(p, 8.0 * k, -PI * 0.5, -PI * 0.5 + TAU * clampf(cp.progress, 0.0, 1.0), 20, col, 3.0, true)
		ci.draw_line(p + Vector2(-3, 6) * k, p + Vector2(-3, -7) * k, Color(0, 0, 0, 0.9), 3.0)
		var pen := PackedVector2Array([p + Vector2(-3, -7) * k, p + Vector2(6, -3.5) * k, p + Vector2(-3, 0) * k])
		ci.draw_colored_polygon(pen, col if cp.team >= 0 else Color(col, 0.55))
		pen.append(pen[0])
		ci.draw_polyline(pen, Color(0, 0, 0, 0.9), 1.0, true)
		if detailed:
			UITheme.text(ci, p + Vector2(12, -10), cp.get_display_name(), UITheme.FS_TINY, UITheme.PARCHMENT,
				HORIZONTAL_ALIGNMENT_LEFT, -1, true, 3)

	for b in _buildings:
		if not Game.is_valid_entity(b):
			continue
		var p := world_to_map(b.get_center())
		var half := maxf(float(b.get_radius()) * scale, 2.0 if b.def.get("is_wall", false) else (4.5 if detailed else 3.0))
		var col := UITheme.team_color(b.team).lightened(0.1)
		if b.get("is_constructed") == false:
			col = col.darkened(0.25)
		var rect := Rect2(p - Vector2(half, half), Vector2(half, half) * 2.0)
		ci.draw_rect(rect.grow(1.5), Color(0, 0, 0, 0.75))
		ci.draw_rect(rect, col)
		if b.def_id == &"keep":
			ci.draw_rect(rect.grow(2.5), UITheme.GOLD_BRIGHT if b.team == me else UITheme.PARCHMENT, false, 2.0)
		if b.has_method("is_burning") and b.is_burning():
			ci.draw_circle(p, half + 3.0 + 1.5 * sin(Time.get_ticks_msec() * 0.01), Color(UITheme.warn(), 0.85), false, 2.0)

	var sr := 5.0 if detailed else 3.4
	for s in _squads:
		if not Game.is_valid_entity(s):
			continue
		UIDraw.team_marker(ci, world_to_map(s.get_center()), sr, s.team)
		if detailed and s.get("is_routing") == true:
			ci.draw_arc(world_to_map(s.get_center()), sr + 4.0, 0, TAU, 12, UITheme.warn(), 1.5, true)

	# Camera view polygon.
	if player != null and is_instance_valid(player) and player.has_method("get_view_corners"):
		var corners: PackedVector3Array = player.get_view_corners()
		if corners.size() >= 3:
			var pts := PackedVector2Array()
			for cnr in corners:
				pts.append(world_to_map(cnr))
			pts.append(pts[0])
			ci.draw_polyline(pts, Color(0, 0, 0, 0.6), 4.0, true)
			ci.draw_polyline(pts, Color(1, 1, 1, 0.92), 2.0, true)

	if _event_pos != Vector3.ZERO:
		# Running match event: pulsing gold diamond.
		var ep := world_to_map(_event_pos)
		var er := (7.0 if detailed else 5.0) + 1.5 * sin(Time.get_ticks_msec() * 0.008)
		var dia := PackedVector2Array([ep + Vector2(0, -er), ep + Vector2(er, 0), ep + Vector2(0, er), ep + Vector2(-er, 0),
			ep + Vector2(0, -er)])
		ci.draw_polyline(dia, Color(0, 0, 0, 0.8), 4.0, true)
		ci.draw_polyline(dia, UITheme.GOLD_BRIGHT, 2.0, true)

	for pg in _pings:
		var p := world_to_map(pg.pos)
		var phase := fmod(pg.t, 1.0)
		var fade := clampf((PING_LIFE - pg.t) / 1.0, 0.0, 1.0)
		var base := 22.0 if detailed else 16.0
		ci.draw_arc(p, 4.0 + phase * base, 0, TAU, 24, Color(pg.color, (1.0 - phase) * fade), 3.0, true)
		ci.draw_arc(p, 4.0 + fmod(phase + 0.5, 1.0) * base, 0, TAU, 24, Color(pg.color, (1.0 - fmod(phase + 0.5, 1.0)) * fade), 2.0, true)
		# Static marker so the ping reads without animation / colour.
		ci.draw_line(p + Vector2(-5, -5), p + Vector2(5, 5), Color(pg.color, fade), 2.5)
		ci.draw_line(p + Vector2(5, -5), p + Vector2(-5, 5), Color(pg.color, fade), 2.5)
