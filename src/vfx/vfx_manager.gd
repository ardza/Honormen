class_name VFXManager
extends Node3D
## Procedural visual effects: pooled particle one-shots, persistent fires and
## smoke columns, ground rings/pings, fading ground decals and a light
## atmosphere pass. Listens to Events and is also called directly by other
## systems through Game.vfx.
##
## Public API
##   spawn(kind, pos, scale = 1, dir = UP)     one-shot particles; unknown kinds ignored
##     kinds: &"dust" &"blood" &"sparks" &"splinters" &"rubble" &"smoke_puff" &"embers" &"heal" &"rally"
##            plus &"dust_big" &"dust_ring" &"debris" &"leaves" &"motes_gold" &"fire_burst" &"smoke_linger"
##   spawn_tinted(kind, pos, color, scale = 1, dir = UP)    same, multiplied by a colour
##   attach_fire(node, size = 1, offset = ZERO) -> Node3D   persistent fire following `node`
##   detach_fire(handle)                       put a fire out (smouldering fade); safe on freed handles
##   attach_smoke(node, offset = ZERO, size = 1) -> Node3D  chimney smoke; free it or detach_fire() it
##   ping(pos, color = WHITE, radius = 1.5)    ground ring + vertical marker
##   ring(pos, color, radius, duration = 0.8)  plain expanding ground ring (ability areas)
##   add_decal(kind, pos, radius, life = 40)   &"scorch" | &"crater" | &"trample" | &"blood"
##   callout(pos, text, color = WHITE, size = 1)   rising billboard word over the battlefield
##   callouts                                  the callout layer (vfx_callouts.gd): say_kind(), live_count()
##   get_wind() / set_wind(v)                  global wind (smoke leans with it)
##   get_stats(), get_live_effect_count()      for debugging / tests
##
## Everything is pooled and capped (see the MAX_* constants); small effects are
## skipped far from the camera and anything hidden by the fog of war is skipped.

const FireScript := preload("res://src/vfx/vfx_fire.gd")
const CalloutScript := preload("res://src/vfx/vfx_callouts.gd")

const MAX_SPAWNS_PER_FRAME := 28
const MAX_RINGS := 12
const MAX_DECALS := 112
const MAX_FIRES := 48              # full-detail fire handles; beyond this they are flames-only
const MAX_FIRE_HANDLES := 160      # absolute cap (attach_fire returns null beyond it)
const MAX_GROUND_FIRES := 24
const MAX_FIRE_LIGHTS := 6
const MAX_SMOKES := 64
const SMALL_FX_DISTANCE := 110.0   # small one-shots further than this from the camera focus are skipped
const ALL_FX_DISTANCE := 240.0
const FIRE_DETAIL_DISTANCE := 150.0
const AREA_THROTTLE := 0.14        # seconds between automatic effects in one 3 m cell

## One-shot particle kinds. Sizes are tuned to read from an RTS camera 30-60 m up.
const KINDS := {
	&"dust": {pool = 22, amount = 10, life = 1.1, c0 = Color(0.78, 0.68, 0.5, 0.8), c1 = Color(0.82, 0.74, 0.6, 0.0),
		vel = Vector2(0.6, 2.2), spread = 75.0, grav = Vector3(0, 0.4, 0), wind = 0.5, size = Vector2(1.1, 1.9),
		curve = "grow", radius = 0.3, damp = 2.0, small = true},
	&"dust_big": {pool = 6, amount = 30, life = 2.8, c0 = Color(0.7, 0.62, 0.48, 0.75), c1 = Color(0.8, 0.74, 0.62, 0.0),
		vel = Vector2(2.0, 6.5), spread = 80.0, grav = Vector3(0, 0.3, 0), wind = 0.6, size = Vector2(2.0, 4.2),
		curve = "grow", radius = 1.0, damp = 2.5},
	&"dust_ring": {pool = 8, amount = 26, life = 1.3, c0 = Color(0.76, 0.68, 0.52, 0.6), c1 = Color(0.8, 0.74, 0.6, 0.0),
		vel = Vector2(1.5, 3.0), spread = 180.0, flat = 1.0, grav = Vector3(0, 0.5, 0), wind = 0.3, size = Vector2(0.9, 1.6),
		curve = "grow", radius = 1.5, ring = true, damp = 2.0},
	&"blood": {pool = 16, amount = 6, life = 0.45, c0 = Color(0.42, 0.04, 0.04, 0.85), c1 = Color(0.3, 0.02, 0.02, 0.0),
		vel = Vector2(1.0, 2.6), spread = 50.0, grav = Vector3(0, -9, 0), size = Vector2(0.32, 0.5),
		curve = "shrink", radius = 0.1, small = true},
	&"sparks": {pool = 20, amount = 9, life = 0.32, add = true, c0 = Color(1.0, 0.9, 0.55, 1.0), c1 = Color(1.0, 0.35, 0.05, 0.0),
		vel = Vector2(3.0, 7.5), spread = 65.0, grav = Vector3(0, -12, 0), size = Vector2(0.34, 0.55),
		curve = "shrink", radius = 0.1, small = true},
	&"splinters": {pool = 10, amount = 9, life = 0.9, mesh = "splinter", c0 = Color(0.62, 0.44, 0.24, 1.0), c1 = Color(0.5, 0.35, 0.2, 0.0),
		vel = Vector2(3.0, 6.5), spread = 55.0, grav = Vector3(0, -14, 0), size = Vector2(1.2, 2.0),
		curve = "flat", radius = 0.25, small = true, spin = 400.0},
	&"rubble": {pool = 10, amount = 10, life = 1.1, mesh = "box", c0 = Color(0.62, 0.61, 0.58, 1.0), c1 = Color(0.5, 0.5, 0.48, 0.0),
		vel = Vector2(3.0, 7.0), spread = 60.0, grav = Vector3(0, -16, 0), size = Vector2(1.0, 2.0),
		curve = "flat", radius = 0.35, spin = 300.0},
	&"debris": {pool = 4, amount = 26, life = 1.9, mesh = "box", c0 = Color(0.55, 0.5, 0.42, 1.0), c1 = Color(0.45, 0.42, 0.36, 0.0),
		vel = Vector2(5.0, 11.0), spread = 50.0, grav = Vector3(0, -15, 0), size = Vector2(1.2, 2.6),
		curve = "flat", radius = 1.2, spin = 300.0},
	&"smoke_puff": {pool = 12, amount = 8, life = 2.4, c0 = Color(0.16, 0.16, 0.16, 0.8), c1 = Color(0.4, 0.4, 0.4, 0.0),
		vel = Vector2(0.6, 1.8), spread = 40.0, grav = Vector3(0, 0.8, 0), wind = 1.0, size = Vector2(1.4, 2.4),
		curve = "grow", radius = 0.4, damp = 0.6},
	&"smoke_linger": {pool = 5, amount = 14, life = 5.0, expl = 0.25, c0 = Color(0.24, 0.23, 0.22, 0.5), c1 = Color(0.5, 0.5, 0.5, 0.0),
		vel = Vector2(0.5, 1.6), spread = 35.0, grav = Vector3(0, 0.6, 0), wind = 1.0, size = Vector2(1.6, 3.0),
		curve = "grow", radius = 1.2, damp = 0.4},
	&"embers": {pool = 10, amount = 12, life = 1.6, add = true, c0 = Color(1.0, 0.7, 0.25, 1.0), c1 = Color(1.0, 0.2, 0.0, 0.0),
		vel = Vector2(1.0, 3.2), spread = 45.0, grav = Vector3(0, 1.5, 0), wind = 0.9, size = Vector2(0.22, 0.36),
		curve = "shrink", radius = 0.5, small = true},
	&"heal": {pool = 6, amount = 12, life = 1.4, expl = 0.6, add = true, c0 = Color(1.0, 0.86, 0.4, 0.9), c1 = Color(1.0, 0.8, 0.3, 0.0),
		vel = Vector2(0.7, 1.6), spread = 12.0, grav = Vector3(0, 0.6, 0), size = Vector2(0.3, 0.45),
		curve = "shrink", radius = 1.3, ring = true, small = true},
	&"rally": {pool = 6, amount = 18, life = 0.9, expl = 0.8, add = true, c0 = Color(1.0, 1.0, 1.0, 1.0), c1 = Color(1.0, 1.0, 1.0, 0.0),
		vel = Vector2(4.0, 7.5), spread = 6.0, grav = Vector3(0, -3, 0), size = Vector2(0.32, 0.5),
		curve = "shrink", radius = 2.2, ring = true},
	&"leaves": {pool = 6, amount = 16, life = 1.9, c0 = Color(0.3, 0.5, 0.18, 1.0), c1 = Color(0.42, 0.45, 0.15, 0.0),
		vel = Vector2(1.5, 4.5), spread = 70.0, grav = Vector3(0, -3.5, 0), wind = 0.8, size = Vector2(0.38, 0.62),
		curve = "flat", radius = 1.4, damp = 1.2},
	&"motes_gold": {pool = 6, amount = 16, life = 1.3, add = true, c0 = Color(1.0, 0.85, 0.35, 1.0), c1 = Color(1.0, 0.7, 0.2, 0.0),
		vel = Vector2(2.0, 4.5), spread = 55.0, grav = Vector3(0, -3.0, 0), size = Vector2(0.3, 0.48),
		curve = "shrink", radius = 0.8},
	&"fire_burst": {pool = 4, amount = 18, life = 0.75, add = true, c0 = Color(1.0, 0.8, 0.35, 0.95), c1 = Color(0.8, 0.12, 0.0, 0.0),
		vel = Vector2(2.0, 5.5), spread = 85.0, grav = Vector3(0, 2.0, 0), size = Vector2(0.9, 1.7),
		curve = "shrink", radius = 0.6, damp = 3.0},
}

