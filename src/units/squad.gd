class_name Squad
extends Node3D
## A Squad is the selectable/commandable unit: a group of individually
## simulated soldiers sharing orders, formation, morale and supply.
## Groups: "squads", "selectable", "team_<id>".
##
## Squads are ticked by the UnitManager (no _physics_process of their own).
## Soldiers are plain records (res://src/units/soldier.gd); the squad owns a
## formation anchor that follows the path and soldiers steer to their slots,
## break off to duel nearby enemies, loose missiles, or flee.
##
## Beyond the contract in the original stub this class adds:
##   add_morale(amount)            get_max_morale()        is_wavering()
##   is_visible_to_player()        is_garrisoned()         get_garrison_building()
##   add_xp(amount)                get_stamina()           is_braced()
##   ignite(intensity)             is_burning()            get_velocity()
##   get_range()                   get_order_queue()       get_soldier_states()
##   get_anchor()                  category (property)
##   is_charging()                 get_charge_momentum()   is_flanked()
##   is_exhausted()                get_height_advantage()  set_stamina(v)
##
## Battle rules worth knowing (the numbers live in the constants below):
##   - Melee is fought by the men who can reach an enemy from their place in the
##     line; the rest hold their rank and step up as men fall.
##   - Flank hits do x1.5, rear hits x2.0, ignore shields, and the first one on a
##     squad already pinned from the front is a heavy morale shock ("FLANKED!").
##   - A charge needs a run-up: impact scales with the distance galloped.
##   - Fighting and running tire men out; exhausted squads hit a third weaker.
##   - Height gives missiles reach and bite and melee up to +/-30 %.
##   - Broken squads drop out of the fight and outrun foot pursuit; they rally
##     once clear, unless ridden down first.

const Soldier := preload("res://src/units/soldier.gd")
const Formations := preload("res://src/units/formations.gd")

const WORKER_ORDERS: Array[StringName] = [&"gather", &"build", &"repair", &"dropoff", &"haul"]
const WAVER_AT := 25.0
const RALLY_MORALE := 35.0
const LEASH := 20.0             # defensive pursuit distance from post
const HASH_INV := 1.0 / 3.0     # must match UnitManager.HASH_CELL
const NAV_INV := 0.5            # 1 / World.CELL
const UP := Vector3(0, 1.5, 0)
const MELEE_PACE := 0.45        # global melee lethality (charge impacts are not slowed)
const FOOT_CHARGE := 0.6        # impact damage of a charge on foot, relative to a mounted one
const FLANK_MULT := 1.5
const REAR_MULT := 2.0
const FLANK_SHOCK := 14.0       # one-off morale shock when a pinned squad is first hit in the flank
const REAR_SHOCK := 22.0
const FLANK_COOLDOWN := 12.0
const SLOT_LEASH := 2.5         # how far (m, plus reach) a man leaves his place in the line to duel
const LOSS_SHOCK := 90.0        # morale lost per man killed = LOSS_SHOCK / squad size (escalating)
const TIRED_AT := 0.4           # stamina below which blows weaken
const TIRED_MELEE := 0.65       # melee damage multiplier at zero stamina
const HIGH_GROUND_MELEE := 0.3
const HIGH_GROUND_MISSILE := 0.3
const ROUT_SPEED := 1.3

var entity_kind: StringName = &"squad"
var def_id: StringName
var def: Dictionary
var team: int = 0
var category: StringName = &"infantry"
var morale: float = 100.0        # 0..100; routs when broken
var supply: float = 1.0          # 0..1; WRITTEN by Economy's supply system, read here for penalties
## Ranged volleys left (squad pool). Internally tracked per arrow.
var ammo: int:
	get:
		return ceili(_shots / float(_shots_per_ammo)) if _shots > 0 else 0
	set(v):
		_shots = maxi(0, v) * _shots_per_ammo
var veterancy: int = 0           # 0..3
var formation: StringName = &"line"
var stance: StringName = &"defensive"
var is_routing: bool = false
var carried: Dictionary = {kind = &"", amount = 0.0}   # workers / carts; managed by Economy

## Living soldiers (Soldier records). Read-only for other systems.
var soldiers: Array = []

# --- internals (shared with the rest of src/units) -------------------------
var _alive := true
var _mgr: UnitManager = null
var _world = null
var _uid := 0
var _batch := 0                   # renderer batch index
var _color := Color.WHITE
var _max_count := 1
var _shots := 0
var _shots_per_ammo := 1
var _order: Dictionary = {type = &"idle"}
var _orders: Array[Dictionary] = []

var _anchor: Vector3              # formation centre the soldiers form up on
var _yaw := 0.0                   # formation facing
var _want_yaw := 0.0
var _fwd := Vector3(0, 0, -1)
var _center: Vector3
var _radius := 1.0
var _velocity: Vector3
var _slots := PackedVector2Array()
var _half := Vector2.ZERO         # layout half extents
var _form: Dictionary = Formations.INFO[&"line"]
var _prev_formation: StringName = &"line"
var _spacing := 1.3
var _body_r := 0.4
var _reform_t := -1.0
var _snap_t := -10.0

var _dest: Vector3
var _has_dest := false
var _path := PackedVector3Array()
var _path_i := 0
var _path_pending := false
var _path_opts: Dictionary = {}
var _arrived := false
var _moving := false
var _creep := false
var _want_run := false
var _cur_speed := 3.0
var _post: Vector3
var _post_yaw := 0.0
var _trail: Array[Vector3] = []
var _trail_base := 0

var _target = null                # auto-acquired enemy (squad / building)
var _cur_target = null            # whatever is being fought this tick
var _breach = null                # enemy wall/gate being broken to clear the way
var _next_block_check := 0.0
var _ignored = null
var _ignore_until := 0.0
var _last_attacker = null
var _last_attacked_t := -100.0
var _attacked_emit_t := -100.0
var _combat_t := 0.0
var _allow_melee := false
var _chase := true
var _firing := false
var _was_firing := false
var _fire_target = null
var _fire_los := true
var _bldg = null                  # building being hit in melee this tick
var _bc := Vector3.ZERO
var _bh := Vector2.ONE
var _engaged_n := 0
var _charge_t := 0.0
var _charge_bonus := 1.0
var _force_run_t := 0.0
var _charge_emit_t := -10.0
var _charge_run := 0.0            # metres run since the charge began (momentum)
var _charge_need := 5.0           # run-up for a full-strength impact
var _charge_call_t := -100.0
var _in_melee := false            # missile squad caught in hand-to-hand: no shooting
var _flank_t := 0.0               # > 0: recently taken in the flank / rear
var _height_adv := 0.0
var _exhausted := false
var _hold_call_t := -100.0
var _kite_t := 0.0
var _kite_dest: Vector3
var _missile_t := 0.0
var _missile_pos: Vector3
var _cover_t := 0.0
var _fire_t := 0.0
var _fire_pos: Vector3
var _burn_t := 0.0
var _fire_fx = null
var _setup_t := 0.0
var _setup_time := 0.0
var _stamina := 1.0
var _work_kind: StringName = &""
var _work_look: Vector3
var _garrison = null
var _vis := true

# morale
var _max_morale := 100.0
var _wavering := false
var _rout_immune := false
var _recent_losses := 0.0
var _safe_t := 0.0
var _flee_t := 0.0
var _shock_mult := 1.0
var _inspire_t := 0.0
var _aura_r := 0.0
var _aura_m := 0.0
var _strength := 1.0
var _value := 1.0

# abilities
var _cd: Dictionary = {}
var _braced := false
var _pavise := false
var _fire_arrows := false

# veterancy
var _xp := 0.0
var _xp_unit := 100.0

# cached stats (def x tech x veterancy)
var _has_melee := false
var _has_ranged := false
var _buildings_only := false
var _mounted := false
var _auto := true
var _melee_base := 0.0
var _melee_dmg := 0.0
var _melee_type: StringName = &"blunt"
var _melee_cd := 1.5
var _reach := 1.5
var _ranged_cd := 3.0
var _range := 0.0
var _range_bonus := 1.0
var _min_range := 0.0
var _direct_fire := false
var _spec: Dictionary = {}
var _armor: Dictionary = {}
var _bonus_vs: Dictionary = {}
var _shield := 0.0
var _dmg_taken := 1.0
var _walk_speed := 3.0
var _run_speed := 4.0
var _speed_mult := 1.0
var _xp_mult := 1.0
var _siege_mult := 0.15
var _charge_mult := 1.0
var _mass := 1.0
var _charge_dist := 12.0
var _sight := 16.0
var _anim_rate := 2.0
var _stride := 2.4
var _hp_mult := 1.0


# ===========================================================================
# setup
# ===========================================================================

## opts: {veterancy: int, count: int, facing: Vector3, rally: Vector3}
func setup(p_def_id: StringName, p_team: int, pos: Vector3, opts: Dictionary = {}) -> void:
	def_id = p_def_id
	def = Defs.unit(def_id)
	team = p_team
	category = def.get("category", &"infantry")
	if _mgr == null:
		_mgr = get_parent() as UnitManager
	_world = Game.world
	_uid = _mgr.next_uid() if _mgr else get_instance_id() % 100000
	_color = Game.team_color(team)
	_max_count = maxi(1, int(opts.get("count", def.get("count", 1))))
	_body_r = def.get("radius", 0.8 if def.get("mounted", false) else 0.4)
	_spacing = def.get("spacing", _body_r * 3.2)
	_mounted = def.get("mounted", false)
	_mass = def.get("mass", 1.0)
	_buildings_only = def.get("buildings_only", false)
	_armor = def.get("armor", {})
	_bonus_vs = def.get("bonus_vs", {})
	_shield = def.get("shield", 0.0)
	_siege_mult = def.get("siege_mult", 0.15)
	_charge_mult = def.get("charge", 1.0)
	_charge_dist = 30.0 if _mounted else 11.0
	_charge_need = def.get("charge_runup", 10.0 if _mounted else 4.5)
	_sight = def.get("sight", 16.0)
	_setup_time = def.get("setup_time", 0.0)
	_aura_r = def.get("aura_radius", 0.0)
	_aura_m = def.get("aura_morale", 0.0)
	_rout_immune = category in [&"siege", &"support", &"hero"]
	_auto = category not in [&"worker", &"support"]
	_stride = 1.6 if _mounted else 2.6
	_anim_rate = 1.0 / (0.9 if def.has("ranged") else 0.55)
	if category == &"siege":
		_anim_rate = 1.0 / 1.2
	var forms: Array = def.get("formations", [&"line"])
	formation = forms[0] if not forms.is_empty() else &"line"
	_prev_formation = formation
	_form = Formations.info(formation)
	stance = &"defensive"
	_path_opts = {team = team, size = _body_r, allow_partial = true}
	var cost: Dictionary = def.get("cost", {})
	_value = 0.0
	for k in cost:
		var w := 1.0
		if String(k) == "iron":
			w = 1.5
		elif String(k) == "gold":
			w = 2.0
		_value += float(cost[k]) * w
	if not def.has("melee") and not def.has("ranged"):
		_value *= 0.05
	elif category == &"worker":
		_value *= 0.15
	_shots_per_ammo = _max_count
	_shots = int(def.get("ranged", {}).get("ammo", 0)) * _shots_per_ammo
	var ts = Game.team(team)
	var start_vet := int(opts.get("veterancy", 0))
	if ts:
		start_vet += int(round(ts.stat_add(def_id, "start_veterancy")))
	veterancy = clampi(start_vet, 0, 3)
	_xp_unit = maxf(60.0, def.get("hp", 50.0) * _max_count)
	# facing: explicit, else towards the map centre
	var f: Vector3 = opts.get("facing", Vector3.ZERO)
	if f.length_squared() < 0.0001 and _world:
		f = Vector3(_world.map_size.x * 0.5, 0, _world.map_size.y * 0.5) - pos
	f.y = 0
	_yaw = atan2(-f.x, -f.z) if f.length_squared() > 0.0001 else 0.0
	_want_yaw = _yaw
	_post_yaw = _yaw
	_fwd = Vector3(-sin(_yaw), 0.0, -cos(_yaw))
	_anchor = pos
	_post = pos
	_center = pos
	position = pos
	_slots = Formations.layout(formation, _max_count, _spacing)
	_half = Formations.half_extents(_slots)
	var hp: float = def.get("hp", 50.0)
	var cy := cos(_yaw)
	var sy := sin(_yaw)
	for i in _max_count:
		var s := Soldier.new()
		s.squad = self
		s.team = team
		s.uid = _uid * 64 + i
		s.slot = i
		var sl := _slots[i]
		s.pos = Vector3(pos.x + cy * sl.x + sy * sl.y, pos.y, pos.z - sy * sl.x + cy * sl.y)
		if _world:
			s.pos.y = _world.get_height(s.pos.x, s.pos.z)
		s.prev_pos = s.pos
		s.yaw = _yaw
		s.prev_yaw = _yaw
		s.hp = hp
		s.max_hp = hp
		s.radius = _body_r
		s.walk = randf() * TAU
		s.cd = randf() * 0.6
		s.leader = i == 0
		s.color = _color
		soldiers.append(s)
	_refresh_stats()
	morale = _max_morale
	add_to_group("squads")
	add_to_group("selectable")
	add_to_group("team_%d" % team)
	_update_center()
	if opts.has("rally") and opts.rally is Vector3:
		order(&"move", {pos = opts.rally})


