extends Node3D
## Ballistic projectiles: arrows, bolts, boulders and fire pots. Simulated as
## parametric arcs (no physics bodies) and drawn with two MultiMeshes. Arrows
## that miss stay stuck in the ground for a few seconds.

const Soldier := preload("res://src/units/soldier.gd")

const SPEED := {&"arrow": 30.0, &"bolt": 44.0, &"boulder": 21.0, &"fire_pot": 19.0}
const HIT_R := 0.5
const STUCK_TIME := 7.0
const MAX_STUCK := 180

class Shot:
	var from: Vector3
	var to: Vector3
	var t: float = 0.0
	var dur: float = 1.0
	var arc: float = 0.0
	var spec: Dictionary
	var kind: StringName
	var team: int
	var source
	var tb
	var vis: bool = true
	var ball: bool = false
	var fire: bool = false

var mgr: UnitManager = null
var active: Array = []
var _stuck: Array = []          # [Transform3D, ttl]
var _shafts: MultiMesh
var _balls: MultiMesh
var _sbuf := PackedFloat32Array()
var _bbuf := PackedFloat32Array()
var _scap := 0
var _bcap := 0


func _ready() -> void:
	_shafts = _make_mm(_shaft_mesh())
	_balls = _make_mm(_ball_mesh())


func _make_mm(mesh: Mesh) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = 0
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.custom_aabb = AABB(Vector3(-2000, -200, -2000), Vector3(4000, 600, 4000))
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mmi.material_override = mat
	add_child(mmi)
	return mm


func _shaft_mesh() -> Mesh:
	var m := BoxMesh.new()
	m.size = Vector3(0.07, 0.07, 1.0)
	return m


func _ball_mesh() -> Mesh:
	var m := SphereMesh.new()
	m.radius = 0.5
	m.height = 1.0
	m.radial_segments = 8
	m.rings = 4
	return m


func launch(from: Vector3, aim: Vector3, tvel: Vector3, spec: Dictionary, team: int, source, tb) -> void:
	var world = Game.world
	if world == null:
		return
	var kind: StringName = spec.get("projectile", &"arrow")
	var speed: float = SPEED.get(kind, 30.0)
	var dx := aim.x - from.x
	var dz := aim.z - from.z
	var d := sqrt(dx * dx + dz * dz)
	var T := maxf(0.25, d / speed)
	# lead a moving target
	aim.x += tvel.x * T * 0.9
	aim.z += tvel.z * T * 0.9
	# scatter
	var acc := clampf(float(spec.get("accuracy", 0.7)), 0.0, 1.0)
	var sc := (1.0 - acc) * (0.5 + d * 0.085)
	if sc > 0.0:
		var a := randf() * TAU
		var r := sqrt(randf()) * sc
		aim.x += cos(a) * r
		aim.z += sin(a) * r
	aim.y = world.get_height(aim.x, aim.z)
	dx = aim.x - from.x
	dz = aim.z - from.z
	d = sqrt(dx * dx + dz * dz)
	var p := Shot.new()
	p.from = from
	p.to = aim
	p.dur = maxf(0.2, d / speed)
	p.arc = 1.226 * p.dur * p.dur * (0.5 if kind == &"bolt" else 1.0)
	p.spec = spec
	p.kind = kind
	p.team = team
	p.source = source
	p.tb = tb
	p.ball = kind == &"boulder" or kind == &"fire_pot"
	p.fire = spec.get("fire", false)
	if Game.config.get("fog", true) and team != Game.player_team:
		p.vis = world.is_visible_to(Game.player_team, from) or world.is_visible_to(Game.player_team, aim)
	active.append(p)
	Events.projectile_fired.emit(from, kind, team)


func tick(delta: float) -> void:
	var i := active.size() - 1
	while i >= 0:
		var p: Shot = active[i]
		p.t += delta
		if p.t >= p.dur:
			active[i] = active[active.size() - 1]
			active.pop_back()
			_impact(p)
		i -= 1
	if not _stuck.is_empty():
		for s in _stuck:
			s[1] -= delta
		while not _stuck.is_empty() and _stuck[0][1] <= 0.0:
			_stuck.pop_front()


