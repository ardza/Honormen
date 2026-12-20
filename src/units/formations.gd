extends RefCounted
## Formation slot layouts and their gameplay modifiers.
##
## Slots are local offsets: x = to the squad's right, y = towards the rear.
## The layout is centred on the formation's bounding box, so the squad anchor
## sits in the middle of the block.

## speed        march speed multiplier
## melee        melee damage dealt multiplier
## front_def    multiplier on melee damage taken from the front
## missile_block  chance a frontal missile is stopped (needs shields)
## missile_evade  chance any missile simply misses (dispersed men)
## charge       charge impact multiplier
## flank_vuln   extra damage taken from flank/rear hits
## tight        soldiers never leave their slot to chase
## brace        counts as braced against cavalry while stationary
const INFO := {
	&"line": {speed = 1.0, melee = 1.0, front_def = 1.0, missile_block = 0.0, missile_evade = 0.0,
		charge = 1.0, flank_vuln = 1.0, tight = false, brace = false},
	&"column": {speed = 1.22, melee = 0.8, front_def = 1.1, missile_block = 0.0, missile_evade = 0.0,
		charge = 0.9, flank_vuln = 1.25, tight = false, brace = false},
	&"wedge": {speed = 1.0, melee = 1.05, front_def = 1.0, missile_block = 0.0, missile_evade = 0.0,
		charge = 1.3, flank_vuln = 1.2, tight = false, brace = false},
	&"shield_wall": {speed = 0.55, melee = 0.9, front_def = 0.7, missile_block = 0.8, missile_evade = 0.0,
		charge = 0.6, flank_vuln = 1.15, tight = true, brace = false},
	&"spear_wall": {speed = 0.62, melee = 1.0, front_def = 0.8, missile_block = 0.0, missile_evade = 0.0,
		charge = 0.6, flank_vuln = 1.2, tight = true, brace = true},
	&"loose": {speed = 1.06, melee = 0.9, front_def = 1.0, missile_block = 0.0, missile_evade = 0.32,
		charge = 0.85, flank_vuln = 1.0, tight = false, brace = false},
}


static func info(form: StringName) -> Dictionary:
	return INFO.get(form, INFO[&"line"])


## Slot offsets for `n` soldiers. `sp` is the base file spacing in metres.
static func layout(form: StringName, n: int, sp: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	if n <= 0:
		return out
	if n == 1:
		out.append(Vector2.ZERO)
		return out
	match form:
		&"wedge":
			var row := 0
			var placed := 0
			while placed < n:
				var in_row := mini(row + 1, n - placed)
				for i in in_row:
					out.append(Vector2((i - (in_row - 1) * 0.5) * sp * 1.1, row * sp * 1.05))
				placed += in_row
				row += 1
		&"column":
			_grid(out, n, 1 if n <= 3 else 2, sp, sp * 1.2, false)
		&"shield_wall":
			_grid(out, n, n if n <= 4 else ceili(n / 2.0), sp * 0.72, sp * 0.85, false)
		&"spear_wall":
			var ranks := 3 if n >= 9 else 2
			_grid(out, n, ceili(n / float(ranks)), sp * 0.8, sp * 0.8, false)
		&"loose":
			_grid(out, n, ceili(sqrt(n * 1.5)), sp * 2.0, sp * 1.9, true)
		_:
			var ranks := 1 if n <= 5 else (2 if n <= 16 else 3)
			_grid(out, n, ceili(n / float(ranks)), sp, sp * 1.05, false)
	var zmax := 0.0
	for v in out:
		zmax = maxf(zmax, v.y)
	for i in out.size():
		out[i].y -= zmax * 0.5
	return out


static func _grid(out: PackedVector2Array, n: int, files: int, sx: float, sz: float, stagger: bool) -> void:
	files = maxi(1, files)
	var placed := 0
	var row := 0
	while placed < n:
		var in_row := mini(files, n - placed)
		var off := sx * 0.25 * (1.0 if (row & 1) == 1 else -1.0) if stagger else 0.0
		for i in in_row:
			out.append(Vector2((i - (in_row - 1) * 0.5) * sx + off, row * sz))
		placed += in_row
		row += 1


## Half extents (x = half width, y = half depth) of a layout.
static func half_extents(slots: PackedVector2Array) -> Vector2:
	var hx := 0.0
	var hz := 0.0
	for v in slots:
		hx = maxf(hx, absf(v.x))
		hz = maxf(hz, absf(v.y))
	return Vector2(hx, hz)
