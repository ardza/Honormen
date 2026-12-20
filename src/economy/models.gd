extends RefCounted
## Procedural medieval models for every building and resource deposit.
## Local space: footprint centred on the origin, size.x cells along X, size.y along Z,
## the "front" of a building faces +Z. All meshes are cached and shared.

const Kit := preload("res://src/economy/mesh_kit.gd")
const C := 2.0   # grid cell in metres (== World.CELL)

const PLASTER := Color("e4d8bc")
const PLASTER_WARM := Color("d9c7a0")
const TIMBER := Color("4a3423")
const WOOD := Color("8b643a")
const WOOD_DARK := Color("60452a")
const WOOD_LIGHT := Color("b38d58")
const THATCH := Color("cfae55")
const THATCH_OLD := Color("b3923f")
const SHINGLE := Color("7a5236")
const SLATE := Color("505867")
const STONE := Color("a19c90")
const STONE_DARK := Color("78746b")
const STONE_LIGHT := Color("bcb7a9")
const SOIL := Color("5a3f28")
const SOIL_DARK := Color("47311f")
const HAY := Color("dcc160")
const IRON := Color("3c4047")
const CREAM := Color("efe5cc")
const DOOR := Color("3b2a1b")
const DARK := Color("1c1815")
const GRASS_DRY := Color("8d8a4a")
const WINDOW := Color(1.0, 0.82, 0.45, 0.55)
const EMBER := Color(1.0, 0.45, 0.1, 0.0)

const N := 1
const E := 2
const S := 4
const W := 8

static var _cache: Dictionary = {}


static func _v(x: float, y: float, z: float) -> Vector3:
	return Vector3(x, y, z)


static func _entry(k: Kit) -> Dictionary:
	return {mesh = k.commit(), height = k.max_y}


## {mesh: ArrayMesh, height: float} for a (non auto-connecting) building.
static func building_mesh(def_id: StringName, team_color: Color) -> Dictionary:
	var key := "b:%s:%s" % [def_id, team_color.to_html(false)]
	if _cache.has(key):
		return _cache[key]
	var def: Dictionary = Defs.building(def_id)
	var size: Vector2i = def.get("size", Vector2i.ONE)
	var k := Kit.new(hash(String(def_id)))
	var w := size.x * C
	var d := size.y * C
	match def_id:
		&"keep": _keep(k, w, d, team_color)
		&"house": _house(k, w, d, team_color)
		&"farm": _farm(k, w, d, team_color)
		&"lumber_camp": _lumber_camp(k, w, d, team_color)
		&"mining_camp": _mining_camp(k, w, d, team_color)
		&"market": _market(k, w, d, team_color)
		&"barracks": _barracks(k, w, d, team_color)
		&"archery_range": _archery_range(k, w, d, team_color)
		&"stable": _stable(k, w, d, team_color)
		&"blacksmith": _blacksmith(k, w, d, team_color)
		&"siege_workshop": _siege_workshop(k, w, d, team_color)
		&"supply_depot": _supply_depot(k, w, d, team_color)
		&"chapel": _chapel(k, w, d, team_color)
		&"watchtower": _watchtower(k, w, d, team_color)
		&"palisade_gate": _palisade_gate(k, w, d, team_color)
		&"stone_gate": _stone_gate(k, w, d, team_color)
		&"palisade": _palisade(k, 0, team_color)
		&"stone_wall": _stone_wall(k, 0, team_color)
		_: _generic(k, w, d, team_color, def.get("material", &"wood") == &"stone")
	_cache[key] = _entry(k)
	return _cache[key]


## Wall segment for a neighbour mask (N|E|S|W bits).
static func wall_mesh(def_id: StringName, mask: int, team_color: Color) -> Dictionary:
	var stone: bool = Defs.building(def_id).get("material", &"wood") == &"stone"
	var key := "w:%s:%d" % ["s" if stone else "p", mask]
	if _cache.has(key):
		return _cache[key]
	var k := Kit.new(77 + mask * 13)
	if stone:
		_stone_wall(k, mask, team_color)
	else:
		_palisade(k, mask, team_color)
	_cache[key] = _entry(k)
	return _cache[key]


## Dynamic sub-part meshes (gate leaves, crops, stock piles...).
static func part_mesh(part: StringName, team_color: Color = Color.WHITE) -> ArrayMesh:
	var key := "p:%s:%s" % [part, team_color.to_html(false)]
	if _cache.has(key):
		return _cache[key].mesh
	var k := Kit.new(hash(String(part)))
	match part:
		&"palisade_leaf":
			for i in 5:
				k.block(_v(0.17 + i * 0.3, 0.12, 0), _v(0.27, 2.25 + (0.12 if i % 2 == 0 else 0.0), 0.12), WOOD)
			k.box(_v(0.75, 0.7, 0.07), _v(1.5, 0.14, 0.06), WOOD_DARK)
			k.box(_v(0.75, 1.9, 0.07), _v(1.5, 0.14, 0.06), WOOD_DARK)
			k.beam(_v(0.05, 0.7, 0.08), _v(1.45, 1.9, 0.08), 0.12, WOOD_DARK, 0.05)
			k.box(_v(0.75, 1.3, 0.09), _v(1.5, 0.08, 0.03), IRON)
		&"portcullis":
			k.box(_v(0, 1.3, -0.06), _v(2.5, 2.6, 0.1), WOOD_DARK)
			for i in 6:
				k.box(_v(-1.1 + i * 0.44, 1.3, 0.03), _v(0.09, 2.6, 0.09), IRON)
			for j in 5:
				k.box(_v(0, 0.3 + j * 0.5, 0.03), _v(2.5, 0.08, 0.1), IRON)
			for i in 6:
				k.pyramid(_v(-1.1 + i * 0.44, 0.0, 0.03), 0.1, 0.1, -0.2, IRON)
		&"crops":
			for r in 5:
				for i in 9:
					var x := -2.3 + i * 0.575 + k.rand(-0.06, 0.06)
					var z := 0.25 + r * 0.72
					k.block(_v(x, 0.05, z), _v(0.36, k.rand(0.55, 0.8), 0.2), Color("c9b24a") if (i + r) % 3 else Color("a9a23e"))
		&"stock_0":
			_crate(k, _v(-1.1, 0.2, 0.6), 0.6)
			_barrel(k, _v(-0.4, 0.2, 0.55))
			_sack(k, _v(0.25, 0.2, 0.6))
		&"stock_1":
			_crate(k, _v(0.95, 0.2, 0.6), 0.65, 0.2)
			_barrel(k, _v(0.3, 0.2, 1.25))
			_sack(k, _v(-0.95, 0.2, 1.3))
			_crate(k, _v(-0.35, 0.2, 1.25), 0.5, 0.4)
		&"stock_2":
			_crate(k, _v(-1.1, 0.8, 0.6), 0.5, 0.3)
			_crate(k, _v(0.95, 0.85, 0.6), 0.5, 0.5)
			_barrel(k, _v(1.25, 0.2, 1.3))
			_sack(k, _v(-0.9, 0.44, 1.3))
			_sack(k, _v(0.78, 0.2, 1.35))
		&"stock_3":
			_crate(k, _v(-0.4, 0.88, 0.55), 0.5, 0.2)
			_crate(k, _v(0.3, 0.88, 1.25), 0.45, 0.6)
			_sack(k, _v(0.25, 0.44, 0.6))
			_barrel(k, _v(1.25, 0.88, 1.3), 0.2)
			k.rod(_v(-1.45, 0.38, 1.0), _v(-1.45, 0.38, 1.6), 0.18, WOOD, 7)
			_sack(k, _v(-0.35, 0.7, 1.25))
		_:
			k.box(_v(0, 0.3, 0), _v(0.6, 0.6, 0.6), WOOD)
	_cache[key] = _entry(k)
	return _cache[key].mesh


static func scaffold_mesh(size: Vector2i, height: float) -> ArrayMesh:
	var h := clampf(height * 0.8, 1.8, 6.5)
	var key := "s:%d:%d:%d" % [size.x, size.y, int(h * 4.0)]
	if _cache.has(key):
		return _cache[key].mesh
	var k := Kit.new(5)
	var w := size.x * C - 0.1
	var d := size.y * C - 0.1
	var pole := Color("c7a877")
	var pts: Array[Vector3] = []
	var nx := maxi(1, size.x)
	var nz := maxi(1, size.y)
	for i in nx + 1:
		pts.append(_v(-w * 0.5 + w * i / nx, 0, -d * 0.5))
		pts.append(_v(-w * 0.5 + w * i / nx, 0, d * 0.5))
	for j in range(1, nz):
		pts.append(_v(-w * 0.5, 0, -d * 0.5 + d * j / nz))
		pts.append(_v(w * 0.5, 0, -d * 0.5 + d * j / nz))
	for p in pts:
		k.cyl(p, 0.06, h + k.rand(0.1, 0.5), pole, 5)
	var levels := maxi(1, int(h / 1.6))
	for l in levels:
		var y := h * (l + 1) / levels - 0.15
		k.beam(_v(-w * 0.5, y, -d * 0.5), _v(w * 0.5, y, -d * 0.5), 0.07, pole)
		k.beam(_v(-w * 0.5, y, d * 0.5), _v(w * 0.5, y, d * 0.5), 0.07, pole)
		k.beam(_v(-w * 0.5, y, -d * 0.5), _v(-w * 0.5, y, d * 0.5), 0.07, pole)
		k.beam(_v(w * 0.5, y, -d * 0.5), _v(w * 0.5, y, d * 0.5), 0.07, pole)
		# walk boards on the front
		k.box(_v(0, y - 0.08, d * 0.5 - 0.2), _v(w * 0.8, 0.05, 0.4), WOOD_LIGHT)
	k.beam(_v(-w * 0.5, 0.1, d * 0.5), _v(-w * 0.5 + minf(w, 2.0), h * 0.9, d * 0.5), 0.05, pole)
	k.beam(_v(w * 0.5, 0.1, -d * 0.5), _v(w * 0.5, h * 0.9, -d * 0.5 + minf(d, 2.0)), 0.05, pole)
	# ladder
	k.beam(_v(w * 0.5 - 0.5, 0, d * 0.5 + 0.5), _v(w * 0.5 - 0.5, h, d * 0.5 + 0.05), 0.05, WOOD)
	k.beam(_v(w * 0.5 - 0.9, 0, d * 0.5 + 0.5), _v(w * 0.5 - 0.9, h, d * 0.5 + 0.05), 0.05, WOOD)
	# stockpiled planks and a foundation trench outline
	k.box(_v(-w * 0.5 + 0.5, 0.1, d * 0.5 + 0.35), _v(0.9, 0.2, 0.35), WOOD_LIGHT, 0.2)
	_cache[key] = _entry(k)
	return _cache[key].mesh


