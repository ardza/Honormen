extends Control
## Selection panel (bottom, right of the minimap).
##   1 squad      -> detailed card (pips, health, morale state, supply, ammo, veterancy,
##                   formation, stance, current order, carried goods)
##   2-4 squads   -> full cards side by side
##   5+ squads    -> compact cards grouped by type with counts
##   1 building   -> hp, construction, production/research queue, garrison, supply stock,
##                   workers, burning warning
##   buildings    -> grouped compact cards
##   resource     -> amount left
## Driven by Events.selection_changed, refreshed ~8 Hz. Entities are validated
## with Game.is_valid_entity() on every refresh and before every draw.

const WIDTH := 900.0
const HEIGHT := 240.0
const ORDER_TEXT := {
	&"idle": "Idle", &"move": "Marching", &"attack_move": "Attack-move", &"attack": "Attacking",
	&"stop": "Halted", &"hold": "Holding ground", &"gather": "Gathering", &"build": "Building",
	&"repair": "Repairing", &"dropoff": "Hauling goods", &"garrison": "Going to garrison",
	&"ability": "Using ability", &"haul": "Hauling supplies",
}
const CATEGORY_TEXT := {
	&"worker": "Worker", &"infantry": "Infantry", &"ranged": "Ranged", &"cavalry": "Cavalry", &"siege": "Siege",
	&"support": "Support", &"hero": "Hero",
}

var player = null

var _selection: Array = []
var _mode: StringName = &"none"
var _cards: Array = []       # entities, or {def_id, kind, members: Array} for groups
var _timer := 0.0
var _appear := 1.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func _ready() -> void:
	Events.selection_changed.connect(_on_selection_changed)


func get_card_count() -> int:
	return _cards.size()


func get_mode() -> StringName:
	return _mode


func _on_selection_changed(sel: Array) -> void:
	var was := _mode
	_selection = sel.duplicate()
	_refresh()
	if was == &"none" and _mode != &"none":
		_appear = 0.0


func _process(delta: float) -> void:
	if _appear < 1.0:
		_appear = minf(1.0, _appear + delta * 7.0)
		modulate.a = _appear
		queue_redraw()
	if _mode == &"none":
		return
	_timer += delta
	if _timer >= 0.12:
		_timer = 0.0
		_refresh()


static func _kind(e) -> StringName:
	var k = e.get("entity_kind")
	return k if k != null else &""


func _refresh() -> void:
	var squads: Array = []
	var buildings: Array = []
	var nodes: Array = []
	var keep: Array = []
	for e in _selection:
		if not Game.is_valid_entity(e):
			continue
		keep.append(e)
		match _kind(e):
			&"squad":
				squads.append(e)
			&"building":
				buildings.append(e)
			&"resource":
				nodes.append(e)
	_selection = keep
	_cards = []
	if squads.size() == 1:
		_mode = &"squad"
		_cards = squads
	elif squads.size() >= 2 and squads.size() <= 4:
		_mode = &"squads"
		_cards = squads
	elif squads.size() >= 5:
		_mode = &"groups"
		_cards = _group(squads)
	elif buildings.size() == 1:
		_mode = &"building"
		_cards = buildings
	elif buildings.size() >= 2:
		_mode = &"groups"
		_cards = _group(buildings)
	elif nodes.size() >= 1:
		_mode = &"resource"
		_cards = [nodes[0]]
	else:
		_mode = &"none"
	visible = _mode != &"none"
	queue_redraw()


func _group(entities: Array) -> Array:
	var by_id: Dictionary = {}
	var out: Array = []
	for e in entities:
		var id: StringName = e.def_id
		if not by_id.has(id):
			by_id[id] = {def_id = id, kind = _kind(e), members = []}
			out.append(by_id[id])
		by_id[id].members.append(e)
	return out


# --- shared bits ----------------------------------------------------------
static func morale_state(squad) -> Dictionary:
	var m: float = clampf(float(squad.morale), 0.0, 100.0)
	if squad.get("is_routing") == true:
		return {text = "Routing", color = UITheme.warn(), icon = &"flag", frac = m / 100.0}
	if m < 35.0:
		return {text = "Wavering", color = UITheme.caution(), icon = &"warning", frac = m / 100.0}
	return {text = "Steady", color = UITheme.good(), icon = &"morale", frac = m / 100.0}


