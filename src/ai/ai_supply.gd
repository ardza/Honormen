extends RefCounted
## Supply manager: keeps supply carts hauling to the depot that needs it most
## (carts also auto-haul on their own; this only nudges idle ones and favours the
## forward depot while an offensive is on) and tracks the forward depot.

var ai
var bb
var depots: Array = []
var lowest_stock: float = 1.0      # emptiest depot's stock fraction (debug)
var carts_lost: int = 0


func _init(p_ai, p_bb) -> void:
	ai = p_ai
	bb = p_bb


func on_cart_lost(_pos: Vector3) -> void:
	carts_lost += 1


func stock_fraction(depot) -> float:
	var cap: float = float(depot.def.get("supply_stock", 0.0))
	return clampf(float(depot.supply_stock) / cap, 0.0, 1.0) if cap > 0.0 else 1.0


func tick() -> void:
	depots = bb.built_of(&"supply_depot")
	# Adopt a depot standing where the military wanted one (e.g. placed just before a reload).
	if bb.forward_depot == null and bb.forward_depot_pos != null:
		for d in bb.by_def.get(&"supply_depot", []):
			if d.get_center().distance_to(bb.forward_depot_pos) < 26.0:
				bb.forward_depot = d
				break
	lowest_stock = 1.0
	if depots.is_empty() or bb.carts.is_empty():
		return
	var neediest = null
	var need := 0.05
	for d in depots:
		var f := stock_fraction(d)
		lowest_stock = minf(lowest_stock, f)
		var want := 1.0 - f
		if d == bb.forward_depot:
			want += 0.25         # the army eats from this one
		if want > need:
			need = want
			neediest = d
	if neediest == null:
		return
	for c in bb.carts:
		if bb.valid(c) and c.is_idle():
			c.order(&"haul", {to = neediest})
