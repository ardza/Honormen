class_name PlayerController
extends Node3D
## The human player's hands: camera rig, cursor / reticle, selection, command
## issuing, build placement and radial menus. Designed for the DualSense first;
## every interaction has a keyboard + mouse equivalent.
##
## Contract (unchanged from the stub)
##   team, camera, mode
##   setup(team), get_selection(), select(entities, additive), get_cursor_world(),
##   get_cursor_screen(), get_hovered(), focus_on(pos), get_view_corners(),
##   get_control_group(index), set_input_enabled(enabled)
##
## Additional public API
##   signal command_issued(info)        {kind, pos, target, squads, queued, facing}
##   signal mode_changed(mode)
##   rig                                 camera rig (pivot, yaw, zoom, forward(), right(), zoom_fraction())
##   cursor_override                     Vector3 or null — pins the cursor (tests, scripted tutorials)
##   snap_camera_to(pos)                 jump the camera without gliding
##   deselect(), assign_control_group(i), recall_control_group(i, additive)
##   select_army(on_screen_only), select_all_of_type(def_id, on_screen_only)
##   get_command_context() -> {kind, label, target, tree_id}   what `command` would do right now
##   get_last_command() -> Dictionary
##   get_placement_state() -> {def_id, ok, reason, pos, rot_steps, cost, ...} ({} when not placing)
##   start_placement(def_id), cancel_placement()
##   get_radial_state() -> {id, title, items, highlighted, depth, latched} ({} when closed)
##   open_command_radial(), open_build_radial()
##   get_paint_state() -> {active, center, radius}
##   get_alert_positions() -> Array[Vector3] (most recent first)
##   is_input_enabled(), can_pause(), get_prompts(), get_debug_state()
##
## Pad scheme (see InputHub for bindings): left stick pans, right stick orbits /
## zooms, the reticle is the screen centre. Cross select (hold = paint), Square
## contextual command (hold + left stick = facing), Triangle attack-move, Circle
## cancel / deselect, L1 modifier, R1 army, R2 orders wheel, L2 build wheel,
## D-pad groups + alerts, L3 keep, R3 idle worker.

signal command_issued(info: Dictionary)
signal mode_changed(new_mode: StringName)

const CameraRig := preload("res://src/input/camera_rig.gd")
const WorldOverlay := preload("res://src/input/world_overlay.gd")
const RadialMenu := preload("res://src/input/radial_menu.gd")
const RadialItems := preload("res://src/input/radial_items.gd")
const PlacementMode := preload("res://src/input/placement_mode.gd")
const Planner := preload("res://src/input/formation_planner.gd")
const DragBox := preload("res://src/input/drag_box.gd")

const GROUP_COUNT := 4
const DOUBLE_TAP := 0.36
const GROUP_HOLD := 0.5
const FACING_GRACE := 0.12
const BOX_DRAG_PX := 9.0
const MAX_ALERTS := 8
const GROUP_ACTIONS: Array[StringName] = [&"group_1", &"group_2", &"group_3"]
const GAMEPLAY_BUTTONS: Array[StringName] = [&"select", &"cancel", &"command", &"attack_move", &"radial_command",
	&"radial_build", &"select_army", &"stop"]

const COL_MOVE := Color(0.4, 0.95, 0.45)
const COL_ATTACK := Color(1.0, 0.27, 0.2)
const COL_WORK := Color(1.0, 0.84, 0.25)
const COL_NEUTRAL := Color(0.96, 0.95, 0.9)

## Per-squad action priority when a mixed selection is given one command (first = headline).
const KIND_PRIORITY: Array[StringName] = [&"attack", &"build", &"repair", &"farm", &"gather", &"chop", &"dropoff",
	&"haul", &"garrison", &"move"]
const KIND_LABELS := {
	&"attack": "Attack", &"build": "Build", &"repair": "Repair", &"farm": "Work Fields", &"gather": "Gather",
	&"chop": "Chop Wood", &"dropoff": "Deliver", &"haul": "Haul Supplies", &"garrison": "Garrison",
	&"move": "Move", &"rally": "Set Rally Point",
}

var team: int = 0
var camera: Camera3D
var mode: StringName = &"normal"   # &"normal" | &"placing" | &"wall_drag" | &"ability_target" | &"radial" | &"menu"
var rig: CameraRig = null
## Vector3 pins the cursor to a world point (tests / scripted sequences); null = live input.
var cursor_override = null

var _overlay: WorldOverlay = null
var _radial: RadialMenu = null
var _placement: PlacementMode = null
var _drag_box: DragBox = null

var _now: float = 0.0
var _enabled: bool = true
var _suppress: bool = false
var _mode_exit_frame: int = -1

var _selection: Array = []
var _groups: Array = [[], [], [], []]
var _hovered = null
var _hover_tree: int = -1
var _cursor: Vector3 = Vector3.ZERO
var _cursor_screen: Vector2 = Vector2.ZERO
var _mouse_pos: Vector2 = Vector2.ZERO
var _reticle_pos: Vector3 = Vector3.ZERO
var _reticle_radius: float = 1.5

# select button
var _sel_down: bool = false
var _sel_t0: float = 0.0
var _sel_start: Vector2 = Vector2.ZERO
var _paint_active: bool = false
var _paint_radius: float = 0.0
var _box_active: bool = false
var _last_tap_time: float = -10.0
var _last_tap_def: StringName = &""
# command button / facing
var _cmd_down: bool = false
var _cmd_t0: float = 0.0
var _cmd_anchor: Vector3 = Vector3.ZERO
var _facing_dir: Vector3 = Vector3.ZERO
var _facing_set: bool = false
var _pan_locked: bool = false
# misc buttons
var _army_last: float = -10.0
var _home_last: float = -10.0
var _grp_down: Array = [false, false, false]
var _grp_t0: Array = [0.0, 0.0, 0.0]
var _grp_last: Array = [-10.0, -10.0, -10.0]
var _idle_index: int = 0
var _alerts: Array = []
var _alert_cycle: int = 0
var _alert_last_jump: float = -10.0
# radial
var _radial_trigger: StringName = &""
var _radial_anchor: Vector2 = Vector2.ZERO
var _radial_gen: int = -1
var _radial_context: Array = []
# targeting (abilities / KBM attack-move)
var _target_kind: StringName = &""       # &"ability" | &"attack_move"
var _target_ability: Dictionary = {}
# placement
var _rot_l_down: bool = false
var _rot_l_used: bool = false
# middle-mouse drag
var _mmb_grab = null
# prompts / last command
var _prompts: Array = []
var _prompts_key: String = ""
var _last_command: Dictionary = {}


# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

func setup(p_team: int) -> void:
	team = p_team
	rig = CameraRig.new()
	rig.name = "CameraRig"
	add_child(rig)
	camera = rig.camera
	_overlay = WorldOverlay.new()
	add_child(_overlay)
	_radial = RadialMenu.new()
	_placement = PlacementMode.new(self, team)
	_drag_box = DragBox.new()
	add_child(_drag_box)

	var start := Vector3.ZERO
	var size: Vector2 = Game.world.map_size
	var starts: Array = Game.world.map_data.get("start_positions", [])
	if team >= 0 and team < starts.size():
		start = starts[team]
	else:
		start = Vector3(size.x * 0.5, 0.0, size.y * 0.5)
	# Face the middle of the map from the starting corner.
	var to_centre := Vector3(size.x * 0.5 - start.x, 0.0, size.y * 0.5 - start.z)
	var face := 0.0
	if to_centre.length() > 1.0:
		face = atan2(-to_centre.x, -to_centre.z)
	rig.setup(start, face)
	_cursor = rig.pivot
	_reticle_pos = _cursor
	_mouse_pos = _vp_size() * 0.5

	Events.camera_focus_requested.connect(focus_on)
	Events.camera_shake_requested.connect(_on_shake)
	Events.alert.connect(_on_alert)
	Events.pause_changed.connect(_on_pause_changed)
	Events.match_ended.connect(_on_match_ended)
	_update_prompts(true)


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

func get_selection() -> Array:
	return _selection.duplicate()


func select(entities: Array, additive: bool = false) -> void:
	var next: Array = _selection.duplicate() if additive else []
	for e in entities:
		if Game.is_valid_entity(e) and not next.has(e):
			next.append(e)
	_set_selection(next)


func deselect() -> void:
	_set_selection([])