## Re-reads def x tech x veterancy into the cached combat stats.
func _refresh_stats() -> void:
	var ts = Game.team(team)
	var vet := 1.0 + 0.08 * veterancy
	var cd_mult := _smult(ts, "cooldown")
	var m: Dictionary = def.get("melee", {})
	_has_melee = not m.is_empty()
	if _has_melee:
		_melee_base = float(m.get("damage", 5.0)) * _smult(ts, "melee_damage") * vet
		_melee_type = m.get("type", &"blunt")
		_reach = m.get("reach", 1.5)
		_melee_cd = float(m.get("cooldown", 1.5)) * cd_mult
	var r: Dictionary = def.get("ranged", {})
	_has_ranged = not r.is_empty()
	if _has_ranged:
		_ranged_cd = float(r.get("cooldown", 3.0)) * cd_mult
		_range = float(r.get("range", 20.0)) * _smult(ts, "range")
		_min_range = r.get("min_range", 0.0)
		_direct_fire = r.get("projectile", &"arrow") == &"bolt"
	_dmg_taken = _smult(ts, "damage_taken") * (1.0 - 0.04 * veterancy)
	_max_morale = clampf(float(def.get("morale", 50.0)) + (ts.stat_add(def_id, "morale") if ts else 0.0)
		+ 6.0 * veterancy, 5.0, 100.0)
	_speed_mult = _smult(ts, "speed")
	_xp_mult = _smult(ts, "xp_gain")
	_walk_speed = def.get("speed", 3.0)
	_run_speed = def.get("run_speed", _walk_speed * 1.4)
	var hp_mult := _smult(ts, "hp")
	if not is_equal_approx(hp_mult, _hp_mult):
		var k := hp_mult / _hp_mult
		for s: Soldier in soldiers:
			s.max_hp *= k
			s.hp *= k
		_hp_mult = hp_mult
	_shock_mult = 1.0 - 0.08 * veterancy
	_rebuild_spec()


func _smult(ts, stat: String) -> float:
	return ts.stat_mult(def_id, stat) if ts else 1.0


func _rebuild_spec() -> void:
	if not _has_ranged:
		return
	var r: Dictionary = def.ranged
	var ts = Game.team(team)
	_spec = {
		damage = float(r.get("damage", 5.0)) * _smult(ts, "ranged_damage") * (1.0 + 0.08 * veterancy)
			* (0.9 if _fire_arrows else 1.0),
		type = r.get("type", &"pierce"),
		projectile = r.get("projectile", &"arrow"),
		accuracy = minf(0.98, float(r.get("accuracy", 0.7)) + 0.05 * veterancy) * (0.92 if _fire_arrows else 1.0),
		splash = r.get("splash", 0.0),
		fire = _fire_arrows,
		armor_pierce = r.get("armor_pierce", 0.0),
		siege_mult = _siege_mult * (2.0 if _fire_arrows else 1.0),
	}


# ===========================================================================
# common entity interface
# ===========================================================================

func is_alive() -> bool:
	return _alive

func get_center() -> Vector3:
	return _center

## Bounding radius of the formation (selection ring, range checks).
func get_radius() -> float:
	return _radius

func get_soldier_count() -> int:
	return soldiers.size() if _alive else 0

func get_max_soldiers() -> int:
	return _max_count

## Total remaining hp / total max hp across the squad (dead soldiers count as 0).
func get_health_fraction() -> float:
	if not _alive or soldiers.is_empty():
		return 0.0
	var hp := 0.0
	var mx := 0.0
	for s: Soldier in soldiers:
		hp += s.hp
		mx = s.max_hp
	return clampf(hp / (mx * _max_count), 0.0, 1.0)

func get_display_name() -> String:
	return def.get("name", "Squad")

## World positions of living soldiers (selection outlines, minimap dots, VFX).
func get_soldier_positions() -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(soldiers.size())
	for i in soldiers.size():
		out[i] = soldiers[i].pos
	return out

## State name per living soldier, same order as get_soldier_positions().
func get_soldier_states() -> Array[StringName]:
	var out: Array[StringName] = []
	for s: Soldier in soldiers:
		out.append(s.state_name())
	return out

func get_facing() -> Vector3:
	return _fwd

func get_anchor() -> Vector3:
	return _anchor

func get_velocity() -> Vector3:
	return _velocity

func get_max_ammo() -> int:
	return def.get("ranged", {}).get("ammo", 0)

## Effective missile range in metres (0 for melee-only squads).
func get_range() -> float:
	return _range * _range_bonus if _has_ranged else 0.0

func get_max_morale() -> float:
	return _max_morale

func is_wavering() -> bool:
	return _wavering

func get_stamina() -> float:
	return _stamina

func is_garrisoned() -> bool:
	return _garrison != null

func get_garrison_building():
	return _garrison

func is_burning() -> bool:
	return _burn_t > 0.0

## True when planted against cavalry (Brace ability, or a halted spear wall).
func is_braced() -> bool:
	return _braced or (_form.brace and not _moving)

## True while running in for (or just after) a charge.
func is_charging() -> bool:
	return _charge_t > 0.0

## 0.3..1: how much of the run-up a charge has behind it (scales the impact).
func get_charge_momentum() -> float:
	return clampf(_charge_run / maxf(0.1, _charge_need), 0.3, 1.0)

## True for a while after being hit in the flank or rear.
func is_flanked() -> bool:
	return _flank_t > 0.0

## Sets stamina directly, 0..1 (forced marches, scripted scenarios, tests).
func set_stamina(v: float) -> void:
	_stamina = clampf(v, 0.0, 1.0)
	_exhausted = _stamina < 0.12

## True when the men are too tired to fight or run well.
func is_exhausted() -> bool:
	return _exhausted

## -0.5..1 height advantage over the current missile target (0 when none).
func get_height_advantage() -> float:
	return _height_adv

## False when fog of war hides this squad from the human player.
func is_visible_to_player() -> bool:
	return _vis and _garrison == null


## Squad-level damage entry point (area effects, towers). hit_pos picks the nearest soldier(s).
func take_damage(amount: float, dmg_type: StringName, source = null, hit_pos = null) -> void:
	if not _alive or _garrison != null or amount <= 0.0:
		return
	var left := amount
	var guard := 0
	while left > 0.0 and _alive and guard < 4:
		guard += 1
		var s: Soldier = null
		if hit_pos is Vector3:
			var best := INF
			for o: Soldier in soldiers:
				var d: float = o.pos.distance_squared_to(hit_pos)
				if d < best:
					best = d
					s = o
		else:
			s = soldiers[randi() % soldiers.size()]
		if s == null:
			return
		var before := s.hp
		var dealt := hurt(s, left, dmg_type, source, hit_pos)
		if dealt <= 0.0:
			return
		# overflow carries on to the next man
		left = (dealt - before) * (left / dealt) if dealt > before else 0.0


## Applies mitigated damage to one soldier. Returns the damage dealt.
func hurt(s: Soldier, raw: float, dmg_type: StringName, attacker = null, hit_pos = null, pierce: float = 0.0) -> float:
	if not _alive or s.hp <= 0.0:
		return 0.0
	var a: float = _armor.get(dmg_type, 0.0)
	var dmg := raw * (1.0 - a * (1.0 - pierce)) * _dmg_taken
	if is_routing:
		dmg *= 1.2
	s.hp -= dmg
	_combat_t = 4.0
	if hit_pos is Vector3 and dmg_type != &"fire" and _mass < 5.0:
		# recoil from the blow; a killing blow throws the body back
		var hx: float = s.pos.x - hit_pos.x
		var hz: float = s.pos.z - hit_pos.z
		var hl := sqrt(hx * hx + hz * hz)
		if hl > 0.3:
			var k := (3.2 if s.hp <= 0.0 else clampf(dmg / s.max_hp, 0.15, 1.0) * 2.4) / (hl * _mass)
			s.vel.x += hx * k
			s.vel.z += hz * k
		s.flinch = 0.3
	if dmg_type == &"fire":
		_fire_t = 3.0
		_fire_pos = hit_pos if hit_pos is Vector3 else s.pos
	var enemy_attacker: bool = attacker != null and is_instance_valid(attacker) and attacker.get("team") != team
	if enemy_attacker:
		_last_attacker = attacker
		_last_attacked_t = _mgr.time
		if _mgr.time - _attacked_emit_t >= 1.0:
			_attacked_emit_t = _mgr.time
			Events.entity_attacked.emit(self, attacker)
		if attacker is Squad:
			attacker.add_xp(dmg)
	if _max_count == 1:
		morale_shock(dmg / s.max_hp * 40.0)
	if s.hp <= 0.0:
		_kill(s, attacker if enemy_attacker else null)
	return dmg


func _kill(s: Soldier, killer) -> void:
	s.hp = 0.0
	s.state = Soldier.DEAD
	s.target = null
	s.near = null
	soldiers.erase(s)
	_mgr.add_corpse(s, self)
	Events.soldier_killed.emit(self, s.pos, killer)
	var ts = Game.team(team)
	if ts:
		ts.stats.losses += 1
	if killer != null:
		var kt = Game.team(killer.team)
		if kt:
			kt.stats.kills += 1
		if killer is Squad:
			killer._on_kill(self)
	_recent_losses += 1.0
	if _reform_t < 0.0:
		_reform_t = 0.7
	if soldiers.is_empty():
		_die()
		return
	morale_shock(LOSS_SHOCK / _max_count * (1.0 + 0.15 * (_recent_losses - 1.0)))


