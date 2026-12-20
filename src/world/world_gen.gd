extends RefCounted
## Procedural map generator. Everything is produced for one half of the map and
## rotated 180 degrees about the centre, so opposite starts are exactly mirrored.
##
## Layout (before the optional transpose): a river meanders west->east across the
## middle; starts sit in the four corners (0 = NW, 1 = SE, 2 = NE, 3 = SW), fords
## cross the river, dirt roads link starts via the fords, rocky ridges and boulder
## fields form obstacles, forests grow in clumps.

const Grid := preload("res://src/world/world_grid.gd")
const CELL := 2.0
const START_RADIUS := 30.0
const PLATEAU_HEIGHT := 3.6

var n: int
var v: int
var size: float
var map_seed: int
var water_level: float = 0.0
var transposed: bool = false
var attempts_used: int = 0

var heights: PackedFloat32Array
var cell_h: PackedFloat32Array
var slope: PackedFloat32Array
var ground: PackedByteArray
var twalk: PackedByteArray
var forest_mask: PackedByteArray     # cells that belong to a forest clump
var road_dist: PackedByteArray       # cells: grid distance to the nearest road (capped)
var main_mask: PackedByteArray       # cells connected to start 0

var tree_pos: PackedVector2Array
var tree_kind: PackedByteArray       # 0/1 broadleaf variants, 2/3 conifer variants
var tree_scale: PackedFloat32Array
var boulders: PackedVector3Array     # (x, size, z)
var roads: Array[PackedVector2Array] = []
var river_line: PackedVector2Array
var river_flow: PackedVector2Array   # per column (or row when transposed): flow direction
var river_halfwidth: float = 5.0
var fords: PackedVector2Array

var starts: Array[Vector3] = []
var sites: Array = []
var pois: Array = []

var _rng := RandomNumberGenerator.new()
var _nz_roll := FastNoiseLite.new()
var _nz_detail := FastNoiseLite.new()
var _nz_ridge := FastNoiseLite.new()
var _nz_forest := FastNoiseLite.new()
var _nz_misc := FastNoiseLite.new()
var _start2: PackedVector2Array
var _margin: float
var _rz: PackedFloat32Array
var _rinv: PackedFloat32Array
var _rhw: PackedFloat32Array
var _rford: PackedFloat32Array
var _ridge: PackedFloat32Array
var _base: PackedFloat32Array
var _ridge_cos: float
var _ridge_sin: float
var _ridge_th: float
var _road_mask: PackedByteArray
var _blobs: PackedVector2Array


func generate(p_seed: int, p_size: float) -> void:
	map_seed = p_seed
	size = p_size
	n = int(round(size / CELL))
	v = n + 1
	for attempt in 4:
		attempts_used = attempt + 1
		if _build(attempt):
			return
	push_warning("World generation: starts not fully connected after retries")


func _mirror2(p: Vector2) -> Vector2:
	return Vector2(size - p.x, size - p.y)


func _sm(a: float, b: float, x: float) -> float:
	return smoothstep(a, b, x)


func _setup_noise(nz: FastNoiseLite, s: int, freq: float, octaves: int) -> void:
	nz.seed = s
	nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nz.frequency = freq
	nz.fractal_type = FastNoiseLite.FRACTAL_FBM if octaves > 1 else FastNoiseLite.FRACTAL_NONE
	nz.fractal_octaves = octaves
	nz.fractal_gain = 0.5
	nz.fractal_lacunarity = 2.0


func _build(attempt: int) -> bool:
	_rng.seed = (map_seed * 7919 + attempt * 104729 + 17) & 0x7fffffff
	var s := _rng.randi() & 0xffffff
	_setup_noise(_nz_roll, s + 1, 1.0 / 120.0, 3)
	_setup_noise(_nz_detail, s + 2, 1.0 / 26.0, 2)
	_setup_noise(_nz_ridge, s + 3, 1.0 / 60.0, 2)
	_setup_noise(_nz_forest, s + 4, 1.0 / 62.0, 2)
	_setup_noise(_nz_misc, s + 5, 1.0 / 18.0, 1)
	transposed = _rng.randf() < 0.5
	_margin = 40.0 + (size - 192.0) / 128.0 * 12.0
	var m := _margin
	_start2 = PackedVector2Array([Vector2(m, m), Vector2(size - m, size - m), Vector2(size - m, m), Vector2(m, size - m)])
	var ang := _rng.randf_range(0.0, PI)
	_ridge_cos = cos(ang)
	_ridge_sin = sin(ang)
	_ridge_th = 0.69 + 0.07 * attempt if attempt < 3 else 9.0
	boulders = PackedVector3Array()
	sites = []
	pois = []

	_build_river()
	_build_base_heights()
	_build_roads()
	_finalize_heights()
	_classify_cells()
	if attempt < 3:
		_place_boulders()
	_flood_main()
	# Every start and ford must be in the main component.
	for p in _start2:
		if main_mask[_cell_of(p)] == 0:
			return false
	_place_sites()
	_grow_forests()
	_collect_pois()
	_build_river_line()
	if transposed:
		_transpose()
	_finish_positions()
	return true