## Ground point under the reticle (gamepad) or mouse pointer.
func get_cursor_world() -> Vector3:
	return _cursor


## Screen position of the cursor/reticle (for HUD overlays).
func get_cursor_screen() -> Vector2:
	return _cursor_screen


func get_hovered():
	return _hovered if Game.is_valid_entity(_hovered) else null


func focus_on(pos: Vector3) -> void:
	if rig != null:
		rig.focus_on(pos)


func snap_camera_to(pos: Vector3) -> void:
	if rig != null:
		rig.snap_to(pos)
		_update_cursor(0.0)


## Four ground points of the camera frustum (for the minimap view box), clockwise
## from the top-left of the screen.
func get_view_corners() -> PackedVector3Array:
	var out := PackedVector3Array()
	if camera == null or not camera.is_inside_tree() or Game.world == null:
		return out
	var size := _vp_size()
	for p in [Vector2(0, 0), Vector2(size.x, 0), size, Vector2(0, size.y)]:
		var origin := camera.project_ray_origin(p)
		var dir := camera.project_ray_normal(p)
		var hit = Game.world.raycast_ground(origin, dir)
		if not (hit is Vector3) or origin.distance_to(hit) > 500.0:
			# Fall back to the pivot's height plane, capped so the box stays sane near the horizon.
			var t := 500.0
			if dir.y < -0.001:
				t = minf(500.0, (rig.pivot.y - origin.y) / dir.y)
			hit = origin + dir * t
		out.append(hit)
	return out


## Control group contents (index 0..3).
func get_control_group(index: int) -> Array:
	if index < 0 or index >= GROUP_COUNT:
		return []
	return _groups[index].filter(func(e) -> bool: return Game.is_valid_entity(e))


func assign_control_group(index: int) -> void:
	if index < 0 or index >= GROUP_COUNT:
		return
	_groups[index] = _selection.filter(func(e) -> bool: return e.team == team)
	Events.control_group_assigned.emit(index)
	Audio.play_ui(&"select_unit")
	InputHub.rumble(0.3, 0.3, 0.1)


func recall_control_group(index: int, additive: bool = false) -> void:
	var g := get_control_group(index)
	if g.is_empty():
		return
	select(g, additive)
	Audio.play_ui(&"select_unit")


## Disables gameplay input while a full-screen UI (pause, tactical map) is open.
func set_input_enabled(enabled: bool) -> void:
	if enabled == _enabled:
		return
	_enabled = enabled
	if not enabled:
		_reset_transient(true)
		_set_mode(&"menu")
	else:
		_set_mode(&"normal")
		_suppress = true
	_update_prompts()


func is_input_enabled() -> bool:
	return _enabled


## True when the HUD may open the pause menu on `pause`: normal mode, and no
## cancel was consumed this frame (Escape is both cancel and pause on keyboard).
func can_pause() -> bool:
	return _enabled and mode == &"normal" and _mode_exit_frame != Engine.get_process_frames()


func get_prompts() -> Array:
	return _prompts.duplicate(true)


func get_last_command() -> Dictionary:
	return _last_command


func get_placement_state() -> Dictionary:
	return _placement.get_state() if _placement != null else {}


func get_radial_state() -> Dictionary:
	if _radial == null or not _radial.active:
		return {}
	return {id = _radial.id, title = _radial.title(), items = _radial.items(), highlighted = _radial.highlighted,
		depth = _radial.depth(), latched = _radial.latched}


func get_paint_state() -> Dictionary:
	return {active = _paint_active, center = _cursor, radius = _paint_radius}


func get_alert_positions() -> Array:
	return _alerts.map(func(a) -> Vector3: return a.pos)


func select_army(on_screen_only: bool = false) -> void:
	var army: Array = []
	for s in Game.units.get_squads(team):
		if _is_fighter(s) and _selectable(s) and (not on_screen_only or _on_screen(s.get_center())):
			army.append(s)
	if army.is_empty():
		return
	_set_selection(army)
	_feedback_select()


func select_all_of_type(def_id: StringName, on_screen_only: bool = true) -> void:
	var out: Array = []
	for s in Game.units.get_squads(team):
		if s.def_id == def_id and _selectable(s) and (not on_screen_only or _on_screen(s.get_center())):
			out.append(s)
	if out.is_empty():
		for b in Game.economy.get_buildings(team):
			if b.def_id == def_id and (not on_screen_only or _on_screen(b.get_center())):
				out.append(b)
	if not out.is_empty():
		_set_selection(out)
		_feedback_select()


func start_placement(def_id: StringName) -> void:
	if Defs.building(def_id).is_empty() or not _enabled:
		return
	_close_radial()
	_cancel_targeting()
	if _placement.active:
		_placement.end()
		Events.placement_ended.emit(false)
	_placement.begin(def_id)
	_rot_l_down = false
	_set_mode(&"placing")
	Events.placement_started.emit(def_id)
	_suppress = true


func cancel_placement() -> void:
	if _placement != null and _placement.active:
		_placement.end()
		Events.placement_ended.emit(false)
		if mode == &"placing" or mode == &"wall_drag":
			_set_mode(&"normal")


func open_command_radial() -> bool:
	var squads := _own_squads()
	if not squads.is_empty():
		_radial_context = squads
		_open_radial(&"command", "Orders", RadialItems.command_items(squads), &"radial_command")
		return true
	var blds := _own_buildings()
	if not blds.is_empty():
		var items: Array = RadialItems.building_items(blds[0])
		if items.is_empty():
			return false
		_radial_context = blds.filter(func(b) -> bool: return b.def_id == blds[0].def_id)
		_open_radial(&"building", blds[0].get_display_name(), items, &"radial_command")
		return true
	return false


func open_build_radial() -> bool:
	_radial_context = []
	_open_radial(&"build", "Build", RadialItems.build_items(team), &"radial_build")
	return true


## What the contextual command would do right now for the current selection and hover:
## {kind: &"none"|&"rally"|&"attack"|&"gather"|&"chop"|&"build"|&"repair"|&"farm"|&"dropoff"|
##        &"haul"|&"garrison"|&"move", label: String, target, tree_id: int}
func get_command_context() -> Dictionary:
	var ctx := {kind = &"none", label = "", target = null, tree_id = -1}
	var squads := _own_squads()
	if squads.is_empty():
		if _own_buildings().any(func(b) -> bool: return b.has_method("set_rally_point")):
			ctx.kind = &"rally"
			ctx.label = KIND_LABELS[&"rally"]
		return ctx
	var target = get_hovered()
	ctx.target = target
	ctx.tree_id = _hover_tree
	var best := KIND_PRIORITY.size()
	for s in squads:
		var k := _squad_action(s, target, _hover_tree)
		var idx := KIND_PRIORITY.find(k)
		if idx >= 0 and idx < best:
			best = idx
	if best < KIND_PRIORITY.size():
		ctx.kind = KIND_PRIORITY[best]
		ctx.label = KIND_LABELS[ctx.kind]
	return ctx


func get_debug_state() -> String:
	var hov := "-"
	if get_hovered() != null:
		hov = "%s(t%d)" % [_hovered.get_display_name(), _hovered.team]
	elif _hover_tree >= 0:
		hov = "tree#%d" % _hover_tree
	var extra := ""
	if _radial != null and _radial.active:
		extra += " radial=%s/%d hl=%d%s" % [_radial.id, _radial.depth(), _radial.highlighted, " latched" if _radial.latched else ""]
	if _placement != null and _placement.active:
		extra += " place=%s rot=%d %s %s" % [_placement.def_id, _placement.rot, "ok" if _placement.ok else "BAD", _placement.reason]
	if _paint_active:
		extra += " paint=%.1f" % _paint_radius
	if _cmd_down:
		extra += " facing=%s" % ("set" if _facing_set else "-")
	if _target_kind != &"":
		extra += " target=%s" % _target_kind
	return "input[%s] mode=%s%s sel=%d hover=%s cursor=(%.1f, %.1f) cam=(%.1f, %.1f) zoom=%.1f yaw=%.0f groups=%s ctx=%s%s" % [
		InputHub.device, mode, "" if _enabled else "(disabled)", _selection.size(), hov, _cursor.x, _cursor.z,
		rig.pivot.x if rig else 0.0, rig.pivot.z if rig else 0.0, rig.zoom if rig else 0.0,
		rad_to_deg(rig.yaw) if rig else 0.0,
		str([get_control_group(0).size(), get_control_group(1).size(), get_control_group(2).size()]),
		get_command_context().kind, extra]