static func order_text(squad) -> String:
	var o = squad.get_order() if squad.has_method("get_order") else {}
	var t: StringName = &"idle"
	if o is Dictionary:
		t = StringName(o.get("type", &"idle"))
	if squad.get("is_routing") == true:
		return "Fleeing"
	if t == &"idle" and squad.has_method("is_in_combat") and squad.is_in_combat():
		return "Fighting"
	return ORDER_TEXT.get(t, String(t).capitalize())


static func _hp(e) -> float:
	return clampf(float(e.get_health_fraction()), 0.0, 1.0)


func _meter(pos: Vector2, icon: StringName, frac: float, col: Color, text: String, bar_w: float,
		text_col: Color = UITheme.PARCHMENT, ticks: int = 0) -> void:
	GameIcon.paint(self, icon, Rect2(pos.x, pos.y, 24, 24), col.lightened(0.2))
	UIDraw.bar(self, Rect2(pos.x + 32, pos.y + 5, bar_w, 14), frac, col, ticks)
	UITheme.text(self, Vector2(pos.x + 42 + bar_w, pos.y + 12 - UITheme.line_height(UITheme.FS_SMALL) * 0.5), text,
		UITheme.FS_SMALL, text_col, HORIZONTAL_ALIGNMENT_LEFT, -1, true)


func _draw() -> void:
	if _mode == &"none":
		return
	for c in _cards:
		if c is Dictionary:
			continue
		if not Game.is_valid_entity(c):
			return   # refreshed within ~0.1 s
	var r := Rect2(Vector2.ZERO, size)
	UIDraw.panel(self, r, &"panel")
	UIDraw.corners(self, r.grow(-5), 14, Color(UITheme.GOLD, 0.55), 2.0)
	match _mode:
		&"squad":
			_draw_squad_detail(_cards[0])
		&"squads":
			_draw_squad_cards()
		&"groups":
			_draw_groups()
		&"building":
			_draw_building_detail(_cards[0])
		&"resource":
			_draw_resource(_cards[0])


func _draw_header(e, icon: StringName, sub: String) -> void:
	var team: int = e.team
	GameIcon.roundel(self, icon, Vector2(74, 78), 52, UITheme.team_color(team) if team >= 0 else UITheme.IRON_LIGHT)
	UITheme.text(self, Vector2(146, 18), UITheme.fit(e.get_display_name(), 420, UITheme.FS_LARGE, true), UITheme.FS_LARGE,
		UITheme.PARCHMENT, HORIZONTAL_ALIGNMENT_LEFT, -1, true)
	UITheme.text(self, Vector2(146, 56), sub, UITheme.FS_TINY, UITheme.team_color_light(team) if team >= 0 else UITheme.PARCHMENT_DIM)


