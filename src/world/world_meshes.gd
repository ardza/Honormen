extends RefCounted
## Procedural low-poly meshes for the World subsystem: trees, stumps, rocks, grass.
## Conventions (see the FOLIAGE shader): COLOR.rgb = albedo, COLOR.a = wind sway
## weight (0 at the ground, 1 at the top), UV.x = 1 for foliage, 0 for wood/rock.

class Builder:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	func add(p: Vector3, nrm: Vector3, c: Color, foliage: float) -> int:
		verts.append(p)
		normals.append(nrm)
		colors.append(c)
		uvs.append(Vector2(foliage, 0.0))
		return verts.size() - 1

	func tri(a: int, b: int, c: int) -> void:
		indices.append(a)
		indices.append(b)
		indices.append(c)

	func commit() -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_INDEX] = indices
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return mesh


static var _ico_verts: PackedVector3Array
static var _ico_faces: PackedInt32Array


static func _ensure_ico() -> void:
	if _ico_verts.size() > 0:
		return
	var t := (1.0 + sqrt(5.0)) * 0.5
	var base: Array[Vector3] = [
		Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0),
		Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t),
		Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)]
	var faces: Array[int] = [0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
		3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1]
	var vs := PackedVector3Array()
	for b in base:
		vs.append(b.normalized())
	var out := PackedInt32Array()
	var cache := {}
	for f in range(0, faces.size(), 3):
		var a := faces[f]
		var b := faces[f + 1]
		var c := faces[f + 2]
		var ab := _mid(vs, cache, a, b)
		var bc := _mid(vs, cache, b, c)
		var ca := _mid(vs, cache, c, a)
		out.append_array(PackedInt32Array([a, ab, ca, b, bc, ab, c, ca, bc, ab, bc, ca]))
	_ico_verts = vs
	_ico_faces = out


static func _mid(vs: PackedVector3Array, cache: Dictionary, a: int, b: int) -> int:
	var key := mini(a, b) * 1000 + maxi(a, b)
	if cache.has(key):
		return cache[key]
	vs.append(((vs[a] + vs[b]) * 0.5).normalized())
	cache[key] = vs.size() - 1
	return vs.size() - 1


## Lumpy ellipsoid. Normals blend between the blob's own direction and the direction
## from `soft_center`, which gives canopies a soft, painterly shading.
static func add_blob(b: Builder, center: Vector3, radius: Vector3, top: Color, bottom: Color, rng: RandomNumberGenerator,
		lump: float, foliage: float, soft_center: Vector3, sway_h: float) -> void:
	_ensure_ico()
	var start := b.verts.size()
	for d in _ico_verts:
		var k := 1.0 + rng.randf_range(-lump, lump)
		var p := center + Vector3(d.x * radius.x, d.y * radius.y, d.z * radius.z) * k
		var nrm := (d * 0.55 + (p - soft_center).normalized() * 0.45 + Vector3(0, 0.25, 0)).normalized()
		var shade := clampf(d.y * 0.5 + 0.5 + rng.randf_range(-0.12, 0.12), 0.0, 1.0)
		var c := bottom.lerp(top, shade)
		c.a = clampf(p.y / sway_h, 0.0, 1.0) if sway_h > 0.0 else 0.0
		b.add(p, nrm, c, foliage)
	for i in range(0, _ico_faces.size(), 3):
		b.tri(start + _ico_faces[i], start + _ico_faces[i + 2], start + _ico_faces[i + 1])


