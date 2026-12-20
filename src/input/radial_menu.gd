extends RefCounted
## State machine of a radial (pie) menu. Pure logic: the HUD draws it from the
## Events.radial_opened / radial_highlighted / radial_closed signals.
##
## Layout contract for whoever draws it: item 0 sits at 12 o'clock and items
## continue clockwise, evenly spaced (item i is centred at i * 360 / n degrees).
## Items are the documented dictionaries {id, name, desc, icon, cost, enabled,
## reason} plus optional extras:
##   kind: StringName      what choosing it does (owner-defined)
##   children: Array       makes it a sub-menu (opens a second level)
##   title: String         title of that second level
##   active: bool          currently in effect (e.g. the squad's formation)
##   empty: bool           spacer slot: draw nothing, cannot be highlighted
## A second level re-emits radial_opened with the same radial id and new items.
##
## Interaction: hold the trigger, aim, release to choose. Releasing on (or
## dwelling on) a sub-menu item opens its level; after a release the menu stays
## "latched" open and is confirmed with a button instead.

const AIM_ON := 0.5          # stick magnitude that picks a slice
const AIM_OFF := 0.28        # below this the stick counts as centred
const STICKY_TIME := 0.16    # highlight survives this long after the stick recentres
const DWELL_TIME := 0.34     # hovering a sub-menu item this long opens it

var id: StringName = &""
var active: bool = false
var latched: bool = false
var highlighted: int = -1
## Bumped whenever a level opens (mouse users re-anchor on change).
var generation: int = 0

var _stack: Array = []       # [{title: String, items: Array}]
var _needs_recentre: bool = false
var _centre_time: float = 0.0
var _dwell: float = 0.0


func open(radial_id: StringName, title: String, items: Array) -> void:
	id = radial_id
	active = true
	latched = false
	_stack = [{title = title, items = items}]
	_enter_level(false)


func items() -> Array:
	return _stack.back().items if not _stack.is_empty() else []


func title() -> String:
	return _stack.back().title if not _stack.is_empty() else ""


func depth() -> int:
	return _stack.size()


func item_at(index: int) -> Dictionary:
	var list := items()
	return list[index] if index >= 0 and index < list.size() else {}


## Screen-space direction of item `index` (x right, y down), unit length.
func direction_of(index: int) -> Vector2:
	var n := items().size()
	if n <= 0:
		return Vector2.ZERO
	var a := TAU * float(index) / float(n)
	return Vector2(sin(a), -cos(a))


## Slice index under an aim vector (x right, y down), or -1.
func index_for(aim_vec: Vector2) -> int:
	var n := items().size()
	if n <= 0 or aim_vec.length_squared() < 0.000001:
		return -1
	var ang := atan2(aim_vec.x, -aim_vec.y)
	var idx := int(round(ang / (TAU / float(n))))
	idx = ((idx % n) + n) % n
	if items()[idx].get("empty", false):
		return -1
	return idx


## Feed the aim vector every frame (stick, or mouse offset scaled to ~0..1).
## `analog` = true for sticks (enables the sticky / recentre behaviour).
func aim(aim_vec: Vector2, dt: float, analog: bool = true) -> void:
	if not active:
		return
	var m := aim_vec.length()
	if _needs_recentre:
		if m < AIM_OFF:
			_needs_recentre = false
		return
	if m >= AIM_ON:
		_centre_time = 0.0
		set_highlight(index_for(aim_vec))
	elif m < AIM_OFF:
		_centre_time += dt
		if not analog or _centre_time > STICKY_TIME:
			if not latched or not analog:
				set_highlight(-1)
	# Dwell on a sub-menu item opens it without letting go of the trigger.
	var it := item_at(highlighted)
	if not it.is_empty() and it.has("children") and it.get("enabled", true) and m >= AIM_ON:
		_dwell += dt
		if _dwell >= DWELL_TIME:
			_push(it, analog)
	else:
		_dwell = 0.0


func set_highlight(index: int) -> void:
	if index == highlighted:
		return
	highlighted = index
	_dwell = 0.0
	Events.radial_highlighted.emit(index)


## Trigger released (or confirm pressed while latched).
## Returns {result: &"chosen" | &"submenu" | &"none" | &"disabled" | &"cancel", item: Dictionary, index: int}.
func choose() -> Dictionary:
	if not active:
		return {result = &"cancel", item = {}, index = -1}
	var idx := highlighted
	var it := item_at(idx)
	if it.is_empty():
		if latched:
			return {result = &"none", item = {}, index = -1}   # nothing aimed: stay open
		close(-1)
		return {result = &"cancel", item = {}, index = -1}
	if not it.get("enabled", true):
		if not latched:
			close(-1)
		return {result = &"disabled", item = it, index = idx}
	if it.has("children"):
		_push(it, true)
		latched = true
		return {result = &"submenu", item = it, index = idx}
	close(idx)
	return {result = &"chosen", item = it, index = idx}


## Circle / Escape: up one level, or close. Returns true if the menu closed.
func back() -> bool:
	if not active:
		return true
	if _stack.size() > 1:
		_stack.pop_back()
		_enter_level(true)
		return false
	close(-1)
	return true


func close(chosen_index: int = -1) -> void:
	if not active:
		return
	active = false
	latched = false
	highlighted = -1
	_stack.clear()
	Events.radial_closed.emit(chosen_index)


func _push(item: Dictionary, recentre: bool) -> void:
	_stack.append({title = item.get("title", item.get("name", "")), items = item.children})
	_enter_level(recentre)


func _enter_level(recentre: bool) -> void:
	highlighted = -1
	_dwell = 0.0
	_centre_time = 0.0
	_needs_recentre = recentre
	generation += 1
	Events.radial_opened.emit(id, title(), items())
	Events.radial_highlighted.emit(-1)
