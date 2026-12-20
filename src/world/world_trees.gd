extends Node3D
## Trees: MultiMesh rendering (bucketed by region for culling), spatial hash queries,
## harvesting / felling, fire (burn-down, spread, igniting nearby buildings).

const Meshes := preload("res://src/world/world_meshes.gd")
const Shaders := preload("res://src/world/world_shaders.gd")

const ALIVE := 0
const FALLING := 1
const STUMP := 2
const BURNING := 3
const CHARRED := 4

const BUCKET := 8.0
const REGION := 64.0
const VARIANTS := 4
const FALL_TIME := 1.5
const FIRE_TICK := 0.25           # half of the burning trees are processed per tick
const SPREAD_RADIUS := 5.5
const SPREAD_CHANCE := 0.04       # per neighbour per 0.5 s at point-blank range, before wind
const WIND := Vector2(0.92, 0.39) # prevailing wind (also drives fire spread)
const MAX_FLAMES := 256

var count: int = 0
var pos := PackedVector3Array()
var wood := PackedFloat32Array()
var state := PackedByteArray()
var kind := PackedByteArray()
var tscale := PackedFloat32Array()
var cell := PackedInt32Array()

var _world
var _grid
var _basis: Array[Basis] = []
var _mm_of := PackedInt32Array()
var _mm_index := PackedInt32Array()
var _mms: Array[MultiMesh] = []
var _buckets: Array[PackedInt32Array] = []
var _bn: int = 1
var _falling: Array = []          # [id, t, axis]
var _burning: Array[int] = []
var _burn: Dictionary = {}        # id -> [elapsed, duration, marker, has_vfx]
var _fire_acc: float = 0.0
var _fire_parity: int = 0
var _stump_mm: MultiMesh
var _char_mm: MultiMesh
var _flame_mm: MultiMesh
var _stumps: int = 0
var _chars: int = 0
var _rng := RandomNumberGenerator.new()


func setup(world, gen, material: ShaderMaterial) -> void:
	_world = world
	_grid = world.grid
	_rng.seed = gen.map_seed * 31 + 5
	count = gen.tree_pos.size()
	pos.resize(count)
	wood.resize(count)
	state.resize(count)
	kind = gen.tree_kind.duplicate()
	tscale = gen.tree_scale.duplicate()
	cell.resize(count)
	_mm_of.resize(count)
	_mm_index.resize(count)
	_basis.resize(count)
	var size: float = _grid.size
	_bn = maxi(1, int(ceil(size / BUCKET)))
	_buckets.resize(_bn * _bn)
	for i in _buckets.size():
		_buckets[i] = PackedInt32Array()
	var regions := maxi(1, int(ceil(size / REGION)))
	var counts := PackedInt32Array()
	counts.resize(regions * regions * VARIANTS)
	var n: int = _grid.n
	for i in count:
		var p2: Vector2 = gen.tree_pos[i]
		var p := Vector3(p2.x, _grid.get_height(p2.x, p2.y) - 0.06, p2.y)
		pos[i] = p
		var sc := tscale[i]
		wood[i] = roundf(80.0 + 70.0 * clampf((sc - 0.8) / 0.55, 0.0, 1.0))
		var ci := clampi(int(p.x / 2.0), 0, n - 1) + clampi(int(p.z / 2.0), 0, n - 1) * n
		cell[i] = ci
		if _grid.tree_count[ci] < 255:
			_grid.tree_count[ci] += 1
		_buckets[_bucket_of(p.x, p.z)].append(i)
		var region := clampi(int(p.x / REGION), 0, regions - 1) + clampi(int(p.z / REGION), 0, regions - 1) * regions
		var m := region * VARIANTS + kind[i]
		_mm_of[i] = m
		_mm_index[i] = counts[m]
		counts[m] += 1
		_basis[i] = Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(sc, sc * _rng.randf_range(0.9, 1.15), sc))
	for i in n * n:
		if _grid.tree_count[i] > 0:
			_grid.weight[i] = _grid._weight_of(i)
	# meshes
	var meshes: Array[ArrayMesh] = []
	for vnt in VARIANTS:
		var mesh := Meshes.make_tree(vnt)
		mesh.surface_set_material(0, material)
		meshes.append(mesh)
	_mms.resize(counts.size())
	for m in counts.size():
		if counts[m] == 0:
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = meshes[m % VARIANTS]
		mm.instance_count = counts[m]
		_mms[m] = mm
		var inst := MultiMeshInstance3D.new()
		inst.multimesh = mm
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(inst)
	for i in count:
		var mm := _mms[_mm_of[i]]
		var k := _mm_index[i]
		mm.set_instance_transform(k, Transform3D(_basis[i], pos[i]))
		var tint := _rng.randf_range(0.86, 1.1)
		mm.set_instance_color(k, Color(tint * _rng.randf_range(0.94, 1.06), tint, tint * _rng.randf_range(0.9, 1.05), 1.0))
		mm.set_instance_custom_data(k, Color(_rng.randf(), 0.0, 0.0, 0.0))
	var whole := AABB(Vector3(0, _grid.min_height - 2.0, 0), Vector3(size, _grid.max_height - _grid.min_height + 14.0, size))
	_stump_mm = _make_aux(Meshes.make_stump(), material, maxi(count, 1), whole, true)
	_char_mm = _make_aux(Meshes.make_charred(), material, maxi(count, 1), whole, true)
	var quad := QuadMesh.new()
	quad.size = Vector2(1.6, 1.6)
	quad.center_offset = Vector3(0, 0.8, 0)
	var fmat := ShaderMaterial.new()
	fmat.shader = Shaders.make(Shaders.FLAME)
	fmat.set_shader_parameter("noise_tex", material.get_shader_parameter("noise_tex"))
	_flame_mm = _make_aux(quad, fmat, MAX_FLAMES, whole, false)
	set_process(false)
	set_physics_process(false)