const RING_SHADER := "
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_disabled, shadows_disabled;
uniform vec4 color : source_color = vec4(1.0);
uniform float progress = 0.0;
uniform float thickness = 0.07;
void fragment() {
	float d = length(UV - vec2(0.5)) * 2.0;
	float e = 1.0 - pow(1.0 - progress, 3.0);
	float r = mix(0.25, 0.94, e);
	float band = (1.0 - smoothstep(thickness * 0.35, thickness, abs(d - r)));
	float fill = (1.0 - smoothstep(r * 0.2, r, d)) * 0.12;
	float fade = 1.0 - smoothstep(0.55, 1.0, progress);
	ALBEDO = color.rgb;
	ALPHA = clamp(band + fill, 0.0, 1.0) * fade * color.a;
}
"

const MARKER_SHADER := "
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
uniform vec4 color : source_color = vec4(1.0);
uniform float progress = 0.0;
void fragment() {
	float side = clamp(1.0 - abs(UV.x - 0.5) * 2.0, 0.0, 1.0);
	float up = clamp(1.0 - UV.y, 0.0, 1.0);
	float fade = 1.0 - smoothstep(0.3, 1.0, progress);
	ALBEDO = color.rgb;
	ALPHA = clamp(side * sqrt(side) * sqrt(up) * fade * color.a, 0.0, 1.0);
}
"

const DECAL_SHADER := "
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, world_vertex_coords;
varying vec4 tint;
varying vec4 cust;
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
void vertex() {
	tint = COLOR;
	cust = INSTANCE_CUSTOM;
	// bias towards the camera so the patch never z-fights with the terrain
	VERTEX += normalize(CAMERA_POSITION_WORLD - VERTEX) * 0.3;
}
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float d = length(p);
	float n = vnoise(p * 3.0 + cust.y * 17.0) * 0.6 + vnoise(p * 7.0 + cust.y * 5.0) * 0.4;
	float edge = 0.62 + 0.36 * n;
	float a;
	vec3 col = tint.rgb;
	if (cust.x < 0.5) {
		a = 1.0 - smoothstep(edge * 0.3, edge, d);
		col *= 0.7 + 0.5 * n;
	} else if (cust.x < 1.5) {
		float rim = smoothstep(0.25, 0.6, d) * (1.0 - smoothstep(edge * 0.8, edge, d));
		float pit = 1.0 - smoothstep(0.1, edge * 0.75, d);
		a = max(rim * 0.85, pit * 0.8);
		col = mix(tint.rgb * 0.4, tint.rgb * 1.25, rim * (1.0 - pit)) * (0.8 + 0.4 * n);
	} else {
		a = (1.0 - smoothstep(0.05, edge, d)) * 0.6;
		col *= 0.8 + 0.4 * n;
	}
	ALBEDO = col;
	ALPHA = a * tint.a;
}
"

var _time: float = 0.0
var _wind: Vector3 = Vector3(1.0, 0.0, 0.35).normalized() * 1.2
var _wind_base: Vector3 = _wind

# camera / LOD
var _has_cam: bool = false
var _cam_pos: Vector3 = Vector3.ZERO
var _focus: Vector3 = Vector3.ZERO

# shared resources
var _tex_soft: Texture2D
var _tex_puff: Texture2D
var _mat_soft: StandardMaterial3D
var _mat_add: StandardMaterial3D
var _mat_chunk: StandardMaterial3D
var _mat_glow: StandardMaterial3D
var _quad: QuadMesh
var _box: BoxMesh
var _splinter: BoxMesh
var _glow_mesh: PlaneMesh
var _curves: Dictionary = {}
var _fire_ramp: Gradient
var _smoke_ramp: Gradient
var _ember_ramp: Gradient
var _chimney_ramp: Gradient

# one-shot pools: kind -> {emitters: Array[CPUParticles3D], ends: PackedFloat32Array, next: int, cfg: Dictionary}
var _pools: Dictionary = {}
var _spawn_frame: int = -1
var _spawns_this_frame: int = 0
var _area_last: Dictionary = {}    # Vector3i cell (xz + channel) -> time

# rings / pings
var _ring_nodes: Array[Node3D] = []
var _ring_mats: Array[ShaderMaterial] = []
var _marker_mats: Array[ShaderMaterial] = []
var _ring_start: PackedFloat32Array = []
var _ring_dur: PackedFloat32Array = []
var _ring_next: int = 0

# decals
var _decal_mm: MultiMesh
var _decal_birth: PackedFloat32Array = []
var _decal_life: PackedFloat32Array = []
var _decal_color: Array[Color] = []
var _decal_next: int = 0
var _decal_tick: float = 0.0
var _decal_live: int = 0