# ---------------------------------------------------------------------------
# Frame loop
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	if rig == null or Game.world == null:
		return
	_now += delta
	_prune()
	_update_camera(delta)
	_update_cursor(delta)
	if _enabled:
		_update_hover()
		_handle_input(delta)
		if _placement.active:
			_placement.update(delta, _cursor)
	_update_prompts()
	_draw_overlay(delta)


func _input(event: InputEvent) -> void:
	if event is InputEventMouse:
		_mouse_pos = event.position
	if not _enabled or rig == null or get_tree().paused:
		return
	if event is InputEventMouseButton and event.pressed:
		var wheel := 0
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			wheel = 1
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			wheel = -1
		if wheel != 0 and not _pointer_over_ui():
			if mode == &"placing":
				_placement.rotate(wheel)
			elif mode == &"normal" or mode == &"ability_target" or mode == &"wall_drag":
				var toward = _mouse_ground()
				rig.zoom_step(float(wheel) * maxf(event.factor, 1.0), toward)
	elif event is InputEventKey and event.pressed and not event.echo and mode == &"radial":
		var code: int = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
		var idx := code - KEY_1
		if idx >= 0 and idx < 9:
			_radial_shortcut(idx)
			get_viewport().set_input_as_handled()


func _prune() -> void:
	var before := _selection.size()
	_selection = _selection.filter(func(e) -> bool: return Game.is_valid_entity(e))
	if _selection.size() != before:
		Events.selection_changed.emit(_selection.duplicate())
	for i in GROUP_COUNT:
		var g: Array = _groups[i]
		for j in range(g.size() - 1, -1, -1):
			if not Game.is_valid_entity(g[j]):
				g.remove_at(j)
	if _hovered != null and not Game.is_valid_entity(_hovered):
		_hovered = null
		Events.hover_changed.emit(null)


# ---------------------------------------------------------------------------
# Camera
# ---------------------------------------------------------------------------

func _update_camera(delta: float) -> void:
	var pan := Vector2.ZERO
	var rot := 0.0
	var zoom_in := 0.0
	if _enabled:
		var gp := InputHub.is_gamepad()
		var ls := InputHub.get_stick(&"cam_left", &"cam_right", &"cam_up", &"cam_down")
		pan = Vector2(ls.x, -ls.y)
		if not gp and Input.is_key_pressed(KEY_CTRL):
			pan = Vector2.ZERO
		if _pan_locked:
			pan = Vector2.ZERO
		var rs := InputHub.get_stick(&"cam_rotate_left", &"cam_rotate_right", &"cam_zoom_in", &"cam_zoom_out")
		# Favour the dominant axis so orbiting doesn't creep the zoom (and vice versa).
		if absf(rs.x) > absf(rs.y) * 2.0:
			rs.y = 0.0
		elif absf(rs.y) > absf(rs.x) * 2.0:
			rs.x = 0.0
		if mode != &"radial":
			rot = rs.x
			zoom_in = -rs.y
		if not gp:
			pan += _edge_scroll()
			_middle_drag()
		if pan.length() > 1.0:
			pan = pan.normalized()
	rig.update(delta, pan, rot, zoom_in)


func _edge_scroll() -> Vector2:
	if Game.headless or not bool(InputHub.get_setting("edge_scroll", true)) or _mmb_grab != null:
		return Vector2.ZERO
	var win := get_window()
	if win == null or not win.has_focus():
		return Vector2.ZERO
	var size := _vp_size()
	var m := _mouse_pos
	if m.x < -1.0 or m.y < -1.0 or m.x > size.x + 1.0 or m.y > size.y + 1.0:
		return Vector2.ZERO
	var edge := 5.0
	var v := Vector2.ZERO
	if m.x <= edge:
		v.x = -1.0
	elif m.x >= size.x - edge:
		v.x = 1.0
	if m.y <= edge:
		v.y = 1.0
	elif m.y >= size.y - edge:
		v.y = -1.0
	return v


func _middle_drag() -> void:
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE):
		_mmb_grab = null
		return
	var g = _mouse_ground()
	if not (g is Vector3):
		return
	if _mmb_grab == null:
		_mmb_grab = g
		return
	var grab: Vector3 = _mmb_grab
	var d: Vector3 = grab - g
	if d.length() > 0.01:
		rig.nudge(d)


func _on_shake(strength: float, pos: Vector3) -> void:
	if rig != null:
		rig.add_shake(strength, pos)


# ---------------------------------------------------------------------------
# Cursor & hover
# ---------------------------------------------------------------------------

func _vp_size() -> Vector2:
	if is_inside_tree():
		return get_viewport().get_visible_rect().size
	return Vector2(1920, 1080)


func _mouse_ground():
	if camera == null or not camera.is_inside_tree():
		return null
	var hit = Game.world.raycast_ground(camera.project_ray_origin(_mouse_pos), camera.project_ray_normal(_mouse_pos))
	return hit if hit is Vector3 else null


func _update_cursor(delta: float) -> void:
	var size := _vp_size()
	if InputHub.is_gamepad():
		_cursor_screen = size * 0.5
		var hit = Game.world.raycast_ground(camera.global_position, -camera.global_transform.basis.z)
		if hit is Vector3 and (hit as Vector3).distance_to(rig.pivot) < rig.zoom:
			_cursor = hit
		else:
			_cursor = rig.pivot
	else:
		_cursor_screen = _mouse_pos
		var g = _mouse_ground()
		if g is Vector3:
			_cursor = Game.world.clamp_to_map(g, 0.5)
	if cursor_override is Vector3:
		_cursor = Game.world.snap_to_ground(cursor_override)
		if camera.is_inside_tree() and not camera.is_position_behind(_cursor):
			_cursor_screen = camera.unproject_position(_cursor)
	# Visual reticle eases toward what it is magnetised to.
	var target_pos := _cursor
	var target_r := 1.3 + rig.zoom * 0.03
	var hov = get_hovered()
	if hov != null and mode != &"placing" and mode != &"wall_drag":
		target_pos = hov.get_center()
		target_r = float(hov.get_radius()) + 0.6
	elif _hover_tree >= 0:
		target_pos = Game.world.get_tree_pos(_hover_tree)
		target_r = 1.6
	var k := 1.0 - exp(-20.0 * delta) if delta > 0.0 else 1.0
	_reticle_pos = _reticle_pos.lerp(target_pos, k)
	_reticle_radius = lerpf(_reticle_radius, target_r, k)


func _update_hover() -> void:
	var best = null
	var tree := -1
	if mode == &"normal" or (mode == &"ability_target" and _target_kind == &"attack_move"):
		if not _pointer_over_ui():
			best = _pick_entity()
		if best == null and mode == &"normal" and _own_squads().any(_is_worker):
			tree = Game.world.find_nearest_tree(_cursor, 2.5)
			if tree >= 0 and not Game.world.is_explored(team, Game.world.get_tree_pos(tree)):
				tree = -1
	_hover_tree = tree
	if best != _hovered:
		_hovered = best
		Events.hover_changed.emit(best)


func _pick_entity():
	var gp := InputHub.is_gamepad()
	var snap := 0.6
	if gp:
		snap = clampf(float(InputHub.get_setting("cursor_magnetism", 0.6)), 0.0, 1.0) * (1.5 + rig.zoom * 0.085)
	var have_squads := false
	var have_workers := false
	var have_fighters := false
	var have_carts := false
	for e in _selection:
		if e.team == team and e.entity_kind == &"squad":
			have_squads = true
			have_workers = have_workers or _is_worker(e)
			have_fighters = have_fighters or _is_fighter(e)
			have_carts = have_carts or _is_cart(e)
	var candidates: Array = Game.units.query_squads(_cursor, snap + 1.0)
	candidates.append_array(Game.economy.query_buildings(_cursor, snap + 1.0))
	for n in Game.economy.get_resource_nodes():
		if n.get_center().distance_to(_cursor) <= snap + float(n.get_radius()) + 1.0:
			candidates.append(n)
	var best = null
	var best_score := 0.0
	for e in candidates:
		if not Game.is_valid_entity(e) or not _can_see(e):
			continue
		var c: Vector3 = e.get_center()
		var flat := Vector2(c.x - _cursor.x, c.z - _cursor.z).length()
		var d := maxf(0.0, flat - float(e.get_radius()))
		if d > snap:
			continue
		var w := 0.5
		var kind: StringName = e.entity_kind
		if kind == &"resource":
			w = 0.95 if have_workers else 0.3
		elif e.team == team:
			if kind == &"squad":
				w = 0.55 if have_squads else 1.0
			elif have_workers or have_carts or (have_fighters and int(e.def.get("garrison", 0)) > 0):
				w = 0.75
			else:
				w = 0.45 if have_squads else 0.8
		elif Game.is_enemy(team, e.team):
			w = 1.0 if have_squads else 0.55
		var score := w * (1.0 - d / (snap + 0.001)) * 0.6 + (0.6 * w if d <= 0.0 else 0.0) - flat * 0.004
		if e == _hovered:
			score += 0.12
		if score > best_score:
			best_score = score
			best = e
	return best


