extends Node3D
## Visuals for World: GPU-displaced terrain chunks, river water, sun + environment,
## MultiMesh decoration (rocks, grass, flowers), birds, and the minimap image.
## Terrain geometry is one shared flat grid mesh; the vertex shader reads heights
## from a texture, so generation never loops over vertices to build meshes.

const Grid := preload("res://src/world/world_grid.gd")
const Meshes := preload("res://src/world/world_meshes.gd")
const Shaders := preload("res://src/world/world_shaders.gd")

const CHUNK_CELLS := 16
const REGION := 64.0
const SUN_DIR := Vector3(0.62, -0.66, -0.42)
const MINIMAP_COLORS: Array[Color] = [
	Color(0.36, 0.47, 0.20), Color(0.15, 0.28, 0.13), Color(0.66, 0.55, 0.37), Color(0.42, 0.62, 0.66),
	Color(0.17, 0.35, 0.50), Color(0.47, 0.45, 0.42), Color(0.37, 0.30, 0.20)]

static var _noise_tex: ImageTexture = null

var mat_terrain: ShaderMaterial
var mat_water: ShaderMaterial
var mat_foliage: ShaderMaterial
var mat_foliage_2s: ShaderMaterial
var sun: DirectionalLight3D
var environment: Environment
var minimap_tex: ImageTexture

var _grid
var _gen
var _fog_mats: Array[ShaderMaterial] = []
var _type_bytes: PackedByteArray
var _type_tex: ImageTexture
var _type_dirty: bool = false
var _mini_bytes: PackedByteArray
var _mini_dirty: Dictionary = {}
var _refresh_acc: float = 0.0
var _rng := RandomNumberGenerator.new()


func setup(world, gen) -> void:
	_grid = world.grid
	_gen = gen
	_rng.seed = gen.map_seed * 13 + 99
	_build_materials()
	_build_terrain()
	_build_lighting()
	_build_decorations()
	_build_birds()


# -------------------------------------------------------------- materials --

static func noise_texture() -> ImageTexture:
	if _noise_tex == null:
		var nz := FastNoiseLite.new()
		nz.seed = 4242
		nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		nz.frequency = 1.0 / 42.0
		nz.fractal_type = FastNoiseLite.FRACTAL_FBM
		nz.fractal_octaves = 4
		var img := nz.get_seamless_image(256, 256, false, false, 0.2, true)
		img.generate_mipmaps()
		_noise_tex = ImageTexture.create_from_image(img)
	return _noise_tex