# fires / smoke
var _fires: Array = []             # fire handles (may contain freed instances until pruned)
var _smokes: Array = []
var _ground_fires: Array = []      # handles owned by the manager
var _pending_fires: Array = []     # [pos, due_time]
var _lights: Array[OmniLight3D] = []
var _light_fire: Array = []        # handle per light (or null)
var _fire_tick: float = 0.0

# atmosphere
var _motes: CPUParticles3D = null

var _stats := {spawned = 0, culled = 0, throttled = 0, rings = 0, decals = 0}
var _showcase: Node = null
var callouts: Node3D = null
var _callout_last: Dictionary = {}   # "kind:cellx:cellz" -> time


func _ready() -> void:
	_build_resources()
	_build_pools()
	_build_rings()
	_build_decals()
	_build_lights()
	_build_atmosphere()
	callouts = CalloutScript.new()
	callouts.name = "Callouts"
	add_child(callouts)
	_connect_events()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--vfx-showcase"):
			_showcase = load("res://src/vfx/vfx_showcase.gd").new()
			_showcase.name = "Showcase"
			_showcase.what = a.trim_prefix("--vfx-showcase").trim_prefix("=")
			add_child(_showcase)
			_showcase.setup(self)


# ---------------------------------------------------------------------------
# public API
# ---------------------------------------------------------------------------

## One-shot particle effect. Unknown kinds are ignored.
func spawn(kind: StringName, pos: Vector3, scale: float = 1.0, dir: Vector3 = Vector3.UP) -> void:
	spawn_tinted(kind, pos, Color.WHITE, scale, dir)


## spawn() with a colour multiplier (banner-coloured rally streaks etc.).
func spawn_tinted(kind: StringName, pos: Vector3, color: Color, scale: float = 1.0, dir: Vector3 = Vector3.UP) -> void:
	var pool = _pools.get(kind)
	if pool == null:
		return
	var cfg: Dictionary = pool.cfg
	if not _allowed(pos, cfg.get("small", false)):
		_stats.culled += 1
		return
	var frame := Engine.get_process_frames()
	if frame != _spawn_frame:
		_spawn_frame = frame
		_spawns_this_frame = 0
	if _spawns_this_frame >= MAX_SPAWNS_PER_FRAME:
		_stats.throttled += 1
		return
	_spawns_this_frame += 1
	scale = clampf(scale, 0.2, 6.0)
	var idx: int = pool.next
	pool.next = (idx + 1) % int(cfg.pool)
	var p: CPUParticles3D = pool.emitters[idx]
	var vs := sqrt(scale)
	var vel: Vector2 = cfg.vel
	var size: Vector2 = cfg.size
	p.global_position = pos
	p.direction = dir if dir.length_squared() > 0.0001 else Vector3.UP
	p.initial_velocity_min = vel.x * vs
	p.initial_velocity_max = vel.y * vs
	p.scale_amount_min = size.x * scale
	p.scale_amount_max = size.y * scale
	var radius: float = float(cfg.radius) * scale
	if cfg.get("ring", false):
		p.emission_ring_radius = radius
		p.emission_ring_inner_radius = radius * 0.85
	else:
		p.emission_sphere_radius = radius
	var w: float = cfg.get("wind", 0.0)
	var g: Vector3 = cfg.grav
	p.gravity = g + _wind * w
	p.color = color
	p.restart()
	p.emitting = true
	pool.ends[idx] = _time + float(cfg.life)
	_stats.spawned += 1
	if kind == &"rally":
		ring(pos, color, 3.2 * scale, 0.9)


## Persistent fire + smoke column attached to `node` (follows and frees with it).
## Returns a handle Node3D, or null if `node` is invalid or the hard cap is reached.
func attach_fire(node: Node3D, size: float = 1.0, offset: Vector3 = Vector3.ZERO) -> Node3D:
	if node == null or not is_instance_valid(node) or not node.is_inside_tree():
		return null
	var world_pos := node.global_position + offset
	# A generic ground fire may already burn here (fire_started arrived first): replace it.
	for gf in _ground_fires:
		if is_instance_valid(gf) and not gf.dying and gf.global_position.distance_squared_to(world_pos) < 9.0:
			gf.extinguish()
	return _make_fire(node, size, offset)


## Puts a fire (or smoke column) out with a smouldering fade. Accepts freed handles and null.
func detach_fire(handle) -> void:
	if handle == null or not is_instance_valid(handle) or not (handle is Node):
		return
	if handle.has_method("extinguish"):
		handle.extinguish()
	else:
		handle.queue_free()


## Thin chimney smoke column attached to `node`. Returns a handle (free it, or detach_fire it).
func attach_smoke(node: Node3D, offset: Vector3 = Vector3.ZERO, size: float = 1.0) -> Node3D:
	if node == null or not is_instance_valid(node) or not node.is_inside_tree():
		return null
	_prune(_smokes)
	if _smokes.size() >= MAX_SMOKES:
		return null
	size = clampf(size, 0.3, 4.0)
	var h: Node3D = FireScript.new()
	h.name = "VfxSmoke"
	h.size = size
	h.is_smoke_only = true
	node.add_child(h)
	h.position = offset
	var s := _new_particles(10, 4.5, _mat_soft)
	s.local_coords = false
	s.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	s.emission_sphere_radius = 0.12 * size
	s.direction = Vector3.UP
	s.spread = 10.0
	s.initial_velocity_min = 1.0
	s.initial_velocity_max = 1.7
	s.scale_amount_min = 0.7 * size
	s.scale_amount_max = 1.1 * size
	s.scale_amount_curve = _curves["grow"]
	s.color_ramp = _chimney_ramp
	h.add_child(s)
	s.emitting = true
	h.smoke = s
	h.set_wind(_wind)
	_smokes.append(h)
	return h


## Ground ping: crisp expanding ring plus a brief vertical marker. Pings are the
## player's own feedback (order markers, alerts), so they also show in the fog.
func ping(pos: Vector3, color: Color = Color.WHITE, radius: float = 1.5) -> void:
	_start_ring(pos, color, radius, 0.7, true)


## Plain expanding ground ring (rally / inspire areas, build confirmations).
func ring(pos: Vector3, color: Color, radius: float, duration: float = 0.8) -> void:
	_start_ring(pos, color, radius, duration, false)


## Rising billboard word in the world (battle callouts). Hidden by the fog of war like any effect.
func callout(pos: Vector3, text: String, color: Color = Color.WHITE, size: float = 1.0) -> void:
	if _allowed(pos, false):
		callouts.say(_ground(pos), text, color, size)


## Fading ground decal. kind: &"scorch" | &"crater" | &"trample" | &"blood".
func add_decal(kind: StringName, pos: Vector3, radius: float, life: float = 40.0) -> void:
	var k := 0.0
	var col := Color(0.07, 0.06, 0.05, 0.85)
	match kind:
		&"scorch":
			k = 0.0
		&"crater":
			k = 1.0
			col = Color(0.24, 0.18, 0.12, 0.95)
		&"trample":
			k = 2.0
			col = Color(0.36, 0.29, 0.19, 0.85)
		&"blood":
			k = 0.0
			col = Color(0.36, 0.035, 0.03, 0.8)
		_:
			return
	if not _allowed(pos, false):
		return
	var i := _decal_next
	_decal_next = (_decal_next + 1) % MAX_DECALS
	var n := _ground_normal(pos)
	var ground := _ground(pos)
	var basis := _basis_from_normal(n, randf() * TAU).scaled(Vector3(radius, 1.0, radius))
	_decal_mm.set_instance_transform(i, Transform3D(basis, ground + n * 0.05))
	_decal_mm.set_instance_color(i, col)
	_decal_mm.set_instance_custom_data(i, Color(k, randf(), 0.0, 0.0))
	_decal_birth[i] = _time
	_decal_life[i] = maxf(1.0, life)
	_decal_color[i] = col
	_stats.decals += 1