## Ground slab shown under foundations (dug earth + corner pegs).
static func foundation_mesh(size: Vector2i) -> ArrayMesh:
	var key := "f:%d:%d" % [size.x, size.y]
	if _cache.has(key):
		return _cache[key].mesh
	var k := Kit.new(9)
	var w := size.x * C - 0.15
	var d := size.y * C - 0.15
	k.box(_v(0, 0.03, 0), _v(w, 0.06, d), SOIL)
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			k.block(_v(sx * w * 0.5, 0, sz * d * 0.5), _v(0.1, 0.45, 0.1), WOOD_LIGHT)
	_cache[key] = _entry(k)
	return _cache[key].mesh


## Rubble heap left by a collapsed structure.
static func rubble_mesh(size: Vector2i, stone: bool) -> ArrayMesh:
	var key := "r:%d:%d:%s" % [size.x, size.y, stone]
	if _cache.has(key):
		return _cache[key].mesh
	var k := Kit.new(31 + size.x * 7 + size.y)
	var w := size.x * C
	var d := size.y * C
	var n := 5 + size.x * size.y * 3
	for i in n:
		var p := _v(k.rand(-w, w) * 0.42, 0.0, k.rand(-d, d) * 0.42)
		if stone or i % 3 == 0:
			var s := k.rand(0.25, 0.6)
			k.box_t(Transform3D(Basis.from_euler(_v(k.rand(-0.5, 0.5), k.rand(0, 3), k.rand(-0.5, 0.5))), p + _v(0, s * 0.3, 0)),
				_v(s, s * 0.7, s * 1.2), STONE_DARK if stone else Color("2a2420"))
		else:
			var l := k.rand(0.8, 1.9)
			k.box_t(Transform3D(Basis.from_euler(_v(k.rand(-0.25, 0.25), k.rand(0, 3), k.rand(-0.2, 0.2))), p + _v(0, 0.12, 0)),
				_v(0.16, 0.14, l), Color("3a2b1e") if i % 2 else WOOD_DARK)
	k.box(_v(0, 0.02, 0), _v(w * 0.9, 0.04, d * 0.9), Color("3b332b") if not stone else Color("6a665e"))
	_cache[key] = _entry(k)
	return _cache[key].mesh


static func debris_mesh(stone: bool) -> ArrayMesh:
	var key := "d:%s" % stone
	if _cache.has(key):
		return _cache[key].mesh
	var k := Kit.new(3)
	if stone:
		k.box(Vector3.ZERO, _v(0.5, 0.4, 0.6), STONE)
	else:
		k.box(Vector3.ZERO, _v(0.18, 0.16, 1.3), WOOD_DARK)
	_cache[key] = _entry(k)
	return _cache[key].mesh


## Resource deposit model. variant picks one of a few shapes.
static func node_mesh(kind: StringName, variant: int) -> Dictionary:
	var key := "n:%s:%d" % [kind, variant % 3]
	if _cache.has(key):
		return _cache[key]
	var k := Kit.new(hash(String(kind)) + variant % 3)
	match kind:
		&"berries": _berries(k)
		&"iron": _rocks(k, Color("4e4a4c"), Color("a8552a"), false)
		&"gold": _rocks(k, Color("8f8672"), Color(1.0, 0.82, 0.25, 0.55), true)
		_: _rocks(k, Color("a8a59c"), Color("cfccc2"), false)
	_cache[key] = _entry(k)
	return _cache[key]


# ---------------------------------------------------------------- props --

static func _crate(k: Kit, base: Vector3, s: float = 0.6, yaw: float = 0.0) -> void:
	k.block(base, _v(s, s, s), WOOD_LIGHT, yaw)
	k.block(base + _v(0, s * 0.42, 0), _v(s * 1.04, s * 0.12, s * 1.04), WOOD_DARK, yaw)


static func _barrel(k: Kit, base: Vector3, r: float = 0.26) -> void:
	k.cyl(base, r * 0.85, r * 1.3, WOOD, 8, r)
	k.cyl(base + _v(0, r * 1.3, 0), r, r * 1.3, WOOD, 8, r * 0.85)
	k.cyl(base + _v(0, r * 1.2, 0), r * 1.04, r * 0.2, IRON, 8)


static func _sack(k: Kit, base: Vector3) -> void:
	k.blob(base + _v(0, 0.2, 0), _v(0.3, 0.22, 0.24), Color("c9b68a"), 0.12, 1)


static func _banner(k: Kit, base: Vector3, h: float, tc: Color, fw: float = 1.0, fh: float = 0.65) -> void:
	k.cyl(base, 0.05, h, WOOD_DARK, 5)
	k.box(base + _v(fw * 0.5 + 0.05, h - fh * 0.5 - 0.05, 0), _v(fw, fh, 0.04), tc)
	k.box(base + _v(fw * 0.5 + 0.05, h - fh * 0.5 - 0.05, 0), _v(fw * 0.25, fh * 0.45, 0.06), CREAM)
	k.cone(base + _v(0, h, 0), 0.08, 0.16, Color("d6b24a"), 5)


static func _fence(k: Kit, a: Vector3, b: Vector3, h: float = 0.8) -> void:
	var n := maxi(1, int(a.distance_to(b) / 1.1))
	for i in n + 1:
		var p := a.lerp(b, float(i) / n)
		k.block(p, _v(0.1, h + 0.1, 0.1), WOOD_DARK)
	k.beam(a + _v(0, h, 0), b + _v(0, h, 0), 0.07, WOOD)
	k.beam(a + _v(0, h * 0.5, 0), b + _v(0, h * 0.5, 0), 0.07, WOOD)


static func _crenel_rect(k: Kit, base: Vector3, w: float, d: float, col: Color, mh: float = 0.5, mw: float = 0.55, mt: float = 0.3) -> void:
	var nx := maxi(2, int(round(w / (mw * 2.0))))
	var nz := maxi(2, int(round(d / (mw * 2.0))))
	for i in nx:
		var x := -w * 0.5 + mw * 0.5 + (w - mw) * i / (nx - 1)
		k.block(base + _v(x, 0, -d * 0.5 + mt * 0.5), _v(mw, mh, mt), col)
		k.block(base + _v(x, 0, d * 0.5 - mt * 0.5), _v(mw, mh, mt), col)
	for j in range(1, nz - 1):
		var z := -d * 0.5 + mw * 0.5 + (d - mw) * j / (nz - 1)
		k.block(base + _v(-w * 0.5 + mt * 0.5, 0, z), _v(mt, mh, mw), col)
		k.block(base + _v(w * 0.5 - mt * 0.5, 0, z), _v(mt, mh, mw), col)


## Timber-framed walls: plaster box with dark posts, plates and braces.
static func _timber_walls(k: Kit, base: Vector3, w: float, h: float, d: float, plaster: Color = PLASTER) -> void:
	var t := 0.17
	k.block(base, _v(w, h, d), plaster)
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			k.block(base + _v(sx * w * 0.5, 0, sz * d * 0.5), _v(t, h, t), TIMBER)
	for sz: float in [-1.0, 1.0]:
		k.box(base + _v(0, h - t * 0.5, sz * d * 0.5), _v(w + t, t, t), TIMBER)
		k.box(base + _v(0, t * 0.5, sz * d * 0.5), _v(w + t, t, t), TIMBER)
		var n := maxi(2, int(round(w / 1.25)))
		for i in range(1, n):
			k.block(base + _v(-w * 0.5 + w * i / n, 0, sz * (d * 0.5 + 0.01)), _v(t * 0.8, h, t * 0.6), TIMBER)
		var z := sz * (d * 0.5 + 0.02)
		k.beam(base + _v(-w * 0.5, h * 0.12, z), base + _v(-w * 0.5 + w / n, h * 0.9, z), 0.1, TIMBER, 0.1)
		k.beam(base + _v(w * 0.5, h * 0.12, z), base + _v(w * 0.5 - w / n, h * 0.9, z), 0.1, TIMBER, 0.1)
	for sx: float in [-1.0, 1.0]:
		k.box(base + _v(sx * w * 0.5, h - t * 0.5, 0), _v(t, t, d + t), TIMBER)
		k.box(base + _v(sx * w * 0.5, t * 0.5, 0), _v(t, t, d + t), TIMBER)
		k.block(base + _v(sx * (w * 0.5 + 0.01), 0, 0), _v(t * 0.6, h, t * 0.8), TIMBER)


static func _door(k: Kit, base: Vector3, w: float = 0.75, h: float = 1.45, yaw: float = 0.0, col: Color = DOOR) -> void:
	k.block(base, _v(w + 0.16, h + 0.1, 0.1), TIMBER, yaw)
	k.block(base + Vector3(0, 0, 0.03).rotated(Vector3.UP, yaw), _v(w, h, 0.1), col, yaw)


static func _window(k: Kit, center: Vector3, yaw: float = 0.0, w: float = 0.45, h: float = 0.5) -> void:
	k.box(center, _v(w + 0.12, h + 0.12, 0.08), TIMBER, yaw)
	k.box(center + Vector3(0, 0, 0.02).rotated(Vector3.UP, yaw), _v(w, h, 0.08), WINDOW, yaw)


