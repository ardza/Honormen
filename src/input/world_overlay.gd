extends Node3D
## Immediate-mode in-world overlay for the PlayerController: reticle, selection
## rings, hover highlight, range rings, paint-selection circle, order markers,
## rally flags, facing arrows. Rebuilt every frame between begin_frame() and
## end_frame().
##
## Two primitives:
##   * "decals": terrain-aligned quads drawn by one MultiMesh with a procedural
##     ring shader (cheap: one instance per ring, any style).
##   * "ribbons": terrain-hugging triangles (big circles, lines, fills, boxes)
##     collected into one ArrayMesh.

enum Style { SELECT, HOVER, RETICLE, ATTACK, GATHER, BUILD, MARKER, FRIENDLY, DISC, ALLY_SELECT }

const MAX_DECALS := 384
const LIFT := 0.14

const _SHADER := "
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
varying vec4 v_col;
varying vec4 v_data;

void vertex() {
	v_col = COLOR;
	v_data = INSTANCE_CUSTOM;
}

float band(float d, float c, float w, float aa) {
	return 1.0 - smoothstep(w * 0.5, w * 0.5 + aa, abs(d - c));
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float ang = atan(p.x, -p.y);
	float turn = ang / 6.2831853 + 0.5;
	float m = 1.0 / max(v_data.w, 0.25);
	float aa = fwidth(r) * 1.5 + 0.0005;
	int style = int(v_data.z + 0.5);
	vec3 c = v_col.rgb;
	float a = 0.0;
	if (style == 0 || style == 9) {
		float w = clamp(0.17 * m, 0.02, 0.16);
		a = band(r, 1.0 - w * 0.5 - aa, w, aa) * 0.95;
		if (style == 9) {
			a *= step(0.5, fract(turn * 20.0));
		}
		float iw = clamp(0.2 * m, 0.02, 0.14);
		float r1 = 1.0 - w - iw * 1.1;
		if (v_data.x < 0.995) {
			float hb = band(r, r1, iw, aa);
			vec3 hc = mix(vec3(0.9, 0.12, 0.08), vec3(0.25, 0.9, 0.3), smoothstep(0.2, 0.8, v_data.x));
			float on = step(turn, v_data.x);
			c = mix(c, mix(vec3(0.0), hc, on), hb);
			a = max(a, hb * mix(0.35, 0.95, on));
		}
		if (v_data.y < 0.6) {
			float r2 = r1 - iw * 1.5;
			float mb = band(r, r2, iw * 0.7, aa) * step(turn, v_data.y);
			float pulse = 0.65 + 0.35 * sin(TIME * 7.0);
			c = mix(c, vec3(1.0, 0.95, 0.75), mb);
			a = max(a, mb * pulse);
		}
	} else if (style == 1) {
		float w = clamp(0.14 * m, 0.02, 0.14);
		float dash = step(0.42, fract(turn * 14.0 + TIME * 0.35));
		a = band(r, 1.0 - w * 0.5 - aa, w, aa) * dash * 0.9;
	} else if (style == 2) {
		float w = 0.045;
		a = band(r, 0.6, w, aa) * 0.9;
		a = max(a, 1.0 - smoothstep(0.06, 0.06 + aa, r));
		float tick = step(abs(p.x), w * 0.7) + step(abs(p.y), w * 0.7);
		a = max(a, min(tick, 1.0) * step(0.74, r) * step(r, 0.98) * 0.9);
	} else if (style == 3) {
		float pulse = 0.5 + 0.5 * sin(TIME * 9.0);
		float w = clamp(0.2 * m, 0.03, 0.12);
		a = band(r, 0.9 - 0.05 * pulse, w, aa);
		vec2 q = abs(p);
		float d = abs(q.x - q.y) * 0.7071;
		float spike = 1.0 - smoothstep(0.0, 0.11 * (r - 0.22), d);
		a = max(a, spike * step(0.24, r) * step(r, 0.72));
		a *= 0.95;
	} else if (style == 4) {
		float w = clamp(0.16 * m, 0.03, 0.12);
		a = band(r, 0.88, w, aa) * step(0.5, fract(turn * 8.0 - TIME * 0.25)) * 0.95;
		a = max(a, 1.0 - smoothstep(0.09, 0.09 + aa, r));
	} else if (style == 5) {
		vec2 q = abs(p);
		float d = max(q.x, q.y);
		float corner = step(0.5, min(q.x, q.y));
		a = band(d, 0.9, 0.09, aa) * corner * 0.95;
		a = max(a, 1.0 - smoothstep(0.07, 0.07 + aa, r));
	} else if (style == 6) {
		a = (1.0 - smoothstep(0.38, 0.38 + aa, r)) * 0.85;
		a = max(a, band(r, 0.86, 0.12, aa) * 0.8);
	} else if (style == 7) {
		float w = clamp(0.16 * m, 0.03, 0.12);
		float gap = step(0.2, abs(fract(turn * 4.0 + 0.5) - 0.5));
		a = band(r, 0.92, w, aa) * gap * 0.95;
		a = max(a, 1.0 - smoothstep(0.05, 0.05 + aa, r));
	} else {
		a = (1.0 - smoothstep(1.0 - aa * 2.0, 1.0, r)) * 0.22;
		a = max(a, band(r, 0.97, 0.05, aa) * 0.9);
	}
	ALBEDO = c;
	ALPHA = clamp(a * v_col.a, 0.0, 1.0);
}
"

