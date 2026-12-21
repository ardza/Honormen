extends Control
## Alerts feed: Events.alert(kind, text, pos) as stacked toasts (icon + colour
## per kind). Also derives alerts the simulation doesn't raise itself:
##   * under_attack from Events.entity_attacked for the player's entities
##     (one per ~12 s per 40 m region) — re-emitted on Events.alert so audio,
##     minimap and jump_to_alert react;
##   * local toasts for squad_routed (own), supply_low, supply_cart_lost,
##     tech_researched, building_completed, production_finished — skipped when
##     an equivalent alert (same text, or same kind nearby) arrived within 2 s.

const WIDTH := 500.0
const TOAST_H := 60.0
const GAP := 8.0
const MAX_TOASTS := 5
const REGION := 40.0
const ATTACK_COOLDOWN := 12.0
const DEDUPE_WINDOW := 2.0

## kind -> [icon, colour id, lifetime]
const STYLES := {
	&"under_attack": [&"stance_aggr", &"warn", 7.0],
	&"building_complete": [&"hammer", &"good", 5.0],
	&"unit_trained": [&"banner", &"good", 5.0],
	&"research_done": [&"star", &"gold", 6.0],
	&"supply_low": [&"supply", &"caution", 6.0],
	&"supply_cart_lost": [&"cart", &"warn", 7.0],
	&"squad_routed": [&"flag", &"warn", 6.0],
	&"not_enough": [&"coin", &"warn", 3.0],
	&"cant_place": [&"demolish", &"warn", 3.0],
	&"pop_cap": [&"pop", &"caution", 3.5],
	&"holding_won": [&"flag", &"good", 6.0],
	&"holding_lost": [&"flag", &"warn", 7.0],
	&"info": [&"info", &"info", 5.0],
}

var player = null

var _toasts: Array = []          # newest first: {kind, text, pos, has_pos, age, life, y}
var _recent: Array = []          # [{kind, text, pos, has_pos, time}] for de-duplication
var _region_time: Dictionary = {}  # Vector2i region -> msec of last under_attack toast
var _emitting := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	Events.alert.connect(_on_alert)
	Events.entity_attacked.connect(_on_entity_attacked)
	Events.squad_routed.connect(_on_squad_routed)
	Events.supply_low.connect(_on_supply_low)
	Events.supply_cart_lost.connect(_on_supply_cart_lost)
	Events.tech_researched.connect(_on_tech_researched)
	Events.building_completed.connect(_on_building_completed)
	Events.production_finished.connect(_on_production_finished)
	Events.input_device_changed.connect(func(_d: StringName) -> void: queue_redraw())


func get_count() -> int:
	return _toasts.size()


## Texts of the visible toasts, newest first.
func get_texts() -> Array[String]:
	var out: Array[String] = []
	for t in _toasts:
		out.append(t.text)
	return out


func clear() -> void:
	_toasts.clear()
	queue_redraw()


static func _has_pos(pos: Vector3) -> bool:
	return pos != Vector3.ZERO and pos.is_finite()


static func _region(pos: Vector3) -> Vector2i:
	return Vector2i(int(floor(pos.x / REGION)), int(floor(pos.z / REGION)))


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


func _is_duplicate(kind: StringName, text: String, pos: Vector3) -> bool:
	var now := _now()
	_recent = _recent.filter(func(r: Dictionary) -> bool: return now - r.time <= DEDUPE_WINDOW)
	var hp := _has_pos(pos)
	for r in _recent:
		if r.text == text:
			return true
		if r.kind == kind and hp and r.has_pos and r.pos.distance_to(pos) < 12.0:
			return true
	return false


func _on_alert(kind: StringName, text: String, pos: Vector3) -> void:
	if kind == &"under_attack" and _has_pos(pos):
		var reg := _region(pos)
		var now_ms := Time.get_ticks_msec()
		# Someone else may raise under_attack too: one toast per region per few seconds.
		if not _emitting and _region_time.has(reg) and now_ms - int(_region_time[reg]) < 6000:
			return
		_region_time[reg] = now_ms
	_push(kind, text, pos)


## Adds a toast unless an equivalent one was just shown. Returns true if added.
func _push(kind: StringName, text: String, pos: Vector3 = Vector3.ZERO) -> bool:
	if text.strip_edges() == "" or _is_duplicate(kind, text, pos):
		return false
	_recent.append({kind = kind, text = text, pos = pos, has_pos = _has_pos(pos), time = _now()})
	var style: Array = STYLES.get(kind, STYLES[&"info"])
	_toasts.push_front({kind = kind, text = text, pos = pos, has_pos = _has_pos(pos), age = 0.0, life = float(style[2]),
		y = -TOAST_H})
	while _toasts.size() > MAX_TOASTS:
		_toasts.pop_back()
	if kind in [&"not_enough", &"cant_place", &"pop_cap"]:
		UITheme.sfx(&"error")
	queue_redraw()
	return true