func _cell_of(p: Vector2) -> int:
	return clampi(int(p.x / CELL), 0, n - 1) + clampi(int(p.y / CELL), 0, n - 1) * n


# ------------------------------------------------------------------ river --

func _build_river() -> void:
	var band := minf(0.16 * size, size * 0.5 - _margin - START_RADIUS - 16.0)
	var tilt := _rng.randf_range(0.28, 0.5) * (1.0 if _rng.randf() < 0.5 else -1.0)
	var a1 := _rng.randf_range(0.28, 0.4) * (1.0 if _rng.randf() < 0.5 else -1.0)
	var k1 := _rng.randf_range(0.8, 1.35)
	var a2 := _rng.randf_range(0.07, 0.12)
	var k2 := _rng.randf_range(2.2, 3.2)
	var wk := _rng.randf_range(2.0, 4.0)
	var three := size >= 300.0 or _rng.randf() < 0.65
	var pair_t := _rng.randf_range(0.23, 0.33)
	fords = PackedVector2Array()
	var ford_u := PackedFloat32Array()
	if three:
		ford_u.append(size * 0.5)
	ford_u.append(size * (0.5 - pair_t))
	ford_u.append(size * (0.5 + pair_t))
	_rz = PackedFloat32Array()
	_rz.resize(v)
	_rinv = PackedFloat32Array()
	_rinv.resize(v)
	_rhw = PackedFloat32Array()
	_rhw.resize(v)
	_rford = PackedFloat32Array()
	_rford.resize(v)
	for vx in v:
		var u := vx * CELL
		var t := (u - size * 0.5) / size
		var z := size * 0.5 + band * (tilt * 2.0 * t + a1 * sin(TAU * k1 * t) + a2 * sin(TAU * k2 * t))
		var dz := band / size * (tilt * 2.0 + a1 * TAU * k1 * cos(TAU * k1 * t) + a2 * TAU * k2 * cos(TAU * k2 * t))
		var fw := 0.0
		for fu in ford_u:
			fw = maxf(fw, _sm(10.0, 4.5, absf(u - fu)))
		_rz[vx] = z
		_rinv[vx] = 1.0 / sqrt(1.0 + dz * dz)
		_rhw[vx] = 4.8 + 0.8 * cos(TAU * wk * t) + 2.2 * fw
		_rford[vx] = fw
	for fu in ford_u:
		var vx := clampi(int(round(fu / CELL)), 0, n)
		fords.append(Vector2(fu, _rz[vx]))
	river_halfwidth = 4.8


func _river_z(u: float) -> float:
	var f := clampf(u / CELL, 0.0, float(n))
	var i := mini(int(f), n - 1)
	return lerpf(_rz[i], _rz[i + 1], f - i)


# ---------------------------------------------------------------- heights --

func _ridge_raw(u: float, w: float) -> float:
	var x := (u * _ridge_cos + w * _ridge_sin) * 0.42
	var y := (-u * _ridge_sin + w * _ridge_cos) * 1.25
	return 0.5 + 0.5 * _nz_ridge.get_noise_2d(x, y)


