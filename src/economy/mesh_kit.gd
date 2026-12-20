extends RefCounted
## Tiny procedural mesh builder used by the economy models. Accumulates flat-shaded,
## vertex-coloured triangles into ONE surface so a whole building is a single draw call.
## Colour alpha < 1 marks emissive ("glow") surfaces for the building shader.

var xf := Transform3D.IDENTITY
var jitter := 0.06
var max_y := 0.0

var _v := PackedVector3Array()
var _n := PackedVector3Array()
var _c := PackedColorArray()
var _stack: Array[Transform3D] = []
var _rng := RandomNumberGenerator.new()


func _init(seed_value: int = 1) -> void:
	_rng.seed = seed_value


func push(t: Transform3D) -> void:
	_stack.append(xf)
	xf = xf * t


func push_at(pos: Vector3, yaw: float = 0.0) -> void:
	push(Transform3D(Basis(Vector3.UP, yaw), pos))


func pop() -> void:
	xf = _stack.pop_back()


func rand(a: float, b: float) -> float:
	return _rng.randf_range(a, b)


func shade(col: Color, amt: float = -1.0) -> Color:
	if amt < 0.0:
		amt = jitter
	var k := 1.0 + _rng.randf_range(-amt, amt)
	return Color(col.r * k, col.g * k, col.b * k, col.a)


func is_empty() -> bool:
	return _v.is_empty()


func tri(a: Vector3, b: Vector3, c: Vector3, col: Color) -> void:
	a = xf * a
	b = xf * b
	c = xf * c
	var n := (c - a).cross(b - a)
	if n.length_squared() < 1e-12:
		return
	n = n.normalized()
	var lc := col.srgb_to_linear()
	lc.a = col.a
	_v.append(a); _v.append(b); _v.append(c)
	_n.append(n); _n.append(n); _n.append(n)
	_c.append(lc); _c.append(lc); _c.append(lc)
	max_y = maxf(max_y, maxf(a.y, maxf(b.y, c.y)))


func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color) -> void:
	tri(a, b, c, col)
	tri(a, c, d, col)


## Box with an arbitrary local transform (centre = t.origin).
func box_t(t: Transform3D, size: Vector3, col: Color, vary: bool = true) -> void:
	var h := size * 0.5
	var p: Array[Vector3] = []
	for i in 8:
		p.append(t * Vector3(-h.x if i & 1 == 0 else h.x, -h.y if i & 2 == 0 else h.y, -h.z if i & 4 == 0 else h.z))
	var c := shade(col) if vary else col
	var top := Color(c.r * 1.06, c.g * 1.06, c.b * 1.06, c.a)
	quad(p[2], p[6], p[7], p[3], top)    # +y
	quad(p[0], p[1], p[5], p[4], c)      # -y
	quad(p[4], p[5], p[7], p[6], c)      # +z
	quad(p[1], p[0], p[2], p[3], c)      # -z
	quad(p[5], p[1], p[3], p[7], c)      # +x
	quad(p[0], p[4], p[6], p[2], c)      # -x


func box(center: Vector3, size: Vector3, col: Color, yaw: float = 0.0) -> void:
	box_t(Transform3D(Basis(Vector3.UP, yaw), center), size, col)


## Box standing on `base` (centre of its bottom face).
func block(base: Vector3, size: Vector3, col: Color, yaw: float = 0.0) -> void:
	box(base + Vector3(0, size.y * 0.5, 0), size, col, yaw)


## Square-section beam from a to b.
func beam(a: Vector3, b: Vector3, thick: float, col: Color, thick2: float = -1.0) -> void:
	var d := b - a
	var l := d.length()
	if l < 0.001:
		return
	var z := d / l
	var up := Vector3.UP if absf(z.y) < 0.95 else Vector3.RIGHT
	var x := up.cross(z).normalized()
	var y := z.cross(x)
	box_t(Transform3D(Basis(x, y, z), (a + b) * 0.5), Vector3(thick, thick if thick2 < 0.0 else thick2, l), col)


## Vertical (tapered) cylinder standing on `base`. r_top = 0 gives a cone.
func cyl(base: Vector3, r: float, h: float, col: Color, sides: int = 8, r_top: float = -1.0, phase: float = 0.0) -> void:
	if r_top < 0.0:
		r_top = r
	var c := shade(col)
	var top_c := Color(c.r * 1.06, c.g * 1.06, c.b * 1.06, c.a)
	for i in sides:
		var a0 := TAU * float(i) / sides + phase
		var a1 := TAU * float(i + 1) / sides + phase
		var d0 := Vector3(cos(a0), 0, sin(a0))
		var d1 := Vector3(cos(a1), 0, sin(a1))
		var k := 0.92 + 0.16 * absf(sin(a0 * 1.3 + 0.4))
		var sc := Color(c.r * k, c.g * k, c.b * k, c.a)
		var b0 := base + d0 * r
		var b1 := base + d1 * r
		var t0 := base + d0 * r_top + Vector3(0, h, 0)
		var t1 := base + d1 * r_top + Vector3(0, h, 0)
		if r_top > 0.001:
			quad(b0, t0, t1, b1, sc)
			tri(base + Vector3(0, h, 0), t1, t0, top_c)
		else:
			tri(b0, base + Vector3(0, h, 0), b1, sc)