func _on_entity_attacked(victim, _attacker) -> void:
	if not Game.is_valid_entity(victim) or victim.team != Game.player_team:
		return
	var pos: Vector3 = victim.get_center()
	var reg := _region(pos)
	var now_ms := Time.get_ticks_msec()
	if _region_time.has(reg) and now_ms - int(_region_time[reg]) < int(ATTACK_COOLDOWN * 1000.0):
		return
	var text := "Our %s is under attack!" % victim.get_display_name()
	if victim.get("entity_kind") == &"squad" and victim.has_method("get_max_soldiers") and victim.get_max_soldiers() > 1:
		text = "Our %s are under attack!" % victim.get_display_name()
	_emitting = true
	Events.alert.emit(&"under_attack", text, pos)
	_emitting = false
	_region_time[reg] = now_ms


func _on_squad_routed(squad) -> void:
	if Game.is_valid_entity(squad) and squad.team == Game.player_team:
		_push(&"squad_routed", "Our %s have broken and fled!" % squad.get_display_name(), squad.get_center())


func _on_supply_low(squad) -> void:
	if Game.is_valid_entity(squad) and squad.team == Game.player_team:
		_push(&"supply_low", "%s are running out of supplies" % squad.get_display_name(), squad.get_center())


func _on_supply_cart_lost(team: int, pos: Vector3) -> void:
	if team == Game.player_team:
		_push(&"supply_cart_lost", "A supply cart has been lost!", pos)


func _on_tech_researched(team: int, tech_id: StringName) -> void:
	if team == Game.player_team and Game.in_match and Game.match_time > 0.5:
		_push(&"research_done", "%s researched" % Defs.tech(tech_id).get("name", String(tech_id).capitalize()))


func _on_building_completed(building) -> void:
	# Skip the pre-built starting base.
	if Game.is_valid_entity(building) and building.team == Game.player_team and Game.in_match and Game.match_time > 1.0:
		if building.def.get("is_wall", false) and not building.def.get("is_gate", false):
			return
		_push(&"building_complete", "%s completed" % building.get_display_name(), building.get_center())


func _on_production_finished(building, def_id: StringName, _squad) -> void:
	if Game.is_valid_entity(building) and building.team == Game.player_team and Defs.units.has(def_id):
		_push(&"unit_trained", "%s ready" % Defs.unit(def_id).get("name", String(def_id)), building.get_center())


func _process(delta: float) -> void:
	if _toasts.is_empty():
		return
	var i := 0
	for t in _toasts:
		t.age += delta
		var target := i * (TOAST_H + GAP)
		t.y = lerpf(t.y, target, minf(1.0, delta * 12.0))
		i += 1
	_toasts = _toasts.filter(func(t: Dictionary) -> bool: return t.age < t.life)
	queue_redraw()


static func _color(id: StringName) -> Color:
	match id:
		&"warn":
			return UITheme.warn()
		&"good":
			return UITheme.good()
		&"caution":
			return UITheme.caution()
		&"gold":
			return UITheme.GOLD
	return UITheme.INFO


func _draw() -> void:
	var newest_pos := -1
	for i in _toasts.size():
		if _toasts[i].has_pos:
			newest_pos = i
			break
	var jump := UITheme.glyph(&"jump_to_alert")
	for i in _toasts.size():
		var t: Dictionary = _toasts[i]
		var style: Array = STYLES.get(t.kind, STYLES[&"info"])
		var col := _color(style[1])
		var a_in := clampf(t.age / 0.18, 0.0, 1.0)
		var a_out := clampf((t.life - t.age) / 0.5, 0.0, 1.0)
		var alpha := a_in * a_out
		var slide := (1.0 - (1.0 - pow(1.0 - a_in, 3.0))) * 80.0
		var show_jump: bool = i == newest_pos and jump != &""
		var gw := GlyphIcon.width_of(jump, 34) if show_jump else 0.0
		var text_w := WIDTH - 66 - 16 - (gw + 14 if show_jump else 0.0)
		var lines := UIDraw.wrap_text(t.text, text_w, UITheme.FS_SMALL)
		var r := Rect2(slide, t.y, WIDTH, TOAST_H)
		UIDraw.panel(self, r, &"toast", alpha)
		var mod := Color(1, 1, 1, alpha)
		draw_rect(Rect2(r.position + Vector2(2, 2), Vector2(6, TOAST_H - 4)), Color(col, alpha))
		GameIcon.roundel(self, style[0], r.position + Vector2(38, TOAST_H * 0.5), 20, Color(col.darkened(0.35), alpha), Color(UITheme.PARCHMENT, alpha))
		var lh := UITheme.line_height(UITheme.FS_SMALL)
		if lines.size() <= 1:
			UITheme.text(self, r.position + Vector2(68, (TOAST_H - lh) * 0.5), t.text, UITheme.FS_SMALL, Color(UITheme.PARCHMENT, mod.a))
		else:
			UITheme.text(self, r.position + Vector2(68, TOAST_H * 0.5 - lh + 1), lines[0], UITheme.FS_SMALL, Color(UITheme.PARCHMENT, mod.a))
			var second: String = lines[1] if lines.size() == 2 else UITheme.fit(lines[1] + " …", text_w, UITheme.FS_SMALL)
			UITheme.text(self, r.position + Vector2(68, TOAST_H * 0.5 - 1), second, UITheme.FS_SMALL, Color(UITheme.PARCHMENT, mod.a))
		if show_jump:
			GlyphIcon.paint(self, jump, Vector2(r.end.x - 14 - gw * 0.5, r.position.y + TOAST_H * 0.5), 34, false, false, alpha)