func _can_see(e) -> bool:
	if e is Node3D and not (e as Node3D).visible:
		return false
	if e.team == team:
		return true
	if e.entity_kind == &"squad":
		return Game.world.is_visible_to(team, e.get_center())
	return Game.world.is_explored(team, e.get_center())


func _selectable(e) -> bool:
	return not (e is Node3D) or (e as Node3D).visible


func _on_screen(pos: Vector3) -> bool:
	if camera == null or not camera.is_inside_tree() or camera.is_position_behind(pos):
		return false
	return Rect2(Vector2.ZERO, _vp_size()).has_point(camera.unproject_position(pos))


func _pointer_over_ui() -> bool:
	if InputHub.is_gamepad() or Game.headless or not is_inside_tree():
		return false
	return get_viewport().gui_get_hovered_control() != null


# ---------------------------------------------------------------------------
# Entity helpers
# ---------------------------------------------------------------------------

func _is_worker(e) -> bool:
	return e.entity_kind == &"squad" and e.def.get("category", &"") == &"worker"


func _is_cart(e) -> bool:
	return e.entity_kind == &"squad" and (e.def_id == &"supply_cart" or e.def.has("cargo"))


func _is_fighter(e) -> bool:
	if e.entity_kind != &"squad":
		return false
	var cat: StringName = e.def.get("category", &"")
	return cat != &"worker" and cat != &"support"


func _can_fight(e) -> bool:
	return e.def.has("melee") or e.def.has("ranged")


func _own_squads() -> Array:
	return _selection.filter(func(e) -> bool: return e.team == team and e.entity_kind == &"squad")


func _own_buildings() -> Array:
	return _selection.filter(func(e) -> bool: return e.team == team and e.entity_kind == &"building")


func _own_workers() -> Array:
	return _selection.filter(func(e) -> bool: return e.team == team and _is_worker(e))


## Which order one squad gets for a contextual command on `target` (may be null).
func _squad_action(s, target, tree_id: int) -> StringName:
	if target == null:
		if tree_id >= 0 and _is_worker(s):
			return &"chop"
		return &"move"
	var kind: StringName = target.entity_kind
	if kind == &"resource":
		return &"gather" if _is_worker(s) else &"move"
	if Game.is_enemy(team, target.team):
		return &"attack" if _can_fight(s) else &"none"
	if kind == &"building" and target.team == team:
		var tdef: Dictionary = target.def
		var built: bool = target.get("is_constructed") != false
		if _is_worker(s):
			if not built:
				return &"build"
			if target.get_health_fraction() < 0.995:
				return &"repair"
			if tdef.has("worker_slots") or tdef.has("produces"):
				return &"farm"
			var carried = s.get("carried")
			if carried is Dictionary and float(carried.get("amount", 0.0)) > 0.0 and carried.get("kind", &"") in tdef.get("dropoff", []):
				return &"dropoff"
			return &"move"
		if _is_cart(s) and built and float(tdef.get("supply_radius", 0.0)) > 0.0:
			return &"haul"
		if _is_fighter(s) and built and int(tdef.get("garrison", 0)) > 0:
			return &"garrison"
	return &"move"


# ---------------------------------------------------------------------------
# Selection
# ---------------------------------------------------------------------------

func _set_selection(next: Array) -> void:
	if next == _selection:
		return
	_selection = next
	Events.selection_changed.emit(_selection.duplicate())


func _feedback_select() -> void:
	Audio.play_ui(&"select_unit")
	InputHub.rumble(0.14, 0.0, 0.05)


func _feedback_error(text: String = "") -> void:
	Audio.play_ui(&"error")
	InputHub.rumble(0.45, 0.1, 0.1)
	if text != "":
		Events.alert.emit(&"info", text, Vector3.ZERO)


## Group pick rule: fighters beat workers/carts when mixed; buildings only when alone.
func _filter_group(entities: Array) -> Array:
	var squads := entities.filter(func(e) -> bool: return e.entity_kind == &"squad")
	if squads.is_empty():
		return entities.filter(func(e) -> bool: return e.entity_kind == &"building")
	var fighters := squads.filter(_is_fighter)
	return fighters if not fighters.is_empty() else squads


func _tap_select(additive: bool) -> void:
	var e = get_hovered()
	if e == null or e.entity_kind == &"resource":
		# Clicking empty ground clears the selection with the mouse; on the pad Circle does that.
		if not InputHub.is_gamepad() and not additive:
			deselect()
		_last_tap_time = -10.0
		return
	var own: bool = e.team == team
	var double_tap: bool = own and not additive and _now - _last_tap_time <= DOUBLE_TAP and _last_tap_def == e.def_id
	_last_tap_time = _now
	_last_tap_def = e.def_id
	if double_tap:
		_last_tap_time = -10.0
		select_all_of_type(e.def_id, true)
		return
	if additive and own:
		var next := _selection.filter(func(x) -> bool: return x.team == team)
		if next.has(e):
			next.erase(e)
		else:
			next.append(e)
		_set_selection(next)
	else:
		_set_selection([e])
	_feedback_select()


func _finish_paint(additive: bool) -> void:
	var found: Array = []
	for s in Game.units.query_squads(_cursor, _paint_radius, team):
		var c: Vector3 = s.get_center()
		if _selectable(s) and Vector2(c.x - _cursor.x, c.z - _cursor.z).length() <= _paint_radius:
			found.append(s)
	if found.is_empty():
		for b in Game.economy.query_buildings(_cursor, _paint_radius, team):
			var c2: Vector3 = b.get_center()
			if Vector2(c2.x - _cursor.x, c2.z - _cursor.z).length() <= _paint_radius:
				found.append(b)
	_apply_group_pick(found, additive)


func _finish_box(additive: bool) -> void:
	var r := Rect2(_sel_start, _mouse_pos - _sel_start).abs()
	var found: Array = []
	for s in Game.units.get_squads(team):
		if _selectable(s) and _screen_in(r, s.get_center()):
			found.append(s)
	if found.is_empty():
		for b in Game.economy.get_buildings(team):
			if _screen_in(r, b.get_center()):
				found.append(b)
	_apply_group_pick(found, additive)


func _screen_in(r: Rect2, pos: Vector3) -> bool:
	if camera.is_position_behind(pos):
		return false
	return r.has_point(camera.unproject_position(pos))


func _apply_group_pick(found: Array, additive: bool) -> void:
	var picked := _filter_group(found)
	if picked.is_empty():
		if not additive and not InputHub.is_gamepad():
			deselect()
		return
	if additive:
		var merged := _selection.filter(func(x) -> bool: return x.team == team)
		for e in picked:
			if not merged.has(e):
				merged.append(e)
		picked = _filter_group(merged)
	_set_selection(picked)
	_feedback_select()


func _group_center(entities: Array) -> Vector3:
	var c := Vector3.ZERO
	for e in entities:
		c += e.get_center()
	return c / maxf(1.0, float(entities.size()))


# ---------------------------------------------------------------------------
# Input dispatch
# ---------------------------------------------------------------------------

func _jp(action: StringName) -> bool:
	return Input.is_action_just_pressed(action)


func _held(action: StringName) -> bool:
	return Input.is_action_pressed(action)


## `select` / `command` presses coming from the mouse are ignored over HUD controls.
func _click(action: StringName) -> bool:
	return Input.is_action_just_pressed(action) and not _pointer_over_ui()


func _handle_input(delta: float) -> void:
	if _suppress:
		for a in GAMEPLAY_BUTTONS:
			if _held(a):
				return
		_suppress = false
	match mode:
		&"radial":
			_input_radial(delta)
		&"placing", &"wall_drag":
			_input_placement()
			_input_camera_jumps()
		&"ability_target":
			_input_targeting()
			_input_camera_jumps()
		&"normal":
			_input_normal(delta)
			_input_camera_jumps()