## Tapered cylinder / cone along +Y from `base`. r1 = 0 makes a cone.
static func add_cylinder(b: Builder, base: Vector3, height: float, r0: float, r1: float, sides: int, c0: Color, c1: Color,
		foliage: float, sway_h: float, cap: bool = false, tilt: Vector3 = Vector3.ZERO) -> void:
	var start := b.verts.size()
	var slope_n := (r0 - r1) / maxf(height, 0.001)
	for i in sides + 1:
		var a := TAU * i / sides
		var dir := Vector3(cos(a), 0.0, sin(a))
		var nrm := (dir + Vector3(0, slope_n, 0)).normalized()
		var p0 := base + dir * r0
		var p1 := base + tilt + Vector3(0, height, 0) + dir * r1
		var ca := c0
		var cb := c1
		ca.a = clampf(p0.y / sway_h, 0.0, 1.0) if sway_h > 0.0 else 0.0
		cb.a = clampf(p1.y / sway_h, 0.0, 1.0) if sway_h > 0.0 else 0.0
		b.add(p0, nrm, ca, foliage)
		b.add(p1, nrm, cb, foliage)
	for i in sides:
		var k := start + i * 2
		b.tri(k, k + 2, k + 1)
		b.tri(k + 1, k + 2, k + 3)
	if cap:
		var cc := c1.lightened(0.25)
		cc.a = 0.0
		var centre := b.add(base + tilt + Vector3(0, height, 0), Vector3.UP, cc, foliage)
		var ring := b.verts.size()
		for i in sides + 1:
			var a := TAU * i / sides
			b.add(base + tilt + Vector3(cos(a) * r1, height, sin(a) * r1), Vector3.UP, cc, foliage)
		for i in sides:
			b.tri(centre, ring + i, ring + i + 1)