func _impact(p: Shot) -> void:
	var world = Game.world
	var pos := p.to
	var spec := p.spec
	var src = p.source if (p.source != null and is_instance_valid(p.source)) else null
	var dmg: float = spec.get("damage", 5.0)
	var type: StringName = spec.get("type", &"pierce")
	var splash: float = spec.get("splash", 0.0)
	var bmult: float = spec.get("siege_mult", 0.15)
	var hit := false
	if splash > 0.0:
		hit = mgr.area_damage(pos, splash, dmg, type, src, -1, p.kind == &"boulder", bmult) > 0
		if p.kind == &"boulder" and world.has_method("damage_trees_in_radius"):
			world.damage_trees_in_radius(pos, splash * 0.5)
		if p.fire:
			_ignite(pos, splash, p.team)
		Events.projectile_impact.emit(pos, p.kind, hit)
		return
	# single-target missile: nearest soldier to the point of impact
	var best: Soldier = null
	var bd := INF
	var cx := int(pos.x * UnitManager.HASH_INV)
	var cz := int(pos.z * UnitManager.HASH_INV)
	for oz in range(cz - 1, cz + 2):
		for ox in range(cx - 1, cx + 2):
			var arr = mgr.grid.get(oz * 4096 + ox)
			if arr == null:
				continue
			for o: Soldier in arr:
				if o.hp <= 0.0 or o.hidden:
					continue
				# friends are only hit when locked in a melee
				if o.team == p.team and o.state != Soldier.FIGHTING:
					continue
				var dx := o.pos.x - pos.x
				var dz := o.pos.z - pos.z
				var d2 := dx * dx + dz * dz
				var rr := HIT_R + o.radius
				if d2 < rr * rr and d2 < bd:
					bd = d2
					best = o
	var stopped := false
	if best != null:
		var vs: Squad = best.squad
		if vs != null and vs._alive:
			vs.on_missile(p.from)
			var block := 0.0
			var cover: float = world.get_cover(best.pos, p.from)
			var fx := p.from.x - best.pos.x
			var fz := p.from.z - best.pos.z
			var fl := maxf(0.01, sqrt(fx * fx + fz * fz))
			var frontal := (fx * vs._fwd.x + fz * vs._fwd.z) / fl > 0.3
			if frontal:
				if vs._shield > 0.0:
					block = maxf(vs._shield * 0.6, float(vs._form.missile_block))
				if vs._pavise:
					block = maxf(block, 0.75)
			var miss := 1.0 - (1.0 - cover) * (1.0 - block) * (1.0 - float(vs._form.missile_evade))
			if randf() < miss:
				stopped = true
			else:
				hit = true
				vs.hurt(best, dmg, type, src, pos, float(spec.get("armor_pierce", 0.0)))
				if p.fire and vs._alive:
					vs.ignite()
					vs.morale_shock(0.6)
	if not hit and not stopped:
		var b = null
		if Game.is_valid_entity(p.tb):
			var c: Vector3 = p.tb.get_center()
			var r: float = p.tb.get_radius() + 1.5
			if (c.x - pos.x) * (c.x - pos.x) + (c.z - pos.z) * (c.z - pos.z) <= r * r:
				b = p.tb
		if b == null and Game.economy:
			for o in Game.economy.query_buildings(pos, 0.4):
				if o.is_alive() and o.team != p.team:
					b = o
					break
		if b != null:
			hit = true
			mgr.note_attacked(b, src)
			if src is Squad:
				src.add_xp(dmg * bmult * 0.1)
			b.take_damage(dmg * bmult, type, src, pos)
			if p.fire and is_instance_valid(b) and b.has_method("ignite"):
				b.ignite()
	if p.fire:
		world.ignite_area(pos, 1.5)
	if not hit and p.vis:
		_stick(p)
	Events.projectile_impact.emit(pos, p.kind, hit)