func _draw_squad_detail(s) -> void:
	var own: bool = s.team == Game.player_team
	var cat: String = CATEGORY_TEXT.get(s.def.get("category", &""), "Troops")
	_draw_header(s, s.def.get("icon", &""), "%s  ·  %s" % [cat, UITheme.team_name(s.team)])
	var vet := int(s.get("veterancy")) if s.get("veterancy") != null else 0
	if vet > 0:
		UIDraw.chevrons(self, Vector2(74, 178), mini(vet, 3), 34, UITheme.GOLD_BRIGHT)
		UITheme.text(self, Vector2(24, 186), ["", "Seasoned", "Veteran", "Elite"][mini(vet, 3)], UITheme.FS_TINY,
			UITheme.GOLD, HORIZONTAL_ALIGNMENT_CENTER, 100)

	var n: int = s.get_soldier_count()
	var n_max: int = maxi(s.get_max_soldiers(), 1)
	var x := 146.0
	var y := 88.0
	if n_max > 1:
		var pip := UIDraw.pips(self, Vector2(x, y + 3), n, n_max, 6.0, UITheme.PARCHMENT, 260)
		UITheme.text(self, Vector2(x + pip.x + 10, y - 2), "%d / %d men" % [n, n_max], UITheme.FS_SMALL, UITheme.PARCHMENT_DIM)
		y += maxf(pip.y, 22) + 8
	var bar_w := 210.0
	var hp := _hp(s)
	_meter(Vector2(x, y), &"cross", hp, UITheme.ramp(hp), "%d%%" % roundi(hp * 100.0), bar_w)
	y += 30
	var ms := morale_state(s)
	_meter(Vector2(x, y), ms.icon, ms.frac, ms.color, ms.text, bar_w, ms.color.lightened(0.25), 4)
	y += 30
	if own:
		var sup := clampf(float(s.supply), 0.0, 1.0)
		_meter(Vector2(x, y), &"supply", sup, UITheme.ramp(sup), "Unsupplied" if sup <= 0.02 else ("Low" if sup < 0.35 else "Supplied"),
			bar_w, UITheme.ramp(sup).lightened(0.25))
		y += 30
		var max_ammo: int = s.get_max_ammo() if s.has_method("get_max_ammo") else 0
		if max_ammo > 0 and y < HEIGHT - 30:
			var af := clampf(float(s.ammo) / max_ammo, 0.0, 1.0)
			_meter(Vector2(x, y), &"ammo", af, UITheme.ramp(af), "%d / %d" % [int(s.ammo), max_ammo], bar_w)

	# Right column: formation, stance, order, cargo.
	var cx := 596.0
	draw_line(Vector2(cx - 20, 22), Vector2(cx - 20, HEIGHT - 22), Color(UITheme.GOLD_DIM, 0.6), 2.0)
	var cy := 22.0
	var form: Dictionary = Defs.formations.get(s.formation, {})
	var stance: Dictionary = Defs.stances.get(s.stance, {})
	for row in [["Formation", form.get("icon", &"form_line"), form.get("name", String(s.formation).capitalize())],
			["Stance", stance.get("icon", &"stance_def"), stance.get("name", String(s.stance).capitalize())]]:
		GameIcon.paint(self, row[1], Rect2(cx, cy + 2, 40, 40), UITheme.GOLD)
		UITheme.text(self, Vector2(cx + 52, cy - 2), row[0], UITheme.FS_TINY, UITheme.PARCHMENT_DIM)
		UITheme.text(self, Vector2(cx + 52, cy + 18), UITheme.fit(row[2], 226, UITheme.FS_BODY, true), UITheme.FS_BODY,
			UITheme.PARCHMENT, HORIZONTAL_ALIGNMENT_LEFT, -1, true)
		cy += 56
	if own:
		UITheme.text(self, Vector2(cx, cy + 2), "Orders", UITheme.FS_TINY, UITheme.PARCHMENT_DIM)
		UITheme.text(self, Vector2(cx, cy + 22), UITheme.fit(order_text(s), 280, UITheme.FS_BODY), UITheme.FS_BODY, UITheme.GOLD_BRIGHT)
		cy += 58
		var carried = s.get("carried")
		if carried is Dictionary and float(carried.get("amount", 0.0)) > 0.0 and StringName(carried.get("kind", &"")) != &"":
			var kind := StringName(carried.kind)
			GameIcon.paint(self, kind, Rect2(cx, cy, 28, 28), Defs.RESOURCE_COLORS.get(kind, UITheme.PARCHMENT).lightened(0.2))
			UITheme.text(self, Vector2(cx + 36, cy), "Carrying %d" % int(carried.amount), UITheme.FS_SMALL, UITheme.PARCHMENT)