func _make_aux(mesh: Mesh, material: Material, capacity: int, aabb: AABB, shadows: bool) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = capacity
	mm.visible_instance_count = 0
	mm.custom_aabb = aabb
	var inst := MultiMeshInstance3D.new()
	inst.multimesh = mm
	inst.material_override = material
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(inst)
	return mm


func _bucket_of(x: float, z: float) -> int:
	return clampi(int(x / BUCKET), 0, _bn - 1) + clampi(int(z / BUCKET), 0, _bn - 1) * _bn


# ----------------------------------------------------------------- queries --

func find_nearest(p: Vector3, max_dist: float) -> int:
	if count == 0:
		return -1
	var bx := clampi(int(p.x / BUCKET), 0, _bn - 1)
	var bz := clampi(int(p.z / BUCKET), 0, _bn - 1)
	var best := -1
	var best_d := max_dist * max_dist
	var max_r := int(ceil(max_dist / BUCKET)) + 1
	for r in max_r + 1:
		if r > 0:
			var reach := (r - 1) * BUCKET
			if reach * reach > best_d:
				break
		for dz in range(-r, r + 1):
			var z := bz + dz
			if z < 0 or z >= _bn:
				continue
			var edge := absi(dz) == r
			var dx := -r
			while dx <= r:
				var x := bx + dx
				if x >= 0 and x < _bn:
					for id in _buckets[x + z * _bn]:
						if state[id] != ALIVE:
							continue
						var q := pos[id]
						var d := (q.x - p.x) * (q.x - p.x) + (q.z - p.z) * (q.z - p.z)
						if d < best_d:
							best_d = d
							best = id
				dx += 1 if (edge or r == 0) else 2 * r
	return best