## Pitched roof whose ridge runs along X.
static func _roof_x(k: Kit, base: Vector3, length: float, h: float, depth: float, roof: Color, gable: Color,
		overhang: float = 0.3, ridge: Color = Color(0, 0, 0, 0)) -> void:
	k.push(Transform3D(Basis(Vector3.UP, PI * 0.5), base))
	k.gable_roof(Vector3.ZERO, depth, h, length, roof, gable, overhang, 0.17, ridge)
	k.pop()


static func _chimney(k: Kit, base: Vector3, h: float, s: float = 0.5) -> void:
	k.block(base, _v(s, h, s), STONE_DARK)
	k.block(base + _v(0, h, 0), _v(s + 0.12, 0.14, s + 0.12), STONE)
	k.block(base + _v(0, h + 0.14, 0), _v(s - 0.18, 0.05, s - 0.18), DARK)


static func _log_pile(k: Kit, base: Vector3, length: float, rows: int = 3, yaw: float = 0.0) -> void:
	k.push_at(base, yaw)
	for r in rows:
		for i in rows - r:
			var x := (i - (rows - r - 1) * 0.5) * 0.36
			k.rod(_v(x, 0.18 + r * 0.31, -length * 0.5), _v(x, 0.18 + r * 0.31, length * 0.5), 0.17, WOOD if (i + r) % 2 else WOOD_DARK, 6)
	k.pop()


static func _generic(k: Kit, w: float, d: float, tc: Color, stone: bool) -> void:
	if stone:
		k.block(Vector3.ZERO, _v(w - 0.4, 3.0, d - 0.4), STONE)
		_crenel_rect(k, _v(0, 3.0, 0), w - 0.4, d - 0.4, STONE_LIGHT)
	else:
		_timber_walls(k, Vector3.ZERO, w - 0.8, 1.9, d - 0.9)
		_roof_x(k, _v(0, 1.9, 0), w - 0.8, 1.5, d - 0.9, THATCH, PLASTER)
	_banner(k, _v(w * 0.5 - 0.2, 0, d * 0.5 - 0.2), 3.0, tc)


# ------------------------------------------------------------ buildings --

static func _keep(k: Kit, w: float, d: float, tc: Color) -> void:
	var cw := w - 1.6    # curtain width
	k.block(Vector3.ZERO, _v(w - 0.5, 0.5, d - 0.5), STONE_DARK)
	k.block(_v(0, 0.5, 0), _v(cw, 3.9, cw), STONE)
	# stone courses
	for y: float in [1.5, 2.6, 3.7]:
		k.box(_v(0, y, 0), _v(cw + 0.06, 0.07, cw + 0.06), STONE_DARK)
	k.block(_v(0, 4.4, 0), _v(cw + 0.3, 0.2, cw + 0.3), STONE_LIGHT)
	_crenel_rect(k, _v(0, 4.6, 0), cw + 0.3, cw + 0.3, STONE_LIGHT, 0.55, 0.6)
	# corner turrets with conical roofs
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var p := _v(sx * cw * 0.5, 0, sz * cw * 0.5)
			k.cyl(p, 1.15, 6.1, STONE_LIGHT, 10, 1.05)
			k.cyl(p + _v(0, 6.1, 0), 1.3, 0.35, STONE, 10)
			k.cyl(p + _v(0, 6.45, 0), 1.32, 0.16, tc, 10)
			k.cone(p + _v(0, 6.6, 0), 1.45, 1.9, SLATE, 10)
			k.box(p + _v(sx * 0.1, 4.2, sz * 1.1), _v(0.16, 0.7, 0.12), DARK, 0.0 if sx * sz > 0 else 0.0)
			k.cyl(p + _v(0, 8.5, 0), 0.03, 0.9, WOOD_DARK, 4)
			k.box(p + _v(0.28, 9.15, 0), _v(0.5, 0.3, 0.03), tc)
	# great tower
	var tw := 3.9
	var tz := -0.5
	k.block(_v(0, 4.4, tz), _v(tw, 4.6, tw), STONE_LIGHT)
	for y: float in [5.6, 6.8, 8.0]:
		k.box(_v(0, y, tz), _v(tw + 0.05, 0.07, tw + 0.05), STONE)
	k.block(_v(0, 9.0, tz), _v(tw + 0.4, 0.25, tw + 0.4), STONE)
	_crenel_rect(k, _v(0, 9.25, tz), tw + 0.4, tw + 0.4, STONE_LIGHT, 0.55, 0.6)
	for x: float in [-0.9, 0.9]:
		k.box(_v(x, 7.3, tz + tw * 0.5 + 0.01), _v(0.3, 0.8, 0.08), WINDOW)
		k.box(_v(x, 5.6, tz + tw * 0.5 + 0.01), _v(0.18, 0.7, 0.08), DARK)
	for z: float in [-0.9, 0.9]:
		for sx: float in [-1.0, 1.0]:
			k.box(_v(sx * (tw * 0.5 + 0.01), 7.0, tz + z), _v(0.08, 0.8, 0.2), DARK)
	# gate arch, steps, hanging banners
	var fz := cw * 0.5
	k.block(_v(0, 0.5, fz + 0.12), _v(2.3, 2.9, 0.3), STONE_LIGHT)
	k.block(_v(0, 0.5, fz + 0.26), _v(1.5, 2.2, 0.1), DOOR)
	k.block(_v(0, 2.5, fz + 0.27), _v(1.1, 0.3, 0.1), DOOR)
	k.box(_v(0, 1.6, fz + 0.33), _v(0.07, 2.2, 0.04), IRON)
	for i in 3:
		k.block(_v(0, 0, fz + 0.5 + i * 0.3), _v(2.2 + i * 0.2, 0.5 - i * 0.16, 0.34), STONE)
	for x: float in [-1.75, 1.75]:
		k.box(_v(x, 2.9, fz + 0.04), _v(0.75, 2.1, 0.06), tc)
		k.box(_v(x, 2.9, fz + 0.06), _v(0.3, 0.3, 0.06), CREAM, PI * 0.25)
		k.box(_v(x, 4.0, fz + 0.06), _v(0.95, 0.08, 0.1), WOOD_DARK)
	# great banner
	k.cyl(_v(0, 9.25, tz), 0.07, 3.4, WOOD_DARK, 6)
	k.box(_v(0.95, 11.95, tz), _v(1.8, 1.15, 0.05), tc)
	k.box(_v(0.95, 11.95, tz), _v(1.8, 0.22, 0.07), CREAM)
	k.box(_v(0.75, 11.95, tz), _v(0.22, 1.15, 0.07), CREAM)
	k.cone(_v(0, 12.65, tz), 0.12, 0.25, Color("d6b24a"), 6)


static func _house(k: Kit, w: float, d: float, tc: Color) -> void:
	var bw := w - 0.8
	var bd := d - 1.2
	var z0 := -0.15
	k.block(_v(0, 0, z0), _v(bw + 0.2, 0.2, bd + 0.2), STONE_DARK)
	_timber_walls(k, _v(0, 0.2, z0), bw, 1.75, bd)
	_roof_x(k, _v(0, 1.95, z0), bw, 1.75, bd, THATCH, PLASTER, 0.32, tc.darkened(0.1))
	# thatch layering
	for s: float in [-1.0, 1.0]:
		k.box_t(Transform3D(Basis(Vector3.RIGHT, s * -0.82), _v(0, 2.38, z0 + s * (bd * 0.5 - 0.08))), _v(bw + 0.7, 0.1, 1.0), THATCH_OLD)
	_door(k, _v(-0.5, 0.2, z0 + bd * 0.5 + 0.02), 0.7, 1.4, 0.0, tc.darkened(0.35))
	_window(k, _v(0.75, 1.2, z0 + bd * 0.5 + 0.03))
	_window(k, _v(bw * 0.5 + 0.03, 1.2, z0), PI * 0.5)
	_chimney(k, _v(bw * 0.5 - 0.55, 1.9, z0 - 0.3), 2.05, 0.46)
	# garden: woodpile, bucket
	_log_pile(k, _v(-bw * 0.5 + 0.5, 0, d * 0.5 - 0.42), 0.9, 2, PI * 0.5)
	_barrel(k, _v(1.1, 0, d * 0.5 - 0.42), 0.2)


static func _farm(k: Kit, w: float, d: float, tc: Color) -> void:
	# farmhouse + barn along the back row, tilled plots in front
	var zb := -d * 0.5 + 1.0
	_timber_walls(k, _v(-1.2, 0.1, zb), 2.9, 1.6, 1.55)
	_roof_x(k, _v(-1.2, 1.7, zb), 2.9, 1.35, 1.55, THATCH, PLASTER, 0.28, tc.darkened(0.1))
	_door(k, _v(-1.7, 0.1, zb + 0.8), 0.6, 1.25, 0.0, tc.darkened(0.35))
	_window(k, _v(-0.6, 1.05, zb + 0.8))
	# barn
	k.block(_v(1.6, 0, zb), _v(2.1, 2.0, 1.6), WOOD)
	for i in 6:
		k.block(_v(0.65 + i * 0.38, 0, zb + 0.81), _v(0.05, 2.0, 0.03), WOOD_DARK)
	k.block(_v(1.6, 0, zb + 0.82), _v(1.0, 1.55, 0.06), DARK)
	_roof_x(k, _v(1.6, 2.0, zb), 2.1, 1.2, 1.6, SHINGLE, WOOD, 0.25)
	k.blob(_v(2.4, 0.3, zb + 1.3), _v(0.45, 0.38, 0.45), HAY, 0.1)
	# field: furrows
	var fz0 := -d * 0.5 + 2.1
	k.block(_v(0, 0, fz0 + 1.85), _v(w - 0.5, 0.07, 3.7), SOIL)
	for r in 5:
		k.block(_v(0, 0.06, fz0 + 0.25 + r * 0.72), _v(w - 0.7, 0.1, 0.34), SOIL_DARK)
	# fence around the field with a gap at the front
	var hx := w * 0.5 - 0.12
	var zf := d * 0.5 - 0.12
	_fence(k, _v(-hx, 0, fz0), _v(-hx, 0, zf), 0.6)
	_fence(k, _v(hx, 0, fz0), _v(hx, 0, zf), 0.6)
	_fence(k, _v(-hx, 0, zf), _v(-0.8, 0, zf), 0.6)
	_fence(k, _v(0.8, 0, zf), _v(hx, 0, zf), 0.6)
	# scarecrow in team colours
	k.block(_v(hx - 0.5, 0, zf - 0.5), _v(0.07, 1.5, 0.07), WOOD_DARK)
	k.box(_v(hx - 0.5, 1.15, zf - 0.5), _v(0.95, 0.07, 0.07), WOOD_DARK)
	k.box(_v(hx - 0.5, 1.0, zf - 0.5), _v(0.5, 0.5, 0.14), tc)
	k.blob(_v(hx - 0.5, 1.55, zf - 0.5), _v(0.16, 0.16, 0.16), HAY, 0.1, 0)