func _draw_squad_cards() -> void:
	var n := _cards.size()
	var pad := 14.0
	var cw := (size.x - pad * (n + 1)) / n
	for i in n:
		var s = _cards[i]
		var o := Vector2(pad + i * (cw + pad), pad)
		var cr := Rect2(o, Vector2(cw, size.y - pad * 2))
		UIDraw.panel(self, cr, &"card")
		var own: bool = s.team == Game.player_team
		GameIcon.roundel(self, s.def.get("icon", &""), o + Vector2(36, 38), 28, UITheme.team_color(s.team))
		var vet := int(s.get("veterancy")) if s.get("veterancy") != null else 0
		if vet > 0:
			UIDraw.chevrons(self, o + Vector2(cw - 24, 34), mini(vet, 3), 20, UITheme.GOLD_BRIGHT)
		UITheme.text(self, o + Vector2(70, 10), UITheme.fit(s.get_display_name(), cw - 70 - (36 if vet > 0 else 8), UITheme.FS_TINY, true),
			UITheme.FS_TINY, UITheme.PARCHMENT, HORIZONTAL_ALIGNMENT_LEFT, -1, true)
		var cnt: int = s.get_soldier_count()
		var cmax: int = maxi(s.get_max_soldiers(), 1)
		UITheme.text(self, o + Vector2(72, 36), "%d / %d" % [cnt, cmax], UITheme.FS_TINY, UITheme.PARCHMENT_DIM)
		var y := 76.0
		var bw := cw - 24 - 34
		var hp := _hp(s)
		GameIcon.paint(self, &"cross", Rect2(o.x + 12, o.y + y - 3, 20, 20), UITheme.ramp(hp).lightened(0.2))
		UIDraw.bar(self, Rect2(o.x + 40, o.y + y, bw, 13), hp, UITheme.ramp(hp))
		y += 24
		var ms := morale_state(s)
		GameIcon.paint(self, ms.icon, Rect2(o.x + 12, o.y + y - 3, 20, 20), ms.color.lightened(0.2))
		UIDraw.bar(self, Rect2(o.x + 40, o.y + y, bw, 13), ms.frac, ms.color, 4)
		y += 16
		if ms.text != "Steady":
			UITheme.text(self, o + Vector2(40, y), ms.text, UITheme.FS_TINY, ms.color.lightened(0.25), HORIZONTAL_ALIGNMENT_LEFT, -1, true)
		y += 32
		if own:
			var half := (cw - 36) * 0.5
			var sup := clampf(float(s.supply), 0.0, 1.0)
			GameIcon.paint(self, &"supply", Rect2(o.x + 12, o.y + y - 3, 20, 20), UITheme.ramp(sup).lightened(0.2))
			UIDraw.bar(self, Rect2(o.x + 38, o.y + y + 1, half - 32, 11), sup, UITheme.ramp(sup))
			var max_ammo: int = s.get_max_ammo() if s.has_method("get_max_ammo") else 0
			if max_ammo > 0:
				var af := clampf(float(s.ammo) / max_ammo, 0.0, 1.0)
				GameIcon.paint(self, &"ammo", Rect2(o.x + 18 + half, o.y + y - 3, 20, 20), UITheme.ramp(af).lightened(0.2))
				UIDraw.bar(self, Rect2(o.x + 44 + half, o.y + y + 1, half - 32, 11), af, UITheme.ramp(af))
		var by := cr.size.y - 40
		var form: Dictionary = Defs.formations.get(s.formation, {})
		var stance: Dictionary = Defs.stances.get(s.stance, {})
		GameIcon.paint(self, form.get("icon", &"form_line"), Rect2(o.x + 12, o.y + by, 28, 28), UITheme.GOLD)
		GameIcon.paint(self, stance.get("icon", &"stance_def"), Rect2(o.x + 48, o.y + by, 28, 28), UITheme.GOLD)
		if own:
			UITheme.text(self, o + Vector2(86, by + 3), UITheme.fit(order_text(s), cw - 96, UITheme.FS_TINY), UITheme.FS_TINY,
				UITheme.GOLD_BRIGHT)


func _draw_groups() -> void:
	var pad := 12.0
	var per_row := 4
	var cw := (size.x - pad * (per_row + 1)) / per_row
	var ch := (size.y - pad * 3) / 2.0
	var total := 0
	for g in _cards:
		total += g.members.size()
	var shown := mini(_cards.size(), per_row * 2)
	for i in shown:
		var g: Dictionary = _cards[i]
		var o := Vector2(pad + (i % per_row) * (cw + pad), pad + (i / per_row) * (ch + pad))
		UIDraw.panel(self, Rect2(o, Vector2(cw, ch)), &"card")
		var d: Dictionary = Defs.any(g.def_id)
		var members: Array = g.members
		var team: int = members[0].team
		GameIcon.roundel(self, d.get("icon", &""), o + Vector2(34, 34), 26, UITheme.team_color(team))
		var last := i == shown - 1 and _cards.size() > shown
		var count_text := "×%d" % members.size() if not last else "+%d types" % (_cards.size() - shown + 1)
		UITheme.text(self, o + Vector2(68, 4), count_text, UITheme.FS_BODY, UITheme.GOLD_BRIGHT, HORIZONTAL_ALIGNMENT_LEFT, -1, true)
		UITheme.text(self, o + Vector2(68, 36), UITheme.fit(d.get("name", String(g.def_id)), cw - 74, UITheme.FS_TINY),
			UITheme.FS_TINY, UITheme.PARCHMENT)
		var hp := 0.0
		var morale := 0.0
		var routing := 0
		for m in members:
			hp += _hp(m)
			if g.kind == &"squad":
				morale += clampf(float(m.morale), 0.0, 100.0) / 100.0
				if m.get("is_routing") == true:
					routing += 1
		hp /= members.size()
		UIDraw.bar(self, Rect2(o.x + 12, o.y + ch - 24, cw - 24, 9), hp, UITheme.ramp(hp))
		if g.kind == &"squad":
			morale /= members.size()
			var mc := UITheme.warn() if routing > 0 else (UITheme.caution() if morale < 0.35 else UITheme.good())
			UIDraw.bar(self, Rect2(o.x + 12, o.y + ch - 13, cw - 24, 7), morale, mc, 4)
			if routing > 0:
				GameIcon.paint(self, &"flag", Rect2(o.x + cw - 34, o.y + 8, 24, 24), UITheme.warn())