func _build_base_heights() -> void:
	var total := v * v
	_base = PackedFloat32Array()
	_base.resize(total)
	_ridge = PackedFloat32Array()
	_ridge.resize(total)
	var half := size * 0.5
	var blend := 20.0
	var r_in := START_RADIUS
	@warning_ignore("integer_division")
	var count := (total + 1) / 2
	for i in count:
		@warning_ignore("integer_division")
		var vy := i / v
		var vx := i - vy * v
		var u := vx * CELL
		var w := vy * CELL
		var roll := _nz_roll.get_noise_2d(u, w)
		var det := _nz_detail.get_noise_2d(u, w)
		var rdg := _ridge_raw(u, w)
		var sw := _sm(-blend, blend, half - w)
		if sw < 0.999:
			var mu := size - u
			var mw := size - w
			roll = lerpf(_nz_roll.get_noise_2d(mu, mw), roll, sw)
			det = lerpf(_nz_detail.get_noise_2d(mu, mw), det, sw)
			rdg = lerpf(_ridge_raw(mu, mw), rdg, sw)
		var h := maxf(1.3, 4.3 + 3.6 * roll + 0.55 * det)
		var ridge := _sm(_ridge_th, _ridge_th + 0.085, rdg) * (5.5 + 2.0 * det)
		# start plateaus
		for sp in _start2:
			var d := Vector2(u, w).distance_to(sp)
			if d < r_in + 26.0:
				h = lerpf(h, PLATEAU_HEIGHT, _sm(r_in + 14.0, r_in - 3.0, d))
				ridge *= _sm(r_in + 10.0, r_in + 26.0, d)
		# river valley and channel
		var dr := absf(w - _rz[vx]) * _rinv[vx]
		var hw := _rhw[vx]
		if dr < hw + 30.0:
			var k := _sm(hw + 24.0, hw + 2.0, dr)
			h = lerpf(h, water_level + 0.75, k)
			h -= lerpf(1.95, 1.05, _rford[vx]) * _sm(hw, hw - 4.0, dr)
			ridge *= _sm(hw + 14.0, hw + 30.0, dr)
		# keep ridges off the map rim so the border stays passable
		var edge := minf(minf(u, w), minf(size - u, size - w))
		ridge *= _sm(4.0, 14.0, edge)
		_base[i] = h
		_ridge[i] = ridge
		_base[total - 1 - i] = h
		_ridge[total - 1 - i] = ridge


func _build_roads() -> void:
	var total := n * n
	_road_mask = PackedByteArray()
	_road_mask.resize(total)
	roads.clear()
	var a := AStarGrid2D.new()
	a.region = Rect2i(0, 0, n, n)
	a.cell_size = Vector2.ONE
	a.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	a.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	a.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	a.update()
	for cy in n:
		for cx in n:
			var i := cx + cy * v
			var h0 := _base[i]
			var h1 := _base[i + 1]
			var h2 := _base[i + v]
			var h3 := _base[i + v + 1]
			var ch := (h0 + h1 + h2 + h3) * 0.25
			var p := Vector2i(cx, cy)
			if ch < water_level - 0.45:
				a.set_point_solid(p, true)
				continue
			var gx := ((h1 + h3) - (h0 + h2)) / (2.0 * CELL)
			var gz := ((h2 + h3) - (h0 + h1)) / (2.0 * CELL)
			var rd := (_ridge[i] + _ridge[i + 1] + _ridge[i + v] + _ridge[i + v + 1]) * 0.25
			var w := 2.0 + sqrt(gx * gx + gz * gz) * 10.0 + rd * 5.0
			if ch < water_level:
				w += 3.0
			elif ch < water_level + 1.6:
				w += 5.0    # keep roads off the muddy banks except where they must cross
			var edge := mini(mini(cx, cy), mini(n - 1 - cx, n - 1 - cy))
			if edge < 4:
				w += 4.0
			# gentle wobble so roads are not ruler straight
			w += 2.6 * (0.5 + 0.5 * _nz_misc.get_noise_2d(cx * CELL * 0.22, cy * CELL * 0.22))
			a.set_point_weight_scale(p, w)
	var s0 := _start2[0]
	var s2 := _start2[2]
	# nearest fords first so later roads reuse them
	var order: Array = []
	for f in fords:
		order.append(f)
	order.sort_custom(func(p, q): return p.distance_squared_to(s0) < q.distance_squared_to(s0))
	for f in order:
		_lay_road(a, s0, f)
	# start 2 (north-east) joins the ford nearest to it, and the north bank road links 0 and 2
	var best: Vector2 = fords[0]
	for f in fords:
		if f.distance_squared_to(s2) < best.distance_squared_to(s2):
			best = f
	_lay_road(a, s2, best)
	_lay_road(a, s0, s2)
	# distance to road (cells), capped at 8
	road_dist = PackedByteArray()
	road_dist.resize(total)
	road_dist.fill(8)
	var queue := PackedInt32Array()
	for i in total:
		if _road_mask[i] != 0:
			road_dist[i] = 0
			queue.append(i)
	var head := 0
	while head < queue.size():
		var i := queue[head]
		head += 1
		var d := road_dist[i] + 1
		if d >= 8:
			continue
		var x := i % n
		if x > 0 and road_dist[i - 1] > d:
			road_dist[i - 1] = d
			queue.append(i - 1)
		if x < n - 1 and road_dist[i + 1] > d:
			road_dist[i + 1] = d
			queue.append(i + 1)
		if i >= n and road_dist[i - n] > d:
			road_dist[i - n] = d
			queue.append(i - n)
		if i + n < total and road_dist[i + n] > d:
			road_dist[i + n] = d
			queue.append(i + n)