func _input_normal(delta: float) -> void:
	var gp := InputHub.is_gamepad()
	var additive := _held(&"modifier")
	_pan_locked = false

	if _jp(&"radial_command"):
		_clear_holds()
		if not open_command_radial() and not _selection.is_empty():
			_feedback_error()
		return
	if _jp(&"radial_build"):
		_clear_holds()
		open_build_radial()
		return

	if _jp(&"cancel"):
		if _cmd_down or _sel_down:
			_clear_holds()
			_mode_exit_frame = Engine.get_process_frames()
		elif gp or not Input.is_action_just_pressed(&"pause"):
			# On keyboard Escape is also `pause`: the HUD opens its menu, the selection stays.
			if not _selection.is_empty():
				deselect()
				Audio.play_ui(&"select_unit")

	# --- select: tap / hold-to-paint (pad) / drag box (mouse) ---
	if _click(&"select") and not _cmd_down:
		_sel_down = true
		_sel_t0 = _now
		_sel_start = _mouse_pos
		_paint_active = false
		_box_active = false
	if _sel_down:
		if gp:
			if not _paint_active and _now - _sel_t0 >= float(InputHub.get_setting("hold_time", 0.25)):
				_paint_active = true
				_paint_radius = 2.5
				InputHub.rumble(0.1, 0.0, 0.04)
			elif _paint_active:
				var cap := 9.0 + rig.zoom * 0.5
				_paint_radius = minf(cap, _paint_radius + (5.0 + rig.zoom * 0.24) * delta)
		elif not _box_active and _mouse_pos.distance_to(_sel_start) > BOX_DRAG_PX:
			_box_active = true
		if not _held(&"select"):
			if _paint_active:
				_finish_paint(additive)
			elif _box_active:
				_finish_box(additive)
			else:
				_tap_select(additive)
			_sel_down = false
			_paint_active = false
			_box_active = false

	# --- contextual command (press = targets, release = ground move with facing) ---
	if _click(&"command") and not _sel_down:
		_command_pressed(additive)
	if _cmd_down:
		_update_facing(gp)
		if not _held(&"command"):
			var facing = _facing_dir if _facing_set else null
			_issue_ground_move(_own_squads(), _cmd_anchor, facing, additive, &"move")
			_cmd_down = false
			_facing_set = false
			_pan_locked = false

	if _jp(&"attack_move") and not _own_squads().is_empty():
		if gp:
			_issue_attack_move(additive)
		else:
			_target_kind = &"attack_move"
			_set_mode(&"ability_target")
			return
	if _jp(&"stop"):
		_order_all(&"stop")

	if _jp(&"select_army"):
		if not gp or _now - _army_last <= DOUBLE_TAP:
			select_army(false)
			_army_last = -10.0
		else:
			select_army(true)
			_army_last = _now

	_input_groups(gp, additive)

	if _jp(&"next_idle_worker"):
		_next_idle_worker()


func _input_groups(gp: bool, modifier: bool) -> void:
	for i in GROUP_ACTIONS.size():
		var action := GROUP_ACTIONS[i]
		if _jp(action):
			if gp:
				if modifier:
					assign_control_group(i)
				else:
					_grp_down[i] = true
					_grp_t0[i] = _now
			elif Input.is_key_pressed(KEY_CTRL):
				assign_control_group(i)
			else:
				_recall_group(i, modifier)
		if _grp_down[i]:
			if _now - float(_grp_t0[i]) >= GROUP_HOLD:
				_grp_down[i] = false
				assign_control_group(i)
			elif not _held(action):
				_grp_down[i] = false
				_recall_group(i, false)


func _recall_group(i: int, additive: bool) -> void:
	var g := get_control_group(i)
	if g.is_empty():
		_grp_last[i] = -10.0
		return
	recall_control_group(i, additive)
	if _now - float(_grp_last[i]) <= DOUBLE_TAP:
		focus_on(_group_center(g))
		_grp_last[i] = -10.0
	else:
		_grp_last[i] = _now


func _input_camera_jumps() -> void:
	if _jp(&"jump_to_alert"):
		if _alerts.is_empty():
			Audio.play_ui(&"error")
		else:
			if _now - _alert_last_jump > 5.0:
				_alert_cycle = 0
			_alert_cycle = _alert_cycle % _alerts.size()
			focus_on(_alerts[_alert_cycle].pos)
			_alert_cycle += 1
			_alert_last_jump = _now
	if _jp(&"go_home"):
		var keep = Game.economy.get_keep(team)
		if Game.is_valid_entity(keep):
			focus_on(keep.get_center())
			if mode == &"normal" and _now - _home_last <= DOUBLE_TAP:
				_set_selection([keep])
				_feedback_select()
			_home_last = _now
		else:
			Audio.play_ui(&"error")


func _next_idle_worker() -> void:
	var idle: Array = Game.economy.get_idle_workers(team).filter(func(e) -> bool: return Game.is_valid_entity(e))
	if idle.is_empty():
		_feedback_error("No idle workers")
		return
	_idle_index = (_idle_index + 1) % idle.size()
	var w = idle[_idle_index]
	_set_selection([w])
	focus_on(w.get_center())
	_feedback_select()


func _clear_holds() -> void:
	_sel_down = false
	_paint_active = false
	_box_active = false
	_cmd_down = false
	_facing_set = false
	_pan_locked = false
	_rot_l_down = false
	for i in _grp_down.size():
		_grp_down[i] = false


func _reset_transient(cancel_modes: bool) -> void:
	_clear_holds()
	_close_radial()
	if cancel_modes:
		_cancel_targeting()
		if _placement != null and _placement.active:
			_placement.end()
			Events.placement_ended.emit(false)
		if mode != &"menu":
			_set_mode(&"normal")
	elif mode == &"radial":
		_set_mode(&"normal")


func _set_mode(m: StringName) -> void:
	if m == mode:
		return
	if mode != &"normal" and mode != &"menu":
		_mode_exit_frame = Engine.get_process_frames()
	mode = m
	mode_changed.emit(m)


func _on_pause_changed(paused: bool) -> void:
	if paused:
		_reset_transient(false)
	else:
		_suppress = true


func _on_match_ended(_winner: int, _reason: String) -> void:
	_reset_transient(true)


func _on_alert(_kind: StringName, _text: String, pos: Vector3) -> void:
	if pos == Vector3.ZERO:
		return
	_alerts.push_front({pos = pos, time = _now})
	if _alerts.size() > MAX_ALERTS:
		_alerts.resize(MAX_ALERTS)
	_alert_cycle = 0


# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------

func _command_pressed(queue: bool) -> void:
	var squads := _own_squads()
	if squads.is_empty():
		var blds := _own_buildings().filter(func(b) -> bool: return b.has_method("set_rally_point"))
		if blds.is_empty():
			return
		var rally := _cursor
		var hov = get_hovered()
		if hov != null and hov.entity_kind == &"resource":
			rally = hov.get_center()
		for b in blds:
			b.set_rally_point(rally)
		_confirm(&"rally", rally, hov, blds, queue, null)
		return
	var target = get_hovered()
	var all_move := true
	for s in squads:
		if _squad_action(s, target, _hover_tree) != &"move":
			all_move = false
			break
	if all_move and (target == null or target.entity_kind == &"squad"):
		# Ground move: issued on release so the facing can be set while held.
		_cmd_down = true
		_cmd_t0 = _now
		_cmd_anchor = _cursor
		_facing_set = false
		_facing_dir = Vector3.ZERO
		return
	_issue_contextual(squads, target, _hover_tree, queue)


func _update_facing(gp: bool) -> void:
	var held_for := _now - _cmd_t0
	if gp:
		if held_for < FACING_GRACE:
			return
		_pan_locked = true
		var v := Vector2(
			Input.get_action_raw_strength(&"cam_right") - Input.get_action_raw_strength(&"cam_left"),
			Input.get_action_raw_strength(&"cam_down") - Input.get_action_raw_strength(&"cam_up"))
		if v.length() > 0.4:
			_facing_dir = (rig.right() * v.x - rig.forward() * v.y).normalized()
			_facing_set = true
	else:
		var d := _cursor - _cmd_anchor
		d.y = 0.0
		if d.length() > 2.0:
			_facing_dir = d.normalized()
			_facing_set = true
		elif _facing_set and d.length() < 1.0:
			_facing_set = false


