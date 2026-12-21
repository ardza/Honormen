extends Node3D
## World-space battle callouts: short billboard words that rise over a squad at
## the moments that decide a fight ("CHARGE!", "FLANKED!", "ROUTED!", ...), so
## the player can read why a melee is going the way it is.
##
## A small fixed pool of Label3D nodes (never one per soldier); the oldest is
## recycled. Created and driven by the VFXManager:
##   say(pos, text, color, size = 1.0)     raw text
##   say_kind(pos, kind, team)             one of KINDS, coloured by whose news it is

const POOL := 12
const LIFE := 1.9
const RISE := 2.4               # metres climbed over a lifetime
const HEIGHT := 3.4             # start height above the ground
const SAME_SPOT := 6.0          # metres: a second word this close is stacked higher

## kind -> [text, good for the squad it happened to?, size]
const KINDS := {
	&"charge": ["CHARGE!", true, 1.15],
	&"flanked": ["FLANKED!", false, 1.2],
	&"rear": ["REAR ATTACK!", false, 1.25],
	&"routed": ["ROUTED!", false, 1.3],
	&"rallied": ["RALLIED", true, 1.0],
	&"spears_hold": ["SPEARS HOLD!", true, 1.05],
	&"shield_wall": ["SHIELD WALL", true, 1.0],
	&"exhausted": ["EXHAUSTED", false, 0.95],
	&"volley": ["VOLLEY!", true, 1.0],
	&"wiped_out": ["WIPED OUT", false, 1.1],
}

const GOOD := Color(1.0, 0.86, 0.35)      # the player's gain
const BAD := Color(1.0, 0.36, 0.28)       # the player's loss
const NEUTRAL := Color(0.95, 0.95, 0.92)

var _labels: Array[Label3D] = []
var _born: PackedFloat32Array = []
var _base: PackedVector3Array = []
var _next := 0
var _time := 0.0
var shown := 0                  # total callouts displayed (tests / debugging)


func _ready() -> void:
	_born.resize(POOL)
	_base.resize(POOL)
	for i in POOL:
		var l := Label3D.new()
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.no_depth_test = true
		l.fixed_size = true                 # same size on screen at any zoom
		l.pixel_size = 0.0011
		l.font_size = 38
		l.outline_size = 14
		l.outline_modulate = Color(0.06, 0.04, 0.03, 1.0)
		l.shaded = false
		l.double_sided = false
		l.render_priority = 10
		l.outline_render_priority = 9
		l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		l.visible = false
		add_child(l)
		_labels.append(l)
		_born[i] = -100.0


func say(pos: Vector3, text: String, color: Color, size: float = 1.0) -> void:
	var p := pos + Vector3(0.0, HEIGHT, 0.0)
	# stack over anything still rising at the same spot
	for i in POOL:
		if _labels[i].visible:
			var b := _base[i]
			if absf(b.x - p.x) < SAME_SPOT and absf(b.z - p.z) < SAME_SPOT and _time - _born[i] < LIFE * 0.6:
				p.y = maxf(p.y, b.y + 1.5)
	var i := _next
	_next = (_next + 1) % POOL
	var l := _labels[i]
	l.text = text
	l.modulate = color
	l.outline_modulate = Color(0.06, 0.04, 0.03, 1.0)
	l.font_size = int(38.0 * clampf(size, 0.6, 1.6))
	l.position = p
	l.visible = true
	_born[i] = _time
	_base[i] = p
	shown += 1


## Colours by whose news it is: gold when it favours the player, red when it hurts.
func say_kind(pos: Vector3, kind: StringName, team: int) -> void:
	var k = KINDS.get(kind)
	if k == null:
		return
	var mine := team == Game.player_team
	var good: bool = k[1] == mine
	say(pos, k[0], GOOD if good else BAD, k[2])


## Number of callouts currently on screen.
func live_count() -> int:
	var n := 0
	for l in _labels:
		if l.visible:
			n += 1
	return n


func _process(delta: float) -> void:
	_time += delta
	for i in POOL:
		var l := _labels[i]
		if not l.visible:
			continue
		var t := (_time - _born[i]) / LIFE
		if t >= 1.0:
			l.visible = false
			continue
		# quick pop, slow rise, fade over the last third
		var ease := 1.0 - (1.0 - t) * (1.0 - t)
		l.position = _base[i] + Vector3(0.0, RISE * ease, 0.0)
		var a := clampf((1.0 - t) / 0.35, 0.0, 1.0)
		var c := l.modulate
		c.a = a
		l.modulate = c
		var o := l.outline_modulate
		o.a = a
		l.outline_modulate = o