func _lay_road(a: AStarGrid2D, from: Vector2, to: Vector2) -> void:
	var fc := Vector2i(clampi(int(from.x / CELL), 0, n - 1), clampi(int(from.y / CELL), 0, n - 1))
	var tc := Vector2i(clampi(int(to.x / CELL), 0, n - 1), clampi(int(to.y / CELL), 0, n - 1))
	var ids: Array[Vector2i] = a.get_id_path(fc, tc, true)
	if ids.size() < 2:
		return
	var line := PackedVector2Array()
	var total := n * n
	for id in ids:
		var idx := id.x + id.y * n
		_road_mask[idx] = 1
		_road_mask[total - 1 - idx] = 1
		a.set_point_weight_scale(id, 1.0)
		a.set_point_weight_scale(Vector2i(n - 1 - id.x, n - 1 - id.y), 1.0)
		line.append(Vector2((id.x + 0.5) * CELL, (id.y + 0.5) * CELL))
	line = _chaikin(_chaikin(line))
	roads.append(line)
	var mirrored := PackedVector2Array()
	for p in line:
		mirrored.append(_mirror2(p))
	roads.append(mirrored)


func _chaikin(line: PackedVector2Array) -> PackedVector2Array:
	if line.size() < 3:
		return line
	var out := PackedVector2Array()
	out.append(line[0])
	for i in line.size() - 1:
		var p := line[i]
		var q := line[i + 1]
		out.append(p.lerp(q, 0.25))
		out.append(p.lerp(q, 0.75))
	out.append(line[line.size() - 1])
	return out


func _finalize_heights() -> void:
	var total := v * v
	heights = PackedFloat32Array()
	heights.resize(total)
	for i in total:
		var r := _ridge[i]
		if r > 0.01:
			@warning_ignore("integer_division")
			var vy := i / v
			var vx := i - vy * v
			var cx0 := maxi(vx - 1, 0)
			var cx1 := mini(vx, n - 1)
			var cy0 := maxi(vy - 1, 0)
			var cy1 := mini(vy, n - 1)
			var rd := mini(mini(road_dist[cx0 + cy0 * n], road_dist[cx1 + cy0 * n]), mini(road_dist[cx0 + cy1 * n], road_dist[cx1 + cy1 * n]))
			r *= _sm(1.5, 5.5, float(rd))
			_ridge[i] = r
		heights[i] = _base[i] + r


func _classify_cells() -> void:
	var total := n * n
	cell_h = PackedFloat32Array()
	cell_h.resize(total)
	slope = PackedFloat32Array()
	slope.resize(total)
	ground = PackedByteArray()
	ground.resize(total)
	twalk = PackedByteArray()
	twalk.resize(total)
	for cy in n:
		for cx in n:
			var i := cx + cy * v
			var h0 := heights[i]
			var h1 := heights[i + 1]
			var h2 := heights[i + v]
			var h3 := heights[i + v + 1]
			var ch := (h0 + h1 + h2 + h3) * 0.25
			var gx := ((h1 + h3) - (h0 + h2)) / (2.0 * CELL)
			var gz := ((h2 + h3) - (h0 + h1)) / (2.0 * CELL)
			var sl := sqrt(gx * gx + gz * gz)
			var idx := cx + cy * n
			cell_h[idx] = ch
			slope[idx] = sl
			var rd := (_ridge[i] + _ridge[i + 1] + _ridge[i + v] + _ridge[i + v + 1]) * 0.25
			var g := Grid.T_GRASS
			var walk := 1
			if ch < water_level - 0.45:
				g = Grid.T_WATER
				walk = 0
			elif ch < water_level - 0.03:
				if sl > Grid.WALK_SLOPE:
					g = Grid.T_WATER
					walk = 0
				else:
					g = Grid.T_FORD
			elif sl > Grid.WALK_SLOPE or rd > 1.8:
				g = Grid.T_ROCK
				walk = 0
			elif _road_mask[idx] != 0:
				g = Grid.T_ROAD
			elif ch < water_level + 0.8 and _nz_misc.get_noise_2d(cx * CELL * 0.5, cy * CELL * 0.5) + _nz_misc.get_noise_2d((n - 1 - cx) * CELL * 0.5, (n - 1 - cy) * CELL * 0.5) > 0.12:
				g = Grid.T_MUD
			ground[idx] = g
			twalk[idx] = walk


