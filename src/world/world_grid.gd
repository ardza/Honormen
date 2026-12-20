extends RefCounted
## Grid data and navigation for World: per-cell terrain, blockers, A* pathfinding
## (AStarGrid2D variants per gate-owning team / unit width), connected components,
## line of sight, cover and heightmap queries. Owned and populated by world.gd.

const CELL := 2.0

const T_GRASS := 0
const T_FOREST := 1
const T_ROAD := 2
const T_FORD := 3
const T_WATER := 4
const T_ROCK := 5
const T_MUD := 6
const TYPE_NAMES: Array[StringName] = [&"grass", &"forest", &"road", &"ford", &"water", &"rock", &"mud"]
## Movement speed multiplier per terrain type.
const SPEED: Array[float] = [1.0, 0.7, 1.2, 0.55, 0.3, 0.5, 0.7]
## Path cost per terrain type (>= 1 so the octile heuristic stays admissible).
const WEIGHT: Array[float] = [1.5, 2.4, 1.0, 3.0, 9.0, 9.0, 2.3]

const B_NONE := 0
const B_BUILDING := 1
const B_WALL := 2
const B_GATE_CLOSED := 3
const B_GATE_OPEN := 4

const WALK_SLOPE := 0.8
const BUILD_SLOPE := 0.3
const EYE_HEIGHT := 1.6
const FOREST_SIGHT := 9.0        # metres of forest a sight line may cross
const SMOOTH_MAX_CELLS := 48.0   # longest string-pull shortcut, in cells
const WIDE_RADIUS := 1.2         # opts.size above this uses the 2x2-clearance grid

var n: int = 0                   # cells per side
var v: int = 0                   # vertices per side (n + 1)
var size: float = 0.0            # metres per side
var water_level: float = 0.0
var min_height: float = 0.0
var max_height: float = 1.0

var heights: PackedFloat32Array      # v * v corner heights
var cell_h: PackedFloat32Array       # n * n centre heights
var slope: PackedFloat32Array        # n * n gradient magnitude
var ground: PackedByteArray          # n * n T_* (never T_FOREST; forest = has trees)
var twalk: PackedByteArray           # n * n terrain walkability (static)
var blocker: PackedByteArray         # n * n B_*
var blocker_team: PackedByteArray    # n * n team + 1
var tree_count: PackedByteArray      # n * n living trees in the cell
var weight: PackedFloat32Array       # n * n path cost multiplier
var pass_n: PackedByteArray          # n * n neutral passability (no closed gates)

var version: int = 0                 # bumps whenever passability changes

var _astars: Dictionary = {}         # key -> AStarGrid2D
var _labels: Dictionary = {}         # team key -> PackedInt32Array
var _label_version: Dictionary = {}  # team key -> version
var _stack: PackedInt32Array
var _gate_count: Dictionary = {}     # team -> closed gate cells
var _path_cache: Dictionary = {}
var _cache_version: int = -1


func init_from(gen) -> void:
	n = gen.n
	v = n + 1
	size = gen.size
	water_level = gen.water_level
	heights = gen.heights
	cell_h = gen.cell_h
	slope = gen.slope
	ground = gen.ground
	twalk = gen.twalk
	var total := n * n
	blocker = PackedByteArray()
	blocker.resize(total)
	blocker_team = PackedByteArray()
	blocker_team.resize(total)
	tree_count = PackedByteArray()
	tree_count.resize(total)
	weight = PackedFloat32Array()
	weight.resize(total)
	pass_n = twalk.duplicate()
	_stack = PackedInt32Array()
	_stack.resize(total)
	min_height = 1e9
	max_height = -1e9
	for h in heights:
		min_height = minf(min_height, h)
		max_height = maxf(max_height, h)
	for i in total:
		weight[i] = _weight_of(i)
	_astars.clear()
	_labels.clear()
	_label_version.clear()
	_gate_count.clear()
	_path_cache.clear()
	version = 1


# ---------------------------------------------------------------- basics --

func in_bounds_xy(cx: int, cy: int) -> bool:
	return cx >= 0 and cy >= 0 and cx < n and cy < n


func cell_index(pos: Vector3) -> int:
	var cx := clampi(int(floor(pos.x / CELL)), 0, n - 1)
	var cy := clampi(int(floor(pos.z / CELL)), 0, n - 1)
	return cx + cy * n