func _on_kill(victim: Squad) -> void:
	add_xp(20.0)
	if not is_routing:
		morale = minf(_max_morale, morale + 12.0 / maxf(1.0, victim._max_count))


func _die() -> void:
	if not _alive:
		return
	_alive = false
	if _fire_fx != null and is_instance_valid(_fire_fx):
		_fire_fx.queue_free()
	if category == &"hero" and _mgr:
		for o: Squad in _mgr.squads:
			if o != self and o._alive and o.team == team:
				o.morale_shock(30.0)
	Events.squad_destroyed.emit(self)
	if _mgr:
		_mgr.remove_squad(self)
	remove_from_group("squads")
	remove_from_group("selectable")
	queue_free()


## Kills the whole squad immediately (debug / scripted).
func destroy() -> void:
	if not _alive:
		return
	for s: Soldier in soldiers:
		s.hp = 0.0
		s.state = Soldier.DEAD
		# drop duel references: soldiers are RefCounted and would leak as cycles
		s.target = null
		s.near = null
	soldiers.clear()
	_die()


# ===========================================================================
# orders
# ===========================================================================

## type / args:
##   &"move" {pos, facing?: Vector3}      &"attack_move" {pos}
##   &"attack" {target}                   &"stop" {}            &"hold" {}
##   &"gather" {node} | {tree_id}         &"build" {building}   &"repair" {building}
##   &"dropoff" {building}                &"garrison" {building}
##   &"ability" {id, pos?}                &"haul" {to: building}  (supply carts)
## queue=true appends to the order queue instead of replacing it.
## Worker/cart orders (gather/build/repair/dropoff/haul) are executed by calling
##   Game.economy.process_worker_order(self, order, delta) -> bool (true = finished)
## every physics tick while that order is current.
## Orders are ignored while routing or garrisoned. &"hold" also switches the stance to hold.
func order(type: StringName, args: Dictionary = {}, queue: bool = false) -> void:
	if not _alive or is_routing or _garrison != null:
		return
	var o := args.duplicate()
	o.type = type
	match type:
		&"move", &"attack_move":
			if not (o.get("pos") is Vector3):
				return
		&"attack":
			if not Game.is_valid_entity(o.get("target")) or o.target == self:
				return
		&"garrison":
			if not Game.is_valid_entity(o.get("building")):
				return
		&"stop":
			_orders.clear()
			_start_order({type = &"idle"})
			return
	if queue and _order.type != &"idle" and _order.type != &"hold":
		_orders.append(o)
	else:
		_orders.clear()
		_start_order(o)

func get_order() -> Dictionary:
	return _order

## Orders waiting behind the current one.
func get_order_queue() -> Array:
	return _orders.duplicate()

func is_idle() -> bool:
	return _order.get("type", &"idle") == &"idle"

## Squad or building currently being fought, or null.
func get_combat_target():
	if Game.is_valid_entity(_cur_target):
		return _cur_target
	if _order.type == &"attack" and Game.is_valid_entity(_order.get("target")):
		return _order.target
	return null

func is_in_combat() -> bool:
	return _combat_t > 0.0

func set_formation(id: StringName) -> void:
	if id == formation or not (id in def.get("formations", [])):
		return
	if formation != &"shield_wall":
		_prev_formation = formation
	formation = id
	_form = Formations.info(id)
	_reform()

func set_stance(id: StringName) -> void:
	if not Defs.stances.has(id):
		return
	stance = id
	if id == &"hold":
		_post = _anchor
		_post_yaw = _yaw


func _start_order(o: Dictionary) -> void:
	_order = o
	_target = null
	_cur_target = null
	_breach = null
	_work_kind = &""
	_creep = false
	_halt()
	var t: StringName = o.type
	if t != &"idle" and t != &"hold" and t != &"ability":
		_braced = false
		_pavise = false
	match t:
		&"move", &"attack_move":
			_set_dest(_clamp(o.pos))
			_post = _dest
		&"hold":
			stance = &"hold"
			_post = _anchor
			_post_yaw = _yaw
		&"idle":
			_post = _anchor
			_post_yaw = _yaw
		&"ability":
			var a: Dictionary = Defs.ability(o.get("id", &""))
			if a.get("target", &"none") != &"point" or not (o.get("pos") is Vector3):
				use_ability(o.get("id", &""))
				if is_same(_order, o):
					_finish_order(false)


func _finish_order(set_post: bool = true) -> void:
	_work_kind = &""
	_cur_target = null
	_breach = null
	_creep = false
	if set_post:
		_post = _anchor
		_post_yaw = _want_yaw
	if _orders.is_empty():
		_order = {type = &"idle"}
		_target = null
		_halt()
	else:
		_start_order(_orders.pop_front())


func _clamp(p: Vector3) -> Vector3:
	return _world.clamp_to_map(p, 1.5) if _world else p


# ===========================================================================
# abilities
# ===========================================================================

## [{id, name, desc, icon, target, cooldown, cooldown_left, ready: bool, active: bool, reason: String}]
func get_abilities() -> Array:
	var out := []
	for id: StringName in def.get("abilities", []):
		var a: Dictionary = Defs.ability(id)
		var reason := _ability_block(id)
		var active := false
		match id:
			&"brace":
				active = _braced
			&"shield_wall":
				active = formation == &"shield_wall"
			&"fire_arrows":
				active = _fire_arrows
			&"pavise":
				active = _pavise
			&"charge":
				active = _force_run_t > 0.0
			&"inspire":
				active = _inspire_t > 0.0
		out.append({id = id, name = a.get("name", String(id)), desc = a.get("desc", ""), icon = a.get("icon", &""),
			target = a.get("target", &"none"), cooldown = float(a.get("cooldown", 0.0)),
			cooldown_left = float(_cd.get(id, 0.0)), ready = reason == "", active = active, reason = reason})
	return out


func _ability_block(id: StringName) -> String:
	if not (id in def.get("abilities", [])):
		return "Unavailable"
	if not _alive or is_routing:
		return "Routing"
	if _garrison != null:
		return "Garrisoned"
	var a: Dictionary = Defs.ability(id)
	var tech: StringName = a.get("requires_tech", &"")
	if tech != &"":
		var ts = Game.team(team)
		if ts == null or not ts.has_tech(tech):
			return "Requires %s" % Defs.tech(tech).get("name", String(tech))
	if _cd.get(id, 0.0) > 0.0:
		return "Recharging"
	if (id == &"volley" or id == &"fire_pot" or id == &"fire_arrows") and _shots <= 0:
		return "No ammunition"
	return ""


## Uses an ability now. Point abilities out of range first march into range
## (the squad's order becomes &"ability"). Returns false if it cannot be used.
func use_ability(id: StringName, pos = null) -> bool:
	if _ability_block(id) != "":
		return false
	var a: Dictionary = Defs.ability(id)
	if a.get("target", &"none") == &"point":
		if not (pos is Vector3):
			return false
		if (id == &"volley" or id == &"fire_pot") and not _ability_in_range(pos):
			_orders.clear()
			_start_order({type = &"ability", id = id, pos = pos})
			return true
	_execute_ability(id, pos)
	return true


func _ability_in_range(p: Vector3) -> bool:
	var d := _hdist(_center, p)
	return d <= _range * _range_bonus * 1.1 and d >= _min_range


func _execute_ability(id: StringName, pos) -> void:
	var a: Dictionary = Defs.ability(id)
	match id:
		&"brace":
			_braced = not _braced
			if _braced:
				_halt()
				_post = _anchor
				_callout(&"spears_hold")
		&"shield_wall":
			if formation == &"shield_wall":
				var back := _prev_formation if _prev_formation != &"shield_wall" else &"line"
				set_formation(back)
			else:
				set_formation(&"shield_wall")
				_callout(&"shield_wall")
		&"fire_arrows":
			_fire_arrows = not _fire_arrows
			_rebuild_spec()
		&"pavise":
			_pavise = not _pavise
			if _pavise:
				_halt()
				_post = _anchor
		&"volley":
			_do_volley(pos, a.get("radius", 7.0))
		&"fire_pot":
			_do_fire_pot(pos)
		&"charge":
			_do_charge(pos)
		&"rally":
			var r: float = a.get("radius", 26.0)
			for o: Squad in _mgr.squads:
				if o._alive and o.team == team and _hdist(o._center, _center) <= r:
					if o.is_routing:
						o._rally()
						o.morale = maxf(o.morale, 45.0)
					else:
						o.add_morale(15.0)
			if Game.vfx and Game.vfx.has_method("spawn"):
				Game.vfx.spawn(&"rally", _center, 2.0)
		&"inspire":
			var r: float = a.get("radius", 22.0)
			for o: Squad in _mgr.squads:
				if o._alive and o.team == team and not o.is_routing and _hdist(o._center, _center) <= r:
					o._inspire_t = a.get("duration", 20.0)
					o.add_morale(10.0)
	_cd[id] = float(a.get("cooldown", 1.0))
	Events.ability_used.emit(self, id)


func _do_volley(p: Vector3, radius: float) -> void:
	var spec := _spec.duplicate()
	spec.accuracy = 1.0
	_face_point(p)
	_combat_t = 4.0
	_callout(&"volley")
	for s: Soldier in soldiers:
		if _shots <= 0:
			break
		_shots -= 1
		var a := randf() * TAU
		var r := sqrt(randf()) * radius * 0.85
		s.cd = _ranged_cd
		s.anim = 0.5
		_mgr.launch(s.pos + UP, p + Vector3(cos(a) * r, 0, sin(a) * r), Vector3.ZERO, spec, team, self, null)


func _do_fire_pot(p: Vector3) -> void:
	var ts = Game.team(team)
	var spec := {damage = 45.0 * _smult(ts, "ranged_damage"), type = &"fire", projectile = &"fire_pot",
		accuracy = 0.85, splash = 5.0, fire = true, siege_mult = 1.0}
	_shots -= 1
	_face_point(p)
	for s: Soldier in soldiers:
		s.cd = _ranged_cd
		s.anim = 0.5
		_mgr.launch(s.pos + Vector3(0, 2.5, 0), p, Vector3.ZERO, spec, team, self, null)
		break


func _do_charge(p: Vector3) -> void:
	_charge_bonus = 1.35
	_force_run_t = 10.0
	_stamina = maxf(_stamina, 0.6)
	_braced = false
	var best = null
	var bd := 10.0
	for o: Squad in _mgr.squads:
		if o._alive and o.team != team and o._garrison == null:
			var d := _hdist(o._center, p) - o._radius
			if d < bd:
				bd = d
				best = o
	_orders.clear()
	if best != null:
		_start_order({type = &"attack", target = best})
	else:
		_start_order({type = &"attack_move", pos = p})
	_begin_charge()


# ===========================================================================
# helpers for Economy's worker logic
# ===========================================================================

## Walk to pos using pathfinding, without changing the current order.
func move_to(pos: Vector3) -> void:
	if not _alive or is_routing or _garrison != null:
		return
	_work_kind = &""
	_post = _clamp(pos)
	_set_dest(_post)