func _place_boulders() -> void:
	boulders = PackedVector3Array()
	var total := n * n
	var tries := int(size * size / 1500.0)
	for t in tries:
		var cx := _rng.randi_range(3, n - 4)
		var cy := _rng.randi_range(3, n / 2 - 2)
		var count := _rng.randi_range(1, 3)
		var p := Vector2((cx + 0.5) * CELL, (cy + 0.5) * CELL)
		var ok := true
		for sp in _start2:
			if p.distance_to(sp) < START_RADIUS + 8.0:
				ok = false
		if not ok or absf(p.y - _river_z(p.x)) < 16.0:
			continue
		var cells: Array[int] = [cx + cy * n]
		if count >= 2:
			cells.append(cx + 1 + cy * n)
		if count >= 3:
			cells.append(cx + (cy + 1) * n)
		for idx in cells:
			if ground[idx] != Grid.T_GRASS or road_dist[idx] < 3 or slope[idx] > 0.35:
				ok = false
		if not ok:
			continue
		for idx in cells:
			for j in [idx, total - 1 - idx]:
				ground[j] = Grid.T_ROCK
				twalk[j] = 0
				@warning_ignore("integer_division")
				var by: int = j / n
				var bx: int = j - by * n
				boulders.append(Vector3((bx + 0.5) * CELL, 1.0, (by + 0.5) * CELL))
	# sizes are assigned in mirrored pairs so both halves look alike
	for i in range(0, boulders.size(), 2):
		var sz := _rng.randf_range(1.5, 2.3)
		boulders[i].y = sz
		boulders[i + 1].y = sz


func _flood_main() -> void:
	var total := n * n
	main_mask = PackedByteArray()
	main_mask.resize(total)
	var start := _cell_of(_start2[0])
	if twalk[start] == 0:
		return
	var stack := PackedInt32Array()
	stack.resize(total)
	stack[0] = start
	main_mask[start] = 1
	var sp := 1
	while sp > 0:
		sp -= 1
		var i := stack[sp]
		var x := i % n
		var j: int
		if x > 0:
			j = i - 1
			if main_mask[j] == 0 and twalk[j] != 0:
				main_mask[j] = 1
				stack[sp] = j
				sp += 1
		if x < n - 1:
			j = i + 1
			if main_mask[j] == 0 and twalk[j] != 0:
				main_mask[j] = 1
				stack[sp] = j
				sp += 1
		j = i - n
		if j >= 0 and main_mask[j] == 0 and twalk[j] != 0:
			main_mask[j] = 1
			stack[sp] = j
			sp += 1
		j = i + n
		if j < total and main_mask[j] == 0 and twalk[j] != 0:
			main_mask[j] = 1
			stack[sp] = j
			sp += 1


# ------------------------------------------------------------ resources --

func _site_ok(p: Vector2, owner_start: int, taken: Array) -> bool:
	if p.x < 8.0 or p.y < 8.0 or p.x > size - 8.0 or p.y > size - 8.0:
		return false
	var cx := int(p.x / CELL)
	var cy := int(p.y / CELL)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var idx := (cx + dx) + (cy + dy) * n
			if ground[idx] != Grid.T_GRASS or main_mask[idx] == 0 or slope[idx] > 0.3 or road_dist[idx] < 2:
				return false
	if absf(p.y - _river_z(p.x)) < 14.0:
		return false
	for q in taken:
		if p.distance_to(q) < 11.0 or p.distance_to(_mirror2(q)) < 11.0:
			return false
	if owner_start >= 0:
		var d_own := p.distance_to(_start2[owner_start])
		for i in 4:
			if i != owner_start and p.distance_to(_start2[i]) < d_own + 10.0:
				return false
	elif owner_start == -1:
		for sp in _start2:
			if p.distance_to(sp) < START_RADIUS + 28.0:
				return false
		if p.distance_to(Vector2(size * 0.5, size * 0.5)) < 5.0:
			return false
	return true