func _build_materials() -> void:
	var n: int = _grid.n
	var v: int = _grid.v
	var size: float = _grid.size
	# heights -> half-float texture (one texel per grid vertex)
	var himg := Image.create_from_data(v, v, false, Image.FORMAT_RF, _grid.heights.to_byte_array())
	himg.convert(Image.FORMAT_RH)
	var height_tex := ImageTexture.create_from_image(himg)
	# terrain type splat: R mud, G rock, B forest floor, A scorch
	_type_bytes = PackedByteArray()
	_type_bytes.resize(n * n * 4)
	var ground: PackedByteArray = _grid.ground
	var forest: PackedByteArray = _gen.forest_mask
	for i in n * n:
		var g := ground[i]
		if g == Grid.T_MUD:
			_type_bytes[i * 4] = 255
		elif g == Grid.T_ROCK:
			_type_bytes[i * 4 + 1] = 255
		if forest[i] != 0:
			_type_bytes[i * 4 + 2] = 255
	_type_tex = ImageTexture.create_from_image(Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, _type_bytes))
	# roads at 1 m per pixel
	var rs := n * 2
	var rbytes := PackedByteArray()
	rbytes.resize(rs * rs)
	for line: PackedVector2Array in _gen.roads:
		var travelled := 1.2
		for k in range(1, line.size()):
			travelled += line[k].distance_to(line[k - 1])
			if travelled < 1.2:
				continue
			travelled = 0.0
			var pt := line[k]
			var px := int(pt.x)
			var py := int(pt.y)
			for dy in range(-2, 3):
				var y := py + dy
				if y < 0 or y >= rs:
					continue
				for dx in range(-2, 3):
					var x := px + dx
					if x < 0 or x >= rs:
						continue
					var d := Vector2(x + 0.5 - pt.x, y + 0.5 - pt.y).length()
					var val := int(255.0 * clampf(1.0 - (d - 0.9) / 1.7, 0.0, 1.0))
					if val > rbytes[x + y * rs]:
						rbytes[x + y * rs] = val
	var road_tex := ImageTexture.create_from_image(Image.create_from_data(rs, rs, false, Image.FORMAT_R8, rbytes))
	# river flow direction per column (or row)
	var fbytes := PackedByteArray()
	fbytes.resize(n * 2)
	for i in n:
		var f: Vector2 = _gen.river_flow[i] if i < _gen.river_flow.size() else Vector2(1, 0)
		fbytes[i * 2] = int(clampf(f.x * 0.5 + 0.5, 0.0, 1.0) * 255.0)
		fbytes[i * 2 + 1] = int(clampf(f.y * 0.5 + 0.5, 0.0, 1.0) * 255.0)
	var flow_tex := ImageTexture.create_from_image(Image.create_from_data(n, 1, false, Image.FORMAT_RG8, fbytes))

	var noise := noise_texture()
	mat_terrain = ShaderMaterial.new()
	mat_terrain.shader = Shaders.make(Shaders.TERRAIN)
	mat_water = ShaderMaterial.new()
	mat_water.shader = Shaders.make(Shaders.WATER)
	mat_water.render_priority = 1
	mat_foliage = ShaderMaterial.new()
	mat_foliage.shader = Shaders.make(Shaders.FOLIAGE, "cull_back")
	mat_foliage_2s = ShaderMaterial.new()
	mat_foliage_2s.shader = Shaders.make(Shaders.FOLIAGE, "cull_disabled")
	_fog_mats = [mat_terrain, mat_water, mat_foliage, mat_foliage_2s]
	for m in _fog_mats:
		m.set_shader_parameter("noise_tex", noise)
		m.set_shader_parameter("map_size", size)
		m.set_shader_parameter("fog_blend", 1.0)
	for m in [mat_terrain, mat_water]:
		m.set_shader_parameter("height_tex", height_tex)
		m.set_shader_parameter("verts", float(v))
		m.set_shader_parameter("water_level", _grid.water_level)
	mat_terrain.set_shader_parameter("type_tex", _type_tex)
	mat_terrain.set_shader_parameter("road_tex", road_tex)
	mat_water.set_shader_parameter("flow_tex", flow_tex)
	mat_water.set_shader_parameter("flow_along_z", 1.0 if _gen.transposed else 0.0)


func set_fog_textures(prev: Texture2D, curr: Texture2D) -> void:
	for m in _fog_mats:
		m.set_shader_parameter("fog_a", prev)
		m.set_shader_parameter("fog_b", curr)


func set_fog_blend(b: float) -> void:
	for m in _fog_mats:
		m.set_shader_parameter("fog_blend", b)


# ---------------------------------------------------------------- terrain --

func _build_terrain() -> void:
	var n: int = _grid.n
	var v: int = _grid.v
	var heights: PackedFloat32Array = _grid.heights
	var wl: float = _grid.water_level
	var chunk_m := CHUNK_CELLS * Grid.CELL
	var mesh := Meshes.make_grid(CHUNK_CELLS, Grid.CELL)
	mesh.surface_set_material(0, mat_terrain)
	var water_mesh := PlaneMesh.new()
	water_mesh.size = Vector2(chunk_m, chunk_m)
	water_mesh.material = mat_water
	@warning_ignore("integer_division")
	var chunks := n / CHUNK_CELLS
	var terrain_root := Node3D.new()
	terrain_root.name = "Terrain"
	add_child(terrain_root)
	for cz in range(-1, chunks + 1):
		for cx in range(-1, chunks + 1):
			var lo := 1e9
			var hi := -1e9
			for vz in range(cz * CHUNK_CELLS, (cz + 1) * CHUNK_CELLS + 1, 2):
				var row := clampi(vz, 0, n) * v
				for vx in range(cx * CHUNK_CELLS, (cx + 1) * CHUNK_CELLS + 1, 2):
					var h := heights[row + clampi(vx, 0, n)]
					if h < lo:
						lo = h
					if h > hi:
						hi = h
			var mi := MeshInstance3D.new()
			mi.mesh = mesh
			mi.position = Vector3(cx * chunk_m, 0.0, cz * chunk_m)
			mi.custom_aabb = AABB(Vector3(0, lo - 1.0, 0), Vector3(chunk_m, hi - lo + 2.0, chunk_m))
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			terrain_root.add_child(mi)
			if lo < wl + 0.1:
				var wi := MeshInstance3D.new()
				wi.mesh = water_mesh
				wi.position = Vector3((cx + 0.5) * chunk_m, wl, (cz + 0.5) * chunk_m)
				wi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				terrain_root.add_child(wi)
	# haze floor far beyond the playable area
	var skirt := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(6000, 6000)
	var smat := StandardMaterial3D.new()
	smat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smat.albedo_color = Color(0.30, 0.33, 0.37)
	plane.material = smat
	skirt.mesh = plane
	skirt.position = Vector3(_grid.size * 0.5, _grid.min_height - 4.0, _grid.size * 0.5)
	skirt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	terrain_root.add_child(skirt)