func get_height(x: float, z: float) -> float:
	var fx := clampf(x / CELL, 0.0, float(n))
	var fz := clampf(z / CELL, 0.0, float(n))
	var ix := mini(int(fx), n - 1)
	var iz := mini(int(fz), n - 1)
	var tx := fx - ix
	var tz := fz - iz
	var i := ix + iz * v
	var a := heights[i]
	var b := heights[i + 1]
	var c := heights[i + v]
	var d := heights[i + v + 1]
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), tz)


func cell_center(idx: int) -> Vector3:
	@warning_ignore("integer_division")
	var cy := idx / n
	var cx := idx - cy * n
	return Vector3((cx + 0.5) * CELL, cell_h[idx], (cy + 0.5) * CELL)


func type_at(idx: int) -> int:
	return T_FOREST if tree_count[idx] > 0 else ground[idx]


func _weight_of(idx: int) -> float:
	var w: float = WEIGHT[T_FOREST if tree_count[idx] > 0 else ground[idx]]
	return w + clampf(slope[idx] - 0.25, 0.0, 1.0) * 1.5


func passable(idx: int, team: int) -> bool:
	if twalk[idx] == 0:
		return false
	var b := blocker[idx]
	return b == B_NONE or b == B_GATE_OPEN or (b == B_GATE_CLOSED and team >= 0 and blocker_team[idx] == team + 1)


func is_buildable_idx(idx: int) -> bool:
	if pass_n[idx] == 0 or blocker[idx] != B_NONE or tree_count[idx] > 0:
		return false
	var g := ground[idx]
	return (g == T_GRASS or g == T_ROAD or g == T_MUD) and slope[idx] <= BUILD_SLOPE


## Teams without closed gates share the neutral navigation data.
func _eff_team(team: int) -> int:
	if team >= 0 and team < 7 and _gate_count.get(team, 0) > 0:
		return team
	return -1


# -------------------------------------------------------------- blockers --

func set_blocked(cells: Array, blocked: bool, kind: StringName, team: int) -> void:
	var code := B_NONE
	if blocked:
		match kind:
			&"wall":
				code = B_WALL
			&"gate_closed":
				code = B_GATE_CLOSED
			&"gate_open":
				code = B_GATE_OPEN
			_:
				code = B_BUILDING
	var changed := false
	for c in cells:
		var cx: int = c.x
		var cy: int = c.y
		if cx < 0 or cy < 0 or cx >= n or cy >= n:
			continue
		var idx := cx + cy * n
		var old := blocker[idx]
		var old_team := blocker_team[idx]
		var new_team := clampi(team + 1, 0, 255) if blocked else 0
		if old == code and old_team == new_team:
			continue
		if old == B_GATE_CLOSED and old_team > 0:
			_gate_count[old_team - 1] = _gate_count.get(old_team - 1, 1) - 1
		if code == B_GATE_CLOSED and new_team > 0:
			_gate_count[new_team - 1] = _gate_count.get(new_team - 1, 0) + 1
		blocker[idx] = code
		blocker_team[idx] = new_team
		pass_n[idx] = 1 if (twalk[idx] != 0 and (code == B_NONE or code == B_GATE_OPEN)) else 0
		_refresh_cell(idx, cx, cy)
		changed = true
	if changed:
		version += 1


## Called by the tree system when the living-tree count of a cell changes.
func tree_count_changed(idx: int) -> void:
	var w := _weight_of(idx)
	if is_equal_approx(w, weight[idx]):
		return
	weight[idx] = w
	@warning_ignore("integer_division")
	var cy := idx / n
	_refresh_cell(idx, idx - cy * n, cy)
	_path_cache.clear()


func _refresh_cell(idx: int, cx: int, cy: int) -> void:
	for key in _astars:
		var a: AStarGrid2D = _astars[key]
		var team: int = (key & 7) - 1
		if key & 8:
			for oy in 2:
				for ox in 2:
					var wx := cx - ox
					var wy := cy - oy
					if wx >= 0 and wy >= 0 and wx < n - 1 and wy < n - 1:
						_set_wide_point(a, wx, wy, team)
		else:
			var p := Vector2i(cx, cy)
			var ok := passable(idx, team)
			a.set_point_solid(p, not ok)
			if ok:
				a.set_point_weight_scale(p, weight[idx])