var _mm: MultiMesh
var _mm_node: MultiMeshInstance3D
var _mesh: ArrayMesh
var _mesh_node: MeshInstance3D
var _count: int = 0
var _verts := PackedVector3Array()
var _cols := PackedColorArray()


func _init() -> void:
	name = "WorldOverlay"
	var shader := Shader.new()
	shader.code = _SHADER
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.render_priority = 2
	var quad := PlaneMesh.new()
	quad.size = Vector2(2, 2)
	quad.material = mat
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_colors = true
	_mm.use_custom_data = true
	_mm.mesh = quad
	_mm.instance_count = MAX_DECALS
	_mm.visible_instance_count = 0
	_mm_node = MultiMeshInstance3D.new()
	_mm_node.name = "Decals"
	_mm_node.multimesh = _mm
	_mm_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mm_node.custom_aabb = AABB(Vector3(-200, -200, -200), Vector3(1200, 600, 1200))
	add_child(_mm_node)

	var rmat := StandardMaterial3D.new()
	rmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rmat.vertex_color_use_as_albedo = true
	rmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	rmat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	rmat.render_priority = 1
	_mesh = ArrayMesh.new()
	_mesh_node = MeshInstance3D.new()
	_mesh_node.name = "Ribbons"
	_mesh_node.mesh = _mesh
	_mesh_node.material_override = rmat
	_mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh_node.custom_aabb = AABB(Vector3(-200, -200, -200), Vector3(1200, 600, 1200))
	add_child(_mesh_node)


func begin_frame() -> void:
	_count = 0
	_verts.clear()
	_cols.clear()


func end_frame() -> void:
	_mm.visible_instance_count = _count
	_mesh.clear_surfaces()
	if _verts.size() >= 3:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = _verts
		arrays[Mesh.ARRAY_COLOR] = _cols
		_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)


func get_decal_count() -> int:
	return _count


func get_vertex_count() -> int:
	return _verts.size()


# ---------------------------------------------------------------------------
# Decals
# ---------------------------------------------------------------------------