func _issue_contextual(squads: Array, target, tree_id: int, queue: bool) -> void:
	var movers: Array = []
	var acted: Dictionary = {}
	for s in squads:
		var k := _squad_action(s, target, tree_id)
		match k:
			&"attack":
				s.order(&"attack", {target = target}, queue)
			&"gather", &"build", &"repair", &"farm":
				Game.economy.assign_worker(s, target)
			&"chop":
				Game.economy.assign_worker(s, {tree_id = tree_id})
			&"dropoff":
				s.order(&"dropoff", {building = target}, queue)
			&"haul":
				s.order(&"haul", {to = target}, queue)
			&"garrison":
				s.order(&"garrison", {building = target}, queue)
			&"move":
				movers.append(s)
			_:
				continue
		acted[k] = true
	var pos := _cursor
	if target != null:
		pos = target.get_center()
	elif tree_id >= 0:
		pos = Game.world.get_tree_pos(tree_id)
	if not movers.is_empty():
		var dest := _cursor
		if target != null and target.has_method("get_approach_point"):
			dest = target.get_approach_point(_group_center(movers))
		_plan_and_order(movers, dest, null, queue, &"move")
	var headline: StringName = &"none"
	for k in KIND_PRIORITY:
		if acted.has(k):
			headline = k
			break
	if headline == &"none":
		_feedback_error()
		return
	_confirm(headline, pos, target, squads, queue, null, tree_id)


func _issue_ground_move(squads: Array, dest: Vector3, facing, queue: bool, type: StringName) -> void:
	if squads.is_empty():
		return
	var dir = _plan_and_order(squads, dest, facing, queue, type)
	_confirm(type, dest, null, squads, queue, dir)


func _issue_attack_move(queue: bool) -> void:
	var squads := _own_squads()
	if squads.is_empty():
		return
	var target = get_hovered()
	if target != null and target.entity_kind != &"resource" and Game.is_enemy(team, target.team):
		_issue_contextual(squads, target, -1, queue)
		return
	_issue_ground_move(squads, _cursor, null, queue, &"attack_move")


## Orders `squads` to an arrangement around dest. Returns the facing used.
func _plan_and_order(squads: Array, dest: Vector3, facing, queue: bool, type: StringName) -> Vector3:
	var dir: Vector3 = facing if facing is Vector3 else Planner.march_direction(squads, dest, rig.forward())
	for e in Planner.plan(squads, dest, dir):
		var p: Vector3 = Game.world.snap_to_ground(Game.world.clamp_to_map(e.pos))
		var args := {pos = p}
		if type == &"move":
			args.facing = dir
		e.squad.order(type, args, queue)
	return dir


func _order_all(type: StringName) -> void:
	var squads := _own_squads()
	if squads.is_empty():
		return
	for s in squads:
		s.order(type, {}, false)
	_confirm(type, _group_center(squads), null, squads, false, null)


func _confirm(kind: StringName, pos: Vector3, target, squads: Array, queue: bool, facing, tree_id: int = -1) -> void:
	var color := COL_MOVE
	var sound: StringName = &"order_move"
	var radius := 1.6
	match kind:
		&"attack", &"attack_move", &"ability":
			color = COL_ATTACK
			sound = &"order_attack"
		&"gather", &"chop", &"build", &"repair", &"farm", &"dropoff", &"haul", &"rally":
			color = COL_WORK
		&"stop", &"hold":
			color = COL_NEUTRAL
	if target != null and Game.is_valid_entity(target):
		radius = float(target.get_radius()) + 0.6
	if Game.vfx != null and kind != &"stop" and kind != &"hold":
		Game.vfx.ping(pos, color, radius)
	Audio.play_ui(sound)
	if kind == &"attack" or kind == &"attack_move":
		InputHub.rumble(0.2, 0.3, 0.09)
	else:
		InputHub.rumble(0.22, 0.05, 0.07)
	_last_command = {kind = kind, pos = pos, target = target, squads = squads, queued = queue, facing = facing, tree_id = tree_id}
	command_issued.emit(_last_command)


# ---------------------------------------------------------------------------
# Targeting mode (point abilities, keyboard attack-move)
# ---------------------------------------------------------------------------

func _input_targeting() -> void:
	var gp := InputHub.is_gamepad()
	if _jp(&"cancel") or (not gp and _click(&"command")):
		_cancel_targeting()
		return
	var confirm := _click(&"select") or (gp and _jp(&"command"))
	if _target_kind == &"attack_move" and gp and _jp(&"attack_move"):
		confirm = true
	if not confirm:
		return
	var queue := _held(&"modifier")
	if _target_kind == &"attack_move":
		_issue_attack_move(queue)
	else:
		var id: StringName = _target_ability.get("id", &"")
		var used := 0
		for s in _own_squads():
			if _squad_has_ready(s, id) and s.use_ability(id, _cursor):
				used += 1
		if used > 0:
			_confirm(&"ability", _cursor, null, _own_squads(), false, null)
			_last_command.ability = id
		else:
			_feedback_error()
	_cancel_targeting()
	_suppress = true


func _cancel_targeting() -> void:
	_target_kind = &""
	_target_ability = {}
	if mode == &"ability_target":
		_set_mode(&"normal")


func _squad_has_ready(s, id: StringName) -> bool:
	if not s.has_method("get_abilities"):
		return false
	for a in s.get_abilities():
		if a.get("id", &"") == id:
			return bool(a.get("ready", false))
	return false


# ---------------------------------------------------------------------------
# Radial menus
# ---------------------------------------------------------------------------

func _open_radial(id: StringName, title: String, items: Array, trigger: StringName) -> void:
	_clear_holds()
	_radial_trigger = trigger
	_radial_anchor = _mouse_pos
	_radial.open(id, title, items)
	_radial_gen = _radial.generation
	_set_mode(&"radial")
	InputHub.rumble(0.08, 0.0, 0.03)


func _close_radial() -> void:
	if _radial != null and _radial.active:
		_radial.close(-1)
	if mode == &"radial":
		_set_mode(&"normal")


func _input_radial(delta: float) -> void:
	if not _radial.active:
		_set_mode(&"normal")
		return
	var gp := InputHub.is_gamepad()
	var before: int = _radial.highlighted
	if gp:
		var v := Vector2(
			Input.get_action_raw_strength(&"cam_rotate_right") - Input.get_action_raw_strength(&"cam_rotate_left"),
			Input.get_action_raw_strength(&"cam_zoom_out") - Input.get_action_raw_strength(&"cam_zoom_in"))
		_radial.aim(v, delta, true)
	else:
		if _radial.generation != _radial_gen:
			_radial_anchor = _mouse_pos
		_radial.aim((_mouse_pos - _radial_anchor) / 70.0, delta, false)
	_radial_gen = _radial.generation
	if _radial.highlighted != before and _radial.highlighted >= 0:
		InputHub.rumble(0.07, 0.0, 0.02)

	if _jp(&"cancel") or (not gp and _jp(&"command")):
		if _radial.back():
			_set_mode(&"normal")
			_suppress = true
		return
	var result := {}
	if not _radial.latched:
		if not _held(_radial_trigger):
			result = _radial.choose()
	elif _jp(&"select") or (gp and _jp(&"command")) or _jp(_radial_trigger):
		result = _radial.choose()
	if not result.is_empty():
		_radial_result(result)


func _radial_shortcut(index: int) -> void:
	if not _radial.active or index >= _radial.items().size():
		return
	if _radial.item_at(index).get("empty", false):
		return
	_radial.set_highlight(index)
	_radial.latched = true
	_radial_result(_radial.choose())


func _radial_result(result: Dictionary) -> void:
	var radial_id: StringName = _radial.id
	match result.result:
		&"submenu", &"none":
			return
		&"disabled":
			var why: String = result.item.get("reason", "")
			Audio.play_ui(&"error")
			InputHub.rumble(0.45, 0.1, 0.1)
			if why != "":
				Events.alert.emit(&"not_enough" if why.begins_with("Not enough") else &"info", why, Vector3.ZERO)
			if not _radial.active:
				_set_mode(&"normal")
			return
		&"cancel":
			_set_mode(&"normal")
			return
	_set_mode(&"normal")
	_suppress = true
	_radial_chosen(radial_id, result.item)


