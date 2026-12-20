extends Control
## Small nameplate next to the cursor/reticle for the hovered entity
## (Events.hover_changed): name, owner heraldry, health, and for enemy squads a
## rough strength rating (pips + word, compared with the current selection).

const W := 360.0

var player = null

var _entity = null
var _timer := 0.0
var _selection: Array = []
var _h := 84.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	size = Vector2(W, 84)


func _ready() -> void:
	Events.hover_changed.connect(_on_hover_changed)
	Events.selection_changed.connect(func(sel: Array) -> void: _selection = sel.duplicate())


func is_showing() -> bool:
	return visible


func get_entity():
	return _entity


func _on_hover_changed(entity) -> void:
	_entity = entity if Game.is_valid_entity(entity) else null
	visible = _entity != null
	_timer = 0.0
	_place()
	queue_redraw()


## Rough combat value of a squad (soldiers x toughness x punch x veterancy).
static func strength_of(s) -> float:
	if not s.has_method("get_soldier_count"):
		return 0.0
	var d: Dictionary = s.def
	var dmg := maxf(float(d.get("melee", {}).get("damage", 0.0)), float(d.get("ranged", {}).get("damage", 0.0)) * 0.8)
	var armor: Dictionary = d.get("armor", {})
	var tough := float(d.get("hp", 50.0)) * (1.0 + float(armor.get("slash", 0.0)) + float(armor.get("pierce", 0.0)))
	var vet := float(s.get("veterancy")) if s.get("veterancy") != null else 0.0
	return s.get_soldier_count() * sqrt(maxf(dmg, 1.0) * tough) * (1.0 + 0.2 * vet) * clampf(float(s.get_health_fraction()), 0.1, 1.0)


func _process(delta: float) -> void:
	if _entity == null:
		return
	if not Game.is_valid_entity(_entity):
		_entity = null
		visible = false
		return
	_place()
	_timer += delta
	if _timer > 0.1:
		_timer = 0.0
		queue_redraw()


func _place() -> void:
	if _entity == null:
		return
	var vp := get_viewport_rect().size
	var cur := vp * 0.5
	if player != null and is_instance_valid(player) and player.has_method("get_cursor_screen"):
		cur = player.get_cursor_screen()
	var enemy_squad := _is_enemy_squad()
	_h = 112.0 if enemy_squad else 84.0
	size = Vector2(W, _h)
	var p := cur + Vector2(34, 30)
	if p.x + W > vp.x - 10:
		p.x = cur.x - W - 34
	if p.y + _h > vp.y - 10:
		p.y = cur.y - _h - 30
	position = p.max(Vector2(10, 78))


func _is_enemy_squad() -> bool:
	return _entity != null and _entity.get("entity_kind") == &"squad" and Game.is_enemy(Game.player_team, _entity.team)


func _draw() -> void:
	if not Game.is_valid_entity(_entity):
		return
	var e = _entity
	var team: int = e.team
	UIDraw.panel(self, Rect2(Vector2.ZERO, size), &"plate")
	var kind = e.get("entity_kind")
	if team >= 0:
		draw_rect(Rect2(1, 1, 6, size.y - 2), UITheme.team_color(team))
		UIDraw.heraldry(self, Rect2(16, 12, 40, 48), team)
	else:
		var res: StringName = e.get("resource") if e.get("resource") != null else &"stone"
		GameIcon.roundel(self, res, Vector2(36, 36), 22, UITheme.IRON_LIGHT, Defs.RESOURCE_COLORS.get(res, UITheme.PARCHMENT).lightened(0.25))
	var x := 68.0
	UITheme.text(self, Vector2(x, 8), UITheme.fit(e.get_display_name(), W - x - 12, UITheme.FS_SMALL, true), UITheme.FS_SMALL,
		UITheme.PARCHMENT, HORIZONTAL_ALIGNMENT_LEFT, -1, true)
	var relation := "Neutral"
	if team == Game.player_team:
		relation = "Yours"
	elif team >= 0:
		relation = UITheme.team_name(team)
	var sub := relation
	if kind == &"squad" and e.has_method("get_soldier_count") and e.get_max_soldiers() > 1:
		sub += "  ·  %d men" % e.get_soldier_count()
	elif kind == &"resource" and e.get("amount") != null:
		sub = "%d left" % int(e.amount)
	UITheme.text(self, Vector2(x, 34), UITheme.fit(sub, W - x - 12, UITheme.FS_TINY), UITheme.FS_TINY,
		UITheme.team_color_light(team) if team >= 0 else UITheme.PARCHMENT_DIM)
	if kind != &"resource":
		var hp := clampf(float(e.get_health_fraction()), 0.0, 1.0)
		UIDraw.bar(self, Rect2(x, 62, W - x - 14, 11), hp, UITheme.ramp(hp))
	if _is_enemy_squad():
		var theirs := strength_of(e)
		var ours := 0.0
		for s in _selection:
			if Game.is_valid_entity(s) and s.get("entity_kind") == &"squad" and s.team == Game.player_team:
				ours += strength_of(s)
		var rating := clampi(int(ceil(theirs / 260.0)), 1, 5)
		var word: String = ["", "Feeble", "Light", "Solid", "Strong", "Fearsome"][rating]
		var col := UITheme.PARCHMENT
		if ours > 0.0:
			var ratio := theirs / ours
			if ratio > 1.3:
				word = "Outmatches yours"
				col = UITheme.warn().lightened(0.25)
			elif ratio < 0.75:
				word = "Weaker than yours"
				col = UITheme.good().lightened(0.2)
			else:
				word = "An even match"
				col = UITheme.caution()
		for i in 5:
			var r := Rect2(16 + i * 20, 84, 16, 16)
			GameIcon.paint(self, &"sword", r, col if i < rating else Color(UITheme.PARCHMENT_DARK, 0.45))
		UITheme.text(self, Vector2(122, 82), UITheme.fit(word, W - 132, UITheme.FS_TINY), UITheme.FS_TINY, col)