func _set_wide_point(a: AStarGrid2D, wx: int, wy: int, team: int) -> void:
	var i := wx + wy * n
	var p := Vector2i(wx, wy)
	if passable(i, team) and passable(i + 1, team) and passable(i + n, team) and passable(i + n + 1, team):
		a.set_point_solid(p, false)
		a.set_point_weight_scale(p, maxf(maxf(weight[i], weight[i + 1]), maxf(weight[i + n], weight[i + n + 1])))
	else:
		a.set_point_solid(p, true)


func _get_astar(team: int, wide: bool) -> AStarGrid2D:
	var key := (team + 1) | (8 if wide else 0)
	var a: AStarGrid2D = _astars.get(key)
	if a != null:
		return a
	a = AStarGrid2D.new()
	var dim := n - 1 if wide else n
	a.region = Rect2i(0, 0, dim, dim)
	a.cell_size = Vector2.ONE
	a.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	a.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	a.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	a.jumping_enabled = false
	a.update()
	if wide:
		for wy in dim:
			for wx in dim:
				_set_wide_point(a, wx, wy, team)
	else:
		for cy in n:
			var row := cy * n
			for cx in n:
				var idx := row + cx
				if passable(idx, team):
					a.set_point_weight_scale(Vector2i(cx, cy), weight[idx])
				else:
					a.set_point_solid(Vector2i(cx, cy), true)
	_astars[key] = a
	return a


# ------------------------------------------------------------ components --

## 4-connected component labels (0 = impassable) for a team; cached per grid version.
func labels_for(team: int) -> PackedInt32Array:
	team = _eff_team(team)
	if _label_version.get(team, -1) == version:
		return _labels[team]
	var total := n * n
	var lab: PackedInt32Array
	var passv: PackedByteArray
	if team < 0:
		passv = pass_n
	else:
		passv = pass_n.duplicate()
		var want := team + 1
		for i in total:
			if blocker[i] == B_GATE_CLOSED and blocker_team[i] == want and twalk[i] != 0:
				passv[i] = 1
	if _labels.has(team):
		lab = _labels[team]
		lab.fill(0)
	else:
		lab = PackedInt32Array()
		lab.resize(total)
	var stack := _stack
	var next := 1
	var nn := n
	var last := nn - 1
	for s in total:
		if lab[s] != 0 or passv[s] == 0:
			continue
		lab[s] = next
		stack[0] = s
		var sp := 1
		while sp > 0:
			sp -= 1
			var i := stack[sp]
			var x := i % nn
			var j: int
			if x > 0:
				j = i - 1
				if lab[j] == 0 and passv[j] != 0:
					lab[j] = next
					stack[sp] = j
					sp += 1
			if x < last:
				j = i + 1
				if lab[j] == 0 and passv[j] != 0:
					lab[j] = next
					stack[sp] = j
					sp += 1
			j = i - nn
			if j >= 0 and lab[j] == 0 and passv[j] != 0:
				lab[j] = next
				stack[sp] = j
				sp += 1
			j = i + nn
			if j < total and lab[j] == 0 and passv[j] != 0:
				lab[j] = next
				stack[sp] = j
				sp += 1
		next += 1
	_labels[team] = lab
	_label_version[team] = version
	return lab


## Nearest passable cell index to (cx, cy) within max_r cells, or -1.
func nearest_passable(cx: int, cy: int, team: int, max_r: int, prefer: Vector2 = Vector2(-1, -1)) -> int:
	cx = clampi(cx, 0, n - 1)
	cy = clampi(cy, 0, n - 1)
	var idx := cx + cy * n
	if passable(idx, team):
		return idx
	var best := -1
	var best_d := 1e18
	var use_pref := prefer.x >= 0.0
	for r in range(1, max_r + 1):
		for dy in range(-r, r + 1):
			var y := cy + dy
			if y < 0 or y >= n:
				continue
			var edge := absi(dy) == r
			var dx := -r
			while dx <= r:
				var x := cx + dx
				if x >= 0 and x < n:
					var i := x + y * n
					if passable(i, team):
						var d := float(dx * dx + dy * dy)
						if use_pref:
							d += 0.05 * Vector2(x + 0.5, y + 0.5).distance_to(prefer)
						if d < best_d:
							best_d = d
							best = i
				dx += 1 if edge else 2 * r
		if best >= 0 and best_d <= float(r * r):
			break
	return best