## Terrain-aligned ring/marker. `health`/`morale` (0..1) only matter for SELECT styles.
func decal(pos: Vector3, radius: float, color: Color, style: int, health: float = 1.0, morale: float = 1.0, spin: float = 0.0) -> void:
	if _count >= MAX_DECALS or radius <= 0.01:
		return
	var e := clampf(radius * 0.7, 0.5, 3.0)
	var h0 := _hy(pos.x, pos.z)
	var n := Vector3(_hy(pos.x - e, pos.z) - _hy(pos.x + e, pos.z), 2.0 * e, _hy(pos.x, pos.z - e) - _hy(pos.x, pos.z + e)).normalized()
	var fwd := Vector3(sin(spin), 0.0, -cos(spin))
	var x := n.cross(fwd)
	if x.length_squared() < 0.0001:
		x = Vector3.RIGHT
	x = -x.normalized()
	var z := x.cross(n).normalized()
	var b := Basis(x * radius, n, z * radius)
	_mm.set_instance_transform(_count, Transform3D(b, Vector3(pos.x, h0 + LIFT, pos.z)))
	_mm.set_instance_color(_count, color)
	_mm.set_instance_custom_data(_count, Color(health, morale, float(style), radius))
	_count += 1


# ---------------------------------------------------------------------------
# Ribbons
# ---------------------------------------------------------------------------

func circle(center: Vector3, radius: float, color: Color, width: float = 0.25, dashed: bool = false) -> void:
	if radius <= 0.05:
		return
	var seg := clampi(int(radius * 2.4), 24, 96)
	if dashed:
		seg += seg % 2
	var r0 := maxf(0.0, radius - width * 0.5)
	var r1 := radius + width * 0.5
	var prev_in := Vector3.ZERO
	var prev_out := Vector3.ZERO
	for i in seg + 1:
		var a := TAU * float(i) / float(seg)
		var dx := cos(a)
		var dz := sin(a)
		var p_in := _g(center.x + dx * r0, center.z + dz * r0)
		var p_out := _g(center.x + dx * r1, center.z + dz * r1)
		if i > 0 and not (dashed and i % 2 == 0):
			_quad(prev_in, prev_out, p_out, p_in, color)
		prev_in = p_in
		prev_out = p_out


func disc_fill(center: Vector3, radius: float, color: Color) -> void:
	if radius <= 0.05:
		return
	var seg := clampi(int(radius * 1.6), 16, 48)
	var bands := clampi(int(ceil(radius / 5.0)), 1, 6)
	for b in bands:
		var r0 := radius * float(b) / float(bands)
		var r1 := radius * float(b + 1) / float(bands)
		var prev_in := Vector3.ZERO
		var prev_out := Vector3.ZERO
		for i in seg + 1:
			var a := TAU * float(i) / float(seg)
			var dx := cos(a)
			var dz := sin(a)
			var p_in := _g(center.x + dx * r0, center.z + dz * r0)
			var p_out := _g(center.x + dx * r1, center.z + dz * r1)
			if i > 0:
				_quad(prev_in, prev_out, p_out, p_in, color)
			prev_in = p_in
			prev_out = p_out


## Ground-hugging line from a to b.
func line(a: Vector3, b: Vector3, color: Color, width: float = 0.2, dashed: bool = false, max_step: float = 2.5) -> void:
	var d := Vector3(b.x - a.x, 0.0, b.z - a.z)
	var length := d.length()
	if length < 0.05:
		return
	var dir := d / length
	var side := Vector3(-dir.z, 0.0, dir.x) * (width * 0.5)
	var steps := clampi(int(ceil(length / max_step)), 1, 64)
	var prev_l := _g(a.x - side.x, a.z - side.z)
	var prev_r := _g(a.x + side.x, a.z + side.z)
	for i in range(1, steps + 1):
		var t := float(i) / float(steps)
		var px := a.x + d.x * t
		var pz := a.z + d.z * t
		var l := _g(px - side.x, pz - side.z)
		var r := _g(px + side.x, pz + side.z)
		if not (dashed and i % 2 == 0):
			_quad(prev_l, prev_r, r, l, color)
		prev_l = l
		prev_r = r


func polyline(points: PackedVector3Array, color: Color, width: float = 0.2, closed: bool = false) -> void:
	var n := points.size()
	if n < 2:
		return
	for i in n - 1:
		line(points[i], points[i + 1], color, width)
	if closed:
		line(points[n - 1], points[0], color, width)


