extends Node3D
## Handle node for a persistent fire (or a plain smoke column) created by
## VFXManager.attach_fire / attach_smoke. It is parented to the burning thing,
## so it follows it and is freed with it. Call VFXManager.detach_fire(handle)
## to put it out with a smouldering fade.

var size: float = 1.0
var is_smoke_only: bool = false
var lite: bool = false            # over the fire cap: flames only
var dying: bool = false
var expires_at: float = INF       # VFX clock time at which the manager puts it out (ground fires)
var flames: CPUParticles3D = null
var smoke: CPUParticles3D = null
var embers: CPUParticles3D = null
var glow: MeshInstance3D = null
var _die_time: float = 0.0
var _detail: bool = true
var _phase: float = 0.0


func _ready() -> void:
	set_process(false)
	_phase = randf() * TAU


func set_wind(wind: Vector3) -> void:
	if smoke != null:
		smoke.gravity = Vector3(wind.x * 1.3, 0.5, wind.z * 1.3)
	if embers != null:
		embers.gravity = Vector3(wind.x * 0.9, 1.2, wind.z * 0.9)


## Far-away fires drop their smoke column and embers.
func set_detail(full: bool) -> void:
	if dying or lite or full == _detail:
		return
	_detail = full
	if smoke != null:
		smoke.emitting = full
	if embers != null:
		embers.emitting = full


## Ground glow flicker, driven by the manager for the fires near the camera.
func flicker(t: float) -> void:
	if glow != null and not dying:
		var f := 0.8 + 0.2 * sin(t * 11.0 + _phase) * sin(t * 7.3 + _phase * 1.7)
		glow.scale = Vector3(f, 1.0, f) * size * 2.6


## Stops the flames; the smoke thins out over a few seconds, then the handle frees itself.
func extinguish() -> void:
	if dying:
		return
	dying = true
	if flames != null:
		flames.emitting = false
	if embers != null:
		embers.emitting = false
	if glow != null:
		glow.visible = false
	if smoke != null and not lite:
		smoke.emitting = true
		smoke.color = Color(1.0, 1.0, 1.0, 0.55)   # paler, thinner smoulder
		_die_time = 2.5 + smoke.lifetime
	else:
		_die_time = 0.9
	set_process(true)


func _process(delta: float) -> void:
	_die_time -= delta
	if smoke != null and smoke.emitting and _die_time < smoke.lifetime:
		smoke.emitting = false
	if _die_time <= 0.0:
		queue_free()