func is_reachable(from: Vector3, to: Vector3, team: int) -> bool:
	team = _eff_team(team)
	var fi := nearest_passable(int(floor(from.x / CELL)), int(floor(from.z / CELL)), team, 3)
	if fi < 0:
		return false
	var ti := nearest_passable(int(floor(to.x / CELL)), int(floor(to.z / CELL)), team, 4, Vector2(from.x, from.z) / CELL)
	if ti < 0:
		return false
	var lab := labels_for(team)
	if lab[fi] == lab[ti]:
		return true
	# The nearest free cell may sit on the far side of a structure; try the ring around the target.
	var tcx := clampi(int(floor(to.x / CELL)), 0, n - 1)
	var tcy := clampi(int(floor(to.z / CELL)), 0, n - 1)
	if passable(tcx + tcy * n, team):
		return false
	var want := lab[fi]
	for dy in range(-4, 5):
		for dx in range(-4, 5):
			var x := tcx + dx
			var y := tcy + dy
			if x >= 0 and y >= 0 and x < n and y < n and lab[x + y * n] == want:
				return true
	return false


# ------------------------------------------------------------ pathfinding --

func find_path(from: Vector3, to: Vector3, opts: Dictionary) -> PackedVector3Array:
	var team: int = _eff_team(int(opts.get("team", -1)))
	var allow_partial: bool = bool(opts.get("allow_partial", true))
	var wide: bool = float(opts.get("size", 0.0)) > WIDE_RADIUS
	var out := PackedVector3Array()
	if n <= 0:
		return out
	var fcx := clampi(int(floor(from.x / CELL)), 0, n - 1)
	var fcy := clampi(int(floor(from.z / CELL)), 0, n - 1)
	var tcx := clampi(int(floor(to.x / CELL)), 0, n - 1)
	var tcy := clampi(int(floor(to.z / CELL)), 0, n - 1)
	var fi := nearest_passable(fcx, fcy, team, 6)
	if fi < 0:
		return out
	var ti := tcx + tcy * n
	var exact := to.x >= 0.0 and to.z >= 0.0 and to.x <= size and to.z <= size
	if not passable(ti, team):
		exact = false
		var alt := nearest_passable(tcx, tcy, team, 8, Vector2(from.x, from.z) / CELL)
		if alt >= 0:
			ti = alt
		elif not allow_partial:
			return out
	var lab := labels_for(team)
	var connected := lab[fi] != 0 and lab[fi] == lab[ti]
	if not connected:
		# Prefer a free cell next to the target that is on our side of the obstacle.
		var want := lab[fi]
		var best := -1
		var best_d := 1e18
		for dy in range(-3, 4):
			for dx in range(-3, 4):
				var x := tcx + dx
				var y := tcy + dy
				if x >= 0 and y >= 0 and x < n and y < n and lab[x + y * n] == want:
					var d := float(dx * dx + dy * dy)
					if d < best_d:
						best_d = d
						best = x + y * n
		if best >= 0 and not passable(tcx + tcy * n, team):
			ti = best
			connected = true
			exact = false
		elif not allow_partial:
			return out
	if _cache_version != version:
		_path_cache.clear()
		_cache_version = version
	var key := fi + (ti << 20) + ((team + 1) << 40) + ((1 << 44) if wide else 0) + ((1 << 45) if allow_partial else 0)
	var cached = _path_cache.get(key)
	if cached != null:
		out = (cached[0] as PackedVector3Array).duplicate()
		if exact and cached[1] and out.size() > 0:
			out[out.size() - 1] = Vector3(to.x, get_height(to.x, to.z), to.z)
		return out
	var reached := false
	if fi == ti and not wide:
		reached = true
		out.append(cell_center(ti))
	else:
		var a := _get_astar(team, wide)
		@warning_ignore("integer_division")
		var fc := Vector2i(fi % n, fi / n)
		@warning_ignore("integer_division")
		var tc := Vector2i(ti % n, ti / n)
		if wide:
			fc = _wide_cell(a, fc)
			tc = _wide_cell(a, tc)
			if fc.x < 0:
				return out
			if tc.x < 0:
				if not allow_partial:
					return out
				tc = Vector2i(clampi(ti % n, 0, n - 2), clampi(ti / n, 0, n - 2))
		var ids: Array[Vector2i] = a.get_id_path(fc, tc, true)
		if ids.is_empty():
			if fc == tc:
				ids = [fc]
			else:
				return out
		reached = ids[ids.size() - 1] == tc
		if not reached and not allow_partial:
			return out
		var pts := _smooth(a, ids, wide)
		var off := 1.0 if wide else 0.5
		for i in range(1, pts.size()):
			var x := (pts[i].x + off) * CELL
			var z := (pts[i].y + off) * CELL
			out.append(Vector3(x, get_height(x, z), z))
		if out.is_empty():
			var x0 := (pts[0].x + off) * CELL
			var z0 := (pts[0].y + off) * CELL
			out.append(Vector3(x0, get_height(x0, z0), z0))
	if _path_cache.size() > 256:
		_path_cache.clear()
	_path_cache[key] = [out.duplicate(), reached]
	if exact and reached and not wide:
		out[out.size() - 1] = Vector3(to.x, get_height(to.x, to.z), to.z)
	return out