func get_wind() -> Vector3:
	return _wind


func set_wind(wind: Vector3) -> void:
	_wind_base = Vector3(wind.x, 0.0, wind.z)
	_wind = _wind_base


## {emitters, rings, decals, fires (handles incl. smouldering), ground_fires (burning), smokes, lights,
##  spawned, culled, throttled}
func get_stats() -> Dictionary:
	_prune(_fires)
	_prune(_smokes)
	_prune(_ground_fires)
	var emitters := 0
	for kind in _pools:
		var ends: PackedFloat32Array = _pools[kind].ends
		for e in ends:
			if e > _time:
				emitters += 1
	var rings := 0
	for i in MAX_RINGS:
		if _ring_nodes[i].visible:
			rings += 1
	var lights := 0
	for l in _lights:
		if l.visible:
			lights += 1
	var decals := 0
	for i in MAX_DECALS:
		if _decal_life[i] > 0.0:
			decals += 1
	var burning_ground := 0
	for gf in _ground_fires:
		if not gf.dying:
			burning_ground += 1
	return {emitters = emitters, rings = rings, decals = decals, fires = _fires.size(),
		ground_fires = burning_ground, smokes = _smokes.size(), lights = lights,
		spawned = _stats.spawned, culled = _stats.culled, throttled = _stats.throttled}


## Number of effects currently alive (active emitters + rings + decals + fires + smoke columns).
func get_live_effect_count() -> int:
	var s := get_stats()
	return int(s.emitters) + int(s.rings) + int(s.decals) + int(s.fires) + int(s.smokes)


## Upper bound of get_live_effect_count() — the sum of every pool and cap.
func get_effect_cap() -> int:
	var c := MAX_RINGS + MAX_DECALS + MAX_FIRE_HANDLES + MAX_SMOKES
	for kind in KINDS:
		c += int(KINDS[kind].pool)
	return c


# ---------------------------------------------------------------------------
# per-frame
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	_time += delta
	_update_camera()
	# rings
	for i in MAX_RINGS:
		var node := _ring_nodes[i]
		if not node.visible:
			continue
		var t := (_time - _ring_start[i]) / _ring_dur[i]
		if t >= 1.0:
			node.visible = false
			continue
		_ring_mats[i].set_shader_parameter(&"progress", t)
		_marker_mats[i].set_shader_parameter(&"progress", t)
	# fire lights flicker
	for i in MAX_FIRE_LIGHTS:
		var l := _lights[i]
		if not l.visible:
			continue
		var h = _light_fire[i]
		if h == null or not is_instance_valid(h) or h.dying:
			l.visible = false
			_light_fire[i] = null
			continue
		l.global_position = h.global_position + Vector3(0.0, 1.2 * h.size, 0.0)
		l.light_energy = (2.2 + 0.7 * sin(_time * 13.0 + i * 2.1) * sin(_time * 8.7 + i)) * minf(2.0, 0.6 + 0.5 * h.size)
		h.flicker(_time)
	_decal_tick -= delta
	if _decal_tick <= 0.0:
		_decal_tick = 0.25
		_update_decals()
	_fire_tick -= delta
	if _fire_tick <= 0.0:
		_fire_tick = 0.3
		_update_fires()
	if _motes != null:
		_motes.emitting = _has_cam
		if _has_cam:
			_motes.global_position = _focus + Vector3(0.0, 4.0, 0.0)


func _update_camera() -> void:
	var cam: Camera3D = null
	if Game.player != null and is_instance_valid(Game.player):
		var c = Game.player.get("camera")
		if c != null and is_instance_valid(c) and c is Camera3D and c.is_inside_tree():
			cam = c
	if cam == null and is_inside_tree():
		var vp := get_viewport()
		if vp != null:
			cam = vp.get_camera_3d()
	if cam == null:
		_has_cam = false
		return
	_has_cam = true
	_cam_pos = cam.global_position
	var fwd := -cam.global_transform.basis.z
	if fwd.y < -0.05:
		_focus = _cam_pos + fwd * minf((_cam_pos.y - _height(_cam_pos.x, _cam_pos.z)) / -fwd.y, 400.0)
	else:
		_focus = _cam_pos + fwd * 40.0


## LOD + fog-of-war gate for a new effect.
func _allowed(pos: Vector3, small: bool, ignore_fog: bool = false) -> bool:
	if _has_cam:
		var d := Vector2(pos.x - _focus.x, pos.z - _focus.z).length()
		if d > ALL_FX_DISTANCE or (small and d > SMALL_FX_DISTANCE):
			return false
	if ignore_fog:
		return true
	var world = Game.world
	if world != null and is_instance_valid(world) and world.has_method("is_visible_to"):
		if not world.is_visible_to(Game.player_team, pos):
			return false
	return true


## True at most once per AREA_THROTTLE seconds per 3 m cell and channel.
func _area_ok(pos: Vector3, channel: int, interval: float = AREA_THROTTLE) -> bool:
	var key := Vector3i(int(floor(pos.x / 3.0)), channel, int(floor(pos.z / 3.0)))
	var last: float = _area_last.get(key, -100.0)
	if _time - last < interval:
		_stats.throttled += 1
		return false
	if _area_last.size() > 600:
		_area_last.clear()
	_area_last[key] = _time
	return true


func _update_decals() -> void:
	_decal_live = 0
	for i in MAX_DECALS:
		var life := _decal_life[i]
		if life <= 0.0:
			continue
		var age := _time - _decal_birth[i]
		if age >= life:
			_decal_life[i] = 0.0
			_decal_mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
			continue
		_decal_live += 1
		var fade_start := life * 0.6
		if age > fade_start:
			var c := _decal_color[i]
			c.a *= 1.0 - (age - fade_start) / (life - fade_start)
			_decal_mm.set_instance_color(i, c)


