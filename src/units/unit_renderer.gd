extends Node3D
## Draws every soldier, corpse and squad banner with MultiMesh batches (one per
## unit mesh). Instance buffers are rebuilt each rendered frame from the
## soldier records, interpolating between physics ticks.

const Soldier := preload("res://src/units/soldier.gd")
const UnitMeshes := preload("res://src/units/unit_meshes.gd")
const STRIDE := 20      # 12 transform + 4 colour + 4 custom

class Batch:
	var mm: MultiMesh
	var buf := PackedFloat32Array()
	var cap := 0
	var n := 0
	var walk_ref := 3.0

var mgr: UnitManager = null
var _batches: Array[Batch] = []
var _index: Dictionary = {}       # visual name -> batch index
var _material: ShaderMaterial
var _banners: Batch
var _builder := UnitMeshes.new()


func _ready() -> void:
	_material = UnitMeshes.unit_material()
	_banners = _make_batch(_builder.build_banner(), UnitMeshes.banner_material())


func _make_batch(mesh: Mesh, mat: Material) -> Batch:
	var b := Batch.new()
	b.mm = MultiMesh.new()
	b.mm.transform_format = MultiMesh.TRANSFORM_3D
	b.mm.use_colors = true
	b.mm.use_custom_data = true
	b.mm.mesh = mesh
	b.mm.instance_count = 0
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = b.mm
	mmi.material_override = mat
	mmi.custom_aabb = AABB(Vector3(-2000, -200, -2000), Vector3(4000, 600, 4000))
	add_child(mmi)
	return b


## Batch index for a unit def (builds the mesh on first use).
func batch_for(def: Dictionary) -> int:
	var visual: StringName = def.get("visual", def.get("category", &"infantry"))
	if _index.has(visual):
		return _index[visual]
	var b := _make_batch(_builder.build(visual, def), _material)
	b.walk_ref = maxf(0.5, float(def.get("speed", 3.0)))
	_batches.append(b)
	_index[visual] = _batches.size() - 1
	return _batches.size() - 1


func _grow(b: Batch, need: int) -> void:
	if need <= b.cap:
		return
	b.cap = maxi(32, need * 2)
	b.mm.instance_count = b.cap
	b.buf.resize(b.cap * STRIDE)


func draw(f: float) -> void:
	for b in _batches:
		b.n = 0
	_banners.n = 0
	# banners turn to face the camera
	var byaw := 0.0
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam:
		var fw := -cam.global_transform.basis.z
		byaw = atan2(-fw.x, -fw.z)
	var bc := cos(byaw)
	var bs := sin(byaw)
	for sq: Squad in mgr.squads:
		if not sq._alive or sq._garrison != null or not sq._vis:
			continue
		var b := _batches[sq._batch]
		var arr: Array = sq.soldiers
		var cnt := arr.size()
		_grow(b, b.n + cnt)
		var buf := b.buf
		var o := b.n * STRIDE
		var col: Color = sq._color
		var pose := 0.0
		if sq._braced or sq._pavise or sq.formation == &"shield_wall" or (sq._form.brace and not sq._moving) \
				or (sq._mounted and sq._charge_t > 0.0) or (sq._setup_time > 0.0 and sq._setup_t >= sq._setup_time):
			pose = 0.5
		var inv_walk := 1.0 / b.walk_ref
		var hero: bool = sq.category == &"hero"
		for s: Soldier in arr:
			var px := s.prev_pos.x + (s.pos.x - s.prev_pos.x) * f
			var py := s.prev_pos.y + (s.pos.y - s.prev_pos.y) * f
			var pz := s.prev_pos.z + (s.pos.z - s.prev_pos.z) * f
			var yaw := lerp_angle(s.prev_yaw, s.yaw, f)
			var c := cos(yaw)
			var sn := sin(yaw)
			var k := 1.18 if (hero and s.leader) else 1.0
			buf[o] = c * k
			buf[o + 1] = 0.0
			buf[o + 2] = sn * k
			buf[o + 3] = px
			buf[o + 4] = 0.0
			buf[o + 5] = k
			buf[o + 6] = 0.0
			buf[o + 7] = py
			buf[o + 8] = -sn * k
			buf[o + 9] = 0.0
			buf[o + 10] = c * k
			buf[o + 11] = pz
			buf[o + 12] = col.r
			buf[o + 13] = col.g
			buf[o + 14] = col.b
			buf[o + 15] = pose + (0.25 if s.leader else 0.0)
			buf[o + 16] = s.walk
			buf[o + 17] = s.anim
			buf[o + 18] = minf(s.knock, 0.75) if s.knock > 0.0 else minf(s.flinch, 0.3) * 0.9
			buf[o + 19] = minf(s.speed * inv_walk, 2.0)
			o += STRIDE
		b.n += cnt
		# standard
		if sq._max_count > 1:
			_grow(_banners, _banners.n + 1)
			var bb := _banners.buf
			var bo := _banners.n * STRIDE
			var ctr: Vector3 = sq._center
			bb[bo] = bc
			bb[bo + 1] = 0.0
			bb[bo + 2] = bs
			bb[bo + 3] = ctr.x
			bb[bo + 4] = 0.0
			bb[bo + 5] = 1.0
			bb[bo + 6] = 0.0
			bb[bo + 7] = ctr.y
			bb[bo + 8] = -bs
			bb[bo + 9] = 0.0
			bb[bo + 10] = bc
			bb[bo + 11] = ctr.z
			bb[bo + 12] = col.r
			bb[bo + 13] = col.g
			bb[bo + 14] = col.b
			bb[bo + 15] = 1.0
			bb[bo + 16] = 2.0 if sq.is_routing else (1.0 if sq._wavering else 0.0)
			bb[bo + 17] = 1.0 if sq.is_routing else (0.4 if sq._wavering else 0.0)
			bb[bo + 18] = float(sq._uid)
			bb[bo + 19] = float(sq.veterancy)
			_banners.n += 1
	# the fallen
	for s: Soldier in mgr.corpses:
		if not s.shown:
			continue
		var b := _batches[s.batch]
		_grow(b, b.n + 1)
		var buf := b.buf
		var o := b.n * STRIDE
		var c := cos(s.yaw)
		var sn := sin(s.yaw)
		var col: Color = s.color
		buf[o] = c
		buf[o + 1] = 0.0
		buf[o + 2] = sn
		buf[o + 3] = s.pos.x
		buf[o + 4] = 0.0
		buf[o + 5] = 1.0
		buf[o + 6] = 0.0
		buf[o + 7] = s.pos.y
		buf[o + 8] = -sn
		buf[o + 9] = 0.0
		buf[o + 10] = c
		buf[o + 11] = s.pos.z
		buf[o + 12] = col.r * 0.75
		buf[o + 13] = col.g * 0.75
		buf[o + 14] = col.b * 0.75
		buf[o + 15] = 0.0
		buf[o + 16] = s.walk
		buf[o + 17] = 0.0
		var dt := s.death_t
		buf[o + 18] = minf(dt * 2.2, 1.0) + maxf(0.0, dt - (UnitManager.CORPSE_TIME - 2.5)) / 2.5
		buf[o + 19] = 0.0
		b.n += 1
	for b in _batches:
		_flush(b)
	_flush(_banners)


func _flush(b: Batch) -> void:
	if b.cap == 0:
		return
	b.mm.visible_instance_count = b.n
	if b.n > 0:
		b.mm.buffer = b.buf