func _find_site(center: Vector2, d_min: float, d_max: float, owner_start: int, taken: Array) -> Vector2:
	var base := _rng.randf() * TAU
	for k in 60:
		var ang := base + k * 2.399963
		var d := lerpf(d_min, d_max, fmod(k * 0.618034, 1.0)) + (k / 20) * 5.0
		var p := center + Vector2(cos(ang), sin(ang)) * d
		p = Vector2((floor(p.x / CELL) + 0.5) * CELL, (floor(p.y / CELL) + 0.5) * CELL)
		if _site_ok(p, owner_start, taken):
			return p
	# fallback: nearest valid cell on a widening spiral
	for k in 400:
		var ang := k * 2.399963
		var d := d_min + sqrt(float(k)) * 2.2
		var p := center + Vector2(cos(ang), sin(ang)) * d
		p = Vector2((floor(p.x / CELL) + 0.5) * CELL, (floor(p.y / CELL) + 0.5) * CELL)
		if _site_ok(p, -2, taken):
			return p
	return Vector2(-1, -1)


func _add_site(kind: StringName, p: Vector2, mult: float, taken: Array, tag: StringName, owner_start: int) -> void:
	if p.x < 0.0:
		return
	taken.append(p)
	var amount: float = float(Defs.resource_nodes.get(kind, {}).get("amount", 1000.0)) * mult
	var mirror_owner := owner_start
	if owner_start >= 0:
		mirror_owner = [1, 0, 3, 2][owner_start]
	sites.append({kind = kind, pos = Vector3(p.x, 0.0, p.y), amount = amount, zone = tag, start = owner_start})
	var q := _mirror2(p)
	sites.append({kind = kind, pos = Vector3(q.x, 0.0, q.y), amount = amount, zone = tag, start = mirror_owner})


func _place_sites() -> void:
	sites = []
	var taken: Array = []
	var plan := [[&"berries", 17.0, 24.0], [&"berries", 17.0, 24.0], [&"stone", 31.0, 38.0], [&"stone", 31.0, 38.0],
		[&"iron", 38.0, 45.0], [&"gold", 42.0, 50.0]]
	for si in [0, 2]:
		for e in plan:
			_add_site(e[0], _find_site(_start2[si], e[1], e[2], si, taken), 1.0, taken, &"start", si)
	# contested deposits toward the centre (each is mirrored, so two of every kind)
	var mid := Vector2(size * 0.5, size * 0.5)
	var north := Vector2(size * 0.5, _river_z(size * 0.5) - 24.0)
	_add_site(&"gold", _find_site(north, 0.0, 12.0, -1, taken), 1.5, taken, &"contested", -1)
	var west: Vector2 = fords[fords.size() - 2] + Vector2(0, -26.0)
	var east: Vector2 = fords[fords.size() - 1] + Vector2(0, -26.0)
	_add_site(&"iron", _find_site(west, 0.0, 14.0, -1, taken), 1.5, taken, &"contested", -1)
	_add_site(&"stone", _find_site(east, 0.0, 14.0, -1, taken), 1.5, taken, &"contested", -1)
	_add_site(&"berries", _find_site(mid.lerp(north, 2.0), 0.0, 16.0, -1, taken), 1.5, taken, &"contested", -1)


# ---------------------------------------------------------------- forests --

func _grow_forests() -> void:
	var total := n * n
	forest_mask = PackedByteArray()
	forest_mask.resize(total)
	tree_pos = PackedVector2Array()
	tree_kind = PackedByteArray()
	tree_scale = PackedFloat32Array()
	# guaranteed woods beside every start: two clumps on the far side from the map centre
	_blobs = PackedVector2Array()
	var centre := Vector2(size * 0.5, size * 0.5)
	var spread := _rng.randf_range(0.75, 1.15)
	for si in 4:
		var sp := _start2[si]
		var away := (sp - centre).normalized()
		var sgn := 1.0 if si < 2 else -1.0
		_blobs.append(sp + away.rotated(spread * sgn) * (START_RADIUS + 15.0))
		_blobs.append(sp + away.rotated(-spread * 1.35 * sgn) * (START_RADIUS + 17.0))
	var site_pts := PackedVector2Array()
	for s in sites:
		site_pts.append(Vector2(s.pos.x, s.pos.z))
	var half := size * 0.5
	@warning_ignore("integer_division")
	var count := total / 2
	for idx in count:
		if ground[idx] != Grid.T_GRASS or main_mask[idx] == 0:
			continue
		@warning_ignore("integer_division")
		var cy := idx / n
		var cx := idx - cy * n
		var u := (cx + 0.5) * CELL
		var w := (cy + 0.5) * CELL
		if road_dist[idx] < 2 or slope[idx] > 0.55:
			continue
		var p := Vector2(u, w)
		var near_start := false
		for sp in _start2:
			if p.distance_squared_to(sp) < (START_RADIUS + 4.0) * (START_RADIUS + 4.0):
				near_start = true
		if near_start:
			continue
		var near_site := false
		for q in site_pts:
			if p.distance_squared_to(q) < 36.0:
				near_site = true
				break
		if near_site:
			continue
		var f := _nz_forest.get_noise_2d(u, w)
		var sw := _sm(-20.0, 20.0, half - w)
		if sw < 0.999:
			f = lerpf(_nz_forest.get_noise_2d(size - u, size - w), f, sw)
		for b in _blobs:
			var bd := p.distance_to(b)
			if bd < 17.0:
				f += 0.75 * (1.0 - bd / 17.0)
		var in_forest := f > 0.2
		var chance := 0.84 if in_forest else 0.007
		if in_forest:
			forest_mask[idx] = 1
			forest_mask[total - 1 - idx] = 1
		if _rng.randf() > chance:
			continue
		var tp := p + Vector2(_rng.randf_range(-0.75, 0.75), _rng.randf_range(-0.75, 0.75))
		var conifer := _nz_roll.get_noise_2d(u * 1.7 + 500.0, w * 1.7 - 300.0) + (cell_h[idx] - 5.0) * 0.07 > 0.12
		if _rng.randf() < 0.12:
			conifer = not conifer
		var kind := (2 if conifer else 0) + (_rng.randi() & 1)
		var sc := _rng.randf_range(0.8, 1.35)
		tree_pos.append(tp)
		tree_kind.append(kind)
		tree_scale.append(sc)
		tree_pos.append(_mirror2(tp))
		tree_kind.append(kind)
		tree_scale.append(sc)


