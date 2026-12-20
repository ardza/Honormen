extends RefCounted
## Arranges several squads around a destination for a group move.
##
## Rows are perpendicular to the march direction: melee infantry and heroes in
## front with cavalry on the wings, ranged troops behind them, then siege,
## carts and workers. Inside every row squads keep their current left-to-right
## order so paths don't cross.

const GAP := 1.6            # metres between neighbouring squads
const ROW_GAP := 2.4        # extra metres between rows
const MAX_PER_ROW := 7

const ROW_FRONT := 0
const ROW_RANGED := 1
const ROW_REAR := 2


## Row index for a squad def (see constants).
static func row_of(def: Dictionary) -> int:
	match def.get("category", &"infantry"):
		&"ranged":
			return ROW_RANGED
		&"siege", &"support", &"worker":
			return ROW_REAR
	return ROW_FRONT


static func is_cavalry(def: Dictionary) -> bool:
	return def.get("category", &"") == &"cavalry"


## Default facing for a move: from the group's centroid toward the destination.
static func march_direction(squads: Array, dest: Vector3, fallback: Vector3 = Vector3.FORWARD) -> Vector3:
	if squads.is_empty():
		return fallback
	var c := Vector3.ZERO
	for s in squads:
		c += s.get_center()
	c /= float(squads.size())
	var d := Vector3(dest.x - c.x, 0.0, dest.z - c.z)
	if d.length() < 1.5:
		d = Vector3(fallback.x, 0.0, fallback.z)
	if d.length_squared() < 0.0001:
		return Vector3.FORWARD
	return d.normalized()


## Returns [{squad, pos: Vector3, row: int}] — one entry per squad, positions on
## the XZ plane (y copied from dest; callers snap to the ground).
static func plan(squads: Array, dest: Vector3, facing: Vector3) -> Array:
	var out: Array = []
	if squads.is_empty():
		return out
	var fwd := Vector3(facing.x, 0.0, facing.z)
	if fwd.length_squared() < 0.0001:
		fwd = Vector3.FORWARD
	fwd = fwd.normalized()
	var right := Vector3(-fwd.z, 0.0, fwd.x)
	if squads.size() == 1:
		out.append({squad = squads[0], pos = dest, row = 0})
		return out

	var centroid := Vector3.ZERO
	for s in squads:
		centroid += s.get_center()
	centroid /= float(squads.size())
	var lateral := func(s) -> float:
		return (s.get_center() - centroid).dot(right)
	var by_lateral := func(a, b) -> bool:
		return lateral.call(a) < lateral.call(b)

	var melee: Array = []
	var cavalry: Array = []
	var ranged: Array = []
	var rear: Array = []
	for s in squads:
		var def: Dictionary = s.def
		if is_cavalry(def):
			cavalry.append(s)
		else:
			match row_of(def):
				ROW_RANGED:
					ranged.append(s)
				ROW_REAR:
					rear.append(s)
				_:
					melee.append(s)
	melee.sort_custom(by_lateral)
	cavalry.sort_custom(by_lateral)
	ranged.sort_custom(by_lateral)
	rear.sort_custom(by_lateral)

	# Front: left wing cavalry, infantry centre, right wing cavalry.
	var left_n := int(ceil(cavalry.size() / 2.0))
	var front: Array = cavalry.slice(0, left_n) + melee + cavalry.slice(left_n)
	var rows: Array = []
	for group in [front, ranged, rear]:
		rows.append_array(_wrap(group))

	var depth := 0.0
	var prev_half := 0.0
	var total_depth := 0.0
	var row_depths: Array = []
	for i in rows.size():
		var half := 0.0
		for s in rows[i]:
			half = maxf(half, float(s.get_radius()))
		if i > 0:
			depth += prev_half + half + ROW_GAP
		row_depths.append(depth)
		prev_half = half
		total_depth = depth
	# Centre the block on the destination along the march axis.
	var shift := total_depth * 0.5
	for i in rows.size():
		var row: Array = rows[i]
		var width := 0.0
		for s in row:
			width += float(s.get_radius()) * 2.0
		width += GAP * float(row.size() - 1)
		var x := -width * 0.5
		for s in row:
			var r := float(s.get_radius())
			x += r
			var p := dest + right * x - fwd * (float(row_depths[i]) - shift)
			out.append({squad = s, pos = p, row = i})
			x += r + GAP
	return out


## Total frontage (metres) of the widest row — for the facing preview line.
static func frontage(squads: Array) -> float:
	var widest := 0.0
	var acc := 0.0
	var n := 0
	for s in squads:
		acc += float(s.get_radius()) * 2.0 + GAP
		n += 1
		if n >= MAX_PER_ROW:
			widest = maxf(widest, acc)
			acc = 0.0
			n = 0
	return maxf(widest, acc)


static func _wrap(group: Array) -> Array:
	var rows: Array = []
	if group.is_empty():
		return rows
	var count := int(ceil(group.size() / float(MAX_PER_ROW)))
	var per := int(ceil(group.size() / float(count)))
	var i := 0
	while i < group.size():
		rows.append(group.slice(i, i + per))
		i += per
	return rows