static func _lumber_camp(k: Kit, w: float, d: float, tc: Color) -> void:
	# open-fronted sawyers' shed with lean-to roof
	var zb := -d * 0.5 + 0.9
	for x: float in [-1.5, 0.0, 1.5]:
		k.block(_v(x, 0, zb - 0.55), _v(0.16, 1.7, 0.16), TIMBER)
		k.block(_v(x, 0, zb + 0.75), _v(0.16, 2.3, 0.16), TIMBER)
	k.block(_v(0, 0, zb - 0.6), _v(3.1, 1.6, 0.08), WOOD)
	k.box_t(Transform3D(Basis(Vector3.RIGHT, 0.42), _v(0, 2.12, zb + 0.1)), _v(3.5, 0.12, 1.85), SHINGLE)
	k.box_t(Transform3D(Basis(Vector3.RIGHT, 0.42), _v(0, 2.44, zb + 0.86)), _v(3.5, 0.14, 0.14), tc.darkened(0.1))
	# sawhorse with a log, inside the shed
	k.rod(_v(-1.0, 0.75, zb + 0.1), _v(0.9, 0.75, zb + 0.1), 0.2, WOOD_LIGHT, 7)
	for x: float in [-0.7, 0.6]:
		k.beam(_v(x, 0, zb - 0.25), _v(x, 0.9, zb + 0.25), 0.08, WOOD_DARK)
		k.beam(_v(x, 0, zb + 0.45), _v(x, 0.9, zb - 0.05), 0.08, WOOD_DARK)
	# big log stacks out front
	_log_pile(k, _v(-0.9, 0, 0.75), 1.9, 4, PI * 0.5)
	_log_pile(k, _v(1.15, 0, 1.25), 1.3, 3, 0.15)
	# chopping stump + axe
	k.cyl(_v(1.3, 0, 0.1), 0.28, 0.4, WOOD_DARK, 8)
	k.cyl(_v(1.3, 0.4, 0.1), 0.26, 0.02, WOOD_LIGHT, 8)
	k.beam(_v(1.3, 0.4, 0.1), _v(1.6, 0.95, 0.2), 0.05, WOOD)
	k.box(_v(1.33, 0.48, 0.1), _v(0.22, 0.14, 0.04), IRON, 0.3)
	# planks
	for i in 4:
		k.box(_v(-1.55 + i * 0.03, 0.06 + i * 0.07, zb + 0.2), _v(0.3, 0.06, 1.2), WOOD_LIGHT)
	_banner(k, _v(w * 0.5 - 0.25, 0, -d * 0.5 + 0.3), 3.1, tc, 0.8, 0.5)


static func _mining_camp(k: Kit, w: float, d: float, tc: Color) -> void:
	# stone-footed tool shed
	var zb := -d * 0.5 + 0.95
	k.block(_v(-0.7, 0, zb), _v(2.1, 0.7, 1.5), STONE)
	k.block(_v(-0.7, 0.7, zb), _v(2.0, 1.0, 1.4), WOOD)
	for i in 6:
		k.block(_v(-1.6 + i * 0.36, 0.7, zb + 0.71), _v(0.05, 1.0, 0.03), WOOD_DARK)
	_roof_x(k, _v(-0.7, 1.7, zb), 2.0, 1.0, 1.4, SHINGLE, WOOD, 0.25, tc.darkened(0.1))
	k.block(_v(-0.7, 0, zb + 0.72), _v(0.7, 1.3, 0.08), DARK)
	# hoist: A-frame with windlass and bucket
	var hx := 1.15
	k.beam(_v(hx - 0.6, 0, zb - 0.3), _v(hx, 2.5, zb), 0.12, TIMBER)
	k.beam(_v(hx + 0.6, 0, zb - 0.3), _v(hx, 2.5, zb), 0.12, TIMBER)
	k.beam(_v(hx, 0, zb + 0.7), _v(hx, 2.5, zb), 0.12, TIMBER)
	k.rod(_v(hx - 0.35, 1.3, zb - 0.1), _v(hx + 0.35, 1.3, zb - 0.1), 0.1, WOOD, 6)
	k.beam(_v(hx, 2.4, zb + 0.05), _v(hx, 0.75, zb + 0.05), 0.025, Color("c8b88a"))
	k.cyl(_v(hx, 0.4, zb + 0.05), 0.17, 0.35, WOOD_DARK, 7, 0.21)
	# ore cart
	k.push_at(_v(-0.6, 0, 1.0), 0.25)
	k.block(_v(0, 0.3, 0), _v(1.2, 0.5, 0.75), WOOD_DARK)
	k.block(_v(0, 0.3, 0), _v(1.26, 0.1, 0.8), IRON)
	for x: float in [-0.4, 0.4]:
		for z: float in [-0.42, 0.42]:
			k.rod(_v(x, 0.22, z - 0.03), _v(x, 0.22, z + 0.03), 0.22, WOOD, 8)
	k.blob(_v(0, 0.85, 0), _v(0.5, 0.25, 0.3), STONE_LIGHT, 0.25, 1)
	k.pop()
	# spoil heaps
	k.blob(_v(1.2, 0.2, 1.1), _v(0.7, 0.45, 0.6), STONE, 0.25, 1)
	k.blob(_v(0.75, 0.12, 0.55), _v(0.35, 0.25, 0.35), STONE_DARK, 0.3, 1)
	k.blob(_v(1.55, 0.12, 0.45), _v(0.3, 0.25, 0.3), Color("6b5a4e"), 0.3, 1)
	# picks leaning on a rack
	k.box(_v(-1.6, 0.6, 0.2), _v(0.08, 0.08, 0.9), WOOD_DARK)
	for z: float in [-0.1, 0.2, 0.5]:
		k.beam(_v(-1.75, 0, z), _v(-1.55, 0.95, z), 0.04, WOOD_LIGHT)
		k.box(_v(-1.55, 0.95, z), _v(0.36, 0.05, 0.05), IRON)
	_banner(k, _v(w * 0.5 - 0.25, 0, d * 0.5 - 0.3), 3.0, tc, 0.8, 0.5)


static func _stall(k: Kit, base: Vector3, yaw: float, c1: Color, c2: Color) -> void:
	k.push_at(base, yaw)
	for x: float in [-0.95, 0.95]:
		k.block(_v(x, 0, -0.55), _v(0.1, 1.7, 0.1), WOOD_DARK)
		k.block(_v(x, 0, 0.55), _v(0.1, 2.1, 0.1), WOOD_DARK)
	k.block(_v(0, 0.75, 0.35), _v(2.0, 0.1, 0.6), WOOD_LIGHT)
	k.block(_v(0, 0, 0.6), _v(2.0, 0.75, 0.06), WOOD)
	# striped awning
	for i in 6:
		var x := -0.95 + (i + 0.5) * (2.1 / 6.0) - 0.05
		k.box_t(Transform3D(Basis(Vector3.RIGHT, 0.33), _v(x, 1.98, 0.05)), _v(0.35, 0.05, 1.5), c1 if i % 2 == 0 else c2)
	# wares
	k.blob(_v(-0.55, 0.95, 0.38), _v(0.22, 0.12, 0.16), Color("b5482e"), 0.2, 0)
	k.blob(_v(0.0, 0.95, 0.38), _v(0.22, 0.12, 0.16), Color("d8a53a"), 0.2, 0)
	k.blob(_v(0.55, 0.95, 0.38), _v(0.22, 0.12, 0.16), Color("6f8f3a"), 0.2, 0)
	k.pop()


static func _market(k: Kit, w: float, d: float, tc: Color) -> void:
	k.block(Vector3.ZERO, _v(w - 0.5, 0.06, d - 0.5), Color("9c8f76"))
	_stall(k, _v(-1.45, 0, -1.7), 0.0, tc, CREAM)
	_stall(k, _v(1.45, 0, -1.7), 0.0, Color("b8452f"), CREAM)
	_stall(k, _v(-2.0, 0, 0.9), PI * 0.5, Color("3f7d5a"), CREAM)
	_stall(k, _v(2.0, 0, 0.9), -PI * 0.5, tc, CREAM)
	# market cross / well in the middle
	k.cyl(_v(0, 0, 0.5), 0.7, 0.55, STONE, 10)
	k.cyl(_v(0, 0.5, 0.5), 0.52, 0.07, Color("2d4a5e"), 10)
	for x: float in [-0.6, 0.6]:
		k.block(_v(x, 0.5, 0.5), _v(0.1, 1.3, 0.1), TIMBER)
	k.push_at(_v(0, 1.8, 0.5))
	k.gable_roof(Vector3.ZERO, 1.2, 0.5, 1.5, SHINGLE, WOOD, 0.12, 0.1, tc)
	k.pop()
	k.rod(_v(-0.55, 1.5, 0.5), _v(0.55, 1.5, 0.5), 0.06, WOOD, 6)
	# goods
	_crate(k, _v(-0.4, 0.06, 2.2), 0.55, 0.2)
	_crate(k, _v(0.2, 0.06, 2.35), 0.45)
	_barrel(k, _v(0.85, 0.06, 2.2))
	_barrel(k, _v(-0.3, 0.06, -0.9), 0.22)
	_sack(k, _v(0.35, 0.06, -0.9))
	# coin sign
	k.block(_v(-0.95, 0, 2.5), _v(0.09, 2.4, 0.09), WOOD_DARK)
	k.box(_v(-0.6, 2.3, 2.5), _v(0.8, 0.07, 0.07), WOOD_DARK)
	k.rod(_v(-0.5, 1.9, 2.47), _v(-0.5, 1.9, 2.53), 0.26, Color(0.95, 0.78, 0.25, 0.8), 10)