# ------------------------------------------------------------------- POIs --

func _collect_pois() -> void:
	pois = []
	for f in fords:
		pois.append({kind = &"ford", pos = Vector3(f.x, 0.0, f.y)})
	pois.append({kind = &"centre", pos = Vector3(size * 0.5, 0.0, size * 0.5)})
	# hills: highest walkable knolls away from the starts (primary half, mirrored)
	var cand: Array = []
	@warning_ignore("integer_division")
	var half_rows := n / 2
	for cy in range(4, half_rows, 4):
		for cx in range(4, n - 4, 4):
			var idx := cx + cy * n
			if main_mask[idx] == 0 or ground[idx] == Grid.T_FORD:
				continue
			var p := Vector2((cx + 0.5) * CELL, (cy + 0.5) * CELL)
			var ok := true
			for sp in _start2:
				if p.distance_to(sp) < START_RADIUS + 16.0:
					ok = false
			if ok:
				cand.append([cell_h[idx], p])
	cand.sort_custom(func(a, b): return a[0] > b[0])
	var hills: Array = []
	for c in cand:
		if hills.size() >= 3 or c[0] < PLATEAU_HEIGHT + 1.0:
			break
		var ok := true
		for h in hills:
			if c[1].distance_to(h) < 44.0 or c[1].distance_to(_mirror2(h)) < 44.0:
				ok = false
		if ok:
			hills.append(c[1])
	for h in hills:
		pois.append({kind = &"hill", pos = Vector3(h.x, 0.0, h.y)})
		var mh := _mirror2(h)
		pois.append({kind = &"hill", pos = Vector3(mh.x, 0.0, mh.y)})
	# chokepoints: where a road squeezes between unwalkable ground (ridge passes)
	var chokes: Array = []
	for line in roads:
		var run_start := -1
		for i in line.size():
			var p: Vector2 = line[i]
			var narrow := _is_narrow(p) and p.y < size * 0.5
			if narrow and run_start < 0:
				run_start = i
			elif not narrow and run_start >= 0:
				@warning_ignore("integer_division")
				var mid: Vector2 = line[(run_start + i) / 2]
				run_start = -1
				var ok := true
				for c in chokes:
					if mid.distance_to(c) < 24.0:
						ok = false
				for f in fords:
					if mid.distance_to(f) < 14.0:
						ok = false
				if ok:
					chokes.append(mid)
	for c in chokes:
		pois.append({kind = &"chokepoint", pos = Vector3(c.x, 0.0, c.y)})
		var mc := _mirror2(c)
		pois.append({kind = &"chokepoint", pos = Vector3(mc.x, 0.0, mc.y)})
	# forests: densest 24 m blocks
	var block := 12
	var fc: Array = []
	for by in range(0, half_rows, block):
		for bx in range(0, n, block):
			var cnt := 0
			for cy in range(by, mini(by + block, n)):
				for cx in range(bx, mini(bx + block, n)):
					cnt += forest_mask[cx + cy * n]
			if cnt > block * block / 3:
				fc.append([cnt, Vector2((bx + block * 0.5) * CELL, (by + block * 0.5) * CELL)])
	fc.sort_custom(func(a, b): return a[0] > b[0])
	var woods: Array = []
	for c in fc:
		if woods.size() >= 4:
			break
		var ok := true
		for wd in woods:
			if c[1].distance_to(wd) < 40.0:
				ok = false
		if ok:
			woods.append(c[1])
	for wd in woods:
		pois.append({kind = &"forest", pos = Vector3(wd.x, 0.0, wd.y)})
		var mw := _mirror2(wd)
		pois.append({kind = &"forest", pos = Vector3(mw.x, 0.0, mw.y)})