func is_near(pos: Vector3, radius: float = 2.0) -> bool:
	return _hdist(_center, pos) <= radius

## Plays a work animation (&"chop" | &"mine" | &"farm" | &"build" | &"") facing look_at_pos.
func set_working(kind: StringName, look_at_pos = null) -> void:
	_work_kind = kind
	if kind != &"":
		_halt()
		if look_at_pos is Vector3:
			_work_look = look_at_pos
		else:
			_work_look = _center + _fwd

## Refill ammo / restore supply (called by Economy when in supply range).
func resupply(ammo_amount: int, supply_amount: float) -> void:
	_shots = mini(get_max_ammo() * _shots_per_ammo, _shots + maxi(0, ammo_amount) * _shots_per_ammo)
	supply = clampf(supply + supply_amount, 0.0, 1.0)

## Heal soldiers by total hp (chapel aura). Does not revive the dead.
func heal(amount: float) -> void:
	var left := amount
	for s: Soldier in soldiers:
		if left <= 0.0:
			break
		var need := s.max_hp - s.hp
		if need > 0.0:
			var give := minf(need, left)
			s.hp += give
			left -= give

## Raise (or lower) morale directly: chapel aura, scripted events.
func add_morale(amount: float) -> void:
	if not _alive:
		return
	if amount < 0.0:
		morale_shock(-amount)
	else:
		morale = minf(_max_morale, morale + amount)

## Sudden morale loss; breaks the squad when it hits zero.
func morale_shock(amount: float) -> void:
	if _rout_immune or is_routing or not _alive:
		return
	morale = maxf(0.0, morale - amount * _shock_mult)
	if morale <= 0.0:
		_start_rout()

## Experience towards the next veterancy level (0..3).
func add_xp(amount: float) -> void:
	if veterancy >= 3 or not _alive:
		return
	_xp += amount * _xp_mult
	var need: float = _xp_unit * [0.6, 1.5, 3.0][veterancy]
	if _xp >= need:
		veterancy += 1
		_refresh_stats()
		morale = minf(_max_morale, morale + 10.0)
		Events.squad_promoted.emit(self, veterancy)

## Sets a flammable engine or cart alight (fire arrows, fire pots, burning ground).
func ignite(intensity: float = 1.0) -> void:
	if not _alive or not def.get("flammable", false):
		return
	var was := _burn_t > 0.0
	_burn_t = maxf(_burn_t, 8.0 * intensity)
	if not was:
		Events.fire_started.emit(_center)
		if Game.vfx and Game.vfx.has_method("attach_fire"):
			_fire_fx = Game.vfx.attach_fire(self, _body_r, Vector3(0, 1.0, 0))

## Hidden inside a building: no rendering, no targeting. null releases at the approach point.
func set_garrisoned(building) -> void:
	if building != null:
		if _garrison == building:
			return
		_garrison = building
		_orders.clear()
		_order = {type = &"idle"}
		_target = null
		_cur_target = null
		_halt()
		_braced = false
		_pavise = false
		for s: Soldier in soldiers:
			s.hidden = true
			s.target = null
		visible = false
		return
	if _garrison == null:
		return
	var b = _garrison
	_garrison = null
	visible = true
	var p := _center
	if is_instance_valid(b) and b.has_method("get_approach_point"):
		p = b.get_approach_point(b.get_center() + _fwd * -6.0)
	_teleport(p)
	_order = {type = &"idle"}


func _teleport(p: Vector3) -> void:
	_anchor = p
	_post = p
	_halt()
	var cy := cos(_yaw)
	var sy := sin(_yaw)
	for s: Soldier in soldiers:
		var sl := _slots[s.slot] if s.slot < _slots.size() else Vector2.ZERO
		s.pos = Vector3(p.x + cy * sl.x + sy * sl.y, p.y, p.z - sy * sl.x + cy * sl.y)
		if _world:
			s.pos.y = _world.get_height(s.pos.x, s.pos.z)
		s.prev_pos = s.pos
		s.vel = Vector3.ZERO
		s.hidden = false
		s.cx = -99999
		s.funnel = -1
	_update_center()


# ===========================================================================
# simulation tick (called by UnitManager at physics rate)
# ===========================================================================

func tick(delta: float, tick_no: int) -> void:
	if not _alive:
		return
	if _garrison != null:
		if not Game.is_valid_entity(_garrison):
			set_garrisoned(null)
		else:
			_tick_cooldowns(delta)
			return
	_tick_timers(delta)
	var phase := tick_no + _uid * 7
	if phase % 15 == 0:
		_think_slow(0.5)
		if not _alive:
			return
	if phase % 8 == 3:
		_think_targets()
	_brain(delta)
	if not _alive:
		return
	_update_path()
	_move_anchor(delta)
	_update_soldiers(delta, tick_no)
	if _alive:
		_update_center()


func _tick_cooldowns(delta: float) -> void:
	for id in _cd:
		if _cd[id] > 0.0:
			_cd[id] = maxf(0.0, _cd[id] - delta)


func _tick_timers(delta: float) -> void:
	_tick_cooldowns(delta)
	if _combat_t > 0.0:
		_combat_t -= delta
	if _recent_losses > 0.0:
		_recent_losses = maxf(0.0, _recent_losses - delta * 0.4)
	if _missile_t > 0.0:
		_missile_t -= delta
	if _cover_t > 0.0:
		_cover_t -= delta
	if _fire_t > 0.0:
		_fire_t -= delta
	if _inspire_t > 0.0:
		_inspire_t -= delta
	if _charge_t > 0.0:
		_charge_t -= delta
	if _flank_t > 0.0:
		_flank_t -= delta
	if _force_run_t > 0.0:
		_force_run_t -= delta
		if _force_run_t <= 0.0:
			_charge_bonus = 1.0
	if _kite_t > 0.0:
		_kite_t -= delta
		if _kite_t <= 0.0:
			_halt()
			_post = _anchor
	if _reform_t >= 0.0:
		_reform_t -= delta
		if _reform_t < 0.0:
			_reform()
	# stamina
	if _moving and _want_run:
		_stamina = maxf(0.0, _stamina - delta * (0.03 if _mounted else 0.045))
	elif _engaged_n > 0:
		# hand-to-hand is hard work: a long melee wears a squad down
		_stamina = maxf(0.0, _stamina - delta * 0.022 * (0.3 + 0.7 * minf(1.0, _engaged_n / float(soldiers.size()))))
	else:
		_stamina = minf(1.0, _stamina + delta * (0.05 if supply >= 0.3 else 0.025))
	if _exhausted:
		_exhausted = _stamina < 0.3
	elif _stamina < 0.12:
		_exhausted = true
		if _combat_t > 0.0 and not is_routing:
			_callout(&"exhausted")
	# effective melee damage this tick
	_melee_dmg = _melee_base * _form.melee
	if _wavering:
		_melee_dmg *= 0.85
	if _inspire_t > 0.0:
		_melee_dmg *= 1.2
	if _stamina < TIRED_AT:
		_melee_dmg *= lerpf(TIRED_MELEE, 1.0, _stamina / TIRED_AT)


## Twice a second: morale, supply attrition, burning, fog visibility, strength.
func _think_slow(dt: float) -> void:
	# fog of war (player view)
	if team == Game.player_team or not Game.config.get("fog", true) or _world == null:
		_vis = true
	else:
		_vis = _world.is_visible_to(Game.player_team, _center)
	_strength = _value * get_health_fraction() * (1.0 + 0.12 * veterancy)
	if is_routing:
		_strength *= 0.2
	# burning engines
	if _burn_t > 0.0:
		_burn_t -= dt
		if _burn_t <= 0.0 and _fire_fx != null and is_instance_valid(_fire_fx):
			_fire_fx.queue_free()
			_fire_fx = null
		if not soldiers.is_empty():
			var s: Soldier = soldiers[0]
			hurt(s, s.max_hp * 0.03 * dt, &"fire", null, s.pos)
			if not _alive:
				return
	# starvation
	var fighter := category in [&"infantry", &"ranged", &"cavalry", &"hero"]
	if supply <= 0.001 and fighter:
		for s: Soldier in soldiers:
			if s.hp > s.max_hp * 0.25:
				s.hp -= s.max_hp * 0.005 * dt
	_eval_morale(dt)


func _eval_morale(dt: float) -> void:
	var own := 0.0
	var foe := 0.0
	var friends := 0
	var aura := 0.0
	var foe_near := false
	var foe_close := false
	for o: Squad in _mgr.squads:
		if not o._alive or o._garrison != null:
			continue
		var dx := o._center.x - _center.x
		var dz := o._center.z - _center.z
		var d2 := dx * dx + dz * dz
		if o.team == team:
			if d2 < 400.0 and not o.is_routing:
				own += o._strength
				if o != self:
					friends += 1
			if o._aura_r > 0.0 and o != self and d2 < o._aura_r * o._aura_r:
				aura = maxf(aura, o._aura_m)
		elif d2 < 484.0:
			if o._has_melee or o._has_ranged:
				foe += o._strength
				foe_near = true
				if o._auto and o._has_melee and not o._buildings_only and not o.is_routing \
						and d2 < (o._radius + _radius + 4.0) * (o._radius + _radius + 4.0):
					foe_close = true
	_shock_mult = (1.0 - 0.08 * veterancy) * (0.8 if aura > 0.0 else 1.0) * (0.75 if _inspire_t > 0.0 else 1.0)
	if _rout_immune:
		morale = _max_morale
		_wavering = false
		return
	if is_routing:
		_flee_t += dt
		if foe_near:
			_safe_t = 0.0
			# caught while broken with few men left: the squad dissolves
			if foe_close and soldiers.size() <= maxi(1, int(_max_count * 0.3)) and _max_count > 1:
				_shatter()
				return
		else:
			_safe_t += dt
			morale = minf(_max_morale, morale + 5.0 * dt)
		if _safe_t >= 5.0 and supply > 0.0:
			_rally()
		return
	var rate := 0.0
	if _combat_t > 0.0:
		var ratio := foe / maxf(own, 1.0)
		if ratio > 1.4:
			# being outnumbered gnaws at the nerves, but it is losses and shocks that break a squad
			rate -= minf(ratio - 1.0, 2.0) * 0.6
		elif ratio < 0.7 and foe_near:
			rate += 1.0
		if Game.is_valid_entity(_cur_target) and _center.y - _cur_target.get_center().y > 1.5:
			rate += 0.5
		# a squad cut to pieces, or too spent to lift its arms, will not stand much longer
		if _max_count > 1 and soldiers.size() < _max_count * 0.4:
			rate -= 1.5
		if _exhausted:
			rate -= 1.2
	elif not foe_near:
		rate += 3.0
	else:
		rate += 0.8
	rate += aura / 8.0
	rate += 0.25 * mini(friends, 3)
	if _fire_t > 0.0:
		rate -= 3.0
	if supply < 0.3:
		rate = minf(rate, 0.0)
		if supply <= 0.001:
			rate -= 1.5
	morale = clampf(morale + rate * dt, 0.0, _max_morale)
	_wavering = morale < WAVER_AT
	if morale <= 0.0:
		_start_rout()