## variant 0/1: broadleaf (oak-like, beech-like); 2/3: conifers (pine-like, spruce-like).
static func make_tree(variant: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 9100 + variant * 77
	var b := Builder.new()
	var bark := Color(0.30, 0.21, 0.13)
	var bark_top := Color(0.36, 0.26, 0.16)
	match variant:
		0:
			var h := 5.6
			add_cylinder(b, Vector3.ZERO, 2.6, 0.30, 0.17, 6, bark, bark_top, 0.0, h)
			var top := Color(0.38, 0.52, 0.16)
			var bot := Color(0.15, 0.27, 0.09)
			var soft := Vector3(0, 3.2, 0)
			add_blob(b, Vector3(0.0, 3.7, 0.0), Vector3(1.9, 1.45, 1.9), top, bot, rng, 0.13, 1.0, soft, h)
			add_blob(b, Vector3(1.15, 3.1, 0.35), Vector3(1.15, 0.95, 1.15), top, bot, rng, 0.14, 1.0, soft, h)
			add_blob(b, Vector3(-0.85, 3.25, -0.8), Vector3(1.2, 1.0, 1.2), top, bot, rng, 0.14, 1.0, soft, h)
			add_blob(b, Vector3(-0.2, 4.6, 0.3), Vector3(1.15, 0.9, 1.15), top.lightened(0.06), bot, rng, 0.12, 1.0, soft, h)
		1:
			var h := 6.4
			add_cylinder(b, Vector3.ZERO, 3.2, 0.24, 0.13, 6, Color(0.42, 0.38, 0.30), Color(0.48, 0.44, 0.34), 0.0, h)
			var top := Color(0.47, 0.56, 0.20)
			var bot := Color(0.20, 0.32, 0.11)
			var soft := Vector3(0, 3.8, 0)
			add_blob(b, Vector3(0.0, 4.3, 0.0), Vector3(1.45, 2.0, 1.45), top, bot, rng, 0.12, 1.0, soft, h)
			add_blob(b, Vector3(0.7, 3.4, -0.5), Vector3(1.0, 0.9, 1.0), top, bot, rng, 0.14, 1.0, soft, h)
			add_blob(b, Vector3(-0.75, 3.7, 0.5), Vector3(0.95, 0.9, 0.95), top, bot, rng, 0.14, 1.0, soft, h)
		2:
			var h := 7.0
			add_cylinder(b, Vector3.ZERO, 2.0, 0.22, 0.14, 6, bark.darkened(0.15), bark, 0.0, h)
			var top := Color(0.20, 0.36, 0.17)
			var bot := Color(0.07, 0.17, 0.10)
			add_cylinder(b, Vector3(0, 1.3, 0), 2.3, 1.55, 0.35, 8, bot, top, 1.0, h)
			add_cylinder(b, Vector3(0, 2.7, 0), 2.1, 1.25, 0.25, 8, bot, top, 1.0, h)
			add_cylinder(b, Vector3(0, 4.0, 0), 1.8, 0.95, 0.15, 8, bot, top, 1.0, h)
			add_cylinder(b, Vector3(0, 5.2, 0), 1.8, 0.62, 0.0, 8, bot.lightened(0.05), top.lightened(0.08), 1.0, h)
		_:
			var h := 8.2
			add_cylinder(b, Vector3.ZERO, 2.6, 0.2, 0.12, 6, bark.darkened(0.2), bark, 0.0, h)
			var top := Color(0.17, 0.33, 0.20)
			var bot := Color(0.06, 0.15, 0.11)
			add_cylinder(b, Vector3(0, 1.8, 0), 2.0, 1.2, 0.3, 7, bot, top, 1.0, h)
			add_cylinder(b, Vector3(0, 3.0, 0), 2.0, 1.02, 0.25, 7, bot, top, 1.0, h)
			add_cylinder(b, Vector3(0, 4.2, 0), 1.9, 0.84, 0.18, 7, bot, top, 1.0, h)
			add_cylinder(b, Vector3(0, 5.4, 0), 1.7, 0.64, 0.1, 7, bot, top, 1.0, h)
			add_cylinder(b, Vector3(0, 6.5, 0), 1.7, 0.42, 0.0, 7, bot.lightened(0.05), top.lightened(0.1), 1.0, h)
	return b.commit()


static func make_stump() -> ArrayMesh:
	var b := Builder.new()
	add_cylinder(b, Vector3(0, -0.1, 0), 0.5, 0.36, 0.27, 7, Color(0.27, 0.19, 0.12, 0), Color(0.34, 0.25, 0.15, 0), 0.0, 0.0, true)
	return b.commit()


static func make_charred() -> ArrayMesh:
	var b := Builder.new()
	var c0 := Color(0.05, 0.045, 0.04, 0)
	var c1 := Color(0.09, 0.08, 0.07, 0)
	add_cylinder(b, Vector3(0, -0.1, 0), 3.1, 0.26, 0.07, 6, c0, c1, 0.0, 0.0, false, Vector3(0.25, 0, 0.1))
	add_cylinder(b, Vector3(0.1, 1.5, 0.05), 1.1, 0.07, 0.02, 4, c0, c1, 0.0, 0.0, false, Vector3(0.8, 0, 0.3))
	add_cylinder(b, Vector3(0.15, 2.0, 0.05), 0.9, 0.06, 0.02, 4, c0, c1, 0.0, 0.0, false, Vector3(-0.6, 0, -0.5))
	return b.commit()


static func make_rock(variant: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4400 + variant * 31
	var b := Builder.new()
	var top := Color(0.62, 0.60, 0.54, 0)
	var bot := Color(0.30, 0.28, 0.27, 0)
	if variant == 0:
		add_blob(b, Vector3(0, 0.3, 0), Vector3(0.55, 0.42, 0.5), top, bot, rng, 0.22, 0.0, Vector3(0, -0.3, 0), 0.0)
	elif variant == 1:
		add_blob(b, Vector3(0, 0.25, 0), Vector3(0.6, 0.36, 0.42), top, bot, rng, 0.25, 0.0, Vector3(0, -0.3, 0), 0.0)
		add_blob(b, Vector3(0.45, 0.14, 0.25), Vector3(0.3, 0.22, 0.28), top, bot, rng, 0.25, 0.0, Vector3(0.4, -0.3, 0.2), 0.0)
	else:
		# big boulder (unit size ~1 m radius; instances scale it up)
		add_blob(b, Vector3(0, 0.45, 0), Vector3(0.95, 0.8, 0.85), top, bot, rng, 0.2, 0.0, Vector3(0, -0.4, 0), 0.0)
		add_blob(b, Vector3(0.6, 0.2, 0.45), Vector3(0.5, 0.42, 0.5), top, bot, rng, 0.22, 0.0, Vector3(0.6, -0.3, 0.4), 0.0)
		add_blob(b, Vector3(-0.55, 0.15, -0.4), Vector3(0.42, 0.34, 0.4), top, bot, rng, 0.22, 0.0, Vector3(-0.5, -0.3, -0.4), 0.0)
	return b.commit()


static func make_grass_tuft() -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5150
	var b := Builder.new()
	var base := Color(0.30, 0.43, 0.14, 0.0)
	var tip := Color(0.58, 0.67, 0.27, 1.0)
	for i in 7:
		var a := TAU * i / 7.0 + rng.randf_range(-0.3, 0.3)
		var dir := Vector3(cos(a), 0, sin(a))
		var side := Vector3(-dir.z, 0, dir.x)
		var root := dir * rng.randf_range(0.02, 0.16)
		var h := rng.randf_range(0.32, 0.6)
		var w := rng.randf_range(0.07, 0.1)
		var lean := dir * rng.randf_range(0.12, 0.3)
		var nrm := (Vector3.UP * 0.9 + dir * 0.3).normalized()
		var i0 := b.add(root - side * w, nrm, base, 1.0)
		var i1 := b.add(root + side * w, nrm, base, 1.0)
		var i2 := b.add(root + lean + Vector3(0, h, 0), nrm, tip.lerp(Color(0.70, 0.70, 0.30, 1.0), rng.randf() * 0.5), 1.0)
		b.tri(i0, i1, i2)
	return b.commit()


## Three small blossoms; white vertex colour so the instance colour picks the hue.
static func make_flowers() -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 6260
	var b := Builder.new()
	for i in 4:
		var root := Vector3(rng.randf_range(-0.28, 0.28), 0, rng.randf_range(-0.28, 0.28))
		var h := rng.randf_range(0.28, 0.45)
		var top := root + Vector3(rng.randf_range(-0.05, 0.05), h, rng.randf_range(-0.05, 0.05))
		var white := Color(1, 1, 1, 1)
		var s := 0.11
		var c := b.add(top + Vector3(0, 0.04, 0), Vector3.UP, white, 1.0)
		var ring := b.verts.size()
		for k in 4:
			var a := TAU * k / 4.0
			b.add(top + Vector3(cos(a) * s, 0, sin(a) * s), Vector3.UP, white, 1.0)
		for k in 4:
			b.tri(c, ring + k, ring + (k + 1) % 4)
	return b.commit()


static func make_bird() -> ArrayMesh:
	var b := Builder.new()
	var c := Color(0.05, 0.05, 0.06, 0)
	var i0 := b.add(Vector3(0, 0, 0.35), Vector3.UP, c, 0.0)
	var i1 := b.add(Vector3(0, 0, -0.3), Vector3.UP, c, 0.0)
	var i2 := b.add(Vector3(-1.0, 0, -0.1), Vector3.UP, c, 0.0)
	var i3 := b.add(Vector3(1.0, 0, -0.1), Vector3.UP, c, 0.0)
	b.tri(i0, i1, i2)
	b.tri(i0, i3, i1)
	return b.commit()


## Flat (n x n quads) grid in the XZ plane starting at the origin; heights come from the shader.
static func make_grid(cells: int, cell_size: float) -> ArrayMesh:
	var verts := PackedVector3Array()
	var indices := PackedInt32Array()
	var side := cells + 1
	for z in side:
		for x in side:
			verts.append(Vector3(x * cell_size, 0.0, z * cell_size))
	for z in cells:
		for x in cells:
			var i := x + z * side
			indices.append_array(PackedInt32Array([i, i + 1, i + side, i + 1, i + side + 1, i + side]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