func _wide_cell(a: AStarGrid2D, c: Vector2i) -> Vector2i:
	var lim := n - 2
	var best := Vector2i(-1, -1)
	var best_d := 1e18
	for r in 5:
		for dy in range(-r - 1, r + 1):
			for dx in range(-r - 1, r + 1):
				var p := Vector2i(c.x + dx, c.y + dy)
				if p.x < 0 or p.y < 0 or p.x > lim or p.y > lim or a.is_point_solid(p):
					continue
				var d := Vector2(dx + 0.5, dy + 0.5).length_squared()
				if d < best_d:
					best_d = d
					best = p
		if best.x >= 0:
			return best
	return best


## Collapses the cell path into corners, then string-pulls with walkability checks.
## Shortcuts never cross terrain costlier than the stretch of path they replace.
func _smooth(a: AStarGrid2D, ids: Array[Vector2i], _wide: bool) -> PackedVector2Array:
	var count := ids.size()
	var res := PackedVector2Array()
	if count <= 2:
		for id in ids:
			res.append(Vector2(id))
		return res
	var corners := PackedVector2Array()
	var segw := PackedFloat32Array()
	corners.append(Vector2(ids[0]))
	var run := a.get_point_weight_scale(ids[0])
	var prev_d := ids[1] - ids[0]
	for i in range(1, count):
		var w := a.get_point_weight_scale(ids[i])
		if w > run:
			run = w
		if i == count - 1:
			corners.append(Vector2(ids[i]))
			segw.append(run)
			break
		var d := ids[i + 1] - ids[i]
		if d != prev_d:
			corners.append(Vector2(ids[i]))
			segw.append(run)
			run = w
			prev_d = d
	var m := corners.size() - 1
	res.append(corners[0])
	var anchor := 0
	var seg_run := segw[0]
	var k := 1
	var lim := a.region.size
	while k < m:
		var cand := maxf(seg_run, segw[k])
		var p0 := corners[anchor]
		var p1 := corners[k + 1]
		if p0.distance_to(p1) <= SMOOTH_MAX_CELLS and _line_ok(a, p0, p1, cand + 0.01, lim):
			seg_run = cand
		else:
			res.append(corners[k])
			anchor = k
			seg_run = segw[k]
		k += 1
	res.append(corners[m])
	return res


func _line_ok(a: AStarGrid2D, p0: Vector2, p1: Vector2, max_w: float, lim: Vector2i) -> bool:
	var d := p1 - p0
	var l := d.length()
	if l < 0.001:
		return true
	var side := Vector2(-d.y, d.x) / l * 0.32
	var c0 := p0 + Vector2(0.5, 0.5)
	var c1 := p1 + Vector2(0.5, 0.5)
	return _ray_ok(a, c0 + side, c1 + side, max_w, lim) and _ray_ok(a, c0 - side, c1 - side, max_w, lim)