# --------------------------------------------------------------- lighting --

func _build_lighting() -> void:
	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.basis = Basis.looking_at(SUN_DIR.normalized(), Vector3.UP)
	sun.light_color = Color(1.0, 0.88, 0.70)
	sun.light_energy = 1.45
	sun.light_angular_distance = 0.8
	sun.shadow_enabled = true
	sun.shadow_bias = 0.05
	sun.shadow_normal_bias = 1.6
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 190.0
	sun.directional_shadow_blend_splits = true
	add_child(sun)

	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.24, 0.38, 0.62)
	sky_mat.sky_horizon_color = Color(0.90, 0.74, 0.55)
	sky_mat.sky_curve = 0.12
	sky_mat.ground_bottom_color = Color(0.30, 0.33, 0.37)
	sky_mat.ground_horizon_color = Color(0.72, 0.64, 0.54)
	sky_mat.sun_angle_max = 28.0
	sky_mat.sun_curve = 0.12
	var sky := Sky.new()
	sky.sky_material = sky_mat
	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.56, 0.66, 0.86)
	environment.ambient_light_energy = 0.62
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment.tonemap_white = 1.6
	environment.glow_enabled = true
	environment.glow_intensity = 0.45
	environment.glow_bloom = 0.04
	environment.glow_hdr_threshold = 1.05
	environment.ssao_enabled = true
	environment.ssao_radius = 1.4
	environment.ssao_intensity = 1.6
	environment.ssao_power = 1.6
	environment.fog_enabled = true
	environment.fog_light_color = Color(0.62, 0.64, 0.68)
	environment.fog_density = 0.0012
	environment.fog_sun_scatter = 0.12
	environment.fog_aerial_perspective = 0.15
	environment.adjustment_enabled = true
	environment.adjustment_saturation = 1.1
	environment.adjustment_contrast = 1.05
	if OS.get_cmdline_user_args().has("--safe-gfx"):
		# Troubleshooting mode for misbehaving GPU drivers: no post-processing, no shadows.
		environment.glow_enabled = false
		environment.ssao_enabled = false
		environment.fog_enabled = false
		environment.adjustment_enabled = false
		environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
		environment.tonemap_white = 1.0
		sun.shadow_enabled = false
	var we := WorldEnvironment.new()
	we.name = "Environment"
	we.environment = environment
	add_child(we)


# ------------------------------------------------------------ decorations --

class Batch:
	var mesh: Mesh
	var material: Material
	var shadows: bool
	var xforms: Array[Transform3D] = []
	var colors := PackedColorArray()

	func _init(p_mesh: Mesh, p_material: Material, p_shadows: bool) -> void:
		mesh = p_mesh
		material = p_material
		shadows = p_shadows

	func add(t: Transform3D, c: Color) -> void:
		xforms.append(t)
		colors.append(c)


func _xf(x: float, z: float, scale: Vector3, sink: float = 0.0) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(scale), Vector3(x, _grid.get_height(x, z) - sink, z))