func _draw_building_detail(b) -> void:
	var own: bool = b.team == Game.player_team
	var d: Dictionary = b.def
	var burning: bool = b.has_method("is_burning") and b.is_burning()
	var constructed: bool = b.get("is_constructed") != false
	var sub := UITheme.team_name(b.team)
	if d.get("is_gate", false):
		sub += "  ·  " + ("Open" if b.get("is_open") == true else "Barred")
	_draw_header(b, d.get("icon", &""), sub)
	var x := 146.0
	var y := 90.0
	var hp := _hp(b)
	var hp_text := "%d%%" % roundi(hp * 100.0)
	if b.get("hp") != null and b.get("max_hp") != null:
		hp_text = "%d / %d" % [int(b.hp), int(b.max_hp)]
	_meter(Vector2(x, y), &"cross", hp, UITheme.ramp(hp), hp_text, 240)
	y += 32
	if not constructed:
		var bp := clampf(float(b.get("build_progress")) if b.get("build_progress") != null else 0.0, 0.0, 1.0)
		_meter(Vector2(x, y), &"hammer", bp, UITheme.GOLD, "Building %d%%" % roundi(bp * 100.0), 240, UITheme.GOLD_BRIGHT)
		y += 32
	if burning:
		var pulse := 0.6 + 0.4 * sin(Time.get_ticks_msec() * 0.008)
		GameIcon.paint(self, &"fire", Rect2(x, y - 2, 28, 28), Color(UITheme.warn(), pulse))
		UITheme.text(self, Vector2(x + 36, y), "On fire! Send peasants to douse it", UITheme.FS_SMALL, UITheme.warn().lightened(0.25),
			HORIZONTAL_ALIGNMENT_LEFT, -1, true)
		y += 32
	elif constructed and y < 150:
		UIDraw.paragraph(self, Vector2(x, y), d.get("desc", ""), 400, UITheme.FS_TINY, UITheme.PARCHMENT_DIM,
			HORIZONTAL_ALIGNMENT_LEFT, 2)

	# Bottom-left stat chips (own buildings only: garrison, supply stock, workers).
	if own and constructed:
		var chips: Array = []
		var gar_cap := int(d.get("garrison", 0))
		if gar_cap > 0 and b.has_method("get_garrison"):
			chips.append([&"shield", "Garrison %d / %d" % [b.get_garrison().size(), gar_cap], -1.0])
		var stock_max := float(d.get("supply_stock", 0.0))
		if stock_max > 0.0 and b.get("supply_stock") != null:
			chips.append([&"supply", "Stores %d / %d" % [int(b.supply_stock), int(stock_max)], clampf(float(b.supply_stock) / stock_max, 0.0, 1.0)])
		var slots := int(d.get("worker_slots", 0))
		if slots > 0 and b.has_method("get_worker_count"):
			chips.append([&"pop", "Workers %d / %d" % [b.get_worker_count(), slots], -1.0])
		var chx := 24.0
		for c in chips:
			var tw := UITheme.text_size(c[1], UITheme.FS_TINY, true).x
			var frac: float = c[2]
			var col := UITheme.PARCHMENT if frac < 0.0 else UITheme.ramp(frac).lightened(0.3)
			GameIcon.paint(self, c[0], Rect2(chx, HEIGHT - 48, 24, 24), col)
			UITheme.text(self, Vector2(chx + 30, HEIGHT - 47), c[1], UITheme.FS_TINY, col, HORIZONTAL_ALIGNMENT_LEFT, -1, true)
			if frac >= 0.0:
				UIDraw.bar(self, Rect2(chx + 30, HEIGHT - 22, tw, 6), frac, UITheme.ramp(frac))
			chx += tw + 52

	# Right column: production / research queue.
	var cx := 596.0
	draw_line(Vector2(cx - 20, 22), Vector2(cx - 20, HEIGHT - 22), Color(UITheme.GOLD_DIM, 0.6), 2.0)
	var queue: Array = b.get_queue() if (own and b.has_method("get_queue")) else []
	if queue.is_empty():
		var can_make: bool = not d.get("trains", []).is_empty() or not d.get("researches", []).is_empty()
		UITheme.text(self, Vector2(cx, 22), "Queue" if can_make else "", UITheme.FS_TINY, UITheme.PARCHMENT_DIM)
		if can_make and own:
			UITheme.text(self, Vector2(cx, 48), "Nothing in production", UITheme.FS_SMALL, UITheme.PARCHMENT_DARK)
		return
	var first: Dictionary = queue[0]
	var fd: Dictionary = Defs.any(StringName(first.get("id", &"")))
	var research: bool = StringName(first.get("kind", &"train")) == &"research"
	UITheme.text(self, Vector2(cx, 20), "Researching" if research else "Training", UITheme.FS_TINY, UITheme.PARCHMENT_DIM)
	UIDraw.panel(self, Rect2(cx, 46, 64, 64), &"card_hi")
	GameIcon.paint(self, fd.get("icon", &""), Rect2(cx + 10, 56, 44, 44), UITheme.GOLD_BRIGHT)
	UITheme.text(self, Vector2(cx + 76, 46), UITheme.fit(fd.get("name", String(first.get("id", ""))), 200, UITheme.FS_BODY, true),
		UITheme.FS_BODY, UITheme.PARCHMENT, HORIZONTAL_ALIGNMENT_LEFT, -1, true)
	var prog := clampf(float(first.get("progress", 0.0)), 0.0, 1.0)
	UIDraw.bar(self, Rect2(cx + 76, 84, 150, 14), prog, UITheme.GOLD)
	UITheme.text(self, Vector2(cx + 234, 78), "%d%%" % roundi(prog * 100.0), UITheme.FS_TINY, UITheme.GOLD_BRIGHT,
		HORIZONTAL_ALIGNMENT_LEFT, -1, true)
	var qx := cx
	var max_slots := 5
	for i in range(1, mini(queue.size(), max_slots + 1)):
		var qd: Dictionary = Defs.any(StringName(queue[i].get("id", &"")))
		UIDraw.panel(self, Rect2(qx, 128, 48, 48), &"card")
		GameIcon.paint(self, qd.get("icon", &""), Rect2(qx + 8, 136, 32, 32), UITheme.PARCHMENT_DIM)
		qx += 54
	if queue.size() > max_slots + 1:
		UITheme.text(self, Vector2(qx + 2, 140), "+%d" % (queue.size() - max_slots - 1), UITheme.FS_SMALL, UITheme.PARCHMENT_DIM)
	UITheme.text(self, Vector2(cx, 186), "%d in queue" % queue.size(), UITheme.FS_TINY, UITheme.PARCHMENT_DIM)


