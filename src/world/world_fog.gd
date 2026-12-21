extends Node
## Fog of war: one visibility grid per team at cell resolution.
##   vis[i]  == 255  -> currently visible
##   base[i] != 0    -> explored (128), or 255 where a building of the team sees it
## Buildings are stamped into `base` only when the team's building set changes;
## squads are stamped every update (one team per tick, ~4 updates/s per team).

const UPDATE_INTERVAL := 0.25
const STATIC_REFRESH := 3.0
const UNFINISHED_SIGHT := 5.0
const FOREST_DEPTH := 0.6        # fraction of the sight radius that penetrates into forest

class TeamFog:
	var vis: PackedByteArray
	var base: PackedByteArray
	var static_dirty: bool = true
	var static_age: float = 1.0
	var tex: ImageTexture = null
	var wants_tex: bool = false

var enabled: bool = true
var _grid
var _world
var _n: int = 0
var _teams: Dictionary = {}       # team -> TeamFog
var _order: Array[int] = []
var _cursor: int = 0
var _acc: float = 0.0
var _white: ImageTexture = null
var _starts: Array = []

# Smooth rendering for the local player: the shader blends prev -> curr.
var render_team: int = 0
var tex_prev: ImageTexture = null
var tex_curr: ImageTexture = null
var blend: float = 1.0
var _last_img: Image = null


func setup(world, config: Dictionary) -> void:
	_world = world
	_grid = world.grid
	_n = _grid.n
	enabled = bool(config.get("fog", true))
	_starts = world.map_data.get("start_positions", [])
	render_team = Game.player_team
	var white := PackedByteArray()
	white.resize(_n * _n)
	white.fill(255)
	var img := _image(white)
	_white = ImageTexture.create_from_image(img)
	tex_prev = ImageTexture.create_from_image(img)
	tex_curr = ImageTexture.create_from_image(img)
	if enabled:
		Events.building_placed.connect(_on_building_changed)
		Events.building_completed.connect(_on_building_changed)
		Events.building_destroyed.connect(_on_building_changed)
		for t in Game.teams:
			_team(t.id)
		var tf := _team(render_team)
		if tf != null:
			_last_img = _image(tf.base)
			tex_prev.update(_last_img)
			tex_curr.update(_last_img)
	else:
		set_physics_process(false)
		set_process(false)


func _team(team: int) -> TeamFog:
	if team < 0 or team > 15:
		return null
	var tf: TeamFog = _teams.get(team)
	if tf != null:
		return tf
	tf = TeamFog.new()
	tf.base = PackedByteArray()
	tf.base.resize(_n * _n)
	# a team knows the land around its own keep site
	if team < _starts.size():
		var s: Vector3 = _starts[team]
		_stamp(tf.base, tf.base, int(s.x / 2.0), int(s.z / 2.0), 22.0, 128, false)
	tf.vis = tf.base.duplicate()
	_teams[team] = tf
	_order.append(team)
	return tf


func _on_building_changed(b) -> void:
	if b != null and is_instance_valid(b) and "team" in b:
		var tf := _team(int(b.team))
		if tf != null:
			tf.static_dirty = true


func _physics_process(delta: float) -> void:
	if _order.is_empty():
		return
	_acc += delta
	var step := UPDATE_INTERVAL / _order.size()
	if _acc < step:
		return
	_acc = 0.0
	_cursor = (_cursor + 1) % _order.size()
	_update_team(_order[_cursor], UPDATE_INTERVAL)


func _process(delta: float) -> void:
	if blend < 1.0:
		blend = minf(1.0, blend + delta / UPDATE_INTERVAL)
		_world.set_fog_blend(blend)


## Recomputes every team's visibility immediately (tests, cinematic reveals).
func update_now() -> void:
	if not enabled:
		return
	for t in Game.teams:
		_team(t.id)
	for node in get_tree().get_nodes_in_group("squads") + get_tree().get_nodes_in_group("buildings"):
		if "team" in node:
			_team(int(node.team))
	for team in _order:
		_teams[team].static_dirty = true
		_update_team(team, 0.0)


func _sight_of(node, p: Vector3, building: bool) -> float:
	var d = node.get("def")
	var sight: float = 14.0
	if d is Dictionary:
		sight = float(d.get("sight", 14.0))
	if building and node.get("is_constructed") == false:
		sight = minf(sight, UNFINISHED_SIGHT)
	var ci: int = _grid.cell_index(p)
	if not building and _grid.tree_count[ci] > 0:
		sight *= 0.75
	# high ground sees further
	sight *= 1.0 + clampf((_grid.cell_h[ci] - 4.0) / 24.0, 0.0, 0.25)
	return sight


