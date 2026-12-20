extends Node3D
## Camera rig for the PlayerController: a perspective camera on a ground pivot.
## The pivot glides over the terrain; the camera orbits it at `zoom` metres with
## a pitch that flattens as you zoom in. All motion is damped and frame-rate
## independent. The owner feeds it shaped input every frame through update().

const ZOOM_MIN := 18.0
const ZOOM_MAX := 90.0
const PITCH_NEAR := deg_to_rad(36.0)     # at ZOOM_MIN (flatter, more cinematic)
const PITCH_FAR := deg_to_rad(63.0)      # at ZOOM_MAX (steeper, more tactical)
const FOV := 42.0
const MAP_MARGIN := 2.0
const PAN_ACCEL := 9.0                   # 1/s velocity response
const ROT_SPEED := deg_to_rad(125.0)     # rad/s at full deflection
const ZOOM_RATE := 1.35                  # e-folds per second at full deflection
const SMOOTH := 14.0                     # 1/s follow response of the rendered state

var camera: Camera3D
var pivot: Vector3 = Vector3.ZERO        # rendered ground pivot
var yaw: float = 0.0                     # rendered yaw (0 = looking toward -Z)
var zoom: float = 46.0                   # rendered distance

var _t_pivot: Vector3 = Vector3.ZERO     # target (simulated) state
var _t_yaw: float = 0.0
var _t_zoom: float = 46.0
var _pan_vel: Vector2 = Vector2.ZERO     # m/s in world XZ
var _rot_vel: float = 0.0
var _zoom_vel: float = 0.0
var _focus_active: bool = false
var _focus_pos: Vector3 = Vector3.ZERO
var _trauma: float = 0.0
var _shake_time: float = 0.0
var _map_size: Vector2 = Vector2(256, 256)


func _init() -> void:
	camera = Camera3D.new()
	camera.name = "Camera"
	camera.fov = FOV
	camera.near = 0.5
	camera.far = 600.0
	add_child(camera)


func setup(start: Vector3, face_yaw: float = 0.0) -> void:
	if Game.world != null:
		_map_size = Game.world.map_size
	_t_yaw = face_yaw
	yaw = face_yaw
	snap_to(start)
	camera.current = true


## Instantly places the pivot (no glide).
func snap_to(pos: Vector3) -> void:
	_t_pivot = _clamp(pos)
	_t_pivot.y = _ground(_t_pivot)
	pivot = _t_pivot
	zoom = _t_zoom
	yaw = _t_yaw
	_pan_vel = Vector2.ZERO
	_focus_active = false
	_apply(0.0)


func focus_on(pos: Vector3) -> void:
	_focus_pos = _clamp(pos)
	_focus_active = true


func set_zoom(distance: float, instant: bool = false) -> void:
	_t_zoom = clampf(distance, ZOOM_MIN, ZOOM_MAX)
	if instant:
		zoom = _t_zoom
		_apply(0.0)


func set_yaw(angle: float, instant: bool = false) -> void:
	_t_yaw = angle
	if instant:
		yaw = angle
		_apply(0.0)


func add_shake(strength: float, pos: Vector3) -> void:
	var reach := zoom * 1.6 + 30.0
	var d := Vector2(pos.x - pivot.x, pos.z - pivot.z).length()
	var k := clampf(1.0 - d / reach, 0.0, 1.0)
	_trauma = clampf(_trauma + strength * k * k, 0.0, 1.0)


## Ground-plane forward (away from the camera) and right vectors.
func forward() -> Vector3:
	return Vector3(-sin(yaw), 0.0, -cos(yaw))


func right() -> Vector3:
	return Vector3(cos(yaw), 0.0, -sin(yaw))


## 0 at closest zoom, 1 at farthest.
func zoom_fraction() -> float:
	return inverse_lerp(ZOOM_MIN, ZOOM_MAX, zoom)