func _radial_chosen(radial_id: StringName, item: Dictionary) -> void:
	var id: StringName = item.get("id", &"")
	match item.get("kind", &""):
		&"formation":
			for s in _radial_squads():
				s.set_formation(id)
			_ack()
		&"stance":
			for s in _radial_squads():
				s.set_stance(id)
			_ack()
		&"order":
			_order_all(id)
		&"ability":
			if item.get("target", &"none") == &"point":
				_target_kind = &"ability"
				_target_ability = item
				_set_mode(&"ability_target")
			else:
				var used := 0
				for s in _radial_squads():
					if _squad_has_ready(s, id) and s.use_ability(id):
						used += 1
				if used > 0:
					_ack()
				else:
					_feedback_error()
		&"building_action":
			var times := 5 if _held(&"modifier") else 1
			var done := 0
			for b in _radial_context:
				if not Game.is_valid_entity(b):
					continue
				for i in times:
					if b.do_action(id):
						done += 1
					else:
						break
			if done > 0:
				_ack()
			else:
				Audio.play_ui(&"error")
				InputHub.rumble(0.45, 0.1, 0.1)
		&"build":
			start_placement(id)
		_:
			if radial_id == &"build":
				start_placement(id)


func _radial_squads() -> Array:
	return _radial_context.filter(func(e) -> bool: return Game.is_valid_entity(e) and e.entity_kind == &"squad")


func _ack() -> void:
	Audio.play_ui(&"order_move")
	InputHub.rumble(0.2, 0.05, 0.06)


# ---------------------------------------------------------------------------
# Placement
# ---------------------------------------------------------------------------

func _input_placement() -> void:
	var gp := InputHub.is_gamepad()
	if not _placement.active:
		_set_mode(&"normal")
		return
	if _jp(&"cancel") or (not gp and _click(&"command")):
		if _placement.in_wall_drag():
			_placement.wall_from = null
			_set_mode(&"placing")
		else:
			_placement.end()
			Events.placement_ended.emit(false)
			_set_mode(&"normal")
			_suppress = true
		return
	# Rotation. On the pad L1 doubles as "keep placing": a tap rotates, holding it through a
	# confirm does not.
	if gp:
		if _jp(&"rotate_right"):
			_placement.rotate(1)
		if _jp(&"rotate_left"):
			_rot_l_down = true
			_rot_l_used = false
		if _rot_l_down and not _held(&"rotate_left"):
			_rot_l_down = false
			if not _rot_l_used:
				_placement.rotate(-1)
	else:
		if _jp(&"rotate_right"):
			_placement.rotate(1)
		if _jp(&"rotate_left"):
			_placement.rotate(-1)

	if not (_click(&"select") or (gp and _jp(&"command"))):
		return
	_placement.update(0.0, _cursor)
	var repeat := _held(&"modifier")
	if repeat:
		_rot_l_used = true
	if not _placement.ok:
		Audio.play_ui(&"error")
		InputHub.rumble(0.5, 0.15, 0.12)
		Events.alert.emit(&"cant_place", _placement.reason if _placement.reason != "" else "Cannot build here", _placement.pos)
		return
	var builders := _own_workers()
	var def_id: StringName = _placement.def_id
	if _placement.is_line:
		if _placement.wall_from == null:
			_placement.wall_from = _placement.pos
			_set_mode(&"wall_drag")
			Audio.play_ui(&"select_unit")
			InputHub.rumble(0.15, 0.2, 0.06)
			return
		var from: Vector3 = _placement.wall_from
		var to: Vector3 = _placement.pos
		var built: Array = Game.economy.request_wall_line(def_id, team, from, to, builders)
		_placement.wall_from = to     # chain the next stretch from here
		_placement.wall_preview = {}
		if not built.is_empty():
			_place_feedback(to)
		_last_command = {kind = &"build_wall", pos = to, target = null, squads = builders, queued = false, facing = null,
			def_id = def_id, from = from, built = built}
		command_issued.emit(_last_command)
		return
	var b = Game.economy.request_build(def_id, team, _placement.pos, _placement.rot, builders)
	if b == null:
		Audio.play_ui(&"error")
		InputHub.rumble(0.5, 0.15, 0.12)
		return
	_place_feedback(_placement.pos)
	_last_command = {kind = &"build_place", pos = _placement.pos, target = b, squads = builders, queued = false,
		facing = null, def_id = def_id}
	command_issued.emit(_last_command)
	if not repeat:
		_placement.end()
		Events.placement_ended.emit(true)
		_set_mode(&"normal")
		_suppress = true


func _place_feedback(pos: Vector3) -> void:
	if Game.vfx != null:
		Game.vfx.ping(pos, COL_WORK, 2.0)
	Audio.play_ui(&"order_move")
	InputHub.rumble(0.2, 0.5, 0.12)


# ---------------------------------------------------------------------------
# Prompts
# ---------------------------------------------------------------------------

func _p(action: StringName, label: String, hold: bool = false) -> Dictionary:
	return {action = action, label = label, hold = hold}


func _build_prompts() -> Array:
	var out: Array = []
	if not _enabled:
		return out
	var gp := InputHub.is_gamepad()
	match mode:
		&"radial":
			if gp:
				out.append(_p(&"cam_rotate_left", "Choose"))
			if _radial.latched:
				out.append(_p(&"select", "Confirm"))
			else:
				out.append(_p(_radial_trigger, "Release to Confirm", true))
			out.append(_p(&"cancel", "Back" if _radial.depth() > 1 else "Cancel"))
		&"placing", &"wall_drag":
			var label := "Place"
			if _placement.is_line:
				label = "Finish Wall" if _placement.in_wall_drag() else "Start Wall"
			out.append(_p(&"select", label))
			if not _placement.is_line:
				out.append(_p(&"rotate_right", "Rotate"))
				out.append(_p(&"modifier", "Keep Placing", true))
			out.append(_p(&"cancel", "Cancel"))
		&"ability_target":
			var what := "Attack-Move" if _target_kind == &"attack_move" else String(_target_ability.get("name", "Use"))
			out.append(_p(&"select", what))
			out.append(_p(&"cancel", "Cancel"))
		&"normal":
			if _cmd_down:
				out.append(_p(&"command", "Release to Move", true))
				out.append(_p(&"cam_left" if gp else &"command", "Set Facing"))
				out.append(_p(&"cancel", "Cancel"))
				return out
			if _paint_active:
				out.append(_p(&"select", "Release to Select", true))
				out.append(_p(&"cancel", "Cancel"))
				return out
			var squads := _own_squads()
			var blds := _own_buildings()
			var hov = get_hovered()
			if not squads.is_empty():
				var ctx := get_command_context()
				if ctx.kind != &"none":
					out.append(_p(&"command", ctx.label))
				out.append(_p(&"attack_move", "Attack-Move"))
				out.append(_p(&"radial_command", "Orders", true))
			elif not blds.is_empty():
				out.append(_p(&"command", KIND_LABELS[&"rally"]))
				out.append(_p(&"radial_command", "Actions", true))
			if hov != null and hov.entity_kind != &"resource":
				out.append(_p(&"select", "Select" if hov.team == team else "Inspect"))
			elif _selection.is_empty():
				out.append(_p(&"select", "Select"))
			if gp and (squads.is_empty() or hov == null):
				out.append(_p(&"select", "Paint Select", true))
			if squads.is_empty():
				out.append(_p(&"select_army", "Select Army"))
			out.append(_p(&"radial_build", "Build", true))
			if not _selection.is_empty():
				out.append(_p(&"modifier", "Queue / Add", true))
				if gp:
					out.append(_p(&"cancel", "Deselect"))
	return out


func _update_prompts(force: bool = false) -> void:
	var next := _build_prompts()
	var key := "%s|%s" % [InputHub.device, str(next)]
	if key == _prompts_key and not force:
		return
	_prompts_key = key
	_prompts = next
	Events.prompts_changed.emit(next.duplicate(true))


# ---------------------------------------------------------------------------
# In-world feedback
# ---------------------------------------------------------------------------