func _update_team(team: int, dt: float) -> void:
	var tf: TeamFog = _teams[team]
	tf.static_age += dt
	if tf.static_dirty and tf.static_age >= 0.5 or tf.static_age >= STATIC_REFRESH or dt == 0.0:
		tf.static_dirty = false
		tf.static_age = 0.0
		var base := tf.base
		for i in base.size():
			if base[i] == 255:
				base[i] = 128
		for b in get_tree().get_nodes_in_group("buildings"):
			if not is_instance_valid(b) or b.is_queued_for_deletion() or b.get("team") != team:
				continue
			if b.has_method("is_alive") and not b.is_alive():
				continue
			var p: Vector3 = b.get_center()
			_stamp(base, base, int(p.x / 2.0), int(p.z / 2.0), _sight_of(b, p, true) / 2.0, 255, true)
	var vis := tf.base.duplicate()
	var base2 := tf.base
	for s in get_tree().get_nodes_in_group("squads"):
		if not is_instance_valid(s) or s.is_queued_for_deletion() or s.get("team") != team:
			continue
		if s.has_method("is_alive") and not s.is_alive():
			continue
		var p: Vector3 = s.get_center()
		_stamp(vis, base2, int(p.x / 2.0), int(p.z / 2.0), _sight_of(s, p, false) / 2.0, 255, true)
	tf.vis = vis
	if tf.tex != null:
		tf.tex.update(_image(vis))
	if team == render_team:
		var img := _image(vis)
		if _last_img != null:
			tex_prev.update(_last_img)
		tex_curr.update(img)
		_last_img = img
		blend = 0.0
		_world.set_fog_blend(0.0)


## Writes `value` into `vis` over a disc and marks the same cells explored in `base`.
## Cells inside forest are only revealed within FOREST_DEPTH of the radius, so woods hide what is deep inside them.
func _stamp(vis: PackedByteArray, base: PackedByteArray, cx: int, cy: int, r: float, value: int, conceal: bool) -> void:
	var n := _n
	var r2 := r * r
	var ri := int(r)
	var rin2 := r2 * FOREST_DEPTH * FOREST_DEPTH
	var trees: PackedByteArray = _grid.tree_count
	var same := value == 128
	for dy in range(-ri, ri + 1):
		var y := cy + dy
		if y < 0 or y >= n:
			continue
		var half := int(sqrt(r2 - dy * dy))
		var x0 := maxi(0, cx - half)
		var x1 := mini(n - 1, cx + half)
		var row := y * n
		if not conceal:
			for i in range(row + x0, row + x1 + 1):
				vis[i] |= value
			continue
		var d2 := float(dy * dy)
		var hin := int(sqrt(rin2 - d2)) if rin2 > d2 else -1
		var ix0 := maxi(x0, cx - hin)
		var ix1 := mini(x1, cx + hin)
		if hin < 0:
			ix0 = x1 + 1
			ix1 = x1
		# outer parts: only open ground
		for i in range(row + x0, row + mini(ix0, x1 + 1)):
			if trees[i] == 0:
				vis[i] = value
				if not same:
					base[i] |= 128
		for i in range(row + maxi(ix1 + 1, x0), row + x1 + 1):
			if trees[i] == 0:
				vis[i] = value
				if not same:
					base[i] |= 128
		# inner part: everything
		for i in range(row + ix0, row + ix1 + 1):
			vis[i] = value
			base[i] |= 128


func is_visible(team: int, pos: Vector3) -> bool:
	if not enabled:
		return true
	if pos.x < 0.0 or pos.z < 0.0 or pos.x >= _grid.size or pos.z >= _grid.size:
		return false
	var tf := _team(team)
	if tf == null:
		return false
	return tf.vis[int(pos.x / 2.0) + int(pos.z / 2.0) * _n] == 255


func is_explored(team: int, pos: Vector3) -> bool:
	if not enabled:
		return true
	if pos.x < 0.0 or pos.z < 0.0 or pos.x >= _grid.size or pos.z >= _grid.size:
		return false
	var tf := _team(team)
	if tf == null:
		return false
	return tf.base[int(pos.x / 2.0) + int(pos.z / 2.0) * _n] != 0


func get_texture(team: int) -> Texture2D:
	if not enabled:
		return _white
	var tf := _team(team)
	if tf == null:
		return _white
	if tf.tex == null:
		tf.tex = ImageTexture.create_from_image(_image(tf.vis))
	return tf.tex


## Fog images are uploaded as RGBA8 (suspected, unconfirmed: single-channel uploads misdraw on some GPUs).
func _image(bytes: PackedByteArray) -> Image:
	var img := Image.create_from_data(_n, _n, false, Image.FORMAT_R8, bytes)
	img.convert(Image.FORMAT_RGBA8)
	return img