## pan: x = right, y = forward (-1..1 each, already shaped). rot: +1 = orbit right.
## zoom_in: +1 = closer. `dt` in seconds.
func update(dt: float, pan: Vector2, rot: float, zoom_in: float) -> void:
	var pan_speed: float = (10.0 + _t_zoom * 0.95) * float(InputHub.get_setting("cam_pan_speed", 1.0))
	var fwd := Vector3(-sin(_t_yaw), 0.0, -cos(_t_yaw))
	var rgt := Vector3(cos(_t_yaw), 0.0, -sin(_t_yaw))
	var want3 := (rgt * pan.x + fwd * pan.y) * pan_speed
	var want := Vector2(want3.x, want3.z)
	_pan_vel = _pan_vel.lerp(want, 1.0 - exp(-PAN_ACCEL * dt))
	if pan.length_squared() > 0.0004:
		_focus_active = false
	if _focus_active:
		var to := _focus_pos - _t_pivot
		to.y = 0.0
		_t_pivot += to * (1.0 - exp(-6.5 * dt))
		_pan_vel = Vector2.ZERO
		if to.length() < 0.05:
			_focus_active = false
	else:
		_t_pivot.x += _pan_vel.x * dt
		_t_pivot.z += _pan_vel.y * dt
	_t_pivot = _clamp(_t_pivot)

	var rot_dir := -1.0 if bool(InputHub.get_setting("invert_rotate", false)) else 1.0
	var rot_want := rot * rot_dir * ROT_SPEED * float(InputHub.get_setting("cam_rotate_speed", 1.0))
	_rot_vel = lerpf(_rot_vel, rot_want, 1.0 - exp(-12.0 * dt))
	_t_yaw -= _rot_vel * dt

	var zoom_dir := -1.0 if bool(InputHub.get_setting("invert_zoom", false)) else 1.0
	var zoom_want := zoom_in * zoom_dir * ZOOM_RATE * float(InputHub.get_setting("cam_zoom_speed", 1.0))
	_zoom_vel = lerpf(_zoom_vel, zoom_want, 1.0 - exp(-12.0 * dt))
	_t_zoom = clampf(_t_zoom * exp(-_zoom_vel * dt), ZOOM_MIN, ZOOM_MAX)

	var k := 1.0 - exp(-SMOOTH * dt)
	pivot.x = lerpf(pivot.x, _t_pivot.x, k)
	pivot.z = lerpf(pivot.z, _t_pivot.z, k)
	pivot.y = lerpf(pivot.y, _ground(pivot), 1.0 - exp(-8.0 * dt))
	yaw = lerp_angle(yaw, _t_yaw, k)
	zoom = lerpf(zoom, _t_zoom, k)
	_apply(dt)


## Mouse-wheel style zoom step toward a ground point (keeps it under the pointer).
func zoom_step(steps: float, toward = null) -> void:
	var dir := -1.0 if bool(InputHub.get_setting("invert_zoom", false)) else 1.0
	var speed: float = float(InputHub.get_setting("cam_zoom_speed", 1.0))
	var before := _t_zoom
	_t_zoom = clampf(_t_zoom * pow(0.86, steps * dir * speed), ZOOM_MIN, ZOOM_MAX)
	if toward is Vector3 and before > 0.0:
		var ratio := _t_zoom / before
		var p: Vector3 = toward
		_t_pivot.x = p.x + (_t_pivot.x - p.x) * ratio
		_t_pivot.z = p.z + (_t_pivot.z - p.z) * ratio
		_t_pivot = _clamp(_t_pivot)
		_focus_active = false


## Direct pivot translation (middle-mouse drag).
func nudge(delta: Vector3) -> void:
	_t_pivot = _clamp(_t_pivot + Vector3(delta.x, 0.0, delta.z))
	pivot.x = _t_pivot.x
	pivot.z = _t_pivot.z
	_pan_vel = Vector2.ZERO
	_focus_active = false


func is_gliding() -> bool:
	return _focus_active


func get_target_pivot() -> Vector3:
	return _t_pivot


func _pitch_for(z: float) -> float:
	var t := clampf(inverse_lerp(ZOOM_MIN, ZOOM_MAX, z), 0.0, 1.0)
	return lerpf(PITCH_NEAR, PITCH_FAR, smoothstep(0.0, 1.0, t))


func _apply(dt: float) -> void:
	var pitch := _pitch_for(zoom)
	var back := Vector3(sin(yaw), 0.0, cos(yaw))
	var eye := pivot + back * (cos(pitch) * zoom) + Vector3.UP * (sin(pitch) * zoom)
	# Never let the camera sink into a hillside behind the pivot.
	var floor_y := _ground(eye) + 3.0
	if eye.y < floor_y:
		eye.y = floor_y
	var look := pivot
	if _trauma > 0.0:
		_shake_time += dt
		var s := _trauma * _trauma
		var amp := s * (0.35 + zoom * 0.012)
		var off := Vector3(
			sin(_shake_time * 47.0) + sin(_shake_time * 31.3 + 1.7),
			sin(_shake_time * 53.0 + 0.6) + sin(_shake_time * 27.1 + 4.1),
			sin(_shake_time * 41.0 + 2.9)) * 0.5 * amp
		eye += off
		look += off * 0.5
		_trauma = maxf(0.0, _trauma - dt * 1.6)
	if eye.distance_squared_to(look) > 0.0001:
		camera.transform = Transform3D(Basis.looking_at(look - eye, Vector3.UP), eye)


func _ground(p: Vector3) -> float:
	if Game.world == null:
		return 0.0
	return Game.world.get_height(p.x, p.z)


func _clamp(p: Vector3) -> Vector3:
	return Vector3(
		clampf(p.x, MAP_MARGIN, maxf(MAP_MARGIN, _map_size.x - MAP_MARGIN)), p.y,
		clampf(p.z, MAP_MARGIN, maxf(MAP_MARGIN, _map_size.y - MAP_MARGIN)))