## Ids of trees (any state) whose trunk is within `radius` of p.
func ids_in_radius(p: Vector3, radius: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	var x0 := clampi(int((p.x - radius) / BUCKET), 0, _bn - 1)
	var x1 := clampi(int((p.x + radius) / BUCKET), 0, _bn - 1)
	var z0 := clampi(int((p.z - radius) / BUCKET), 0, _bn - 1)
	var z1 := clampi(int((p.z + radius) / BUCKET), 0, _bn - 1)
	var r2 := radius * radius
	for z in range(z0, z1 + 1):
		for x in range(x0, x1 + 1):
			for id in _buckets[x + z * _bn]:
				var q := pos[id]
				if (q.x - p.x) * (q.x - p.x) + (q.z - p.z) * (q.z - p.z) <= r2:
					out.append(id)
	return out


func is_alive(id: int) -> bool:
	return id >= 0 and id < count and state[id] == ALIVE


func is_burning(id: int) -> bool:
	return id >= 0 and id < count and state[id] == BURNING


func get_pos(id: int) -> Vector3:
	if id < 0 or id >= count:
		return Vector3.ZERO
	return pos[id] + Vector3(0, 0.06, 0)


func get_wood(id: int) -> float:
	return wood[id] if is_alive(id) else 0.0


func alive_count() -> int:
	var c := 0
	for s in state:
		if s == ALIVE:
			c += 1
	return c


func burning_count() -> int:
	return _burning.size()


# -------------------------------------------------------------- harvesting --

func harvest(id: int, amount: float) -> float:
	if not is_alive(id) or amount <= 0.0:
		return 0.0
	var got := minf(amount, wood[id])
	wood[id] -= got
	if wood[id] <= 0.01:
		wood[id] = 0.0
		var a := _rng.randf() * TAU
		_fell(id, Vector3(cos(a), 0, sin(a)))
	return got


func damage_in_radius(p: Vector3, radius: float) -> int:
	var destroyed := 0
	for id in ids_in_radius(p, radius):
		var s := state[id]
		if s != ALIVE and s != BURNING:
			continue
		if s == BURNING:
			_end_burn(id, false)
		var dir := pos[id] - p
		dir.y = 0.0
		if dir.length_squared() < 0.01:
			dir = Vector3(1, 0, 0)
		_fell(id, dir.normalized())
		destroyed += 1
	return destroyed


func _fell(id: int, dir: Vector3) -> void:
	state[id] = FALLING
	wood[id] = 0.0
	_cell_lost_tree(id)
	# rotate about the horizontal axis perpendicular to the fall direction
	_falling.append([id, 0.0, Vector3(dir.z, 0.0, -dir.x).normalized()])
	set_process(true)
	Events.tree_felled.emit(get_pos(id))


func _cell_lost_tree(id: int) -> void:
	var ci := cell[id]
	if _grid.tree_count[ci] > 0:
		_grid.tree_count[ci] -= 1
	_grid.tree_count_changed(ci)
	_world.notify_cell_changed(ci)


func _hide(id: int) -> void:
	_mms[_mm_of[id]].set_instance_transform(_mm_index[id], Transform3D(Basis().scaled(Vector3(0.0001, 0.0001, 0.0001)), Vector3(pos[id].x, -200.0, pos[id].z)))


func _add_aux(mm: MultiMesh, used: int, id: int, shrink: float) -> int:
	if used >= mm.instance_count:
		return used
	var sc := tscale[id] * shrink
	mm.set_instance_transform(used, Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(sc, sc, sc)), pos[id]))
	mm.set_instance_color(used, Color(1, 1, 1, 1))
	mm.set_instance_custom_data(used, Color(0, 0, 0, 0))
	mm.visible_instance_count = used + 1
	return used + 1


func _process(delta: float) -> void:
	var i := _falling.size() - 1
	while i >= 0:
		var f: Array = _falling[i]
		var id: int = f[0]
		var t: float = f[1] + delta / FALL_TIME
		f[1] = t
		if t >= 1.0:
			_hide(id)
			state[id] = STUMP
			_stumps = _add_aux(_stump_mm, _stumps, id, 1.0)
			_falling.remove_at(i)
		else:
			# slow start, accelerating fall, tiny bounce at the end
			var e := t * t * (1.25 - 0.25 * t)
			var ang := deg_to_rad(86.0) * minf(e * 1.04, 1.0)
			_mms[_mm_of[id]].set_instance_transform(_mm_index[id], Transform3D(Basis(f[2], ang) * _basis[id], pos[id]))
		i -= 1
	if _falling.is_empty():
		set_process(false)


# -------------------------------------------------------------------- fire --

func ignite(id: int, external: bool = true) -> bool:
	if not is_alive(id):
		return false
	state[id] = BURNING
	var marker := Node3D.new()
	add_child(marker)
	marker.position = pos[id]
	var has_vfx := false
	if Game.vfx != null and is_instance_valid(Game.vfx) and Game.vfx.has_method("attach_fire"):
		var handle = Game.vfx.attach_fire(marker, 1.1 * tscale[id], Vector3(0, 2.4 * tscale[id], 0))
		has_vfx = handle != null
	_burn[id] = [0.0, _rng.randf_range(11.0, 17.0), marker, has_vfx]
	_burning.append(id)
	set_physics_process(true)
	_world.notify_cell_changed(cell[id])
	if external:
		Events.fire_started.emit(get_pos(id))
	return true