## Cylinder lying between two points (logs, barrels on their side, axles).
func rod(a: Vector3, b: Vector3, r: float, col: Color, sides: int = 6) -> void:
	var d := b - a
	var l := d.length()
	if l < 0.001:
		return
	var y := d / l
	var up := Vector3.UP if absf(y.y) < 0.95 else Vector3.RIGHT
	var x := up.cross(y).normalized()
	var z := x.cross(y)
	push(Transform3D(Basis(x, y, z), a))
	cyl(Vector3.ZERO, r, l, col, sides)
	# near cap
	for i in sides:
		var a0 := TAU * float(i) / sides
		var a1 := TAU * float(i + 1) / sides
		tri(Vector3.ZERO, Vector3(cos(a0), 0, sin(a0)) * r, Vector3(cos(a1), 0, sin(a1)) * r, shade(col, 0.12))
	pop()


func cone(base: Vector3, r: float, h: float, col: Color, sides: int = 8) -> void:
	cyl(base, r, h, col, sides, 0.0)


func pyramid(base: Vector3, w: float, d: float, h: float, col: Color) -> void:
	var a := base + Vector3(-w * 0.5, 0, -d * 0.5)
	var b := base + Vector3(w * 0.5, 0, -d * 0.5)
	var c := base + Vector3(w * 0.5, 0, d * 0.5)
	var e := base + Vector3(-w * 0.5, 0, d * 0.5)
	var t := base + Vector3(0, h, 0)
	tri(a, t, b, shade(col))
	tri(b, t, c, shade(col))
	tri(c, t, e, shade(col))
	tri(e, t, a, shade(col))


## Solid triangular prism, ridge along local Z. `base` = centre of the bottom rectangle.
func prism(base: Vector3, w: float, h: float, length: float, col: Color) -> void:
	var hw := w * 0.5
	var hl := length * 0.5
	var a0 := base + Vector3(-hw, 0, -hl)
	var b0 := base + Vector3(hw, 0, -hl)
	var t0 := base + Vector3(0, h, -hl)
	var a1 := base + Vector3(-hw, 0, hl)
	var b1 := base + Vector3(hw, 0, hl)
	var t1 := base + Vector3(0, h, hl)
	var c := shade(col)
	quad(a0, t0, t1, a1, c)
	quad(b0, b1, t1, t0, Color(c.r * 0.93, c.g * 0.93, c.b * 0.93, c.a))
	tri(a0, b0, t0, c)
	tri(a1, t1, b1, c)


## Pitched roof made of two slabs with eaves, ridge along local Z, plus gable infill.
## `base` = centre of the wall-top rectangle; w/length are the WALL dimensions.
func gable_roof(base: Vector3, w: float, h: float, length: float, roof_col: Color, gable_col: Color,
		overhang: float = 0.3, thick: float = 0.16, ridge_col: Color = Color(0, 0, 0, 0)) -> void:
	prism(base, w, h, length, gable_col)
	var hw := w * 0.5
	var slope := Vector2(hw, h)
	var slen := slope.length()
	var ext := overhang
	var ang := atan2(h, hw)
	for s in [-1.0, 1.0]:
		var dir := Vector3(-s * cos(ang), sin(ang), 0)          # from eave up to ridge
		var eave := base + Vector3(s * hw, 0, 0) - dir * ext
		var mid: Vector3 = eave + dir * (slen + ext) * 0.5 + Vector3(s * sin(ang), cos(ang), 0) * thick * 0.5
		var bx := dir
		var by := Vector3(s * sin(ang), cos(ang), 0)
		var bz := bx.cross(by)
		box_t(Transform3D(Basis(bx, by, bz), mid), Vector3(slen + ext + 0.04, thick, length + overhang * 2.0), roof_col)
	# ridge cap
	box(base + Vector3(0, h + thick * 0.75, 0), Vector3(thick * 1.6, thick * 0.9, length + overhang * 2.0 + 0.06), shade(roof_col, 0.02).darkened(0.18) if ridge_col.a == 0.0 else ridge_col)


## Low-poly lumpy sphere (rocks, bushes, sacks).
func blob(center: Vector3, radii: Vector3, col: Color, lumpiness: float = 0.18, detail: int = 1) -> void:
	var verts: Array[Vector3] = [Vector3.UP, Vector3.RIGHT, Vector3.BACK, Vector3.LEFT, Vector3.FORWARD, Vector3.DOWN]
	var faces: Array = [[0, 2, 1], [0, 3, 2], [0, 4, 3], [0, 1, 4], [5, 1, 2], [5, 2, 3], [5, 3, 4], [5, 4, 1]]
	var tris: Array = []
	for f in faces:
		tris.append([verts[f[0]], verts[f[1]], verts[f[2]]])
	for _d in detail:
		var next: Array = []
		for t in tris:
			var ab: Vector3 = (t[0] + t[1]).normalized()
			var bc: Vector3 = (t[1] + t[2]).normalized()
			var ca: Vector3 = (t[2] + t[0]).normalized()
			next.append([t[0], ab, ca]); next.append([ab, t[1], bc]); next.append([ca, bc, t[2]]); next.append([ab, bc, ca])
		tris = next
	var salt := _rng.randf() * 100.0
	for t in tris:
		var p: Array[Vector3] = []
		for q: Vector3 in t:
			var hsh := fposmod(sin(q.dot(Vector3(12.9898, 78.233, 37.719)) + salt) * 43758.5453, 1.0)
			var r := 1.0 + (hsh - 0.5) * 2.0 * lumpiness
			p.append(center + Vector3(q.x * radii.x, q.y * radii.y, q.z * radii.z) * r)
		tri(p[0], p[1], p[2], shade(col, 0.09))


func commit() -> ArrayMesh:
	var mesh := ArrayMesh.new()
	if _v.is_empty():
		return mesh
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = _v
	arr[Mesh.ARRAY_NORMAL] = _n
	arr[Mesh.ARRAY_COLOR] = _c
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return mesh