## Outline of a rectangle on the ground (building footprints). half = half extents on X/Z.
func rect(center: Vector3, half: Vector2, color: Color, width: float = 0.22) -> void:
	polyline(PackedVector3Array([
		center + Vector3(-half.x, 0, -half.y), center + Vector3(half.x, 0, -half.y),
		center + Vector3(half.x, 0, half.y), center + Vector3(-half.x, 0, half.y)]), color, width, true)


func rect_fill(center: Vector3, half: Vector2, color: Color) -> void:
	_quad(_g(center.x - half.x, center.z - half.y), _g(center.x + half.x, center.z - half.y),
		_g(center.x + half.x, center.z + half.y), _g(center.x - half.x, center.z + half.y), color)


## Flat arrow on the ground from `from` along `dir` (XZ).
func arrow(from: Vector3, dir: Vector3, length: float, color: Color, width: float = 0.5) -> void:
	var d := Vector3(dir.x, 0.0, dir.z)
	if d.length_squared() < 0.0001 or length <= 0.1:
		return
	d = d.normalized()
	var head := minf(length * 0.45, width * 3.2)
	var tip := from + d * length
	var neck := from + d * (length - head)
	line(from, neck, color, width)
	var side := Vector3(-d.z, 0.0, d.x) * (width * 1.6)
	_tri(_g(neck.x - side.x, neck.z - side.z), _g(neck.x + side.x, neck.z + side.z), _g(tip.x, tip.z), color)


## Upright banner (rally point).
func flag(pos: Vector3, color: Color, height: float = 3.2) -> void:
	var base := _g(pos.x, pos.z)
	var top := base + Vector3.UP * height
	var w := 0.07
	for side in [Vector3(w, 0, 0), Vector3(0, 0, w)]:
		_quad(base - side, base + side, top + side, top - side, Color(0.92, 0.9, 0.82, 0.95))
	var c := color
	c.a = 0.95
	_tri(top, top + Vector3(1.5, -0.45, 0.0), top + Vector3(0.0, -0.9, 0.0), c)
	_tri(top, top + Vector3(0.0, -0.45, 1.5), top + Vector3(0.0, -0.9, 0.0), c)
	decal(pos, 0.9, c, Style.MARKER)


## Translucent upright box standing on the ground (wall segment / fallback building ghost).
func box(center: Vector3, half: Vector3, color: Color) -> void:
	var y0 := _hy(center.x, center.z) + 0.05
	var lo := Vector3(center.x - half.x, y0, center.z - half.z)
	var hi := Vector3(center.x + half.x, y0 + half.y * 2.0, center.z + half.z)
	var p := [
		Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, lo.y, hi.z), Vector3(lo.x, lo.y, hi.z),
		Vector3(lo.x, hi.y, lo.z), Vector3(hi.x, hi.y, lo.z), Vector3(hi.x, hi.y, hi.z), Vector3(lo.x, hi.y, hi.z)]
	var side := color
	side.a *= 0.75
	_quad(p[4], p[5], p[6], p[7], color)
	_quad(p[0], p[1], p[5], p[4], side)
	_quad(p[1], p[2], p[6], p[5], side)
	_quad(p[2], p[3], p[7], p[6], side)
	_quad(p[3], p[0], p[4], p[7], side)


func _quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
	_verts.append(a)
	_verts.append(b)
	_verts.append(c)
	_verts.append(a)
	_verts.append(c)
	_verts.append(d)
	for i in 6:
		_cols.append(color)


func _tri(a: Vector3, b: Vector3, c: Vector3, color: Color) -> void:
	_verts.append(a)
	_verts.append(b)
	_verts.append(c)
	for i in 3:
		_cols.append(color)


func _hy(x: float, z: float) -> float:
	if Game.world == null:
		return 0.0
	return Game.world.get_height(x, z)


func _g(x: float, z: float) -> Vector3:
	return Vector3(x, _hy(x, z) + LIFT, z)
