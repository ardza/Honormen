extends RefCounted
## Builds the item lists for the three radial menus (see radial_menu.gd for the
## item dictionary). Static, no state.

const CATEGORY_INFO := {
	&"economy": {name = "Economy", desc = "Homes, farms, camps and trade.", icon = &"coin"},
	&"military": {name = "Military", desc = "Musters, forges and supply.", icon = &"sword"},
	&"defense": {name = "Defences", desc = "Towers, walls and gates.", icon = &"tower"},
}


static func spacer() -> Dictionary:
	return {id = &"", name = "", desc = "", icon = &"", cost = {}, enabled = false, reason = "", empty = true}


static func item(id: StringName, kind: StringName, name: String, desc: String, icon: StringName,
		enabled: bool = true, reason: String = "", cost: Dictionary = {}) -> Dictionary:
	return {id = id, kind = kind, name = name, desc = desc, icon = icon, cost = cost, enabled = enabled, reason = reason}


## Orders wheel for squads. Fixed compass layout so it becomes muscle memory:
##   up Formation >   right Stance >   down Halt   left Hold Ground
##   diagonals (NE, SE, SW, NW): the selection's abilities
static func command_items(squads: Array) -> Array:
	var formation := item(&"formation", &"submenu", "Formation", "Change how the selected squads draw up.", &"form_line")
	formation.children = formation_items(squads)
	formation.title = "Formation"
	formation.enabled = not formation.children.is_empty()
	formation.reason = "" if formation.enabled else "No shared formation"
	var stance := item(&"stance", &"submenu", "Stance", "How the squads react to enemies.", &"stance_def")
	stance.children = stance_items(squads)
	stance.title = "Stance"
	var stop := item(&"stop", &"order", "Halt", "Cancel all orders and stand.", &"stop")
	var hold := item(&"hold", &"order", "Hold Ground", "Stay put and fight only what reaches you.", &"stance_hold")
	var abilities := ability_items(squads)
	var out: Array = [formation, spacer(), stance, spacer(), stop, spacer(), hold, spacer()]
	var diag := [1, 3, 5, 7]
	for i in abilities.size():
		if i < diag.size():
			out[diag[i]] = abilities[i]
		else:
			out.append(abilities[i])
	return out


static func formation_items(squads: Array) -> Array:
	var shared: Array = []
	var first := true
	for s in squads:
		var list: Array = s.def.get("formations", [])
		if first:
			shared = list.duplicate()
			first = false
		else:
			shared = shared.filter(func(f) -> bool: return f in list)
	var out: Array = []
	for f in shared:
		var d: Dictionary = Defs.formations.get(f, {})
		var it := item(f, &"formation", d.get("name", String(f).capitalize()), d.get("desc", ""), d.get("icon", &""))
		it.active = squads.all(func(s) -> bool: return s.get("formation") == f)
		out.append(it)
	return out


static func stance_items(squads: Array) -> Array:
	var out: Array = []
	for st in Defs.stances:
		var d: Dictionary = Defs.stances[st]
		var it := item(st, &"stance", d.get("name", String(st).capitalize()), d.get("desc", ""), d.get("icon", &""))
		it.active = not squads.is_empty() and squads.all(func(s) -> bool: return s.get("stance") == st)
		out.append(it)
	return out


## Union of the squads' abilities; enabled when at least one squad has it ready.
static func ability_items(squads: Array) -> Array:
	var order: Array = []
	var by_id: Dictionary = {}
	for s in squads:
		if not s.has_method("get_abilities"):
			continue
		for a in s.get_abilities():
			var aid: StringName = a.get("id", &"")
			if aid == &"":
				continue
			var d: Dictionary = Defs.ability(aid)
			if not by_id.has(aid):
				var it := item(aid, &"ability", a.get("name", d.get("name", String(aid).capitalize())),
					a.get("desc", d.get("desc", "")), a.get("icon", d.get("icon", &"")), false, "")
				it.target = a.get("target", d.get("target", &"none"))
				it.radius = float(d.get("radius", 0.0))
				it.active = true
				it.cooldown_left = 0.0
				by_id[aid] = it
				order.append(aid)
			var entry: Dictionary = by_id[aid]
			if a.get("ready", false):
				entry.enabled = true
			elif entry.reason == "":
				var why: String = a.get("reason", "")
				var left: float = float(a.get("cooldown_left", 0.0))
				if why == "" and left > 0.0:
					why = "Ready in %ds" % int(ceil(left))
				entry.reason = why if why != "" else "Not ready"
				entry.cooldown_left = left
			if not a.get("active", false):
				entry.active = false
	var out: Array = []
	for aid in order:
		var it: Dictionary = by_id[aid]
		if it.enabled:
			it.reason = ""
		out.append(it)
	return out


## Actions wheel for a building (train / research / specials) from get_actions().
static func building_items(building) -> Array:
	var out: Array = []
	if building == null or not building.has_method("get_actions"):
		return out
	for a in building.get_actions():
		var it := item(a.get("id", &""), &"building_action", a.get("name", ""), a.get("desc", ""), a.get("icon", &""),
			a.get("enabled", true), a.get("reason", ""), a.get("cost", {}))
		it.action_kind = a.get("kind", &"special")
		out.append(it)
	return out


## Build wheel: categories, each with its buildings as the second level.
static func build_items(team: int) -> Array:
	var out: Array = []
	var ts = Game.team(team)
	for cat in Defs.build_menu:
		var info: Dictionary = CATEGORY_INFO.get(cat, {name = String(cat).capitalize(), desc = "", icon = &""})
		var entry := item(cat, &"submenu", info.name, info.desc, info.icon)
		entry.title = info.name
		var children: Array = []
		for def_id in Defs.build_menu[cat]:
			children.append(build_item(def_id, team, ts))
		entry.children = children
		out.append(entry)
	return out


static func build_item(def_id: StringName, team: int, ts = null) -> Dictionary:
	if ts == null:
		ts = Game.team(team)
	var d: Dictionary = Defs.building(def_id)
	var cost: Dictionary = d.get("cost", {})
	var ok := true
	var reason := ""
	if Game.economy != null:
		var unlocked: Dictionary = Game.economy.is_unlocked(def_id, team)
		ok = unlocked.get("ok", true)
		reason = unlocked.get("reason", "")
		if not ok and reason == "":
			reason = "Not available yet"
	if ok and ts != null and not ts.can_afford(cost):
		ok = false
		var missing: StringName = ts.missing_for(cost)
		reason = "Not enough %s" % Defs.RESOURCE_NAMES.get(missing, String(missing))
	return item(def_id, &"build", d.get("name", String(def_id).capitalize()), d.get("desc", ""), d.get("icon", &""), ok, reason, cost)
