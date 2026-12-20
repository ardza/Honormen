extends RefCounted
## Building definitions. Owned by the Economy agent: tune values and ADD fields
## freely, but never rename/remove ids or existing fields.
##
## Schema:
##   name, desc, icon, category  &"economy" | &"military" | &"defense"
##   cost {food, wood, stone, iron, gold}, build_time (worker-seconds), hp
##   size        Vector2i footprint in grid cells (x, z) before rotation
##   material    &"wood" | &"stone"   (wood burns; stone only falls to siege)
##   provides_pop, trains [unit ids], researches [tech ids], dropoff [resource kinds]
##   requires    [building ids] that must exist (constructed) first
##   supply_radius (m), supply_stock (max stored supply)
##   attack      {damage, type, range, cooldown, projectile, accuracy}  towers
##   is_wall, is_gate, garrison (squad capacity), sight (m)
##   worker_slots / produces  for farms: {kind, rate per worker per second}
##   aura        {radius, morale}  chapel

const BUILDINGS := {
	&"keep": {
		name = "Keep", desc = "Seat of your lord. Lose it and the day is lost.", icon = &"keep",
		category = &"economy", cost = {wood = 400, stone = 400}, build_time = 120.0, hp = 4500.0,
		size = Vector2i(4, 4), material = &"stone", provides_pop = 10,
		trains = [&"peasant", &"supply_cart", &"lord"], researches = [],
		dropoff = [&"food", &"wood", &"stone", &"iron", &"gold"],
		supply_radius = 34.0, supply_stock = 1000.0, supply_source = true,
		attack = {damage = 14.0, type = &"pierce", range = 30.0, cooldown = 1.6, projectile = &"arrow", accuracy = 0.8},
		garrison = 3, sight = 30.0, unique = true,
	},
	&"house": {
		name = "Cottage", desc = "Homes for your people. +8 population.", icon = &"house",
		category = &"economy", cost = {wood = 60}, build_time = 16.0, hp = 500.0,
		size = Vector2i(2, 2), material = &"wood", provides_pop = 8, sight = 10.0,
	},
	&"farm": {
		name = "Farmstead", desc = "Peasants working its fields bring in food.", icon = &"wheat",
		category = &"economy", cost = {wood = 80}, build_time = 18.0, hp = 450.0,
		size = Vector2i(3, 3), material = &"wood", dropoff = [&"food"],
		worker_slots = 4, produces = {kind = &"food", rate = 0.55}, sight = 10.0,
	},
	&"lumber_camp": {
		name = "Lumber Camp", desc = "Drop-off point for wood. Build near forest.", icon = &"axe",
		category = &"economy", cost = {wood = 70}, build_time = 14.0, hp = 500.0,
		size = Vector2i(2, 2), material = &"wood", dropoff = [&"wood"], sight = 10.0,
	},
	&"mining_camp": {
		name = "Mining Camp", desc = "Drop-off point for stone, iron and gold.", icon = &"pick",
		category = &"economy", cost = {wood = 90}, build_time = 14.0, hp = 550.0,
		size = Vector2i(2, 2), material = &"wood", dropoff = [&"stone", &"iron", &"gold"], sight = 10.0,
	},
	&"market": {
		name = "Market", desc = "Trade surplus goods for gold, or gold for what you lack.", icon = &"coin",
		category = &"economy", cost = {wood = 150, stone = 50}, build_time = 26.0, hp = 700.0,
		size = Vector2i(3, 3), material = &"wood", requires = [&"house"], sight = 12.0,
		researches = [&"guilds", &"wheelbarrows"], trade = true,
	},
	&"barracks": {
		name = "Barracks", desc = "Musters infantry.", icon = &"sword",
		category = &"military", cost = {wood = 160}, build_time = 30.0, hp = 1200.0,
		size = Vector2i(3, 3), material = &"wood", trains = [&"levy_spearmen", &"men_at_arms"],
		researches = [&"drill", &"veteran_sergeants"], sight = 14.0,
	},
	&"archery_range": {
		name = "Archery Range", desc = "Trains longbowmen and crossbowmen.", icon = &"bow",
		category = &"military", cost = {wood = 170}, build_time = 30.0, hp = 1000.0,
		size = Vector2i(3, 3), material = &"wood", requires = [&"barracks"],
		trains = [&"archers", &"crossbowmen"], researches = [&"bodkin_points", &"pitch_arrows"], sight = 14.0,
	},
	&"stable": {
		name = "Stable", desc = "Raises horsemen.", icon = &"horse",
		category = &"military", cost = {wood = 200, gold = 40}, build_time = 36.0, hp = 1100.0,
		size = Vector2i(3, 3), material = &"wood", requires = [&"barracks"],
		trains = [&"hobelars", &"knights"], researches = [&"barding"], sight = 14.0,
	},
	&"blacksmith": {
		name = "Blacksmith", desc = "Forges better arms and armour. Unlocks heavy troops.", icon = &"anvil",
		category = &"military", cost = {wood = 140, stone = 60}, build_time = 30.0, hp = 1000.0,
		size = Vector2i(2, 2), material = &"wood", requires = [&"barracks"],
		researches = [&"tempered_blades", &"mail_hauberks", &"plate_harness"], sight = 12.0,
	},
	&"siege_workshop": {
		name = "Siege Workshop", desc = "Builds rams and mangonels.", icon = &"catapult",
		category = &"military", cost = {wood = 260, iron = 60}, build_time = 44.0, hp = 1200.0,
		size = Vector2i(3, 3), material = &"wood", requires = [&"blacksmith"],
		trains = [&"battering_ram", &"mangonel"], researches = [&"counterweights"], sight = 12.0,
	},
	&"supply_depot": {
		name = "Supply Depot", desc = "Forward stores. Keeps nearby troops fed and armed — while carts get through.",
		icon = &"cart",
		category = &"military", cost = {wood = 120}, build_time = 20.0, hp = 700.0,
		size = Vector2i(2, 2), material = &"wood", supply_radius = 30.0, supply_stock = 300.0, sight = 14.0,
	},
	&"chapel": {
		name = "Chapel", desc = "Steadies the hearts of troops nearby and slowly mends the wounded.", icon = &"cross",
		category = &"military", cost = {wood = 120, stone = 120}, build_time = 34.0, hp = 1100.0,
		size = Vector2i(2, 3), material = &"stone", requires = [&"house"],
		aura = {radius = 26.0, morale = 10.0, heal = 0.6}, sight = 12.0,
	},
	&"watchtower": {
		name = "Watchtower", desc = "Sees far and looses arrows at raiders.", icon = &"tower",
		category = &"defense", cost = {wood = 90, stone = 40}, build_time = 22.0, hp = 900.0,
		size = Vector2i(1, 1), material = &"wood",
		attack = {damage = 12.0, type = &"pierce", range = 32.0, cooldown = 1.8, projectile = &"arrow", accuracy = 0.8},
		garrison = 1, sight = 34.0,
	},
	&"palisade": {
		name = "Palisade", desc = "Sharpened stakes. Quick to raise, burns readily.", icon = &"palisade",
		category = &"defense", cost = {wood = 8}, build_time = 3.0, hp = 420.0,
		size = Vector2i(1, 1), material = &"wood", is_wall = true, sight = 4.0,
	},
	&"palisade_gate": {
		name = "Palisade Gate", desc = "Opens for friends, bars the way to foes.", icon = &"gate",
		category = &"defense", cost = {wood = 50}, build_time = 12.0, hp = 700.0,
		size = Vector2i(2, 1), material = &"wood", is_wall = true, is_gate = true, sight = 6.0,
	},
	&"stone_wall": {
		name = "Stone Wall", desc = "Only siege engines will bring it down.", icon = &"wall",
		category = &"defense", cost = {stone = 18}, build_time = 6.0, hp = 1600.0,
		size = Vector2i(1, 1), material = &"stone", is_wall = true, requires = [&"blacksmith"], sight = 4.0,
	},
	&"stone_gate": {
		name = "Gatehouse", desc = "Fortified stone gate.", icon = &"gate",
		category = &"defense", cost = {stone = 140, iron = 30}, build_time = 30.0, hp = 2600.0,
		size = Vector2i(2, 1), material = &"stone", is_wall = true, is_gate = true,
		requires = [&"blacksmith"], sight = 8.0,
	},
}

## Order of entries in the controller build radial, by category.
const BUILD_MENU := {
	&"economy": [&"house", &"farm", &"lumber_camp", &"mining_camp", &"market", &"keep"],
	&"military": [&"barracks", &"archery_range", &"stable", &"blacksmith", &"siege_workshop", &"supply_depot", &"chapel"],
	&"defense": [&"watchtower", &"palisade", &"palisade_gate", &"stone_wall", &"stone_gate"],
}

## Natural resource deposits (ResourceNode kinds). Wood comes from World trees.
const RESOURCE_NODES := {
	&"berries": {name = "Berry Thicket", resource = &"food", amount = 600.0},
	&"stone": {name = "Stone Outcrop", resource = &"stone", amount = 2500.0},
	&"iron": {name = "Iron Seam", resource = &"iron", amount = 2000.0},
	&"gold": {name = "Gold Vein", resource = &"gold", amount = 1500.0},
}