static func _barracks(k: Kit, w: float, d: float, tc: Color) -> void:
	# long hall across the back, wing down the left side, drill yard in the corner
	var hz := -d * 0.5 + 1.2
	k.block(_v(0, 0, hz), _v(w - 0.5, 0.5, 2.0), STONE)
	_timber_walls(k, _v(0, 0.5, hz), w - 0.6, 1.9, 1.9, PLASTER_WARM)
	_roof_x(k, _v(0, 2.4, hz), w - 0.6, 1.6, 1.9, SHINGLE, PLASTER_WARM, 0.28, tc.darkened(0.05))
	var wx := -w * 0.5 + 1.25
	k.block(_v(wx, 0, 0.75), _v(2.0, 0.5, 3.4), STONE)
	_timber_walls(k, _v(wx, 0.5, 0.75), 1.9, 1.7, 3.3, PLASTER_WARM)
	k.push_at(_v(wx, 2.2, 0.75))
	k.gable_roof(Vector3.ZERO, 1.9, 1.4, 3.3, SHINGLE, PLASTER_WARM, 0.28, 0.17, tc.darkened(0.05))
	k.pop()
	_door(k, _v(wx + 0.97, 0.3, 0.9), 0.8, 1.6, PI * 0.5)
	_door(k, _v(1.0, 0.3, hz + 0.98), 0.9, 1.7)
	_window(k, _v(-0.4, 1.6, hz + 0.98))
	_window(k, _v(2.2, 1.6, hz + 0.98))
	_window(k, _v(wx, 1.5, 2.42))
	# shields on the hall wall
	for x: float in [0.2, 1.75]:
		k.rod(_v(x, 1.55, hz + 0.97), _v(x, 1.55, hz + 1.03), 0.24, tc, 8)
		k.rod(_v(x, 1.55, hz + 1.02), _v(x, 1.55, hz + 1.06), 0.08, IRON, 6)
	# yard: packed earth, pell (training post), dummy and weapon rack
	k.block(_v(1.0, 0, 1.1), _v(3.6, 0.05, 3.2), Color("9a8563"))
	k.block(_v(0.6, 0, 1.2), _v(0.16, 1.5, 0.16), WOOD_DARK)
	k.push_at(_v(1.9, 0, 0.6), 0.4)
	k.block(Vector3.ZERO, _v(0.1, 1.5, 0.1), WOOD_DARK)
	k.box(_v(0, 1.15, 0), _v(0.9, 0.08, 0.08), WOOD_DARK)
	k.blob(_v(0, 1.0, 0), _v(0.22, 0.34, 0.16), HAY, 0.1, 0)
	k.blob(_v(0, 1.55, 0), _v(0.14, 0.14, 0.14), HAY, 0.1, 0)
	k.pop()
	k.box(_v(2.35, 0.9, 2.0), _v(0.08, 0.08, 1.3), WOOD_DARK)
	for z: float in [1.45, 2.55]:
		k.block(_v(2.35, 0, z), _v(0.08, 0.95, 0.08), WOOD_DARK)
	for i in 4:
		k.beam(_v(2.55, 0, 1.55 + i * 0.3), _v(2.3, 1.9, 1.55 + i * 0.3), 0.04, WOOD_LIGHT)
		k.cone(_v(2.3, 1.9, 1.55 + i * 0.3), 0.05, 0.25, IRON, 4)
	_fence(k, _v(-0.2, 0, d * 0.5 - 0.15), _v(0.9, 0, d * 0.5 - 0.15), 0.7)
	_fence(k, _v(2.0, 0, d * 0.5 - 0.15), _v(w * 0.5 - 0.15, 0, d * 0.5 - 0.15), 0.7)
	_fence(k, _v(w * 0.5 - 0.15, 0, d * 0.5 - 0.15), _v(w * 0.5 - 0.15, 0, hz + 1.1), 0.7)
	_banner(k, _v(-0.25, 0, d * 0.5 - 0.2), 4.2, tc, 1.2, 0.8)


static func _butt(k: Kit, base: Vector3, yaw: float) -> void:
	k.push_at(base, yaw)
	k.block(_v(0, 0, -0.25), _v(1.15, 1.3, 0.4), HAY)
	k.beam(_v(-0.5, 0, -0.7), _v(-0.5, 1.2, -0.4), 0.07, WOOD_DARK)
	k.beam(_v(0.5, 0, -0.7), _v(0.5, 1.2, -0.4), 0.07, WOOD_DARK)
	k.rod(_v(0, 0.75, -0.06), _v(0, 0.75, -0.02), 0.46, Color("f2ead8"), 12)
	k.rod(_v(0, 0.75, -0.03), _v(0, 0.75, 0.0), 0.32, Color("2f5fa8"), 12)
	k.rod(_v(0, 0.75, -0.01), _v(0, 0.75, 0.02), 0.2, Color("c0392b"), 12)
	k.rod(_v(0, 0.75, 0.01), _v(0, 0.75, 0.04), 0.08, Color("f0d04a"), 8)
	k.pop()


static func _archery_range(k: Kit, w: float, d: float, tc: Color) -> void:
	# fletchers' lodge on the left, shooting lane with butts on the right
	var lx := -w * 0.5 + 1.35
	k.block(_v(lx, 0, -0.3), _v(2.2, 0.3, 4.4), STONE_DARK)
	_timber_walls(k, _v(lx, 0.3, -0.3), 2.1, 1.8, 4.3)
	k.push_at(_v(lx, 2.1, -0.3))
	k.gable_roof(Vector3.ZERO, 2.1, 1.5, 4.3, THATCH, PLASTER, 0.3, 0.17, tc.darkened(0.1))
	k.pop()
	_door(k, _v(lx + 1.07, 0.3, 0.6), 0.75, 1.5, PI * 0.5)
	_window(k, _v(lx + 1.08, 1.4, -1.3), PI * 0.5)
	_window(k, _v(lx, 1.4, 1.87))
	# lane
	k.block(_v(1.25, 0, 0), _v(3.1, 0.05, d - 0.5), Color("8f9a58"))
	for x: float in [0.3, 1.25, 2.2]:
		_butt(k, _v(x, 0, -d * 0.5 + 1.0), 0.0)
	# shooting line: rail, arrow barrels, bow stand
	_fence(k, _v(-0.15, 0, 2.0), _v(2.7, 0, 2.0), 0.55)
	_barrel(k, _v(0.2, 0, 2.5), 0.2)
	for i in 5:
		k.beam(_v(0.2 + k.rand(-0.1, 0.1), 0.45, 2.5 + k.rand(-0.1, 0.1)), _v(0.2 + k.rand(-0.2, 0.2), 1.05, 2.5 + k.rand(-0.2, 0.2)), 0.025, WOOD_LIGHT)
	k.box(_v(1.9, 0.95, 2.55), _v(1.2, 0.07, 0.07), WOOD_DARK)
	for x: float in [1.35, 2.45]:
		k.block(_v(x, 0, 2.55), _v(0.07, 1.0, 0.07), WOOD_DARK)
	for i in 3:
		k.beam(_v(1.55 + i * 0.35, 0.1, 2.7), _v(1.55 + i * 0.35, 1.55, 2.5), 0.04, WOOD)
	_fence(k, _v(w * 0.5 - 0.15, 0, -d * 0.5 + 0.2), _v(w * 0.5 - 0.15, 0, 2.0), 0.7)
	_banner(k, _v(-0.05, 0, d * 0.5 - 0.25), 3.8, tc, 1.0, 0.7)


static func _stable(k: Kit, w: float, d: float, tc: Color) -> void:
	var hz := -d * 0.5 + 1.25
	k.block(_v(0, 0, hz), _v(w - 0.5, 0.25, 2.1), STONE_DARK)
	k.block(_v(0, 0.25, hz), _v(w - 0.6, 1.8, 2.0), WOOD)
	for i in 13:
		k.block(_v(-w * 0.5 + 0.45 + i * 0.425, 0.25, hz + 1.01), _v(0.05, 1.8, 0.03), WOOD_DARK)
	# stalls: dark openings with half doors
	for i in 3:
		var x := -1.65 + i * 1.65
		k.block(_v(x, 0.25, hz + 1.02), _v(1.15, 1.5, 0.06), DARK)
		k.block(_v(x, 0.25, hz + 1.06), _v(1.15, 0.75, 0.06), WOOD_DARK)
		k.beam(_v(x - 0.5, 0.3, hz + 1.1), _v(x + 0.5, 0.95, hz + 1.1), 0.07, WOOD_LIGHT, 0.03)
		k.block(_v(x - 0.7, 0.25, hz + 1.04), _v(0.14, 1.8, 0.1), TIMBER)
	k.block(_v(1.65 + 0.7, 0.25, hz + 1.04), _v(0.14, 1.8, 0.1), TIMBER)
	_roof_x(k, _v(0, 2.05, hz), w - 0.6, 1.5, 2.0, THATCH, WOOD, 0.35, tc.darkened(0.1))
	# hay loft door + hay
	k.box(_v(0, 2.7, hz + 0.55), _v(0.8, 0.6, 0.1), DARK)
	k.blob(_v(-2.2, 0.35, 0.2), _v(0.5, 0.42, 0.5), HAY, 0.1)
	k.blob(_v(-1.6, 0.3, 0.45), _v(0.42, 0.36, 0.42), HAY, 0.1)
	# paddock
	k.block(_v(0.5, 0, 1.2), _v(4.2, 0.05, 3.0), Color("8a7551"))
	var zf := d * 0.5 - 0.15
	_fence(k, _v(-1.4, 0, zf), _v(0.3, 0, zf), 0.9)
	_fence(k, _v(1.4, 0, zf), _v(w * 0.5 - 0.15, 0, zf), 0.9)
	_fence(k, _v(w * 0.5 - 0.15, 0, zf), _v(w * 0.5 - 0.15, 0, hz + 1.1), 0.9)
	_fence(k, _v(-1.4, 0, zf), _v(-1.4, 0, 0.9), 0.9)
	# trough + hitching post
	k.block(_v(1.6, 0, 0.5), _v(1.3, 0.4, 0.45), WOOD_DARK)
	k.block(_v(1.6, 0.36, 0.5), _v(1.15, 0.05, 0.32), Color("3b6a80"))
	k.box(_v(0.2, 0.95, 1.7), _v(1.2, 0.09, 0.09), WOOD_DARK)
	for x: float in [-0.35, 0.75]:
		k.block(_v(x, 0, 1.7), _v(0.1, 1.0, 0.1), WOOD_DARK)
	_banner(k, _v(-w * 0.5 + 0.3, 0, d * 0.5 - 0.3), 3.8, tc, 1.0, 0.7)