func _build_decorations() -> void:
	var n: int = _grid.n
	var tufts := Batch.new(Meshes.make_grass_tuft(), mat_foliage_2s, false)
	var flowers := Batch.new(Meshes.make_flowers(), mat_foliage_2s, false)
	var rocks_a := Batch.new(Meshes.make_rock(0), mat_foliage, true)
	var rocks_b := Batch.new(Meshes.make_rock(1), mat_foliage, true)
	var boulders := Batch.new(Meshes.make_rock(2), mat_foliage, true)
	var ground: PackedByteArray = _grid.ground
	var trees: PackedByteArray = _grid.tree_count
	var patch := FastNoiseLite.new()
	patch.seed = _gen.map_seed + 77
	patch.frequency = 1.0 / 34.0
	var starts: Array = _gen.starts
	var petal: Array[Color] = [Color(1.0, 0.97, 0.9), Color(0.98, 0.85, 0.3), Color(0.78, 0.62, 0.95), Color(0.92, 0.3, 0.25), Color(0.6, 0.75, 1.0)]
	for idx in n * n:
		var g := ground[idx]
		if g == Grid.T_WATER or g == Grid.T_FORD:
			continue
		var r := _rng.randf()
		@warning_ignore("integer_division")
		var cy := idx / n
		var cx := idx - cy * n
		var x := (cx + _rng.randf()) * 2.0
		var z := (cy + _rng.randf()) * 2.0
		if g == Grid.T_GRASS:
			if trees[idx] > 0:
				if r < 0.10:
					tufts.add(_xf(x, z, Vector3.ONE * _rng.randf_range(1.0, 1.5)), Color(0.7, 0.85, 0.7))
				elif r < 0.125:
					rocks_a.add(_xf(x, z, Vector3.ONE * _rng.randf_range(0.5, 0.9), 0.08), Color(0.8, 0.82, 0.74))
				continue
			var near_keep := false
			for s: Vector3 in starts:
				if absf(s.x - x) < 9.0 and absf(s.z - z) < 9.0:
					near_keep = true
			if near_keep:
				continue
			var pn := patch.get_noise_2d(x, z)
			var tuft_chance := 0.30 + 0.22 * pn
			if r < tuft_chance:
				var tint := _rng.randf_range(0.85, 1.12)
				tufts.add(_xf(x, z, Vector3(1, _rng.randf_range(0.8, 1.4), 1) * _rng.randf_range(1.0, 1.7)), Color(tint, tint, tint * 0.9))
			elif r < tuft_chance + maxf(0.0, pn - 0.18) * 0.55:
				var which := int(absf(patch.get_noise_2d(x * 0.3 + 900.0, z * 0.3)) * 9.0) % petal.size()
				if _rng.randf() < 0.25:
					which = _rng.randi() % petal.size()
				flowers.add(_xf(x, z, Vector3.ONE * _rng.randf_range(0.9, 1.4)), petal[which])
			elif r > 0.991:
				var b := rocks_a if _rng.randf() < 0.5 else rocks_b
				b.add(_xf(x, z, Vector3.ONE * _rng.randf_range(0.5, 1.2), 0.1), Color(1, 1, 1))
		elif g == Grid.T_MUD:
			if r < 0.45:
				tufts.add(_xf(x, z, Vector3(1, _rng.randf_range(1.5, 2.4), 1) * _rng.randf_range(0.9, 1.3)), Color(0.72, 0.8, 0.5))
			elif r > 0.97:
				rocks_b.add(_xf(x, z, Vector3.ONE * _rng.randf_range(0.5, 1.0), 0.1), Color(0.85, 0.85, 0.8))
		elif g == Grid.T_ROCK:
			if r < 0.30:
				var b := rocks_a if _rng.randf() < 0.5 else rocks_b
				var s := _rng.randf_range(1.0, 2.6)
				b.add(_xf(x, z, Vector3(s, s * _rng.randf_range(0.7, 1.2), s), 0.15), Color(0.9, 0.88, 0.84))
		elif g == Grid.T_ROAD:
			if r > 0.975:
				rocks_a.add(_xf(x, z, Vector3.ONE * _rng.randf_range(0.3, 0.6), 0.08), Color(0.9, 0.86, 0.78))
	for bp: Vector3 in _gen.boulders:
		var s := bp.y
		boulders.add(_xf(bp.x, bp.z, Vector3(s, s * _rng.randf_range(0.85, 1.25), s), 0.25), Color(0.92, 0.9, 0.86))
	var root := Node3D.new()
	root.name = "Decorations"
	add_child(root)
	for b: Batch in [tufts, flowers, rocks_a, rocks_b, boulders]:
		_commit_batch(root, b)


func _commit_batch(root: Node3D, b: Batch) -> void:
	if b.xforms.is_empty():
		return
	var regions := maxi(1, int(ceil(_grid.size / REGION)))
	var buckets: Array[PackedInt32Array] = []
	buckets.resize(regions * regions)
	for i in buckets.size():
		buckets[i] = PackedInt32Array()
	for i in b.xforms.size():
		var o := b.xforms[i].origin
		buckets[clampi(int(o.x / REGION), 0, regions - 1) + clampi(int(o.z / REGION), 0, regions - 1) * regions].append(i)
	for bucket in buckets:
		if bucket.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = b.mesh
		mm.instance_count = bucket.size()
		for k in bucket.size():
			var i := bucket[k]
			mm.set_instance_transform(k, b.xforms[i])
			mm.set_instance_color(k, b.colors[i])
			mm.set_instance_custom_data(k, Color(_rng.randf(), 0, 0, 0))
		var inst := MultiMeshInstance3D.new()
		inst.multimesh = mm
		inst.material_override = b.material
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if b.shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(inst)