func _update_fires() -> void:
	# slow global wind drift
	_wind = _wind_base.rotated(Vector3.UP, sin(_time * 0.07) * 0.35) * (1.0 + 0.25 * sin(_time * 0.19))
	_prune(_fires)
	_prune(_smokes)
	_prune(_ground_fires)
	# pending generic ground fires (delayed a moment so an attach_fire for the same spot wins)
	var i := 0
	while i < _pending_fires.size():
		if _time >= float(_pending_fires[i][1]):
			var pos: Vector3 = _pending_fires[i][0]
			_pending_fires.remove_at(i)
			if not _fire_near(pos, 3.0):
				_make_ground_fire(pos, 1.0, INF)
		else:
			i += 1
	for gf in _ground_fires:
		if not gf.dying and _time >= gf.expires_at:
			gf.extinguish()
	# detail LOD + wind
	for h in _fires:
		h.set_wind(_wind)
		if _has_cam:
			h.set_detail(h.global_position.distance_to(_focus) < FIRE_DETAIL_DISTANCE)
	for s in _smokes:
		s.set_wind(_wind)
		if _has_cam and s.smoke != null and not s.dying:
			s.smoke.emitting = s.global_position.distance_to(_focus) < FIRE_DETAIL_DISTANCE
	# the fires nearest to the camera focus get the real lights
	var ref := _focus if _has_cam else Vector3.ZERO
	var taken: Array = []
	for li in MAX_FIRE_LIGHTS:
		var best = null
		var best_d := 1.0e12
		for h in _fires:
			if h.dying or taken.has(h):
				continue
			var d: float = h.global_position.distance_squared_to(ref) if _has_cam else float(taken.size())
			if d < best_d:
				best_d = d
				best = h
		_light_fire[li] = best
		_lights[li].visible = best != null
		if best != null:
			taken.append(best)
			_lights[li].omni_range = 7.0 + 4.0 * best.size
			_lights[li].global_position = best.global_position + Vector3(0.0, 1.2 * best.size, 0.0)


func _prune(list: Array) -> void:
	var i := list.size() - 1
	while i >= 0:
		var h = list[i]
		if h == null or not is_instance_valid(h) or h.is_queued_for_deletion():
			list.remove_at(i)
		i -= 1


func _fire_near(pos: Vector3, radius: float) -> bool:
	var r2 := radius * radius
	for h in _fires:
		if is_instance_valid(h) and not h.dying and h.global_position.distance_squared_to(pos) < r2:
			return true
	return false


# ---------------------------------------------------------------------------
# construction
# ---------------------------------------------------------------------------

func _build_resources() -> void:
	_tex_soft = _radial_texture([0.0, 0.45, 1.0], [Color(1, 1, 1, 1), Color(1, 1, 1, 0.55), Color(1, 1, 1, 0)])
	_tex_puff = _radial_texture([0.0, 0.6, 1.0], [Color(1, 1, 1, 0.9), Color(1, 1, 1, 0.6), Color(1, 1, 1, 0)])
	_mat_soft = _particle_material(_tex_puff, false)
	_mat_add = _particle_material(_tex_soft, true)
	_mat_chunk = StandardMaterial3D.new()
	_mat_chunk.vertex_color_use_as_albedo = true
	_mat_chunk.roughness = 1.0
	_mat_chunk.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_glow = StandardMaterial3D.new()
	_mat_glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat_glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_glow.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_mat_glow.albedo_texture = _tex_soft
	_mat_glow.albedo_color = Color(1.0, 0.45, 0.1, 0.55)
	_mat_glow.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat_glow.disable_receive_shadows = true
	_quad = QuadMesh.new()
	_quad.size = Vector2(1, 1)
	_box = BoxMesh.new()
	_box.size = Vector3(0.22, 0.22, 0.22)
	_splinter = BoxMesh.new()
	_splinter.size = Vector3(0.06, 0.4, 0.06)
	_glow_mesh = PlaneMesh.new()
	_glow_mesh.size = Vector2(2, 2)
	_curves["grow"] = _curve([Vector2(0.0, 0.45), Vector2(0.3, 0.8), Vector2(1.0, 1.0)])
	_curves["shrink"] = _curve([Vector2(0.0, 1.0), Vector2(0.6, 0.7), Vector2(1.0, 0.0)])
	_curves["flat"] = _curve([Vector2(0.0, 1.0), Vector2(0.8, 1.0), Vector2(1.0, 0.6)])
	_curves["flame"] = _curve([Vector2(0.0, 0.5), Vector2(0.25, 1.0), Vector2(1.0, 0.15)])
	_fire_ramp = _gradient([0.0, 0.25, 0.6, 1.0],
		[Color(1.0, 0.92, 0.55, 0.0), Color(1.0, 0.72, 0.22, 0.95), Color(0.95, 0.3, 0.05, 0.7), Color(0.4, 0.05, 0.0, 0.0)])
	_smoke_ramp = _gradient([0.0, 0.15, 0.6, 1.0],
		[Color(0.12, 0.1, 0.09, 0.0), Color(0.1, 0.09, 0.09, 0.85), Color(0.26, 0.26, 0.26, 0.55), Color(0.5, 0.5, 0.5, 0.0)])
	_ember_ramp = _gradient([0.0, 0.7, 1.0], [Color(1.0, 0.8, 0.3, 1.0), Color(1.0, 0.35, 0.05, 0.8), Color(0.8, 0.1, 0.0, 0.0)])
	_chimney_ramp = _gradient([0.0, 0.15, 1.0], [Color(0.55, 0.55, 0.55, 0.0), Color(0.5, 0.5, 0.5, 0.6), Color(0.75, 0.75, 0.75, 0.0)])


func _radial_texture(offsets: Array, colors: Array) -> GradientTexture2D:
	var t := GradientTexture2D.new()
	t.gradient = _gradient(offsets, colors)
	t.width = 64
	t.height = 64
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	return t


func _gradient(offsets: Array, colors: Array) -> Gradient:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array(offsets)
	g.colors = PackedColorArray(colors)
	return g


func _curve(points: Array) -> Curve:
	var c := Curve.new()
	for p in points:
		c.add_point(p)
	return c