static func _blacksmith(k: Kit, w: float, d: float, tc: Color) -> void:
	# stone smithy with a roofed open forge at the front
	var hz := -d * 0.5 + 1.15
	k.block(_v(-0.2, 0, hz), _v(3.0, 1.2, 1.8), STONE)
	_timber_walls(k, _v(-0.2, 1.2, hz), 2.9, 0.8, 1.7, PLASTER_WARM)
	_roof_x(k, _v(-0.2, 2.0, hz), 2.9, 1.3, 1.7, SLATE, PLASTER_WARM, 0.25, tc.darkened(0.05))
	# big chimney
	k.block(_v(1.25, 0, hz - 0.2), _v(0.85, 3.9, 0.85), STONE_DARK)
	k.block(_v(1.25, 3.9, hz - 0.2), _v(1.0, 0.18, 1.0), STONE)
	k.block(_v(1.25, 4.08, hz - 0.2), _v(0.55, 0.04, 0.55), DARK)
	# forge porch
	for x: float in [-1.55, 1.2]:
		k.block(_v(x, 0, 1.45), _v(0.15, 1.85, 0.15), TIMBER)
	k.box_t(Transform3D(Basis(Vector3.RIGHT, 0.2), _v(-0.2, 2.02, 0.75)), _v(3.2, 0.1, 1.9), SHINGLE)
	# hearth with glowing coals
	k.block(_v(1.15, 0, 0.35), _v(0.9, 0.8, 0.8), STONE_DARK)
	k.block(_v(1.15, 0.8, 0.35), _v(0.6, 0.08, 0.5), EMBER)
	k.block(_v(1.15, 0.2, 0.76), _v(0.4, 0.35, 0.03), EMBER)
	# anvil on a stump
	k.cyl(_v(-0.1, 0, 0.75), 0.24, 0.5, WOOD_DARK, 8)
	k.block(_v(-0.1, 0.5, 0.75), _v(0.2, 0.14, 0.2), IRON)
	k.block(_v(-0.1, 0.64, 0.75), _v(0.6, 0.14, 0.24), IRON)
	k.cone(_v(0.2, 0.71, 0.75), 0.07, 0.01, IRON, 4)
	# quench barrel, rack of blades, bellows
	_barrel(k, _v(-1.15, 0, 1.2), 0.24)
	k.block(_v(-1.15, 0.6, 1.2), _v(0.3, 0.03, 0.3), Color("3b6a80"))
	k.box(_v(-1.0, 1.1, hz + 0.93), _v(1.1, 0.07, 0.07), WOOD_DARK)
	for i in 4:
		k.box(_v(-1.4 + i * 0.27, 0.72, hz + 0.95), _v(0.07, 0.7, 0.03), Color("9aa3ad"))
	k.box_t(Transform3D(Basis(Vector3.UP, 0.3), _v(0.5, 0.5, 0.25)), _v(0.35, 0.2, 0.7), Color("6e3b25"))
	_door(k, _v(0.2, 0, hz + 0.92), 0.7, 1.4)
	# sign: team-coloured shield
	k.box(_v(-1.55, 1.75, 1.75), _v(0.07, 0.07, 0.6), WOOD_DARK)
	k.box(_v(-1.55, 1.4, 1.95), _v(0.06, 0.55, 0.45), tc)


static func _siege_workshop(k: Kit, w: float, d: float, tc: Color) -> void:
	# tall open-sided carpenters' hall
	var hz := -d * 0.5 + 1.5
	var hw := w - 0.8
	for x in [-hw * 0.5, -hw * 0.17, hw * 0.17, hw * 0.5]:
		for z in [hz - 1.1, hz + 1.1]:
			k.block(_v(x, 0, z), _v(0.2, 2.8, 0.2), TIMBER)
		k.beam(_v(x, 2.7, hz - 1.1), _v(x, 2.7, hz + 1.1), 0.16, TIMBER)
		k.beam(_v(x, 1.9, hz - 1.1), _v(x, 2.7, hz - 0.4), 0.1, TIMBER)
		k.beam(_v(x, 1.9, hz + 1.1), _v(x, 2.7, hz + 0.4), 0.1, TIMBER)
	k.block(_v(0, 0, hz - 1.15), _v(hw, 2.6, 0.08), WOOD)
	k.block(_v(-hw * 0.5 - 0.02, 0, hz), _v(0.08, 2.6, 2.2), WOOD)
	_roof_x(k, _v(0, 2.8, hz), hw, 1.7, 2.3, SHINGLE, WOOD, 0.35, tc.darkened(0.05))
	# workbench + tools
	k.block(_v(-1.6, 0.75, hz - 0.6), _v(1.8, 0.1, 0.6), WOOD_LIGHT)
	for x: float in [-2.4, -0.8]:
		k.block(_v(x, 0, hz - 0.6), _v(0.1, 0.75, 0.5), WOOD_DARK)
	# half-built throwing engine in the yard
	k.push_at(_v(0.8, 0, 1.35), -0.2)
	k.box(_v(-0.7, 0.2, 0), _v(0.2, 0.2, 2.6), WOOD)
	k.box(_v(0.7, 0.2, 0), _v(0.2, 0.2, 2.6), WOOD)
	k.box(_v(0, 0.2, -1.1), _v(1.6, 0.18, 0.18), WOOD)
	k.box(_v(0, 0.2, 1.1), _v(1.6, 0.18, 0.18), WOOD)
	for sx: float in [-1.0, 1.0]:
		k.beam(_v(sx * 0.7, 0.2, -0.7), _v(sx * 0.7, 1.9, 0), 0.14, WOOD_DARK)
		k.beam(_v(sx * 0.7, 0.2, 0.7), _v(sx * 0.7, 1.9, 0), 0.14, WOOD_DARK)
		for z: float in [-0.9, 0.9]:
			k.rod(_v(sx * 0.82, 0.38, z), _v(sx * 0.95, 0.38, z), 0.38, WOOD_DARK, 10)
	k.rod(_v(-0.8, 1.9, 0), _v(0.8, 1.9, 0), 0.08, IRON, 6)
	k.beam(_v(0, 0.9, -1.25), _v(0, 2.9, 1.2), 0.15, WOOD_LIGHT)
	k.block(_v(0, 0.55, -1.25), _v(0.5, 0.5, 0.5), STONE_DARK)
	k.pop()
	# timber stacks, wheel, rope coil
	_log_pile(k, _v(-2.0, 0, 1.6), 1.8, 3, 0.0)
	for i in 5:
		k.box(_v(-1.0, 0.05 + i * 0.09, 2.45), _v(1.5, 0.08, 0.3), WOOD_LIGHT, k.rand(-0.05, 0.05))
	k.rod(_v(2.55, 0.5, 2.3), _v(2.65, 0.5, 2.32), 0.5, WOOD, 10)
	k.cyl(_v(2.3, 0, 0.0), 0.3, 0.2, Color("c8b88a"), 8)
	_banner(k, _v(w * 0.5 - 0.3, 0, -d * 0.5 + 0.3), 4.6, tc, 1.1, 0.75)


static func _supply_depot(k: Kit, w: float, d: float, tc: Color) -> void:
	# raised plank platform under a striped canvas pavilion; stock piles are separate parts
	k.block(Vector3.ZERO, _v(w - 0.5, 0.2, d - 0.5), WOOD)
	for i in 7:
		k.box(_v(-w * 0.5 + 0.5 + i * 0.5, 0.205, 0), _v(0.04, 0.02, d - 0.5), WOOD_DARK)
	# pavilion over the back half; the front half is the open stacking yard
	var px := w * 0.5 - 0.45
	var z0 := -d * 0.5 + 0.4
	var z1 := -0.05
	var zc := (z0 + z1) * 0.5
	for sx: float in [-1.0, 1.0]:
		for z: float in [z0, z1]:
			k.block(_v(sx * px, 0.2, z), _v(0.13, 2.0, 0.13), TIMBER)
	k.cyl(_v(0, 0.2, zc), 0.08, 3.0, TIMBER, 6)
	var top := _v(0, 3.25, zc)
	var e := 0.22
	var cs: Array[Vector3] = [_v(-px - e, 2.2, z0 - e), _v(px + e, 2.2, z0 - e), _v(px + e, 2.2, z1 + e), _v(-px - e, 2.2, z1 + e)]
	for i in 4:
		var a := cs[i]
		var b := cs[(i + 1) % 4]
		var strips := 6 if i % 2 == 0 else 4
		for s in strips:
			var p0 := a.lerp(b, float(s) / strips)
			var p1 := a.lerp(b, float(s + 1) / strips)
			var col := k.shade(tc if s % 2 == 0 else CREAM, 0.03)
			k.tri(p0, top, p1, col)
			k.quad(p0, p1, p1 - _v(0, 0.3, 0), p0 - _v(0, 0.3, 0), col)
	k.cone(top, 0.12, 0.3, Color("d6b24a"), 6)
	k.cyl(top, 0.025, 0.9, WOOD_DARK, 4)
	k.box(top + _v(0.3, 0.7, 0), _v(0.55, 0.3, 0.03), tc)
	# tally desk under the canvas and a rail round the yard
	k.block(_v(-0.6, 0.2, zc), _v(1.0, 0.7, 0.5), WOOD_DARK)
	_barrel(k, _v(0.7, 0.2, zc), 0.24)
	_fence(k, _v(-w * 0.5 + 0.3, 0.2, d * 0.5 - 0.3), _v(-w * 0.5 + 0.3, 0.2, 0.3), 0.5)
	_fence(k, _v(w * 0.5 - 0.3, 0.2, d * 0.5 - 0.3), _v(w * 0.5 - 0.3, 0.2, 0.3), 0.5)