func _build_birds() -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = Meshes.make_bird()
	var flocks := 3
	var per := 6
	mm.instance_count = flocks * per
	var size: float = _grid.size
	for f in flocks:
		var centre := Vector3(_rng.randf_range(0.25, 0.75) * size, _grid.max_height + _rng.randf_range(9.0, 14.0), _rng.randf_range(0.25, 0.75) * size)
		var radius := _rng.randf_range(22.0, 40.0)
		var speed := _rng.randf_range(0.12, 0.2) * (1.0 if f % 2 == 0 else -1.0)
		var phase := _rng.randf()
		for k in per:
			var off := Vector3(_rng.randf_range(-3.0, 3.0), _rng.randf_range(-1.0, 1.0), _rng.randf_range(-3.0, 3.0))
			mm.set_instance_transform(f * per + k, Transform3D(Basis().scaled(Vector3.ONE * 0.55), centre + off))
			mm.set_instance_custom_data(f * per + k, Color(radius / 100.0, phase + k * 0.012, speed, _rng.randf()))
	mm.custom_aabb = AABB(Vector3(-50, 0, -50), Vector3(size + 100, 80, size + 100))
	var mat := ShaderMaterial.new()
	mat.shader = Shaders.make(Shaders.BIRDS)
	var inst := MultiMeshInstance3D.new()
	inst.name = "Birds"
	inst.multimesh = mm
	inst.material_override = mat
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(inst)


# ---------------------------------------------------------------- minimap --

func _mini_color(idx: int) -> Color:
	var n: int = _grid.n
	var t: int = _grid.type_at(idx)
	var c: Color = MINIMAP_COLORS[t]
	if t == Grid.T_GRASS and _type_bytes[idx * 4 + 3] > 0:
		c = Color(0.2, 0.18, 0.15)
	@warning_ignore("integer_division")
	var cy := idx / n
	var cx := idx - cy * n
	if t != Grid.T_WATER and cx > 0 and cy > 0 and cx < n - 1 and cy < n - 1:
		var h: PackedFloat32Array = _grid.cell_h
		var dh := (h[idx + 1] - h[idx - 1]) + (h[idx + n] - h[idx - n])
		var shade := 1.0 + clampf(dh * 0.11, -0.3, 0.3)
		c = Color(c.r * shade, c.g * shade, c.b * shade)
	return c


## Called by World once trees exist (forest tint needs them).
func build_minimap() -> void:
	var n: int = _grid.n
	_mini_bytes = PackedByteArray()
	_mini_bytes.resize(n * n * 3)
	for idx in n * n:
		var c := _mini_color(idx)
		_mini_bytes[idx * 3] = int(clampf(c.r, 0.0, 1.0) * 255.0)
		_mini_bytes[idx * 3 + 1] = int(clampf(c.g, 0.0, 1.0) * 255.0)
		_mini_bytes[idx * 3 + 2] = int(clampf(c.b, 0.0, 1.0) * 255.0)
	minimap_tex = ImageTexture.create_from_image(Image.create_from_data(n, n, false, Image.FORMAT_RGB8, _mini_bytes))


func mark_cell_dirty(idx: int) -> void:
	_mini_dirty[idx] = true


func scorch_cell(idx: int) -> void:
	_type_bytes[idx * 4 + 3] = 255
	_type_dirty = true
	_mini_dirty[idx] = true


func _process(delta: float) -> void:
	if _mini_dirty.is_empty() and not _type_dirty:
		return
	_refresh_acc += delta
	if _refresh_acc < 0.5:
		return
	_refresh_acc = 0.0
	flush_updates()


## Pushes pending minimap / scorch changes to their textures now.
func flush_updates() -> void:
	var n: int = _grid.n
	if not _mini_dirty.is_empty():
		for idx in _mini_dirty:
			var c := _mini_color(idx)
			_mini_bytes[idx * 3] = int(clampf(c.r, 0.0, 1.0) * 255.0)
			_mini_bytes[idx * 3 + 1] = int(clampf(c.g, 0.0, 1.0) * 255.0)
			_mini_bytes[idx * 3 + 2] = int(clampf(c.b, 0.0, 1.0) * 255.0)
		_mini_dirty.clear()
		minimap_tex.update(Image.create_from_data(n, n, false, Image.FORMAT_RGB8, _mini_bytes))
	if _type_dirty:
		_type_dirty = false
		_type_tex.update(Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, _type_bytes))