func _start_rout() -> void:
	if is_routing or _rout_immune or not _alive:
		return
	is_routing = true
	_wavering = false
	_orders.clear()
	_order = {type = &"rout"}
	_target = null
	_cur_target = null
	_breach = null
	_braced = false
	_pavise = false
	_work_kind = &""
	_safe_t = 0.0
	_flee_t = 0.0
	_halt()
	_reform()
	for s: Soldier in soldiers:
		s.target = null
	Events.squad_routed.emit(self)
	_callout(&"routed")
	# panic spreads; the enemy takes heart
	for o: Squad in _mgr.squads:
		if o != self and o._alive and not o.is_routing and _hdist(o._center, _center) < 24.0:
			if o.team == team:
				o.morale_shock(7.0)
			elif o._combat_t > 0.0:
				o.add_morale(8.0)


func _rally() -> void:
	if not is_routing or not _alive:
		return
	is_routing = false
	morale = maxf(morale, RALLY_MORALE)
	_wavering = morale < WAVER_AT
	_order = {type = &"idle"}
	_halt()
	_post = _anchor
	_post_yaw = _yaw
	_reform()
	_stamina = maxf(_stamina, 0.35)
	Events.squad_rallied.emit(self)
	_callout(&"rallied")


func _shatter() -> void:
	var killer = _last_attacker if Game.is_valid_entity(_last_attacker) else null
	_callout(&"wiped_out")
	for i in range(soldiers.size() - 1, -1, -1):
		if not _alive:
			break
		# the victors earn the experience of the men they ran down, as if they had cut each one down
		if killer is Squad:
			killer.add_xp(soldiers[i].hp)
		_kill(soldiers[i], killer)


# ---------------------------------------------------------------------------
# target acquisition (staggered)
# ---------------------------------------------------------------------------

func _think_targets() -> void:
	if is_routing:
		return
	var type: StringName = _order.type
	# line of fire to whatever we are shooting at
	if _has_ranged:
		var ft = _cur_target
		if Game.is_valid_entity(ft):
			var tc: Vector3 = ft.get_center()
			_fire_los = _world.line_of_sight(_center + UP, tc + UP)
			var adv := 0.0
			if _world.has_method("get_height_advantage"):
				adv = _world.get_height_advantage(_center, tc)
			else:
				adv = clampf((_center.y - tc.y) / 12.0, -1.0, 1.0)
			_height_adv = clampf(adv, -0.5, 1.0)
			_range_bonus = 1.0 + _height_adv * 0.2
		else:
			_range_bonus = 1.0
			_height_adv = 0.0
	if not _auto or not (type == &"idle" or type == &"hold" or type == &"attack_move"):
		return
	if not _has_melee and not (_has_ranged and _shots > 0):
		return
	var ranged := _has_ranged and _shots > 0
	var acq := 14.0
	if stance == &"aggressive" or type == &"attack_move":
		acq = maxf(_sight, _range * _range_bonus)
	elif stance == &"hold" or type == &"hold":
		acq = _range * _range_bonus if ranged else _reach + _radius + 3.0
	elif ranged:
		acq = _range * _range_bonus + 2.0
	var leashed := stance == &"defensive" or stance == &"skirmish"
	var best = null
	var best_score := INF
	var threat: Squad = null
	var threat_d := 12.0
	var now := _mgr.time
	if not _buildings_only:
		for o: Squad in _mgr.squads:
			if o.team == team or not o._alive or o._garrison != null:
				continue
			var d := _hdist(_center, o._center) - o._radius
			if o._has_melee and not o.is_routing and d < threat_d:
				threat_d = d
				threat = o
			if d > acq:
				continue
			if o == _ignored and now < _ignore_until:
				continue
			if not _has_melee and d < _min_range - o._radius:
				continue
			if leashed and type != &"attack_move" and not ranged and _hdist(_post, o._center) - o._radius > LEASH:
				continue
			var score := d
			if o == _target:
				score *= 0.7
			if o == _last_attacker:
				score *= 0.8
			if o.is_routing:
				score *= 1.7
			if not o._auto:
				score *= 1.5
			if score < best_score and _world.is_visible_to(team, o._center):
				best_score = score
				best = o
		# answer whoever is hurting us, even from beyond our usual reach
		if best == null and stance == &"aggressive" and now - _last_attacked_t < 3.0 \
				and Game.is_valid_entity(_last_attacker) and _last_attacker is Squad:
			best = _last_attacker
	if best == null and (type == &"attack_move" or stance == &"aggressive") \
			and (_has_melee or category == &"siege") and Game.economy:
		var bd := INF
		for b in Game.economy.query_buildings(_center, minf(acq, 18.0)):
			if b.team == team or b.team < 0 or not b.is_alive():
				continue
			var d := _hdist(_center, b.get_center())
			if b.def.get("attack") != null:
				d *= 0.6
			if d < bd:
				bd = d
				best = b
	_target = best
	# skirmishers give ground to melee threats
	if stance == &"skirmish" and ranged and threat != null and _kite_t <= 0.0 and not _immobile():
		var away := _center - threat._center
		away.y = 0
		if away.length_squared() < 0.01:
			away = -_fwd
		_kite_dest = _clamp(_center + away.normalized() * 13.0)
		_kite_t = 1.6
		_halt()


# ---------------------------------------------------------------------------
# squad brain: turns the current order into movement / combat intent
# ---------------------------------------------------------------------------

func _brain(delta: float) -> void:
	_allow_melee = _has_melee and not _buildings_only
	# missile troops stand and shoot, until enough of them are caught in hand-to-hand:
	# then the bows are useless and every man must fight
	_in_melee = _has_ranged and _engaged_n >= maxi(2, int(soldiers.size() * 0.25))
	_chase = not _form.tight and not _braced and not _pavise \
		and (stance != &"hold" or _order.type == &"attack") \
		and (_in_melee or not (_has_ranged and _shots > 0))
	_was_firing = _firing
	_firing = false
	_fire_target = null
	_bldg = null
	_want_run = false
	_creep = false
	_cur_target = null
	if is_routing:
		_brain_rout()
		return
	var t: StringName = _order.type
	match t:
		&"idle", &"hold":
			_brain_idle()
		&"move":
			_allow_melee = false
			if _force_run_t > 0.0:
				_want_run = true
			if _breach_step():
				return
			if _arrived:
				_arrived = false
				if stance == &"aggressive" and _blocked_check(_order.pos):
					return
				_want_yaw = _order_facing(_want_yaw)
				_finish_order()
			elif not _has_dest and not _path_pending:
				_set_dest(_clamp(_order.pos))
		&"attack_move":
			if _breach_step():
				return
			if _kite_t > 0.0:
				_do_kite()
			elif _valid_enemy(_target):
				_engage(_target, false)
			else:
				_target = null
				if _force_run_t > 0.0:
					_want_run = true
				if _arrived:
					_arrived = false
					if _hdist(_anchor, _order.pos) > 4.0 and _blocked_check(_order.pos):
						return
					if _hdist(_anchor, _order.pos) <= 4.0 or not _has_dest:
						_finish_order()
				elif not _has_dest and not _path_pending:
					if _hdist(_anchor, _order.pos) < 1.0:
						_finish_order()
					else:
						_set_dest(_clamp(_order.pos))
		&"attack":
			if _breach_step():
				return
			var tg = _order.get("target")
			if not _valid_enemy(tg):
				_finish_order()
			else:
				_engage(tg, true)
		&"garrison":
			_allow_melee = false
			var b = _order.get("building")
			if not Game.is_valid_entity(b):
				_finish_order()
				return
			var ap: Vector3 = b.get_approach_point(_center)
			if _hdist(_center, ap) <= 3.0 or _hdist(_center, b.get_center()) <= b.get_radius() + 2.5:
				var ok: bool = b.garrison_squad(self)
				if ok and _garrison == null:
					set_garrisoned(b)
				if not ok:
					_finish_order()
			else:
				_chase_dest(ap)
		&"ability":
			var id: StringName = _order.get("id", &"")
			var p = _order.get("pos")
			if _ability_block(id) != "" or not (p is Vector3):
				_finish_order()
			elif _ability_in_range(p):
				_halt()
				var o := _order
				_execute_ability(id, p)
				if is_same(_order, o):
					_finish_order()
			elif _hdist(_center, p) < _min_range:
				_finish_order()
			else:
				_chase_dest(p)
		_:
			# worker / cart orders are driven by the Economy
			_allow_melee = false
			if Game.economy == null or Game.economy.process_worker_order(self, _order, delta):
				_finish_order()


func _order_facing(default_yaw: float) -> float:
	var f = _order.get("facing")
	if f is Vector3 and Vector2(f.x, f.z).length_squared() > 0.0001:
		return atan2(-f.x, -f.z)
	return default_yaw


func _brain_idle() -> void:
	var holding: bool = stance == &"hold" or _order.type == &"hold"
	if _kite_t > 0.0 and not holding:
		_do_kite()
		return
	var tg = _target
	if tg != null:
		if _valid_enemy(tg):
			var leashed: bool = (stance == &"defensive" or stance == &"skirmish") and tg.entity_kind == &"squad"
			if leashed and _hdist(_anchor, _post) > LEASH and not (_has_ranged and _shots > 0):
				_ignored = tg
				_ignore_until = _mgr.time + 5.0
				_target = null
			else:
				_engage(tg, false)
				return
		_target = null
		if stance == &"aggressive":
			_post = _anchor
			_post_yaw = _yaw
	_arrived = false
	if not holding and not _immobile():
		if not _has_dest and not _path_pending:
			if _hdist2(_anchor, _post) > 2.25:
				_set_dest(_post)
			elif not _moving:
				_want_yaw = _post_yaw
	# self-preservation under missile fire
	if _missile_t > 0.0 and _engaged_n == 0 and not _moving:
		if _shield > 0.0 or _pavise:
			var dx := _missile_pos.x - _center.x
			var dz := _missile_pos.z - _center.z
			if dx * dx + dz * dz > 1.0:
				_want_yaw = atan2(-dx, -dz)
		elif category == &"ranged" and not holding and not _immobile() and _cover_t <= 0.0 \
				and _order.type == &"idle":
			_cover_t = 8.0
			var c = _world.find_cover_near(_center, _missile_pos, 10.0)
			if c is Vector3 and _hdist2(c, _center) > 4.0:
				_post = c
	# step out of flames
	if _fire_t > 0.0 and not holding and not _immobile() and _cover_t <= 6.0 and _order.type == &"idle":
		_cover_t = 9.0
		var away := _center - _fire_pos
		away.y = 0
		if away.length_squared() < 0.01:
			away = -_fwd
		_post = _clamp(_center + away.normalized() * 7.0)


func _do_kite() -> void:
	_want_run = true
	_allow_melee = false
	if not _has_dest and not _path_pending:
		_set_dest(_kite_dest)


func _brain_rout() -> void:
	_allow_melee = false
	_want_run = true
	if _has_dest or _path_pending:
		return
	if _arrived and _flee_t < 4.0:
		return
	_arrived = false
	_flee_t = 0.0
	var dest := _center
	var keep = Game.economy.get_keep(team) if Game.economy else null
	if Game.is_valid_entity(keep) and _hdist(_center, keep.get_center()) > keep.get_radius() + 10.0:
		dest = keep.get_approach_point(_center)
	else:
		var away := Vector3.ZERO
		for o: Squad in _mgr.squads:
			if o._alive and o.team != team and _hdist2(o._center, _center) < 900.0:
				var d := _center - o._center
				d.y = 0
				away += d.normalized() / maxf(1.0, d.length())
		if away.length_squared() < 0.0001:
			return
		dest = _clamp(_center + away.normalized() * 40.0)
		if _world.has_method("find_nearest_walkable"):
			dest = _world.find_nearest_walkable(dest, 20.0)
	_set_dest(dest)