static func _chapel(k: Kit, w: float, d: float, tc: Color) -> void:
	# nave runs along Z, bell tower at the front (+Z)
	var nw := w - 1.0
	var nl := d - 2.4
	var nz := -d * 0.5 + 0.3 + nl * 0.5
	k.block(_v(0, 0, nz), _v(nw + 0.2, 0.35, nl + 0.2), STONE_DARK)
	k.block(_v(0, 0.35, nz), _v(nw, 2.6, nl), STONE_LIGHT)
	k.push_at(_v(0, 2.95, nz))
	k.gable_roof(Vector3.ZERO, nw, 2.1, nl, SLATE, STONE_LIGHT, 0.22, 0.16, tc.darkened(0.1))
	k.pop()
	# buttresses and lancet windows
	for i in 3:
		var z := nz - nl * 0.5 + 0.35 + i * (nl - 0.7) / 2.0
		for sx: float in [-1.0, 1.0]:
			k.block(_v(sx * (nw * 0.5 + 0.14), 0, z), _v(0.3, 2.2, 0.32), STONE)
			k.box_t(Transform3D(Basis(Vector3.FORWARD, sx * 0.6), _v(sx * (nw * 0.5 + 0.12), 2.3, z)), _v(0.3, 0.4, 0.32), STONE)
	for i in 2:
		var z := nz - nl * 0.25 + i * nl * 0.5 - 0.02
		for sx: float in [-1.0, 1.0]:
			k.box(_v(sx * (nw * 0.5 + 0.01), 1.75, z), _v(0.08, 1.2, 0.34), Color(0.45, 0.65, 1.0, 0.5))
			k.box(_v(sx * (nw * 0.5 + 0.02), 2.4, z), _v(0.08, 0.3, 0.2), Color(1.0, 0.8, 0.4, 0.5))
	# apse
	k.cyl(_v(0, 0, nz - nl * 0.5), nw * 0.36, 2.4, STONE_LIGHT, 8)
	k.cone(_v(0, 2.4, nz - nl * 0.5), nw * 0.42, 1.1, SLATE, 8)
	# tower
	var tw := 1.9
	var tz := d * 0.5 - 0.3 - tw * 0.5
	k.block(_v(0, 0, tz), _v(tw + 0.2, 0.35, tw + 0.2), STONE_DARK)
	k.block(_v(0, 0.35, tz), _v(tw, 5.4, tw), STONE_LIGHT)
	for y: float in [2.2, 4.0]:
		k.box(_v(0, y, tz), _v(tw + 0.08, 0.1, tw + 0.08), STONE)
	k.block(_v(0, 5.75, tz), _v(tw + 0.25, 0.2, tw + 0.25), STONE)
	# belfry openings + bell
	for sx: float in [-1.0, 1.0]:
		k.box(_v(sx * (tw * 0.5 + 0.01), 4.9, tz), _v(0.08, 0.9, 0.6), DARK)
	k.box(_v(0, 4.9, tz + tw * 0.5 + 0.01), _v(0.6, 0.9, 0.08), DARK)
	k.cyl(_v(0, 4.55, tz + tw * 0.5 + 0.03), 0.2, 0.34, Color(0.85, 0.65, 0.2, 0.85), 6, 0.1)
	# spire in slate with team-coloured base band and a gilded cross
	k.block(_v(0, 5.95, tz), _v(tw + 0.3, 0.16, tw + 0.3), tc.darkened(0.05))
	k.pyramid(_v(0, 6.1, tz), tw + 0.34, tw + 0.34, 3.4, SLATE)
	var gold := Color(0.95, 0.8, 0.3, 0.75)
	k.block(_v(0, 9.35, tz), _v(0.1, 1.0, 0.1), gold)
	k.box(_v(0, 10.0, tz), _v(0.55, 0.1, 0.1), gold)
	# west door with rose window above
	k.block(_v(0, 0.2, tz + tw * 0.5 + 0.02), _v(1.0, 1.9, 0.12), STONE)
	k.block(_v(0, 0.2, tz + tw * 0.5 + 0.06), _v(0.75, 1.65, 0.12), DOOR)
	k.rod(_v(0, 3.1, tz + tw * 0.5), _v(0, 3.1, tz + tw * 0.5 + 0.05), 0.36, Color(0.9, 0.5, 0.35, 0.5), 10)
	for i in 2:
		k.block(_v(0, 0, tz + tw * 0.5 + 0.25 + i * 0.25), _v(1.4, 0.2 - i * 0.1, 0.3), STONE)
	# graveyard touches
	for p: Vector3 in [_v(-w * 0.5 + 0.3, 0, tz + 0.3), _v(w * 0.5 - 0.3, 0, tz - 0.1), _v(w * 0.5 - 0.3, 0, tz + 0.7)]:
		k.block(p, _v(0.3, 0.5, 0.1), STONE_DARK)


static func _watchtower(k: Kit, _w: float, _d: float, tc: Color) -> void:
	var r := 0.72
	var ph := 4.6
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			k.beam(_v(sx * r, 0, sz * r), _v(sx * r * 0.78, ph, sz * r * 0.78), 0.17, TIMBER)
	# cross bracing on every face
	for i in 2:
		var y0 := 0.3 + i * 2.1
		var y1 := y0 + 1.9
		for s: float in [-1.0, 1.0]:
			k.beam(_v(-r, y0, s * r), _v(r * 0.85, y1, s * r * 0.85), 0.09, WOOD_DARK)
			k.beam(_v(r, y0, s * r), _v(-r * 0.85, y1, s * r * 0.85), 0.09, WOOD_DARK)
			k.beam(_v(s * r, y0, -r), _v(s * r * 0.85, y1, r * 0.85), 0.09, WOOD_DARK)
			k.beam(_v(s * r, y0, r), _v(s * r * 0.85, y1, -r * 0.85), 0.09, WOOD_DARK)
	# stone footing
	k.block(Vector3.ZERO, _v(1.75, 0.3, 1.75), STONE_DARK)
	# fighting platform with hoarding
	k.block(_v(0, ph, 0), _v(1.9, 0.14, 1.9), WOOD)
	for s: float in [-1.0, 1.0]:
		k.block(_v(0, ph + 0.14, s * 0.9), _v(1.9, 0.85, 0.1), WOOD)
		k.block(_v(s * 0.9, ph + 0.14, 0), _v(0.1, 0.85, 1.9), WOOD)
		for i in 5:
			k.block(_v(-0.76 + i * 0.38, ph + 0.14, s * 0.96), _v(0.05, 0.85, 0.03), WOOD_DARK)
			k.block(_v(s * 0.96, ph + 0.14, -0.76 + i * 0.38), _v(0.03, 0.85, 0.05), WOOD_DARK)
		# team shields hung on the parapet
		k.box(_v(0, ph + 0.55, s * 0.98), _v(0.42, 0.5, 0.05), tc)
		k.box(_v(s * 0.98, ph + 0.55, 0), _v(0.05, 0.5, 0.42), tc)
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			k.block(_v(sx * 0.85, ph + 0.14, sz * 0.85), _v(0.12, 1.85, 0.12), TIMBER)
	k.pyramid(_v(0, ph + 1.95, 0), 2.3, 2.3, 1.25, SHINGLE)
	k.block(_v(0, ph + 1.9, 0), _v(2.3, 0.08, 2.3), WOOD_DARK)
	# ladder
	k.beam(_v(-0.25, 0, 1.2), _v(-0.25, ph, 0.95), 0.06, WOOD_LIGHT)
	k.beam(_v(0.25, 0, 1.2), _v(0.25, ph, 0.95), 0.06, WOOD_LIGHT)
	for i in 9:
		var t := (i + 0.5) / 9.0
		k.box(_v(0, ph * t, lerpf(1.2, 0.95, t)), _v(0.5, 0.05, 0.05), WOOD_LIGHT)
	# pennant
	k.cyl(_v(0, ph + 3.2, 0), 0.035, 1.3, WOOD_DARK, 4)
	k.box(_v(0.4, ph + 4.25, 0), _v(0.75, 0.42, 0.03), tc)


static func _stake(k: Kit, p: Vector3, h: float) -> void:
	var col := WOOD if k.rand(0, 1) > 0.35 else WOOD_DARK
	k.cyl(p, 0.17, h, col, 5, 0.15, k.rand(0, 1.0))
	k.cone(p + _v(0, h, 0), 0.15, 0.36, WOOD_LIGHT, 5)


static func _palisade(k: Kit, mask: int, _tc: Color) -> void:
	if mask == 0:
		mask = E | W
	var dirs := {N: _v(0, 0, -1), E: _v(1, 0, 0), S: _v(0, 0, 1), W: _v(-1, 0, 0)}
	_stake(k, Vector3.ZERO, 2.75)
	for bit in dirs:
		if mask & bit == 0:
			continue
		var dir: Vector3 = dirs[bit]
		var steps := 3 if (bit == E or bit == S) else 2
		for i in steps:
			var p: Vector3 = dir * (i + 1) / 3.0
			_stake(k, p + _v(k.rand(-0.03, 0.03), 0, k.rand(-0.03, 0.03)), k.rand(2.35, 2.75))
		# binding rails on both faces
		var side := _v(dir.z, 0, -dir.x) * 0.19
		for y: float in [0.9, 1.9]:
			k.beam(side + _v(0, y, 0), side + dir + _v(0, y, 0), 0.09, TIMBER, 0.07)
			k.beam(-side + _v(0, y, 0), -side + dir + _v(0, y, 0), 0.09, TIMBER, 0.07)
	# earth bank at the foot
	k.block(Vector3.ZERO, _v(0.7, 0.14, 0.7), Color("6b5a3c"))