func _ignite(pos: Vector3, radius: float, team: int) -> void:
	Game.world.ignite_area(pos, radius)
	for sq: Squad in mgr.query_squads(pos, radius):
		sq.ignite()
	if Game.economy:
		for b in Game.economy.query_buildings(pos, radius):
			if b.is_alive() and b.team != team and b.has_method("ignite"):
				b.ignite()


func _stick(p: Shot) -> void:
	var dir := _dir(p, 1.0)
	var len := 0.8 if p.kind == &"bolt" else 1.3
	_stuck.append([_xf(p.to - dir * len * 0.35, dir, len), STUCK_TIME])
	if _stuck.size() > MAX_STUCK:
		_stuck.pop_front()


func _dir(p: Shot, u: float) -> Vector3:
	var v := p.to - p.from
	v.y += p.arc * 4.0 * (1.0 - 2.0 * u)
	return v.normalized() if v.length_squared() > 0.0001 else Vector3.FORWARD


func _xf(pos: Vector3, dir: Vector3, len: float) -> Transform3D:
	var up := Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT
	var b := Basis.looking_at(dir, up)
	b.z *= len
	return Transform3D(b, pos)


func draw(frac: float) -> void:
	var dt := frac / Engine.physics_ticks_per_second
	var ns := 0
	var nb := 0
	for p: Shot in active:
		if p.vis:
			if p.ball:
				nb += 1
			else:
				ns += 1
	ns += _stuck.size()
	if ns > _scap:
		_scap = maxi(64, ns * 2)
		_shafts.instance_count = _scap
		_sbuf.resize(_scap * 16)
	if nb > _bcap:
		_bcap = maxi(16, nb * 2)
		_balls.instance_count = _bcap
		_bbuf.resize(_bcap * 16)
	var si := 0
	var bi := 0
	for p: Shot in active:
		if not p.vis:
			continue
		var u := clampf((p.t + dt) / p.dur, 0.0, 1.0)
		var pos := p.from.lerp(p.to, u)
		pos.y += p.arc * 4.0 * u * (1.0 - u)
		if p.ball:
			var sc := 0.9 if p.kind == &"boulder" else 0.6
			var col := Color(0.42, 0.41, 0.4) if p.kind == &"boulder" else Color(1.0, 0.55, 0.1)
			_write(_bbuf, bi, Transform3D(Basis.IDENTITY.scaled(Vector3(sc, sc, sc)), pos), col)
			bi += 1
		else:
			var col := Color(1.0, 0.6, 0.15) if p.fire else Color(0.93, 0.9, 0.8)
			_write(_sbuf, si, _xf(pos, _dir(p, u), 0.8 if p.kind == &"bolt" else 1.3), col)
			si += 1
	for s in _stuck:
		var c := Color(0.75, 0.7, 0.6)
		_write(_sbuf, si, s[0], c)
		si += 1
	if _scap > 0:
		_shafts.visible_instance_count = si
		if si > 0:
			_shafts.buffer = _sbuf
	if _bcap > 0:
		_balls.visible_instance_count = bi
		if bi > 0:
			_balls.buffer = _bbuf


func _write(buf: PackedFloat32Array, idx: int, t: Transform3D, c: Color) -> void:
	var o := idx * 16
	var b := t.basis
	buf[o] = b.x.x
	buf[o + 1] = b.y.x
	buf[o + 2] = b.z.x
	buf[o + 3] = t.origin.x
	buf[o + 4] = b.x.y
	buf[o + 5] = b.y.y
	buf[o + 6] = b.z.y
	buf[o + 7] = t.origin.y
	buf[o + 8] = b.x.z
	buf[o + 9] = b.y.z
	buf[o + 10] = b.z.z
	buf[o + 11] = t.origin.z
	buf[o + 12] = c.r
	buf[o + 13] = c.g
	buf[o + 14] = c.b
	buf[o + 15] = 1.0