func _valid_enemy(e) -> bool:
	if not Game.is_valid_entity(e) or e.team == team:
		return false
	if e is Squad and e._garrison != null:
		return false
	return true


## Closes with / shoots at `tg`. `explicit` = ordered by the player (ignores stance leash).
func _engage(tg, explicit: bool) -> void:
	_cur_target = tg
	var tc: Vector3 = tg.get_center()
	var tr: float = tg.get_radius()
	var dx := tc.x - _center.x
	var dz := tc.z - _center.z
	var dist := sqrt(dx * dx + dz * dz)
	var gap := dist - tr
	var is_bldg: bool = tg.entity_kind == &"building"
	var can_move: bool = not _immobile() and (explicit or (stance != &"hold" and _order.type != &"hold"))
	if _force_run_t > 0.0:
		_want_run = true
	if _has_ranged and _shots > 0:
		var rng := _range * _range_bonus
		if gap <= rng and (_fire_los or not _direct_fire) and (_has_melee or dist >= _min_range):
			_halt()
			_want_yaw = atan2(-dx, -dz)
			_fire_target = tg
			if _setup_time > 0.0:
				_setup_t += 1.0 / Engine.physics_ticks_per_second
			if _setup_t >= _setup_time and absf(angle_difference(_yaw, _want_yaw)) < 0.7:
				_firing = true
			return
		if dist < _min_range and not _has_melee:
			return
		if can_move:
			_chase_dest(tc)
		return
	if not _has_melee or (_buildings_only and not is_bldg):
		if explicit:
			_finish_order()
		else:
			_target = null
		return
	if is_bldg:
		_allow_melee = _allow_melee and stance != &"hold"
		var ap: Vector3 = tg.get_approach_point(_center)
		if dist < tr + 10.0:
			_bldg = tg
			_bc = tc
			_bh = _bldg_half(tg)
		if can_move:
			if _hdist2(_anchor, ap) > 1.5:
				_chase_dest(ap)
			else:
				_halt()
		if not _moving:
			_want_yaw = atan2(-dx, -dz)
		return
	var contact := gap <= _half.y + _reach + 0.6
	if contact or _engaged_n > 0:
		# press on until a fair share of the line has someone to fight
		var want := maxi(1, mini(soldiers.size(), tg.get_soldier_count()) / 2)
		if _engaged_n < want and can_move and gap > 0.3 and not _form.tight:
			_chase_dest(tc)
			if _charge_t > 0.0:
				_want_run = true
				_charge_t = 2.0
			else:
				_creep = true
		else:
			_halt()
		if not _moving or contact:
			_want_yaw = atan2(-dx, -dz)
	elif can_move:
		_chase_dest(tc)
		if _arrived and gap > _half.y + _reach + 4.0:
			_arrived = false
			_blocked_check(tc)
		if gap < _charge_dist and _stamina > 0.15:
			_want_run = true
			if _charge_t <= 0.0:
				_begin_charge()
			_charge_t = 2.0
		elif _missile_t > 0.0 and _stamina > 0.3:
			_want_run = true          # close at the double under arrows
	elif not _moving:
		_want_yaw = atan2(-dx, -dz)


func _begin_charge() -> void:
	_charge_t = 2.0
	_charge_run = 0.0
	for s: Soldier in soldiers:
		s.charged = false
	# announce real charges (not every shuffle back into contact)
	if (_mounted or _charge_mult >= 1.1) and _max_count > 1 and _mgr.time - _charge_call_t > 10.0:
		var tg = _cur_target
		if tg == null and _order.type == &"attack":
			tg = _order.get("target")
		if not Game.is_valid_entity(tg):
			tg = null
		if tg == null or tg.entity_kind != &"squad" or _hdist(_center, tg.get_center()) - tg.get_radius() > _charge_need * 0.8:
			_charge_call_t = _mgr.time
			Events.squad_charged.emit(self, tg)
			_callout(&"charge")


func _callout(kind: StringName) -> void:
	Events.combat_callout.emit(_center, kind, team)


func _immobile() -> bool:
	return _braced or _pavise


## Keeps fighting the wall/gate chosen by _blocked_check. True while busy with it.
func _breach_step() -> bool:
	if _breach == null:
		return false
	if _valid_enemy(_breach):
		_engage(_breach, true)
		return true
	_breach = null
	_halt()
	_arrived = false
	return false


## Called when a path ended short of `goal`: if enemy fortifications seal the
## way, picks the nearest blocking wall or gate to break down.
func _blocked_check(goal: Vector3) -> bool:
	if _mgr.time < _next_block_check:
		return false
	_next_block_check = _mgr.time + 2.0
	if _hdist2(_anchor, goal) < 16.0 or Game.economy == null:
		return false
	if not (_has_melee or category == &"siege"):
		return false
	if _world.is_reachable(_anchor, goal, team):
		return false
	var best = null
	var bs := INF
	for b in Game.economy.query_buildings(_anchor, 20.0):
		if b.team == team or b.team < 0 or not b.is_alive():
			continue
		var bc: Vector3 = b.get_center()
		var d := _hdist(_anchor, bc) + 0.3 * _hdist(bc, goal)
		var bd: Dictionary = b.def
		if bd.get("is_gate", false):
			d -= 5.0
		elif not bd.get("is_wall", false):
			d += 8.0
		if d < bs:
			bs = d
			best = b
	_breach = best
	return best != null


func _bldg_half(b) -> Vector2:
	var sz = b.def.get("size") if b.get("def") is Dictionary else null
	if sz is Vector2i:
		var odd: bool = (int(b.get("rot_steps")) & 1) == 1 if b.get("rot_steps") != null else false
		var hx: float = (sz.y if odd else sz.x) * 1.0     # cells * CELL(2 m) / 2
		var hz: float = (sz.x if odd else sz.y) * 1.0
		return Vector2(hx, hz)
	var r: float = b.get_radius() * 0.75
	return Vector2(r, r)


# ---------------------------------------------------------------------------
# anchor movement and pathing
# ---------------------------------------------------------------------------

func _halt() -> void:
	_has_dest = false
	_path_pending = false
	_path_i = 0
	if not _path.is_empty():
		_path = PackedVector3Array()


func _set_dest(p: Vector3) -> void:
	if _has_dest and _hdist2(_dest, p) < 0.09:
		return
	_dest = p
	_has_dest = true
	_path_pending = true
	_arrived = false


## Like _set_dest but tolerant of a moving goal (re-paths only on real drift).
func _chase_dest(p: Vector3) -> void:
	if _has_dest:
		var tol := maxf(1.5, _hdist(_anchor, p) * 0.12)
		if _hdist2(_dest, p) < tol * tol:
			return
	elif _hdist2(_anchor, p) < 0.09:
		return
	_dest = p
	_has_dest = true
	_path_pending = true
	_arrived = false


func _update_path() -> void:
	if not _path_pending or not _mgr.take_path_budget():
		return
	_path_pending = false
	var p: PackedVector3Array = _world.find_path(_anchor, _dest, _path_opts)
	_path_i = 0
	_path = p
	if p.is_empty():
		_has_dest = false
		_arrived = true
		return
	while _path_i < p.size() - 1 and _hdist2(p[_path_i], _anchor) < 2.25:
		_path_i += 1


func _move_anchor(delta: float) -> void:
	var base := _run_speed if (_want_run and _stamina > 0.02) else _walk_speed
	var sp: float = base * _speed_mult * _form.speed
	if _stamina < 0.12:
		sp *= 0.85
	if is_routing:
		sp = maxf(sp, _run_speed * _speed_mult * 0.85) * ROUT_SPEED   # fear lends wings, tired or not
	if _moving or _has_dest:
		sp *= _world.get_speed_mult(_anchor)
	_cur_speed = sp
	_moving = false
	if _has_dest and _path_i < _path.size() and not _immobile():
		if _setup_time > 0.0:
			_setup_t = 0.0
		if _creep:
			sp *= 0.4
		# wait for stragglers
		var lag := _hdist(_center, _anchor)
		sp *= clampf(1.7 - lag / 3.0, 0.25, 1.0)
		var wp := _path[_path_i]
		var dx := wp.x - _anchor.x
		var dz := wp.z - _anchor.z
		var d := sqrt(dx * dx + dz * dz)
		var step := sp * delta
		if d <= step + 0.02:
			_anchor.x = wp.x
			_anchor.z = wp.z
			_path_i += 1
			if _path_i >= _path.size():
				_has_dest = false
				_arrived = true
				_path = PackedVector3Array()
				_path_i = 0
		else:
			_anchor.x += dx / d * step
			_anchor.z += dz / d * step
			_want_yaw = atan2(-dx, -dz)
			if _charge_t > 0.0 and _want_run:
				_charge_run += step
		_anchor.y = _world.get_height(_anchor.x, _anchor.z)
		_moving = true
		if _trail.is_empty() or _hdist2(_trail[_trail.size() - 1], _anchor) > 4.0:
			_trail.append(_anchor)
			if _trail.size() > 16:
				_trail.pop_front()
				_trail_base += 1
	# wheel the formation
	var diff := angle_difference(_yaw, _want_yaw)
	if absf(diff) > 0.001:
		if absf(diff) > 1.9 and _mgr.time - _snap_t > 1.0:
			# about-face: turn on the spot instead of wheeling through ourselves
			_yaw = _want_yaw
			_snap_t = _mgr.time
			_assign_slots()
		else:
			var rate := (2.4 if _mounted else 1.9) * delta
			_yaw += clampf(diff, -rate, rate)
	_fwd = Vector3(-sin(_yaw), 0.0, -cos(_yaw))


func _face_point(p: Vector3) -> void:
	var dx := p.x - _center.x
	var dz := p.z - _center.z
	if dx * dx + dz * dz > 0.25:
		_want_yaw = atan2(-dx, -dz)


func _layout_form() -> StringName:
	return &"loose" if is_routing else formation


## Rebuilds the slot layout for the men still standing and hands out slots.
func _reform() -> void:
	_reform_t = -1.0
	if soldiers.is_empty():
		return
	_slots = Formations.layout(_layout_form(), soldiers.size(), _spacing)
	_half = Formations.half_extents(_slots)
	_assign_slots()


## Greedy nearest-soldier assignment, front slots first.
func _assign_slots() -> void:
	var n := soldiers.size()
	if _slots.size() != n:
		_slots = Formations.layout(_layout_form(), n, _spacing)
		_half = Formations.half_extents(_slots)
	if n == 1:
		soldiers[0].slot = 0
		return
	var used := PackedByteArray()
	used.resize(n)
	var cy := cos(_yaw)
	var sy := sin(_yaw)
	for j in n:
		var sl := _slots[j]
		var gx := _anchor.x + cy * sl.x + sy * sl.y
		var gz := _anchor.z - sy * sl.x + cy * sl.y
		var best := -1
		var bd := INF
		for i in n:
			if used[i] == 0:
				var s: Soldier = soldiers[i]
				var ddx := s.pos.x - gx
				var ddz := s.pos.z - gz
				var d2 := ddx * ddx + ddz * ddz
				if d2 < bd:
					bd = d2
					best = i
		used[best] = 1
		soldiers[best].slot = j