## Amanatides-Woo traversal over grid cells in the A* grid's coordinates.
func _ray_ok(a: AStarGrid2D, p0: Vector2, p1: Vector2, max_w: float, lim: Vector2i) -> bool:
	var cx := int(floor(p0.x))
	var cy := int(floor(p0.y))
	var ex := int(floor(p1.x))
	var ey := int(floor(p1.y))
	var dx := p1.x - p0.x
	var dy := p1.y - p0.y
	var sx := 1 if dx > 0.0 else -1
	var sy := 1 if dy > 0.0 else -1
	var tdx := absf(1.0 / dx) if absf(dx) > 1e-9 else 1e30
	var tdy := absf(1.0 / dy) if absf(dy) > 1e-9 else 1e30
	var tmx := ((cx + (1 if dx > 0.0 else 0)) - p0.x) / dx if absf(dx) > 1e-9 else 1e30
	var tmy := ((cy + (1 if dy > 0.0 else 0)) - p0.y) / dy if absf(dy) > 1e-9 else 1e30
	var guard := absi(ex - cx) + absi(ey - cy) + 2
	while true:
		if cx < 0 or cy < 0 or cx >= lim.x or cy >= lim.y:
			return false
		var c := Vector2i(cx, cy)
		if a.is_point_solid(c) or a.get_point_weight_scale(c) > max_w:
			return false
		if cx == ex and cy == ey:
			return true
		guard -= 1
		if guard < 0:
			return true
		if tmx < tmy:
			tmx += tdx
			cx += sx
		else:
			tmy += tdy
			cy += sy
	return true


func find_nearest_walkable(pos: Vector3, max_radius: float) -> Vector3:
	var cx := int(floor(pos.x / CELL))
	var cy := int(floor(pos.z / CELL))
	if cx >= 0 and cy >= 0 and cx < n and cy < n and pass_n[cx + cy * n] != 0:
		return Vector3(pos.x, get_height(pos.x, pos.z), pos.z)
	var idx := nearest_passable(cx, cy, -1, maxi(1, int(ceil(max_radius / CELL))), Vector2(pos.x, pos.z) / CELL)
	if idx < 0:
		return Vector3(pos.x, get_height(pos.x, pos.z), pos.z)
	return cell_center(idx)


# ---------------------------------------------------------- line of sight --

func _is_structure(x: float, z: float) -> bool:
	var cx := int(x / CELL)
	var cy := int(z / CELL)
	if x < 0.0 or z < 0.0 or cx >= n or cy >= n:
		return false
	var b := blocker[cx + cy * n]
	return b == B_BUILDING or b == B_WALL or b == B_GATE_CLOSED


func line_of_sight(a: Vector3, b: Vector3) -> bool:
	var dx := b.x - a.x
	var dz := b.z - a.z
	var dist := sqrt(dx * dx + dz * dz)
	if dist < CELL:
		return true
	var steps := int(dist) + 1
	var inv := 1.0 / steps
	var step_len := dist * inv
	var ya := maxf(a.y, get_height(a.x, a.z)) + EYE_HEIGHT
	var yb := maxf(b.y, get_height(b.x, b.z)) + EYE_HEIGHT
	# Structures touching either endpoint (the shooter's own wall, the target building) don't count.
	var lead := 0
	while lead <= steps and _is_structure(a.x + dx * lead * inv, a.z + dz * lead * inv):
		lead += 1
	if lead > steps:
		return true
	var trail := steps
	while trail > lead and _is_structure(a.x + dx * trail * inv, a.z + dz * trail * inv):
		trail -= 1
	var forest := 0.0
	var last := -1
	var nn := n
	for i in range(lead, trail + 1):
		var t := i * inv
		var x := a.x + dx * t
		var z := a.z + dz * t
		if x < 0.0 or z < 0.0:
			continue
		var cx := int(x / CELL)
		var cy := int(z / CELL)
		if cx >= nn or cy >= nn:
			continue
		var idx := cx + cy * nn
		if tree_count[idx] > 0:
			forest += step_len
			if forest > FOREST_SIGHT:
				return false
		if idx == last:
			continue
		last = idx
		var bl := blocker[idx]
		if bl == B_BUILDING or bl == B_WALL or bl == B_GATE_CLOSED:
			return false
		if i > 2 and i < steps - 2 and cell_h[idx] > ya + (yb - ya) * t + 0.15:
			return false
	return true


# ------------------------------------------------------------------ cover --

func _cover_value(x: float, z: float, own: int) -> float:
	if x < 0.0 or z < 0.0:
		return 0.0
	var cx := int(x / CELL)
	var cy := int(z / CELL)
	if cx >= n or cy >= n:
		return 0.0
	var idx := cx + cy * n
	if idx == own:
		return 0.0
	match blocker[idx]:
		B_WALL:
			return 0.75
		B_GATE_CLOSED:
			return 0.7
		B_BUILDING:
			return 0.65
	if ground[idx] == T_ROCK:
		return 0.55
	return 0.0