func _particle_material(tex: Texture2D, additive: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = tex
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.disable_receive_shadows = true
	if additive:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	return m


func _new_particles(amount: int, life: float, mat: Material, mesh: Mesh = null) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = amount
	p.lifetime = life
	p.mesh = mesh if mesh != null else _quad
	p.material_override = mat
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.extra_cull_margin = 40.0
	p.emitting = false
	return p


func _build_pools() -> void:
	for kind in KINDS:
		var cfg: Dictionary = KINDS[kind]
		var emitters: Array[CPUParticles3D] = []
		var ends := PackedFloat32Array()
		ends.resize(int(cfg.pool))
		ends.fill(-1.0)
		var mesh_kind: String = cfg.get("mesh", "quad")
		var mat: Material = _mat_chunk
		var mesh: Mesh = _box
		if mesh_kind == "quad":
			mesh = _quad
			mat = _mat_add if cfg.get("add", false) else _mat_soft
		elif mesh_kind == "splinter":
			mesh = _splinter
		for i in int(cfg.pool):
			var p := _new_particles(int(cfg.amount), float(cfg.life), mat, mesh)
			p.one_shot = true
			p.explosiveness = cfg.get("expl", 0.95)
			p.local_coords = false
			p.randomness = 0.4
			p.lifetime_randomness = 0.35
			p.spread = cfg.spread
			p.flatness = cfg.get("flat", 0.0)
			var damp: float = cfg.get("damp", 0.0)
			p.damping_min = damp
			p.damping_max = damp * 1.5
			p.scale_amount_curve = _curves[cfg.curve]
			p.color_ramp = _gradient([0.0, 0.25, 1.0], [cfg.c0, cfg.c0, cfg.c1])
			if cfg.get("ring", false):
				p.emission_shape = CPUParticles3D.EMISSION_SHAPE_RING
				p.emission_ring_axis = Vector3.UP
				p.emission_ring_height = 0.1
			else:
				p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
			if mesh_kind != "quad":
				var spin: float = cfg.get("spin", 0.0)
				p.particle_flag_rotate_y = true
				p.angle_min = 0.0
				p.angle_max = 360.0
				p.angular_velocity_min = -spin
				p.angular_velocity_max = spin
			add_child(p)
			emitters.append(p)
		_pools[kind] = {emitters = emitters, ends = ends, next = 0, cfg = cfg}


func _build_rings() -> void:
	var ring_shader := Shader.new()
	ring_shader.code = RING_SHADER
	var marker_shader := Shader.new()
	marker_shader.code = MARKER_SHADER
	var plane := PlaneMesh.new()
	plane.size = Vector2(2, 2)
	var marker_mesh := QuadMesh.new()
	marker_mesh.size = Vector2(1, 1)
	marker_mesh.center_offset = Vector3(0, 0.5, 0)
	_ring_start.resize(MAX_RINGS)
	_ring_dur.resize(MAX_RINGS)
	for i in MAX_RINGS:
		var root := Node3D.new()
		root.visible = false
		add_child(root)
		var rm := ShaderMaterial.new()
		rm.shader = ring_shader
		rm.render_priority = 2
		var mi := MeshInstance3D.new()
		mi.name = "Ring"
		mi.mesh = plane
		mi.material_override = rm
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
		var mm := ShaderMaterial.new()
		mm.shader = marker_shader
		# two crossed vertical quads read from any camera yaw
		for k in 2:
			var mk := MeshInstance3D.new()
			mk.name = "Marker%d" % k
			mk.mesh = marker_mesh
			mk.material_override = mm
			mk.rotation.y = k * PI * 0.5
			mk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(mk)
		_ring_nodes.append(root)
		_ring_mats.append(rm)
		_marker_mats.append(mm)
		_ring_start[i] = 0.0
		_ring_dur[i] = 1.0


func _build_decals() -> void:
	var shader := Shader.new()
	shader.code = DECAL_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.render_priority = -1
	var plane := PlaneMesh.new()
	plane.size = Vector2(2, 2)
	plane.material = mat
	_decal_mm = MultiMesh.new()
	_decal_mm.transform_format = MultiMesh.TRANSFORM_3D
	_decal_mm.use_colors = true
	_decal_mm.use_custom_data = true
	_decal_mm.mesh = plane
	_decal_mm.instance_count = MAX_DECALS
	_decal_birth.resize(MAX_DECALS)
	_decal_life.resize(MAX_DECALS)
	_decal_color.resize(MAX_DECALS)
	for i in MAX_DECALS:
		_decal_mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
		_decal_mm.set_instance_color(i, Color(0, 0, 0, 0))
		_decal_mm.set_instance_custom_data(i, Color(0, 0, 0, 0))
		_decal_birth[i] = 0.0
		_decal_life[i] = 0.0
		_decal_color[i] = Color(0, 0, 0, 0)
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Decals"
	mmi.multimesh = _decal_mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.custom_aabb = AABB(Vector3(-2000, -500, -2000), Vector3(4000, 1000, 4000))
	add_child(mmi)


func _build_lights() -> void:
	for i in MAX_FIRE_LIGHTS:
		var l := OmniLight3D.new()
		l.light_color = Color(1.0, 0.58, 0.22)
		l.light_energy = 2.2
		l.omni_range = 10.0
		l.omni_attenuation = 1.4
		l.shadow_enabled = false
		l.visible = false
		add_child(l)
		_lights.append(l)
		_light_fire.append(null)


func _build_atmosphere() -> void:
	_motes = _new_particles(56, 7.0, _mat_add)
	_motes.name = "Motes"
	_motes.local_coords = false
	_motes.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_motes.emission_box_extents = Vector3(34, 5, 30)
	_motes.direction = Vector3(1, 0.15, 0.3)
	_motes.spread = 40.0
	_motes.initial_velocity_min = 0.3
	_motes.initial_velocity_max = 1.0
	_motes.gravity = Vector3(0.1, 0.02, 0.05)
	_motes.scale_amount_min = 0.1
	_motes.scale_amount_max = 0.2
	_motes.color_ramp = _gradient([0.0, 0.2, 0.8, 1.0],
		[Color(1, 0.95, 0.8, 0.0), Color(1, 0.95, 0.8, 0.4), Color(1, 0.95, 0.8, 0.4), Color(1, 0.95, 0.8, 0.0)])
	_motes.preprocess = 3.0
	add_child(_motes)


func _make_fire(parent: Node3D, size: float, offset: Vector3) -> Node3D:
	_prune(_fires)
	if _fires.size() >= MAX_FIRE_HANDLES:
		return null
	size = clampf(size, 0.3, 5.0)
	var live := 0
	for f in _fires:
		if not f.lite and not f.dying:
			live += 1
	var lite := live >= MAX_FIRES
	var h: Node3D = FireScript.new()
	h.name = "VfxFire"
	h.size = size
	h.lite = lite
	parent.add_child(h)
	h.position = offset
	var vs := sqrt(size)
	# flames
	var f := _new_particles(8 if lite else 14, 0.75, _mat_add)
	f.local_coords = false
	f.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	f.emission_sphere_radius = 0.4 * size
	f.direction = Vector3.UP
	f.spread = 14.0
	f.initial_velocity_min = 1.4 * vs
	f.initial_velocity_max = 3.0 * vs
	f.gravity = Vector3(0, 1.5, 0)
	f.scale_amount_min = 0.9 * size
	f.scale_amount_max = 1.6 * size
	f.scale_amount_curve = _curves["flame"]
	f.color_ramp = _fire_ramp
	f.randomness = 0.5
	h.add_child(f)
	f.emitting = true
	h.flames = f
	if not lite:
		# smoke column, leaning with the wind
		var s := _new_particles(22, 4.2, _mat_soft)
		s.local_coords = false
		s.position = Vector3(0, 0.8 * size, 0)
		s.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		s.emission_sphere_radius = 0.3 * size
		s.direction = Vector3.UP
		s.spread = 12.0
		s.initial_velocity_min = 1.6 * vs
		s.initial_velocity_max = 2.6 * vs
		s.scale_amount_min = 1.5 * size
		s.scale_amount_max = 2.6 * size
		s.scale_amount_curve = _curves["grow"]
		s.color_ramp = _smoke_ramp
		h.add_child(s)
		s.emitting = true
		h.smoke = s
		# embers
		var e := _new_particles(7, 1.7, _mat_add)
		e.local_coords = false
		e.position = Vector3(0, 0.5 * size, 0)
		e.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		e.emission_sphere_radius = 0.4 * size
		e.direction = Vector3.UP
		e.spread = 30.0
		e.initial_velocity_min = 1.5 * vs
		e.initial_velocity_max = 3.5 * vs
		e.scale_amount_min = 0.2
		e.scale_amount_max = 0.34
		e.color_ramp = _ember_ramp
		e.randomness = 0.6
		h.add_child(e)
		e.emitting = true
		h.embers = e
		# scorch glow on the ground
		var g := MeshInstance3D.new()
		g.mesh = _glow_mesh
		g.material_override = _mat_glow
		g.position = Vector3(0, 0.12, 0)
		g.scale = Vector3(size, 1.0, size) * 2.6
		g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		h.add_child(g)
		h.glow = g
	h.set_wind(_wind)
	_fires.append(h)
	return h


func _make_ground_fire(pos: Vector3, size: float, ttl: float) -> Node3D:
	_prune(_ground_fires)
	if _ground_fires.size() >= MAX_GROUND_FIRES:
		var oldest = _ground_fires.pop_front()
		if is_instance_valid(oldest):
			oldest.queue_free()
	var h := _make_fire(self, size, Vector3.ZERO)
	if h == null:
		return null
	h.global_position = _ground(pos)
	h.expires_at = _time + ttl
	_ground_fires.append(h)
	return h


func _start_ring(pos: Vector3, color: Color, radius: float, duration: float, marker: bool) -> void:
	if not _allowed(pos, false, marker):
		return
	var i := _ring_next
	_ring_next = (_ring_next + 1) % MAX_RINGS
	var root := _ring_nodes[i]
	var n := _ground_normal(pos)
	radius = clampf(radius, 0.3, 60.0)
	root.global_transform = Transform3D(_basis_from_normal(n, 0.0), _ground(pos) + n * 0.08)
	var ring_node: MeshInstance3D = root.get_child(0)
	ring_node.scale = Vector3(radius, 1.0, radius)
	var rm := _ring_mats[i]
	rm.set_shader_parameter(&"color", color)
	rm.set_shader_parameter(&"progress", 0.0)
	rm.set_shader_parameter(&"thickness", clampf(0.22 / radius, 0.012, 0.12))
	var mm := _marker_mats[i]
	mm.set_shader_parameter(&"color", color)
	mm.set_shader_parameter(&"progress", 0.0)
	for k in 2:
		var mk: MeshInstance3D = root.get_child(1 + k)
		mk.visible = marker
		mk.scale = Vector3(0.5 + radius * 0.2, 3.0 + radius * 1.2, 1.0)
	root.visible = true
	_ring_start[i] = _time
	_ring_dur[i] = maxf(0.1, duration)
	_stats.rings += 1


# ---------------------------------------------------------------------------
# terrain helpers
# ---------------------------------------------------------------------------

func _height(x: float, z: float) -> float:
	var world = Game.world
	if world != null and is_instance_valid(world) and world.has_method("get_height"):
		return world.get_height(x, z)
	return 0.0


func _ground(pos: Vector3) -> Vector3:
	return Vector3(pos.x, _height(pos.x, pos.z), pos.z)


func _ground_normal(pos: Vector3) -> Vector3:
	var e := 0.75
	var dx := _height(pos.x - e, pos.z) - _height(pos.x + e, pos.z)
	var dz := _height(pos.x, pos.z - e) - _height(pos.x, pos.z + e)
	return Vector3(dx, 2.0 * e, dz).normalized()


func _basis_from_normal(n: Vector3, yaw: float) -> Basis:
	var x := Vector3(cos(yaw), 0.0, sin(yaw))
	x = (x - n * x.dot(n)).normalized()
	var z := x.cross(n).normalized()
	return Basis(x, n, z)


# ---------------------------------------------------------------------------
# Events -> effects
# ---------------------------------------------------------------------------

func _connect_events() -> void:
	Events.melee_hit.connect(_on_melee_hit)
	Events.projectile_impact.connect(_on_projectile_impact)
	Events.charge_impact.connect(_on_charge_impact)
	Events.soldier_killed.connect(_on_soldier_killed)
	Events.squad_rallied.connect(_on_squad_rallied)
	Events.squad_promoted.connect(_on_squad_promoted)
	Events.ability_used.connect(_on_ability_used)
	Events.building_placed.connect(_on_building_placed)
	Events.building_completed.connect(_on_building_completed)
	Events.building_damaged.connect(_on_building_damaged)
	Events.structure_collapsed.connect(_on_structure_collapsed)
	Events.tree_felled.connect(_on_tree_felled)
	Events.fire_started.connect(_on_fire_started)
	Events.fire_extinguished.connect(_on_fire_extinguished)
	Events.alert.connect(_on_alert)
	Events.match_ended.connect(_on_match_ended)
	Events.combat_callout.connect(_on_combat_callout)
	Events.squad_routed.connect(_on_squad_routed)
	Events.squad_charged.connect(_on_squad_charged)


func _on_combat_callout(pos: Vector3, kind: StringName, team: int) -> void:
	# one word per moment: the same call from the same patch of ground is not repeated at once
	var key := "%s:%d:%d" % [kind, int(pos.x / 8.0), int(pos.z / 8.0)]
	if _time - float(_callout_last.get(key, -100.0)) < 2.5:
		return
	if not _allowed(pos, false):
		return
	if _callout_last.size() > 200:
		_callout_last.clear()
	_callout_last[key] = _time
	callouts.say_kind(_ground(pos), kind, team)
	match kind:
		&"flanked", &"rear":
			ring(pos, Color(1.0, 0.3, 0.2), 5.0, 0.7)
		&"spears_hold":
			spawn(&"sparks", pos + Vector3(0, 1.2, 0), 1.4)


func _on_squad_routed(squad) -> void:
	if not _node_ok(squad):
		return
	var pos: Vector3 = squad.get_center()
	spawn(&"dust_ring", pos, 1.3)
	spawn(&"dust_big", pos, 0.7)
	ring(pos, Color(0.95, 0.95, 0.9), _entity_radius(squad) + 2.0, 0.9)


func _on_squad_charged(squad, _target) -> void:
	if not _node_ok(squad):
		return
	var pos: Vector3 = squad.get_center()
	var back: Vector3 = -squad.get_facing() if squad.has_method("get_facing") else Vector3.ZERO
	spawn(&"dust_big", pos + back * 2.0, 0.8)
	spawn(&"dust_ring", pos, 1.1)


func _on_melee_hit(pos: Vector3, weapon: StringName, blocked: bool) -> void:
	if not _area_ok(pos, 0):
		return
	var at := pos + Vector3(0.0, 1.1, 0.0) if pos.y - _height(pos.x, pos.z) < 0.5 else pos
	if blocked:
		spawn(&"sparks", at)
		return
	var w := String(weapon)
	if w.contains("blunt") or w.contains("siege") or w.contains("mace") or w.contains("hammer"):
		spawn(&"dust", at, 0.7)
	elif randf() < 0.3:
		spawn(&"sparks", at, 0.8)
	else:
		spawn(&"blood", at)


func _on_projectile_impact(pos: Vector3, kind: StringName, hit: bool) -> void:
	match kind:
		&"boulder":
			spawn(&"dust_big", pos, 1.0)
			spawn(&"rubble", pos + Vector3(0, 0.3, 0), 1.3)
			spawn(&"dust_ring", pos, 1.4)
			add_decal(&"crater", pos, 2.6, 60.0)
		&"fire_pot":
			spawn(&"fire_burst", pos + Vector3(0, 0.5, 0), 1.2)
			spawn(&"embers", pos + Vector3(0, 0.5, 0), 1.5)
			spawn(&"smoke_puff", pos + Vector3(0, 1.0, 0), 1.3)
			add_decal(&"scorch", pos, 2.8, 50.0)
			if _allowed(pos, false) and not _fire_near(pos, 2.5):
				_make_ground_fire(pos, 0.9, 5.0)
		_:
			if not _area_ok(pos, 1, 0.1):
				return
			if hit:
				spawn(&"blood", pos + Vector3(0, 0.3, 0), 0.7)
			else:
				spawn(&"dust", pos, 0.45)


func _on_charge_impact(pos: Vector3, strength: float) -> void:
	var s := clampf(strength, 0.4, 2.5)
	spawn(&"dust_ring", pos, 1.2 * s)
	spawn(&"dust_big", pos, 0.55 * s)
	add_decal(&"trample", pos, 3.0 * sqrt(s), 30.0)


func _on_soldier_killed(_squad, pos: Vector3, _killer) -> void:
	if _area_ok(pos, 2, 0.3):
		spawn(&"dust", pos, 0.8)
		spawn(&"blood", pos + Vector3(0.0, 0.8, 0.0), 1.3)
	# the ground remembers where men fell
	if _area_ok(pos, 3, 4.0):
		add_decal(&"blood", pos, randf_range(0.8, 1.3), 50.0)


func _on_squad_rallied(squad) -> void:
	if _node_ok(squad):
		spawn_tinted(&"rally", squad.get_center(), _team_color(squad), 1.0)


func _on_squad_promoted(squad, _veterancy: int) -> void:
	if _node_ok(squad):
		var pos: Vector3 = squad.get_center()
		spawn(&"motes_gold", pos + Vector3(0, 1.0, 0), 1.0)
		ring(pos, Color(1.0, 0.82, 0.3), 2.5, 0.7)


func _on_ability_used(squad, ability_id: StringName) -> void:
	if not _node_ok(squad):
		return
	var pos: Vector3 = squad.get_center()
	var radius: float = Defs.ability(ability_id).get("radius", 6.0)
	match ability_id:
		&"rally":
			var col := _team_color(squad)
			spawn_tinted(&"rally", pos, col, 1.2)
			ring(pos, col, radius, 1.3)
		&"inspire":
			spawn(&"heal", pos + Vector3(0, 0.5, 0), 1.6)
			spawn(&"motes_gold", pos + Vector3(0, 1.0, 0), 1.2)
			ring(pos, Color(1.0, 0.84, 0.35), radius, 1.3)
		&"charge":
			spawn(&"dust_ring", pos, 1.0)
		&"brace", &"shield_wall", &"pavise":
			spawn(&"dust", pos, 1.2)


func _on_building_placed(building) -> void:
	if Game.match_time < 0.5 or not _node_ok(building):
		return
	var r := _entity_radius(building)
	spawn(&"dust_ring", building.get_center(), clampf(r / 1.5, 0.6, 4.0))


func _on_building_completed(building) -> void:
	if Game.match_time < 0.5 or not _node_ok(building):
		return
	var pos: Vector3 = building.get_center()
	var r := _entity_radius(building)
	spawn(&"dust_ring", pos, clampf(r / 1.5, 0.6, 4.0))
	spawn(&"motes_gold", pos + Vector3(0, 1.5, 0), clampf(r / 2.0, 1.0, 2.5))
	ring(pos, Color(1.0, 0.86, 0.4), r + 1.0, 0.8)


func _on_building_damaged(building, amount: float) -> void:
	if not _node_ok(building):
		return
	var pos: Vector3 = building.get_center()
	if not _area_ok(pos, 3, 0.25):
		return
	var r := _entity_radius(building)
	var at := pos + Vector3(randf_range(-r, r) * 0.6, 1.0 + randf() * 1.5, randf_range(-r, r) * 0.6)
	var mat: StringName = &"wood"
	var def = building.get("def")
	if def is Dictionary:
		mat = def.get("material", &"wood")
	var s := clampf(0.7 + amount * 0.02, 0.7, 1.8)
	if mat == &"stone":
		spawn(&"rubble", at, s)
	else:
		spawn(&"splinters", at, s)
	spawn(&"dust", at, s)


func _on_structure_collapsed(pos: Vector3, size: float) -> void:
	var s := clampf(size / 4.0, 0.5, 3.0)
	spawn(&"dust_big", pos + Vector3(0, 0.5, 0), s)
	spawn(&"debris", pos + Vector3(0, 1.0, 0), clampf(s, 0.6, 1.6))
	spawn(&"dust_ring", pos, s * 1.5)
	spawn(&"smoke_linger", pos + Vector3(0, 1.0, 0), s)
	add_decal(&"trample", pos, maxf(2.0, size * 0.75), 80.0)


func _on_tree_felled(pos: Vector3) -> void:
	spawn(&"leaves", pos + Vector3(0, 2.0, 0), 1.0)
	spawn(&"dust", pos, 1.3)


func _on_fire_started(pos: Vector3) -> void:
	# Generic ground fire (burning forest patch etc.) unless something already
	# attached a fire here; delayed a moment so attach_fire for the same spot wins.
	if _fire_near(pos, 3.0):
		return
	for p in _pending_fires:
		if (p[0] as Vector3).distance_squared_to(pos) < 9.0:
			return
	if _pending_fires.size() < MAX_GROUND_FIRES:
		_pending_fires.append([pos, _time + 0.12])


func _on_fire_extinguished(pos: Vector3) -> void:
	var i := _pending_fires.size() - 1
	while i >= 0:
		if (_pending_fires[i][0] as Vector3).distance_squared_to(pos) < 12.0:
			_pending_fires.remove_at(i)
		i -= 1
	var best = null
	var best_d := 12.25
	for gf in _ground_fires:
		if is_instance_valid(gf) and not gf.dying:
			var d: float = gf.global_position.distance_squared_to(_ground(pos))
			if d < best_d:
				best_d = d
				best = gf
	if best != null:
		best.extinguish()
		add_decal(&"scorch", pos, 1.8, 45.0)


func _on_alert(kind: StringName, _text: String, pos: Vector3) -> void:
	if pos == Vector3.ZERO:
		return
	match kind:
		&"under_attack":
			ping(pos, Color(1.0, 0.25, 0.2), 4.0)
		&"supply_low":
			ping(pos, Color(1.0, 0.65, 0.15), 3.0)
		&"building_complete":
			ping(pos, Color(0.45, 0.95, 0.5), 3.0)
		&"unit_trained":
			ping(pos, Color(0.45, 0.7, 1.0), 2.5)
		&"research_done":
			ping(pos, Color(0.8, 0.6, 1.0), 2.5)
		&"cant_place":
			ping(pos, Color(1.0, 0.3, 0.25), 1.5)
		&"info":
			ping(pos, Color(1.0, 1.0, 1.0), 2.5)


func _on_match_ended(winner_team: int, _reason: String) -> void:
	if winner_team != Game.player_team:
		return
	var pos := _focus
	var eco = Game.economy
	if eco != null and is_instance_valid(eco) and eco.has_method("get_keep"):
		var keep = eco.get_keep(Game.player_team)
		if _node_ok(keep):
			pos = keep.get_center()
	spawn(&"motes_gold", pos + Vector3(0, 3.0, 0), 2.5)
	spawn_tinted(&"rally", pos, Color(1.0, 0.85, 0.35), 2.0)


func _node_ok(e) -> bool:
	return e != null and is_instance_valid(e) and e is Node and e.has_method("get_center")


func _entity_radius(e) -> float:
	return float(e.get_radius()) if e.has_method("get_radius") else 2.0


func _team_color(e) -> Color:
	var t = e.get("team")
	if t is int:
		return Game.team_color(t).lightened(0.25)
	return Color(1.0, 0.9, 0.6)