func _update_center() -> void:
	var n := soldiers.size()
	if n == 0:
		return
	var sx := 0.0
	var sy := 0.0
	var sz := 0.0
	for s: Soldier in soldiers:
		sx += s.pos.x
		sy += s.pos.y
		sz += s.pos.z
	var c := Vector3(sx / n, sy / n, sz / n)
	var r2 := 0.0
	for s: Soldier in soldiers:
		var dx := s.pos.x - c.x
		var dz := s.pos.z - c.z
		r2 = maxf(r2, dx * dx + dz * dz)
	_velocity = (c - _center) * Engine.physics_ticks_per_second
	_center = c
	_radius = maxf(1.0, sqrt(r2) + _body_r)
	position = c
	rotation.y = _yaw


# ---------------------------------------------------------------------------
# per-soldier simulation
# ---------------------------------------------------------------------------

func _update_soldiers(delta: float, tick_no: int) -> void:
	var cy := cos(_yaw)
	var sy := sin(_yaw)
	var ax := _anchor.x
	var az := _anchor.z
	var form_sp := _cur_speed * 1.3 + 0.5
	if not _moving:
		form_sp = _walk_speed * _speed_mult * 1.15
	var chase_sp := _walk_speed * _speed_mult * 1.35
	if is_routing:
		chase_sp = maxf(chase_sp, _cur_speed * 1.15)
	elif _charge_t > 0.0:
		# the rear rows of a charge keep their speed after the front has struck home
		chase_sp = maxf(chase_sp, maxf(_cur_speed, _run_speed * _speed_mult * 0.9) * 1.15)
	var allow_melee := _allow_melee
	var charging := _charge_t > 0.0
	# men hold their place in the line and fight what comes within a few paces of it;
	# only a charge or a pursuit lets them run free
	var leash := 10.0
	if not charging and Game.is_valid_entity(_cur_target) and _cur_target.entity_kind == &"squad" \
			and not _cur_target.is_routing:
		leash = SLOT_LEASH + _reach + _half.y      # deep formations (wedge) feed their rear rows in
	var leash2 := leash * leash
	var fire_ok := _firing and _fire_target != null and not _in_melee
	if fire_ok and not _was_firing:
		# first volley goes off together
		for s: Soldier in soldiers:
			s.cd = minf(maxf(s.cd, 0.0), 0.5) + randf() * 0.25
	var working := _work_kind != &""
	var bl = _bldg
	var parity := tick_no & 1
	var idle_state := Soldier.BRACING if (_braced or _pavise) else Soldier.IDLE
	var engaged := 0
	var kacc := minf(1.0, 9.0 * delta)
	var kturn := minf(1.0, 10.0 * delta)
	var trail_n := _trail.size()
	for i in range(soldiers.size() - 1, -1, -1):
		var s: Soldier = soldiers[i]
		s.prev_pos = s.pos
		s.prev_yaw = s.yaw
		if s.cd > 0.0:
			s.cd -= delta
		if s.anim > 0.0:
			s.anim += delta * _anim_rate
			if s.anim >= 1.0:
				s.anim = 0.0
		if s.flinch > 0.0:
			s.flinch -= delta
		if s.knock > 0.0:
			s.knock -= delta
			s.vel *= 0.86
			s.pos.x += s.vel.x * delta
			s.pos.z += s.vel.z * delta
			s.speed = 0.0
			continue
		var scan := (s.uid & 1) == parity
		if scan:
			_scan(s, allow_melee)
		var sl := _slots[s.slot]
		var gx := ax + cy * sl.x + sy * sl.y
		var gz := az - sy * sl.x + cy * sl.y
		var px := s.pos.x
		var pz := s.pos.z
		var sp := form_sp
		var st := idle_state
		var face := _yaw
		var acted := false
		var chasing := false
		if is_routing:
			st = Soldier.FLEEING
		elif working:
			st = Soldier.WORKING
			face = atan2(-(_work_look.x - px), -(_work_look.z - pz))
			acted = true
			if s.anim <= 0.0:
				s.anim = 0.01
		else:
			if allow_melee:
				var t: Soldier = s.target
				if t != null and (t.hp <= 0.0 or t.hidden):
					t = null
					s.target = null
				if t == null:
					t = s.near
					if t != null and (t.hp <= 0.0 or t.hidden):
						t = null
					s.target = t
				if t != null:
					var dx := t.pos.x - px
					var dz := t.pos.z - pz
					var d2 := dx * dx + dz * dz
					if d2 > 64.0:
						s.target = null
					else:
						var reach := _reach + t.radius + s.radius * 0.5
						if d2 <= reach * reach:
							face = atan2(-dx, -dz)
							st = Soldier.FIGHTING
							acted = true
							engaged += 1
							t.duel_n += 1
							gx = px
							gz = pz
							if charging and not s.charged:
								_charge_impact(s, t)
							elif s.cd <= 0.0:
								_melee_attack(s, t)
							if not _alive:
								return
							if s.hp <= 0.0:
								continue
						elif _chase:
							var ox := t.pos.x - gx
							var oz := t.pos.z - gz
							if ox * ox + oz * oz < leash2:
								face = atan2(-dx, -dz)
								st = Soldier.FIGHTING
								acted = true
								chasing = true
								t.duel_n += 1
								# stop at weapon's length, not inside the other man
								# (a charge runs on through him)
								var vs2: Squad = t.squad
								var both := minf(reach, vs2._reach + s.radius + t.radius * 0.5) if vs2._has_melee else reach
								var stand := 0.0 if charging else (both - 0.25) / sqrt(d2)
								gx = t.pos.x - dx * stand
								gz = t.pos.z - dz * stand
								sp = chase_sp
							else:
								s.target = null
			if not acted and bl != null and _has_melee:
				# nearest point of the footprint to this man's place in the line
				var qx := clampf(gx, _bc.x - _bh.x, _bc.x + _bh.x)
				var qz := clampf(gz, _bc.z - _bh.y, _bc.z + _bh.y)
				var nx := clampf(px, _bc.x - _bh.x, _bc.x + _bh.x)
				var nz := clampf(pz, _bc.z - _bh.y, _bc.z + _bh.y)
				var bdx := nx - px
				var bdz := nz - pz
				var bd2 := bdx * bdx + bdz * bdz
				var hit_r := _reach + 0.5
				if bd2 <= hit_r * hit_r:
					st = Soldier.FIGHTING
					acted = true
					engaged += 1
					if bd2 > 0.0001:
						face = atan2(-bdx, -bdz)
					gx = px
					gz = pz
					if s.cd <= 0.0:
						_hit_building(s, bl, Vector3(nx, s.pos.y + 1.0, nz))
						if not _alive:
							return
				else:
					var ex := gx - qx
					var ez := gz - qz
					var el := sqrt(ex * ex + ez * ez)
					if el > 0.01:
						var off := s.radius + minf(_reach * 0.5, 1.0)
						gx = qx + ex / el * off
						gz = qz + ez / el * off
					else:
						gx = px
						gz = pz
					sp = chase_sp
					st = Soldier.MOVING
			if not acted and fire_ok:
				st = Soldier.FIRING
				if s.cd <= 0.45 and s.anim <= 0.0:
					s.anim = 0.01          # draw
				if s.cd <= 0.0 and s.speed < 0.8:
					_fire(s)
		# breadcrumb following after being blocked by an obstacle
		if s.funnel >= 0 and not chasing:
			var fi := s.funnel - _trail_base
			if fi < 0:
				fi = 0
				s.funnel = _trail_base
			if fi >= trail_n:
				s.funnel = -1
			else:
				var c := _trail[fi]
				var cdx := c.x - px
				var cdz := c.z - pz
				if cdx * cdx + cdz * cdz < 1.7:
					s.funnel += 1
				else:
					gx = c.x
					gz = c.z
		# steer
		var tx := gx - px
		var tz := gz - pz
		var d := sqrt(tx * tx + tz * tz)
		var vx := 0.0
		var vz := 0.0
		if d > 0.08:
			var v := minf(sp if d < 6.0 else maxf(sp, _run_speed * _speed_mult), d * 5.0) / d
			vx = tx * v
			vz = tz * v
		vx += s.push.x
		vz += s.push.z
		s.vel.x += (vx - s.vel.x) * kacc
		s.vel.z += (vz - s.vel.z) * kacc
		var sp2 := s.vel.x * s.vel.x + s.vel.z * s.vel.z
		if sp2 > 0.01:
			var nx := px + s.vel.x * delta
			var nz := pz + s.vel.z * delta
			var ccx := int(nx * NAV_INV)
			var ccz := int(nz * NAV_INV)
			if ccx != s.cx or ccz != s.cz:
				if _cell_ok(s, ccx, ccz, nx, nz):
					s.cx = ccx
					s.cz = ccz
				else:
					# blocked: stop, then walk the squad's breadcrumbs around the obstacle
					nx = px
					nz = pz
					s.vel.x = 0.0
					s.vel.z = 0.0
					sp2 = 0.0
					s.stuck += 0.5
					if not chasing and trail_n > 0:
						if s.funnel >= 0:
							s.funnel -= 1
							if s.funnel < _trail_base:
								s.funnel = -1
						else:
							s.funnel = _nearest_crumb(px, pz)
			s.pos.x = nx
			s.pos.z = nz
			if scan:
				s.pos.y = _world.get_height(nx, nz)
			var spd := sqrt(sp2)
			s.speed = spd
			s.walk += spd * delta * _stride
			if spd > 0.35 and st == idle_state:
				st = Soldier.MOVING
			if spd > 0.7 and (st == Soldier.MOVING or st == Soldier.FLEEING or chasing):
				face = atan2(-s.vel.x, -s.vel.z)
		else:
			s.speed = 0.0
		# failsafe: a man hopelessly separated rejoins the standard
		if d > 9.0 and not chasing:
			s.stuck += delta
			if s.stuck > 7.0:
				s.stuck = 0.0
				s.funnel = -1
				s.pos = Vector3(ax, _anchor.y, az)
				s.cx = -99999
		elif s.stuck > 0.0:
			s.stuck = maxf(0.0, s.stuck - delta)
		s.yaw = lerp_angle(s.yaw, face, kturn)
		s.state = st
	_engaged_n = engaged


func _nearest_crumb(px: float, pz: float) -> int:
	var best := -1
	var bd := INF
	for i in _trail.size():
		var c := _trail[i]
		var d := (c.x - px) * (c.x - px) + (c.z - pz) * (c.z - pz)
		if d < bd:
			bd = d
			best = i
	return best + _trail_base if best >= 0 else -1


## May a soldier step into nav cell (ccx, ccz)? Unwalkable cells are refused
## unless the squad's own path runs through them (friendly gates) or the man
## is already standing somewhere unwalkable.
func _cell_ok(s: Soldier, ccx: int, ccz: int, nx: float, nz: float) -> bool:
	if _world.is_walkable(Vector2i(ccx, ccz)):
		return true
	if s.cx == -99999 or not _world.is_walkable(Vector2i(s.cx, s.cz)):
		return true
	var dx := nx - _anchor.x
	var dz := nz - _anchor.z
	if dx * dx + dz * dz < 5.0:
		return true
	for c in _trail:
		dx = nx - c.x
		dz = nz - c.z
		if dx * dx + dz * dz < 5.0:
			return true
	return false