func get_cover(pos: Vector3, threat: Vector3) -> float:
	var cx := clampi(int(floor(pos.x / CELL)), 0, n - 1)
	var cy := clampi(int(floor(pos.z / CELL)), 0, n - 1)
	var idx := cx + cy * n
	var c := 0.3 if tree_count[idx] > 0 else 0.0
	var dx := threat.x - pos.x
	var dz := threat.z - pos.z
	var d2 := dx * dx + dz * dz
	if d2 > 1.0:
		var inv := 1.0 / sqrt(d2)
		var ux := dx * inv
		var uz := dz * inv
		var reach := minf(sqrt(d2) - 0.5, 2.9)
		var dirc := 0.0
		if reach >= 1.0:
			dirc = _cover_value(pos.x + ux * minf(1.5, reach), pos.z + uz * minf(1.5, reach), idx)
			if dirc == 0.0 and reach > 1.5:
				dirc = _cover_value(pos.x + ux * reach, pos.z + uz * reach, idx) * 0.85
		if dirc > 0.0:
			c = dirc + (0.1 if c > 0.0 else 0.0)
	var adv := get_height(pos.x, pos.z) - get_height(threat.x, threat.z)
	if adv > 1.5:
		c += minf(0.15, 0.05 + (adv - 1.5) * 0.03)
	return clampf(c, 0.0, 0.9)


func find_cover_near(pos: Vector3, threat: Vector3, radius: float):
	var cx := clampi(int(floor(pos.x / CELL)), 0, n - 1)
	var cy := clampi(int(floor(pos.z / CELL)), 0, n - 1)
	var lab := labels_for(-1)
	var start := nearest_passable(cx, cy, -1, 3)
	if start < 0:
		return null
	var want := lab[start]
	var r := int(ceil(radius / CELL))
	var best_score := 0.0
	var best := -1
	var r2 := radius * radius
	for dy in range(-r, r + 1):
		var y := cy + dy
		if y < 0 or y >= n:
			continue
		for dx in range(-r, r + 1):
			var x := cx + dx
			if x < 0 or x >= n:
				continue
			var i := x + y * n
			if lab[i] != want:
				continue
			var wx := (x + 0.5) * CELL
			var wz := (y + 0.5) * CELL
			var dd := (wx - pos.x) * (wx - pos.x) + (wz - pos.z) * (wz - pos.z)
			if dd > r2:
				continue
			var cov := get_cover(Vector3(wx, cell_h[i], wz), threat)
			if cov < 0.2:
				continue
			var score := cov - sqrt(dd) * 0.012
			if score > best_score:
				best_score = score
				best = i
	if best < 0:
		return null
	return cell_center(best)


func get_height_advantage(from_pos: Vector3, to_pos: Vector3) -> float:
	var d := get_height(from_pos.x, from_pos.z) - get_height(to_pos.x, to_pos.z)
	if absf(d) < 0.4:
		return 0.0
	return clampf((d - signf(d) * 0.4) / 5.0, -1.0, 1.0)


# ---------------------------------------------------------------- raycast --

func raycast_ground(origin: Vector3, dir: Vector3):
	var l := dir.length()
	if l < 1e-6:
		return null
	var d := dir / l
	var t := 0.0
	if origin.y > max_height + 0.5:
		if d.y >= -1e-5:
			return null
		t = (origin.y - max_height - 0.5) / -d.y
	var max_t := t + 900.0
	var prev_t := t
	var p := origin + d * t
	if p.y < get_height(p.x, p.z):
		return null if t == 0.0 and d.y <= 0.0 else Vector3(p.x, get_height(p.x, p.z), p.z)
	while t < max_t:
		t += 1.0
		p = origin + d * t
		if p.y <= get_height(p.x, p.z):
			var lo := prev_t
			var hi := t
			for i in 8:
				var mid := (lo + hi) * 0.5
				var q := origin + d * mid
				if q.y <= get_height(q.x, q.z):
					hi = mid
				else:
					lo = mid
			var hit := origin + d * hi
			return Vector3(hit.x, get_height(hit.x, hit.z), hit.z)
		if d.y >= 0.0 and p.y > max_height + 0.5:
			return null
		if d.y < 0.0 and p.y < min_height - 1.0:
			return null
		prev_t = t
	return null