static func _stone_wall(k: Kit, mask: int, _tc: Color) -> void:
	if mask == 0:
		mask = E | W
	var straight := mask == (E | W) or mask == (N | S)
	var wh := 3.0
	var th := 1.15
	var dirs := {N: _v(0, 0, -1), E: _v(1, 0, 0), S: _v(0, 0, 1), W: _v(-1, 0, 0)}
	for bit in dirs:
		if mask & bit == 0:
			continue
		var dir: Vector3 = dirs[bit]
		var along_x: bool = absf(dir.x) > 0.5
		var c: Vector3 = dir * 0.5
		var sz := _v(1.0, wh, th) if along_x else _v(th, wh, 1.0)
		k.block(c, sz, STONE)
		k.block(c, (_v(1.0, 0.4, th + 0.16) if along_x else _v(th + 0.16, 0.4, 1.0)), STONE_DARK)
		# course lines
		for y: float in [1.1, 1.9, 2.6]:
			k.box(c + _v(0, y, 0), (_v(1.0, 0.05, th + 0.03) if along_x else _v(th + 0.03, 0.05, 1.0)), STONE_DARK)
		# merlons on both faces
		var side := _v(dir.z, 0, -dir.x)
		for s: float in [-1.0, 1.0]:
			var mp: Vector3 = dir * 0.5 + side * s * (th * 0.5 - 0.14)
			k.block(mp + _v(0, wh, 0), (_v(0.5, 0.5, 0.28) if along_x else _v(0.28, 0.5, 0.5)), STONE_LIGHT)
	if not straight:
		# junction / end pier
		k.block(Vector3.ZERO, _v(1.5, wh + 0.45, 1.5), STONE_LIGHT)
		k.block(Vector3.ZERO, _v(1.66, 0.45, 1.66), STONE_DARK)
		k.block(_v(0, wh + 0.45, 0), _v(1.66, 0.14, 1.66), STONE)
		_crenel_rect(k, _v(0, wh + 0.59, 0), 1.66, 1.66, STONE_LIGHT, 0.4, 0.42, 0.26)
	else:
		var dir2 := _v(1, 0, 0) if mask == (E | W) else _v(0, 0, 1)
		var side2 := _v(dir2.z, 0, -dir2.x)
		for s: float in [-1.0, 1.0]:
			k.block(side2 * s * (th * 0.5 - 0.14) + _v(0, wh, 0), (_v(0.5, 0.5, 0.28) if dir2.x > 0.5 else _v(0.28, 0.5, 0.5)), STONE_LIGHT)


static func _palisade_gate(k: Kit, w: float, _d: float, tc: Color) -> void:
	var px := w * 0.5 - 0.3
	for sx: float in [-1.0, 1.0]:
		# gate towers: bundled heavy posts
		for o: Vector3 in [_v(0, 0, 0), _v(0.3, 0, 0.25), _v(0.3, 0, -0.25), _v(-0.05, 0, 0.42), _v(-0.05, 0, -0.42)]:
			var p := _v(sx * (px + o.x * 0.6), 0, o.z)
			k.cyl(p, 0.2, 3.5 + k.rand(-0.15, 0.15), WOOD_DARK, 6)
			k.cone(p + _v(0, 3.5, 0), 0.19, 0.4, WOOD_LIGHT, 6)
		k.block(_v(sx * px, 0, 0), _v(0.75, 0.2, 1.1), Color("6b5a3c"))
		k.box(_v(sx * (px - 0.05), 2.7, 0.3), _v(0.4, 0.5, 0.05), tc)
	# walkway lintel over the passage
	k.box(_v(0, 3.0, 0), _v(w - 0.5, 0.2, 0.75), WOOD)
	for s: float in [-1.0, 1.0]:
		k.box(_v(0, 3.4, s * 0.36), _v(w - 0.6, 0.6, 0.08), WOOD)
		for i in 9:
			k.box(_v(-px + 0.35 + i * (2.0 * px - 0.7) / 8.0, 3.4, s * 0.41), _v(0.05, 0.6, 0.03), WOOD_DARK)
	k.beam(_v(-px + 0.2, 2.2, 0), _v(-px + 0.9, 2.95, 0), 0.12, TIMBER)
	k.beam(_v(px - 0.2, 2.2, 0), _v(px - 0.9, 2.95, 0), 0.12, TIMBER)
	k.cyl(_v(0, 3.7, 0), 0.04, 1.3, WOOD_DARK, 4)
	k.box(_v(0.4, 4.75, 0), _v(0.75, 0.42, 0.03), tc)


static func _stone_gate(k: Kit, w: float, d: float, tc: Color) -> void:
	var px := w * 0.5 - 0.45
	for sx: float in [-1.0, 1.0]:
		k.block(_v(sx * px, 0, 0), _v(1.0, 0.5, d - 0.1), STONE_DARK)
		k.block(_v(sx * px, 0.5, 0), _v(0.9, 4.3, d - 0.25), STONE_LIGHT)
		for y: float in [1.6, 2.7, 3.8]:
			k.box(_v(sx * px, y, 0), _v(0.94, 0.06, d - 0.2), STONE)
		k.block(_v(sx * px, 4.8, 0), _v(1.05, 0.16, d - 0.05), STONE)
		_crenel_rect(k, _v(sx * px, 4.96, 0), 1.05, d - 0.05, STONE_LIGHT, 0.45, 0.42, 0.26)
		k.box(_v(sx * px, 3.2, d * 0.5 - 0.11), _v(0.14, 0.7, 0.06), DARK)
		k.box(_v(sx * (px - 0.05), 2.0, d * 0.5 - 0.09), _v(0.5, 1.3, 0.05), tc)
	# arch block above the passage
	k.block(_v(0, 2.75, 0), _v(w - 1.6, 1.45, d - 0.5), STONE)
	k.block(_v(0, 4.2, 0), _v(w - 1.6, 0.14, d - 0.3), STONE_DARK)
	for s: float in [-1.0, 1.0]:
		k.block(_v(0, 4.34, s * (d * 0.5 - 0.3)), _v(w - 1.9, 0.4, 0.26), STONE_LIGHT)
		for i in 3:
			k.block(_v(-0.75 + i * 0.75, 4.74, s * (d * 0.5 - 0.3)), _v(0.4, 0.4, 0.26), STONE_LIGHT)
		# arch haunches
		k.box_t(Transform3D(Basis(Vector3.FORWARD, 0.78), _v(-w * 0.5 + 1.1, 2.6, s * (d * 0.5 - 0.32))), _v(0.5, 0.5, 0.2), STONE_DARK)
		k.box_t(Transform3D(Basis(Vector3.FORWARD, 0.78), _v(w * 0.5 - 1.1, 2.6, s * (d * 0.5 - 0.32))), _v(0.5, 0.5, 0.2), STONE_DARK)
	k.cyl(_v(0, 4.34, 0), 0.05, 1.8, WOOD_DARK, 5)
	k.box(_v(0.5, 5.8, 0), _v(0.95, 0.55, 0.04), tc)


# ------------------------------------------------------------ deposits --

static func _berries(k: Kit) -> void:
	var green := Color("3f6b2e")
	for i in 5:
		var a := TAU * i / 5.0 + k.rand(-0.3, 0.3)
		var r := k.rand(0.45, 1.05) if i > 0 else 0.0
		var s := k.rand(0.55, 0.85)
		var p := _v(cos(a) * r, s * 0.55, sin(a) * r)
		k.blob(p, _v(s, s * 0.75, s), green.lightened(k.rand(0.0, 0.12)), 0.22, 1)
		for j in 7:
			var q := Vector3(k.rand(-1, 1), k.rand(0.1, 1), k.rand(-1, 1)).normalized()
			k.box(p + _v(q.x * s, q.y * s * 0.75, q.z * s) * 0.97, _v(0.13, 0.13, 0.13), Color("b3203a") if j % 3 else Color("5d2a6e"), k.rand(0, 1))
	k.block(Vector3.ZERO, _v(0.12, 0.5, 0.12), WOOD_DARK)


static func _rocks(k: Kit, base: Color, accent: Color, glitter: bool) -> void:
	var n := 6
	for i in n:
		var a := TAU * i / float(n) + k.rand(-0.4, 0.4)
		var r := k.rand(0.5, 1.25) if i > 0 else 0.0
		var s := k.rand(0.55, 0.95) if i > 0 else 1.25
		var p := _v(cos(a) * r, s * 0.45, sin(a) * r)
		k.blob(p, _v(s, s * k.rand(0.75, 1.25), s * k.rand(0.8, 1.1)), base, 0.28, 1)
		var spots := 4 if glitter else 3
		for j in spots:
			var q := Vector3(k.rand(-1, 1), k.rand(0.15, 1), k.rand(-1, 1)).normalized()
			var sp := p + _v(q.x * s, q.y * s, q.z * s) * 0.9
			if glitter:
				k.blob(sp, _v(0.17, 0.14, 0.17), accent, 0.3, 0)
			else:
				k.box_t(Transform3D(Basis.from_euler(_v(k.rand(-1, 1), k.rand(0, 3), k.rand(-1, 1))), sp),
					_v(k.rand(0.3, 0.6), 0.1, k.rand(0.14, 0.24)), accent)
	# scree
	for i in 7:
		var a2 := k.rand(0, TAU)
		var r2 := k.rand(1.2, 1.85)
		k.blob(_v(cos(a2) * r2, 0.08, sin(a2) * r2), _v(0.2, 0.14, 0.18), base.darkened(0.15), 0.3, 0)