func _draw_overlay(_delta: float) -> void:
	var o := _overlay
	o.begin_frame()
	var gp := InputHub.is_gamepad()
	var team_col := Game.team_color(team).lightened(0.25)
	var hov = get_hovered()
	var own_squads := _own_squads()

	# Selection rings, footprints, range rings, rally flags, order markers.
	var ranges := 0
	var show_orders := own_squads.size() <= 24
	for e in _selection:
		var c: Vector3 = e.get_center()
		var col := team_col if e.team == team else Game.team_color(e.team).lightened(0.2)
		if e.entity_kind == &"squad":
			var morale: float = clampf(float(e.get("morale")) / 100.0, 0.0, 1.0) if e.get("morale") != null else 1.0
			var style: int = o.Style.SELECT if e.team == team else o.Style.ALLY_SELECT
			o.decal(c, float(e.get_radius()) + 0.35, col, style, clampf(e.get_health_fraction(), 0.0, 1.0), morale)
			if e.team != team:
				continue
			var rng: Dictionary = e.def.get("ranged", {})
			if rng.has("range") and ranges < 6:
				ranges += 1
				o.circle(c, float(rng.range), Color(1, 1, 1, 0.28), 0.18, true)
			if show_orders:
				_draw_order(o, e, c)
		else:
			_draw_footprint(o, e, col)
			if e.team != team:
				continue
			var atk: Dictionary = e.def.get("attack", {})
			if atk.has("range") and ranges < 6:
				ranges += 1
				o.circle(c, float(atk.range), Color(1, 1, 1, 0.28), 0.18, true)
			var rally = e.get("rally_point")
			if rally is Vector3:
				o.line(c, rally, Color(team_col.r, team_col.g, team_col.b, 0.6), 0.16, true, 1.5)
				o.flag(rally, team_col)

	# Hover highlight.
	if hov != null and not _selection.has(hov):
		var hcol := COL_NEUTRAL
		if hov.entity_kind == &"resource":
			hcol = COL_WORK
		elif Game.is_enemy(team, hov.team):
			hcol = COL_ATTACK
		elif hov.team == team:
			hcol = team_col
		if hov.entity_kind == &"building":
			_draw_footprint(o, hov, Color(hcol.r, hcol.g, hcol.b, 0.7))
		else:
			o.decal(hov.get_center(), float(hov.get_radius()) + 0.5, hcol, o.Style.HOVER)

	# Paint selection.
	if _paint_active:
		o.disc_fill(_cursor, _paint_radius, Color(team_col.r, team_col.g, team_col.b, 0.13))
		o.circle(_cursor, _paint_radius, Color(team_col.r, team_col.g, team_col.b, 0.95), 0.28)
		var inside: Array = []
		for s in Game.units.query_squads(_cursor, _paint_radius, team):
			var sc: Vector3 = s.get_center()
			if _selectable(s) and Vector2(sc.x - _cursor.x, sc.z - _cursor.z).length() <= _paint_radius:
				inside.append(s)
		for s in _filter_group(inside):
			if not _selection.has(s):
				o.decal(s.get_center(), float(s.get_radius()) + 0.35, team_col, o.Style.HOVER)

	# Facing preview while the command button is held.
	if _cmd_down and not own_squads.is_empty():
		var dir: Vector3 = _facing_dir if _facing_set else Planner.march_direction(own_squads, _cmd_anchor, rig.forward())
		var acol := Color(COL_MOVE.r, COL_MOVE.g, COL_MOVE.b, 0.95 if _facing_set else 0.5)
		for entry in Planner.plan(own_squads, _cmd_anchor, dir):
			o.decal(entry.pos, maxf(0.9, float(entry.squad.get_radius()) * 0.8), acol, o.Style.MARKER)
		if _facing_set or _now - _cmd_t0 > FACING_GRACE:
			var width := maxf(3.0, Planner.frontage(own_squads) * 0.5)
			var side := Vector3(-dir.z, 0.0, dir.x)
			o.line(_cmd_anchor - side * width, _cmd_anchor + side * width, acol, 0.22)
			o.arrow(_cmd_anchor, dir, 4.0 + rig.zoom * 0.06, acol, 0.55)

	# Targeting.
	if mode == &"ability_target":
		if _target_kind == &"ability":
			var r := float(_target_ability.get("radius", 0.0))
			if r > 0.0:
				o.disc_fill(_cursor, r, Color(COL_ATTACK.r, COL_ATTACK.g, COL_ATTACK.b, 0.14))
				o.circle(_cursor, r, COL_ATTACK, 0.26)
			for s in own_squads:
				o.line(s.get_center(), _cursor, Color(COL_ATTACK.r, COL_ATTACK.g, COL_ATTACK.b, 0.3), 0.14, true)
	_placement.draw(o)

	# Reticle: always on the pad; with the mouse only when aiming something.
	var aiming := mode == &"ability_target" or mode == &"placing" or mode == &"wall_drag"
	if _enabled and (gp or aiming) and mode != &"menu":
		var style: int = o.Style.RETICLE
		var rcol := COL_NEUTRAL
		var pos := _reticle_pos
		var radius := _reticle_radius
		if mode == &"placing" or mode == &"wall_drag":
			style = o.Style.BUILD
			rcol = COL_MOVE if _placement.ok else COL_ATTACK
			pos = _cursor
			radius = 0.9
		elif mode == &"ability_target":
			style = o.Style.ATTACK
			rcol = COL_ATTACK
			pos = _cursor if hov == null else pos
		elif _paint_active:
			pos = _cursor
		elif hov != null:
			var ctx := get_command_context()
			if hov.entity_kind == &"resource":
				style = o.Style.GATHER
				rcol = COL_WORK
			elif Game.is_enemy(team, hov.team):
				rcol = COL_ATTACK
				if ctx.kind == &"attack":
					style = o.Style.ATTACK
			elif ctx.kind == &"build" or ctx.kind == &"repair":
				style = o.Style.BUILD
				rcol = COL_WORK
			else:
				style = o.Style.FRIENDLY
				rcol = team_col if hov.team == team else COL_NEUTRAL
		elif _hover_tree >= 0:
			style = o.Style.GATHER
			rcol = COL_WORK
		o.decal(pos, radius, rcol, style, 1.0, 1.0, -rig.yaw)
	elif _hover_tree >= 0:
		o.decal(Game.world.get_tree_pos(_hover_tree), 1.6, COL_WORK, o.Style.GATHER)
	o.end_frame()

	_drag_box.set_box(_box_active, _sel_start, _mouse_pos)


func _draw_footprint(o: WorldOverlay, b, col: Color) -> void:
	var s: Vector2i = b.def.get("size", Vector2i.ONE)
	var half := Vector2(s.x, s.y) * World.CELL * 0.5
	if int(b.get("rot_steps")) % 2 == 1:
		half = Vector2(half.y, half.x)
	o.rect(b.get_center(), half + Vector2(0.3, 0.3), col, 0.24)
	if b.team == team and b.get_health_fraction() < 0.995:
		var h := clampf(b.get_health_fraction(), 0.0, 1.0)
		var left: Vector3 = b.get_center() + Vector3(-half.x, 0.0, half.y + 0.9)
		var full := half.x * 2.0
		o.line(left, left + Vector3(full, 0, 0), Color(0, 0, 0, 0.45), 0.3)
		o.line(left, left + Vector3(full * h, 0, 0), Color(0.9, 0.12, 0.08).lerp(Color(0.25, 0.9, 0.3), h), 0.3)


func _draw_order(o: WorldOverlay, squad, from: Vector3) -> void:
	var ord = squad.get_order()
	if not (ord is Dictionary):
		return
	var type: StringName = ord.get("type", &"idle")
	var dest = null
	var col := COL_MOVE
	match type:
		&"move":
			dest = ord.get("pos")
		&"attack_move":
			dest = ord.get("pos")
			col = COL_ATTACK
		&"attack":
			var t = ord.get("target")
			if Game.is_valid_entity(t) and _can_see(t):
				dest = t.get_center()
			col = COL_ATTACK
		&"gather", &"build", &"repair", &"dropoff", &"haul", &"garrison":
			col = COL_WORK
			for k in ["node", "building", "to"]:
				var t2 = ord.get(k)
				if t2 != null and Game.is_valid_entity(t2):
					dest = t2.get_center()
					break
	if not (dest is Vector3):
		return
	var d: Vector3 = dest
	if Vector2(d.x - from.x, d.z - from.z).length() < float(squad.get_radius()) + 1.0:
		return
	o.line(from, d, Color(col.r, col.g, col.b, 0.3), 0.14, false, 6.0)
	o.decal(d, 0.8, Color(col.r, col.g, col.b, 0.85), o.Style.MARKER)