func _draw_resource(n) -> void:
	var res: StringName = n.get("resource") if n.get("resource") != null else &"stone"
	GameIcon.roundel(self, res, Vector2(74, 78), 52, UITheme.IRON_LIGHT, Defs.RESOURCE_COLORS.get(res, UITheme.PARCHMENT).lightened(0.25))
	UITheme.text(self, Vector2(146, 18), n.get_display_name(), UITheme.FS_LARGE, UITheme.PARCHMENT, HORIZONTAL_ALIGNMENT_LEFT, -1, true)
	UITheme.text(self, Vector2(146, 56), "%s deposit" % Defs.RESOURCE_NAMES.get(res, "Resource"), UITheme.FS_TINY, UITheme.PARCHMENT_DIM)
	var amount := float(n.get("amount")) if n.get("amount") != null else 0.0
	var full := float(Defs.resource_nodes.get(n.get("kind"), {}).get("amount", amount))
	var frac := clampf(amount / maxf(full, 1.0), 0.0, 1.0)
	_meter(Vector2(146, 98), res, frac, Defs.RESOURCE_COLORS.get(res, UITheme.GOLD), "%d left" % int(amount), 280)
	UITheme.text(self, Vector2(146, 140), "Send peasants to gather. Build a drop-off camp nearby to shorten the walk.",
		UITheme.FS_TINY, UITheme.PARCHMENT_DIM)