## Neighbour scan: separation push + nearest enemy soldier.
func _scan(s: Soldier, want_enemy: bool) -> void:
	var grid: Dictionary = _mgr.grid
	var px := s.pos.x
	var pz := s.pos.z
	var cx := int(px * HASH_INV)
	var cz := int(pz * HASH_INV)
	var pushx := 0.0
	var pushz := 0.0
	var best: Soldier = null
	var best_d := 30.0
	var my_r := s.radius
	for oz in range(cz - 1, cz + 2):
		var row := oz * 4096
		for ox in range(cx - 1, cx + 2):
			var arr = grid.get(row + ox)
			if arr == null:
				continue
			for o: Soldier in arr:
				if o == s or o.hp <= 0.0:
					continue
				var dx := px - o.pos.x
				var dz := pz - o.pos.z
				var d2 := dx * dx + dz * dz
				var rr := my_r + o.radius
				if o.team != team:
					if want_enemy:
						# spread duels out: each man weighs candidates a little differently
						# and prefers an opponent nobody else is fighting yet
						var busy: int = o.duel_prev - (1 if o == s.target else 0)
						var sc := d2 * (1.0 + 0.2 * ((o.uid + s.uid) & 3)) * (1.0 + 0.6 * clampi(busy, 0, 3))
						if sc < best_d:
							best = o
							best_d = sc
					rr *= 1.2
				if d2 < rr * rr and d2 > 0.0001:
					var d := sqrt(d2)
					var f := (rr - d) / (d * rr) * 7.0
					if o.radius > my_r * 1.5:
						f *= 2.0
					pushx += dx * f
					pushz += dz * f
	var pl := pushx * pushx + pushz * pushz
	if pl > 30.0:
		var k := sqrt(30.0 / pl)
		pushx *= k
		pushz *= k
	s.push.x = pushx
	s.push.z = pushz
	s.near = best


## 0 = from the front, 1 = flank, 2 = rear (relative to `vs` formation facing).
func _flank_vs(vs: Squad) -> int:
	if vs.is_routing:
		return 2
	if vs._max_count == 1:
		return 0
	var dx := _center.x - vs._center.x
	var dz := _center.z - vs._center.z
	var l := sqrt(dx * dx + dz * dz)
	if l < 0.5:
		return 0
	var dot := (dx * vs._fwd.x + dz * vs._fwd.z) / l
	if dot > 0.2:
		return 0
	if dot > -0.6:
		return 1
	return 2


func _melee_attack(s: Soldier, t: Soldier) -> void:
	var vs: Squad = t.squad
	s.cd = _melee_cd * randf_range(0.9, 1.15)
	s.anim = 0.01
	_combat_t = 4.0
	var dmg := _melee_dmg * MELEE_PACE * randf_range(0.85, 1.15)
	var b = _bonus_vs.get(vs.category)
	if b != null:
		dmg *= b
	var blocked := false
	var fl := _flank_vs(vs)
	if fl == 0:
		if vs._shield > 0.0 and randf() < minf(0.85, vs._shield * (1.5 if vs.formation == &"shield_wall" else 1.0)):
			blocked = true
			dmg *= 0.4
		dmg *= vs._form.front_def
		if vs._braced:
			dmg *= 0.85
		# horsemen cannot get past a hedge of levelled points
		if _mounted and vs._reach >= 2.0 and vs.is_braced():
			dmg *= 0.55
	else:
		dmg *= (FLANK_MULT if fl == 1 else REAR_MULT) * vs._form.flank_vuln
		vs.morale_shock((4.0 if fl == 1 else 8.0) / maxf(4.0, vs._max_count))
		_flank_hit(vs, fl)
	var dy := s.pos.y - t.pos.y
	if absf(dy) > 0.25:
		dmg *= 1.0 + clampf(dy / 2.5, -1.0, 1.0) * HIGH_GROUND_MELEE
	Events.melee_hit.emit(t.pos, _melee_type, blocked)
	vs.hurt(t, dmg, _melee_type, self, s.pos)


func _charge_impact(s: Soldier, t: Soldier) -> void:
	s.charged = true
	var vs: Squad = t.squad
	var speed_f := clampf(s.speed / maxf(_run_speed * _speed_mult, 0.1), 0.0, 1.2)
	if speed_f < 0.45:
		if s.cd <= 0.0:
			_melee_attack(s, t)
		return
	_combat_t = 4.0
	s.anim = 0.01
	s.cd = _melee_cd * 0.7
	var dx := t.pos.x - s.pos.x
	var dz := t.pos.z - s.pos.z
	var l := maxf(0.01, sqrt(dx * dx + dz * dz))
	dx /= l
	dz /= l
	var strength: float = _charge_mult * speed_f * _form.charge * _charge_bonus * get_charge_momentum()
	if _stamina < TIRED_AT:
		strength *= lerpf(TIRED_MELEE, 1.0, _stamina / TIRED_AT)
	var fl := _flank_vs(vs)
	var emit_strength: float = strength * minf(_mass, 4.0) * 0.4
	if _mounted and fl == 0 and vs.is_braced() and vs._reach >= 2.0 and vs._has_melee:
		# ran onto planted spears: the charge is turned back on the riders
		var rb = vs._bonus_vs.get(category)
		var rdmg: float = (vs._melee_base * (rb if rb != null else 1.0) * 2.4 + _melee_base * strength * 0.8) * speed_f
		s.vel = Vector3(-dx, 0, -dz) * 3.0
		s.knock = 0.7
		morale_shock(48.0 / maxf(4.0, _max_count))
		vs._combat_t = 4.0
		vs.add_morale(1.5)
		if _mgr.time - vs._hold_call_t > 8.0:
			vs._hold_call_t = _mgr.time
			vs._callout(&"spears_hold")
		Events.melee_hit.emit(s.pos, vs._melee_type, false)
		_emit_charge(s.pos, emit_strength * 0.5)
		hurt(s, rdmg, vs._melee_type, vs, t.pos, 0.5)
		return
	var dmg: float = _melee_base * _form.melee * strength
	if not _mounted:
		dmg *= FOOT_CHARGE         # a shove and a first blow, not a lance at the gallop
	var b = _bonus_vs.get(vs.category)
	if b != null:
		dmg *= b
	var fmult := 1.0
	if fl > 0:
		fmult = (FLANK_MULT if fl == 1 else REAR_MULT) * vs._form.flank_vuln
		_flank_hit(vs, fl)
	elif vs._shield > 0.0 and not _mounted and randf() < vs._shield:
		dmg *= 0.4
	var push := (2.0 + _mass) * speed_f / maxf(1.0, vs._mass)
	t.vel += Vector3(dx, 0, dz) * push
	if _mass >= 2.0 and vs._mass < _mass:
		t.knock = maxf(t.knock, 0.6 + 0.5 * get_charge_momentum())
	elif vs._mass <= _mass and strength > 1.0 and not vs.is_braced():
		t.knock = maxf(t.knock, 0.25)       # staggered by a foot charge
	vs.morale_shock((1.9 if _mounted else 0.7) * minf(strength, 3.5) * fmult * 10.0 / maxf(6.0, vs._max_count))
	Events.melee_hit.emit(t.pos, _melee_type, false)
	_emit_charge(t.pos, emit_strength)
	vs.hurt(t, dmg * fmult, _melee_type, self, s.pos)


## First flank / rear contact on `vs`: a one-off morale shock (full when `vs` is
## already pinned by someone else, light otherwise) and the FLANKED callout.
func _flank_hit(vs: Squad, fl: int) -> void:
	if vs._flank_t > 0.0 or vs.is_routing or not vs._alive:
		vs._flank_t = maxf(vs._flank_t, 2.0)
		return
	vs._flank_t = FLANK_COOLDOWN
	var pinned: bool = Game.is_valid_entity(vs._cur_target) and vs._cur_target != self and vs._engaged_n > 0
	var shock := FLANK_SHOCK if fl == 1 else REAR_SHOCK
	if not pinned:
		shock *= 0.4
	else:
		Events.squad_flanked.emit(vs, self, fl)
		vs._callout(&"flanked" if fl == 1 else &"rear")
	if _mounted:
		shock *= 1.3
	vs.morale_shock(shock)


func _emit_charge(p: Vector3, strength: float) -> void:
	if _mgr.time - _charge_emit_t < 0.6:
		return
	_charge_emit_t = _mgr.time
	Events.charge_impact.emit(p, strength)


func _hit_building(s: Soldier, b, hit_pos: Vector3) -> void:
	s.cd = _melee_cd * randf_range(0.9, 1.15)
	s.anim = 0.01
	_combat_t = 4.0
	var dmg := _melee_dmg * randf_range(0.9, 1.1) * _siege_mult
	Events.melee_hit.emit(hit_pos, _melee_type, false)
	_mgr.note_attacked(b, self)
	add_xp(dmg * 0.1)
	b.take_damage(dmg, _melee_type, self, hit_pos)


func _fire(s: Soldier) -> void:
	var tg = _fire_target
	if not Game.is_valid_entity(tg):
		_fire_target = null
		return
	var aim: Vector3
	var tvel := Vector3.ZERO
	var tb = null
	if tg is Squad:
		var arr: Array = tg.soldiers
		if arr.is_empty():
			return
		var ts: Soldier = arr[randi() % arr.size()]
		aim = ts.pos
		tvel = ts.vel
	else:
		var r: float = tg.get_radius() * 0.45
		aim = tg.get_center() + Vector3(randf_range(-r, r), 0, randf_range(-r, r))
		tb = tg
	var dx := aim.x - s.pos.x
	var dz := aim.z - s.pos.z
	if dx * dx + dz * dz < _min_range * _min_range:
		s.cd = 0.6
		return
	_shots -= 1
	s.cd = _ranged_cd * randf_range(0.94, 1.1) * (1.25 if _fire_arrows else 1.0)
	s.anim = 0.5
	_combat_t = 4.0
	var spec := _spec
	if not _fire_los or absf(_height_adv) > 0.1:
		spec = _spec.duplicate()
		if not _fire_los:
			spec.accuracy = float(spec.accuracy) * 0.7
		# plunging fire from a height bites deeper; shooting uphill is feeble
		spec.damage = float(spec.damage) * (1.0 + _height_adv * HIGH_GROUND_MISSILE)
	var up := Vector3(0, 2.6, 0) if category == &"siege" else UP
	_mgr.launch(s.pos + up, aim, tvel, spec, team, self, tb)
	if _shots <= 0:
		_firing = false
		_fire_target = null


## Called by the projectile system when a missile lands among us.
func on_missile(from: Vector3) -> void:
	_missile_t = 4.0
	_missile_pos = from
	_combat_t = maxf(_combat_t, 2.0)


static func _hdist(a: Vector3, b: Vector3) -> float:
	var dx := a.x - b.x
	var dz := a.z - b.z
	return sqrt(dx * dx + dz * dz)


static func _hdist2(a: Vector3, b: Vector3) -> float:
	var dx := a.x - b.x
	var dz := a.z - b.z
	return dx * dx + dz * dz


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		# soldiers reference each other as duel targets: break the cycles
		for s in soldiers:
			s.target = null
			s.near = null
			s.squad = null