func _is_narrow(p: Vector2) -> bool:
	var cx := int(p.x / CELL)
	var cy := int(p.y / CELL)
	var blocked_dirs := 0
	for d in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(1, -1)]:
		var a_hit := false
		var b_hit := false
		for k in range(1, 6):
			var ax: int = cx + d.x * k
			var ay: int = cy + d.y * k
			var bx: int = cx - d.x * k
			var by: int = cy - d.y * k
			if ax >= 0 and ay >= 0 and ax < n and ay < n and ground[ax + ay * n] == Grid.T_ROCK:
				a_hit = true
			if bx >= 0 and by >= 0 and bx < n and by < n and ground[bx + by * n] == Grid.T_ROCK:
				b_hit = true
		if a_hit and b_hit:
			blocked_dirs += 1
	return blocked_dirs > 0


func _build_river_line() -> void:
	river_line = PackedVector2Array()
	river_flow = PackedVector2Array()
	for vx in v:
		river_line.append(Vector2(vx * CELL, _rz[vx]))
	for cx in n:
		river_flow.append(Vector2(CELL, _rz[cx + 1] - _rz[cx]).normalized())


# --------------------------------------------------------------- finalise --

func _transpose_f(src: PackedFloat32Array, dim: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(src.size())
	for y in dim:
		for x in dim:
			out[x + y * dim] = src[y + x * dim]
	return out


func _transpose_b(src: PackedByteArray, dim: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(src.size())
	for y in dim:
		for x in dim:
			out[x + y * dim] = src[y + x * dim]
	return out


func _transpose() -> void:
	heights = _transpose_f(heights, v)
	_ridge = _transpose_f(_ridge, v)
	cell_h = _transpose_f(cell_h, n)
	slope = _transpose_f(slope, n)
	ground = _transpose_b(ground, n)
	twalk = _transpose_b(twalk, n)
	forest_mask = _transpose_b(forest_mask, n)
	road_dist = _transpose_b(road_dist, n)
	main_mask = _transpose_b(main_mask, n)
	for i in tree_pos.size():
		tree_pos[i] = Vector2(tree_pos[i].y, tree_pos[i].x)
	for i in boulders.size():
		boulders[i] = Vector3(boulders[i].z, boulders[i].y, boulders[i].x)
	for r in roads.size():
		var line := PackedVector2Array()
		for p in roads[r]:
			line.append(Vector2(p.y, p.x))
		roads[r] = line
	for i in river_line.size():
		river_line[i] = Vector2(river_line[i].y, river_line[i].x)
	for i in river_flow.size():
		river_flow[i] = Vector2(river_flow[i].y, river_flow[i].x)
	for i in fords.size():
		fords[i] = Vector2(fords[i].y, fords[i].x)
	for i in _start2.size():
		_start2[i] = Vector2(_start2[i].y, _start2[i].x)
	for s in sites:
		s.pos = Vector3(s.pos.z, 0.0, s.pos.x)
	for p in pois:
		p.pos = Vector3(p.pos.z, 0.0, p.pos.x)


func height_at(x: float, z: float) -> float:
	var fx := clampf(x / CELL, 0.0, float(n))
	var fz := clampf(z / CELL, 0.0, float(n))
	var ix := mini(int(fx), n - 1)
	var iz := mini(int(fz), n - 1)
	var tx := fx - ix
	var tz := fz - iz
	var i := ix + iz * v
	return lerpf(lerpf(heights[i], heights[i + 1], tx), lerpf(heights[i + v], heights[i + v + 1], tx), tz)


func _finish_positions() -> void:
	starts.clear()
	for p in _start2:
		starts.append(Vector3(p.x, height_at(p.x, p.y), p.y))
	for s in sites:
		s.pos.y = height_at(s.pos.x, s.pos.z)
	for p in pois:
		p.pos.y = height_at(p.pos.x, p.pos.z)