func ignite_area(p: Vector3, radius: float) -> int:
	var lit := 0
	var nearest := -1
	var nearest_d := 1e18
	for id in ids_in_radius(p, radius):
		if state[id] != ALIVE:
			continue
		var d := pos[id].distance_squared_to(p)
		if d < nearest_d:
			nearest_d = d
			nearest = id
		if _rng.randf() < 0.6 and ignite(id, lit == 0):
			lit += 1
	if lit == 0 and nearest >= 0 and ignite(nearest, true):
		lit = 1
	return lit


func _end_burn(id: int, charred: bool) -> void:
	var info: Array = _burn.get(id, [])
	if not info.is_empty() and is_instance_valid(info[2]):
		info[2].queue_free()
	_burn.erase(id)
	_burning.erase(id)
	if charred:
		state[id] = CHARRED
		wood[id] = 0.0
		_hide(id)
		_chars = _add_aux(_char_mm, _chars, id, 1.0)
		_cell_lost_tree(id)
		_world.scorch_cell(cell[id])
	if _burning.is_empty():
		_flame_mm.visible_instance_count = 0
		Events.fire_extinguished.emit(get_pos(id))


func _physics_process(delta: float) -> void:
	if _burning.is_empty():
		set_physics_process(false)
		return
	_fire_acc += delta
	if _fire_acc < FIRE_TICK:
		return
	_fire_acc = 0.0
	_fire_parity ^= 1
	var dt := FIRE_TICK * 2.0
	var finished: Array[int] = []
	var to_light: Array[int] = []
	var economy = Game.economy if Game.economy != null and is_instance_valid(Game.economy) else null
	for bi in range(_fire_parity, _burning.size(), 2):
		var id := _burning[bi]
		var info: Array = _burn[id]
		info[0] += dt
		var frac: float = info[0] / info[1]
		if frac >= 1.0:
			finished.append(id)
			continue
		var mm := _mms[_mm_of[id]]
		var cd := mm.get_instance_custom_data(_mm_index[id])
		cd.g = frac
		mm.set_instance_custom_data(_mm_index[id], cd)
		# fire is hottest mid-burn
		var heat := sin(clampf(frac, 0.0, 1.0) * PI)
		var p := pos[id]
		for other in ids_in_radius(p, SPREAD_RADIUS):
			if state[other] != ALIVE:
				continue
			var q := pos[other]
			if _grid.cell_h[cell[other]] < _grid.water_level + 0.7:
				continue    # damp riverbank trees resist
			var d2 := Vector2(q.x - p.x, q.z - p.z)
			var dist := d2.length()
			var windf := 1.0 + 0.8 * (d2 / maxf(dist, 0.01)).dot(WIND)
			if _rng.randf() < SPREAD_CHANCE * (1.0 - dist / (SPREAD_RADIUS + 0.5)) * windf * (0.35 + heat):
				to_light.append(other)
		if economy != null and _rng.randf() < 0.1 * heat and economy.has_method("query_buildings"):
			for b in economy.query_buildings(p, 3.5):
				if is_instance_valid(b) and b.has_method("ignite"):
					b.ignite(0.4)
	for id in finished:
		_end_burn(id, true)
	for id in to_light:
		ignite(id, false)
	_update_flames()


func _update_flames() -> void:
	var used := 0
	for id in _burning:
		if used >= MAX_FLAMES:
			break
		var info: Array = _burn[id]
		if info[3]:
			continue
		var frac: float = info[0] / info[1]
		var s := tscale[id] * (0.9 + 1.5 * sin(clampf(frac, 0.03, 1.0) * PI))
		_flame_mm.set_instance_transform(used, Transform3D(Basis(), pos[id] + Vector3(0, 0.9 * tscale[id], 0)))
		_flame_mm.set_instance_custom_data(used, Color(s, float(id % 97) / 97.0, 0, 0))
		used += 1
	_flame_mm.visible_instance_count = used
