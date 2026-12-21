extends RefCounted
## Unit (squad) definitions. Owned by the Units agent: tune values and ADD
## fields freely, but never rename/remove ids or existing fields — AI and UI
## read them.
##
## Schema:
##   name, desc, icon            display
##   category    &"worker" | &"infantry" | &"ranged" | &"cavalry" | &"siege" | &"support" | &"hero"
##   count       soldiers per squad
##   cost        {food, wood, stone, iron, gold}  (missing keys = 0)
##   pop, train_time (s), trained_at (building id), requires ([building ids], optional)
##   hp          per soldier
##   armor       {slash, pierce, blunt} fraction of damage ignored (0..0.9)
##   speed, run_speed (m/s), sight (m)
##   melee       {damage, type, reach, cooldown}             (optional)
##   ranged      {damage, type, range, min_range, cooldown, ammo, projectile, accuracy}  (optional)
##   morale      base morale 0..100, charge (bonus dmg mult on charge impact)
##   bonus_vs    {category: mult}
##   formations  [formation ids] (first = default), abilities [ability ids]
##   siege_mult  damage multiplier vs buildings (default 0.15)
##   shield      0..1 chance to block a frontal melee hit (also helps against missiles)
##   mounted, crew (figures drawn on an engine), flammable, buildings_only, setup_time
##   visual      mesh set used by the unit renderer; radius = body radius (m);
##   spacing     file spacing in formation (m); mass = charge/knockback weight (foot = 1)
##   aura_radius / aura_morale   morale aura of the lord
##   charge_runup  metres a charge must cover for a full-strength impact (default 10 mounted, 4.5 on foot)
##
## How the numbers play out (see the constants at the top of src/units/squad.gd):
##   spears braced / in spear wall throw a frontal cavalry charge back on the riders;
##   cavalry rides down missile troops and anything it takes in the flank or rear;
##   arrows shred unarmoured men but glance off shields from the front;
##   armoured swords grind down levies; a rear charge breaks even them.

const UNITS := {
	&"peasant": {
		visual = &"peasant", radius = 0.4, spacing = 1.5,
		name = "Peasant", desc = "Gathers, builds and repairs. Fights poorly.", icon = &"hammer",
		category = &"worker", count = 1, cost = {food = 50}, pop = 1, train_time = 12.0,
		trained_at = &"keep", hp = 40.0, armor = {slash = 0.0, pierce = 0.0, blunt = 0.0},
		speed = 3.2, run_speed = 4.2, sight = 14.0,
		melee = {damage = 4.0, type = &"blunt", reach = 1.4, cooldown = 1.6},
		morale = 30.0, charge = 1.0, bonus_vs = {}, formations = [&"loose"], abilities = [],
		carry = 10.0, gather_rate = 0.9, build_rate = 1.0, siege_mult = 0.3,
	},
	&"levy_spearmen": {
		visual = &"spear", radius = 0.4, spacing = 1.35,
		name = "Levy Spearmen", desc = "Cheap spear militia. Brace to stop cavalry cold.", icon = &"spear",
		category = &"infantry", count = 12, cost = {food = 90, wood = 40}, pop = 2, train_time = 18.0,
		trained_at = &"barracks", hp = 55.0, armor = {slash = 0.15, pierce = 0.10, blunt = 0.05},
		speed = 3.0, run_speed = 4.4, sight = 16.0,
		melee = {damage = 9.0, type = &"pierce", reach = 2.4, cooldown = 1.5},
		morale = 55.0, charge = 1.15, bonus_vs = {&"cavalry": 2.3},
		formations = [&"line", &"spear_wall", &"column", &"loose"], abilities = [&"brace"],
	},
	&"men_at_arms": {
		visual = &"sword", radius = 0.42, spacing = 1.35,
		name = "Men-at-Arms", desc = "Armoured sword and shield. The backbone of the line.", icon = &"sword",
		category = &"infantry", count = 10, cost = {food = 110, iron = 60}, pop = 2, train_time = 24.0,
		trained_at = &"barracks", requires = [&"blacksmith"], hp = 85.0,
		armor = {slash = 0.40, pierce = 0.35, blunt = 0.20},
		speed = 2.8, run_speed = 4.0, sight = 16.0,
		melee = {damage = 13.0, type = &"slash", reach = 1.6, cooldown = 1.3},
		morale = 75.0, charge = 1.2, bonus_vs = {&"infantry": 1.1},
		formations = [&"line", &"shield_wall", &"wedge", &"column"], abilities = [&"shield_wall"],
		shield = 0.45,
	},
	&"archers": {
		visual = &"bow", radius = 0.4, spacing = 1.5,
		name = "Longbowmen", desc = "Massed arrow volleys at long range. Fragile in melee.", icon = &"bow",
		category = &"ranged", count = 10, cost = {food = 70, wood = 70}, pop = 2, train_time = 20.0,
		trained_at = &"archery_range", hp = 42.0, armor = {slash = 0.05, pierce = 0.05, blunt = 0.0},
		speed = 3.1, run_speed = 4.6, sight = 22.0,
		melee = {damage = 5.0, type = &"slash", reach = 1.3, cooldown = 1.6},
		ranged = {damage = 11.0, type = &"pierce", range = 38.0, min_range = 4.0, cooldown = 2.9,
			ammo = 24, projectile = &"arrow", accuracy = 0.72},
		morale = 50.0, charge = 1.0, bonus_vs = {},
		formations = [&"line", &"loose", &"column"], abilities = [&"volley", &"fire_arrows"],
	},
	&"crossbowmen": {
		visual = &"crossbow", radius = 0.4, spacing = 1.6,
		name = "Crossbowmen", desc = "Slow, armour-piercing bolts. Deploy pavises for cover.", icon = &"crossbow",
		category = &"ranged", count = 8, cost = {food = 80, wood = 50, iron = 40}, pop = 2, train_time = 24.0,
		trained_at = &"archery_range", requires = [&"blacksmith"], hp = 55.0,
		armor = {slash = 0.20, pierce = 0.25, blunt = 0.10},
		speed = 2.8, run_speed = 4.0, sight = 20.0,
		melee = {damage = 7.0, type = &"slash", reach = 1.4, cooldown = 1.5},
		ranged = {damage = 30.0, type = &"pierce", range = 30.0, min_range = 3.0, cooldown = 5.0,
			ammo = 16, projectile = &"bolt", accuracy = 0.85, armor_pierce = 0.5},
		morale = 60.0, charge = 1.0, bonus_vs = {},
		formations = [&"line", &"loose", &"column"], abilities = [&"pavise"],
	},
	&"hobelars": {
		visual = &"light_horse", radius = 0.8, spacing = 2.3, mass = 2.5,
		name = "Hobelars", desc = "Light horse. Scouts, raiders and supply-line cutters.", icon = &"horse",
		category = &"cavalry", count = 6, cost = {food = 120, wood = 30, gold = 20}, pop = 3, train_time = 26.0,
		trained_at = &"stable", hp = 90.0, armor = {slash = 0.15, pierce = 0.10, blunt = 0.10},
		speed = 4.6, run_speed = 8.5, sight = 26.0,
		melee = {damage = 11.0, type = &"pierce", reach = 2.0, cooldown = 1.4},
		morale = 60.0, charge = 1.8, bonus_vs = {&"ranged": 1.4, &"worker": 1.5, &"support": 2.0, &"siege": 1.6},
		formations = [&"line", &"wedge", &"column", &"loose"], abilities = [&"charge"],
		mounted = true,
	},
	&"knights": {
		visual = &"knight", radius = 0.85, spacing = 2.4, mass = 4.0,
		name = "Knights", desc = "Heavy lancers. A charge that breaks lines — and morale.", icon = &"lance",
		category = &"cavalry", count = 6, cost = {food = 160, iron = 110, gold = 60}, pop = 4, train_time = 38.0,
		trained_at = &"stable", requires = [&"blacksmith"], hp = 170.0,
		armor = {slash = 0.55, pierce = 0.45, blunt = 0.30},
		speed = 4.0, run_speed = 7.5, sight = 20.0,
		melee = {damage = 20.0, type = &"pierce", reach = 2.2, cooldown = 1.5},
		morale = 90.0, charge = 2.8, bonus_vs = {&"ranged": 1.3},
		formations = [&"wedge", &"line", &"column"], abilities = [&"charge"],
		mounted = true,
	},
	&"lord": {
		visual = &"lord", radius = 0.45, spacing = 1.5,
		name = "Banner Lord", desc = "Your liege and his household guard. Steadies nearby troops; rallies the broken.",
		icon = &"crown",
		category = &"hero", count = 4, cost = {food = 200, gold = 150}, pop = 3, train_time = 45.0,
		trained_at = &"keep", hp = 220.0, armor = {slash = 0.55, pierce = 0.50, blunt = 0.35},
		speed = 3.0, run_speed = 4.4, sight = 22.0,
		melee = {damage = 22.0, type = &"slash", reach = 1.7, cooldown = 1.2},
		morale = 100.0, charge = 1.4, bonus_vs = {},
		formations = [&"line", &"wedge"], abilities = [&"rally", &"inspire"],
		aura_radius = 22.0, aura_morale = 12.0, unique = true,
	},
	&"battering_ram": {
		visual = &"ram", radius = 1.7, spacing = 4.0, mass = 8.0,
		name = "Battering Ram", desc = "Covered ram. Shatters gates and walls; shrugs off arrows.", icon = &"ram",
		category = &"siege", count = 1, cost = {wood = 220, iron = 40}, pop = 3, train_time = 40.0,
		trained_at = &"siege_workshop", hp = 600.0, armor = {slash = 0.6, pierce = 0.9, blunt = 0.3},
		speed = 1.8, run_speed = 2.2, sight = 12.0,
		melee = {damage = 90.0, type = &"siege", reach = 3.0, cooldown = 3.5},
		morale = 100.0, charge = 1.0, bonus_vs = {}, formations = [&"loose"], abilities = [],
		siege_mult = 1.0, crew = 4, flammable = true, buildings_only = true,
	},
	&"mangonel": {
		visual = &"mangonel", radius = 1.6, spacing = 4.0, mass = 8.0,
		name = "Mangonel", desc = "Hurls stones over walls. Devastating to structures and packed formations.",
		icon = &"catapult",
		category = &"siege", count = 1, cost = {wood = 260, iron = 80, gold = 50}, pop = 4, train_time = 50.0,
		trained_at = &"siege_workshop", hp = 320.0, armor = {slash = 0.5, pierce = 0.8, blunt = 0.2},
		speed = 1.5, run_speed = 1.8, sight = 14.0,
		ranged = {damage = 130.0, type = &"siege", range = 60.0, min_range = 16.0, cooldown = 9.0,
			ammo = 12, projectile = &"boulder", accuracy = 0.55, splash = 4.5},
		morale = 100.0, charge = 1.0, bonus_vs = {}, formations = [&"loose"], abilities = [&"fire_pot"],
		siege_mult = 1.0, crew = 3, flammable = true, setup_time = 3.0,
	},
	&"supply_cart": {
		visual = &"cart", radius = 1.2, spacing = 3.0, mass = 5.0,
		name = "Supply Cart", desc = "Hauls food and arrows from the keep to forward depots. Guard it.", icon = &"cart",
		category = &"support", count = 1, cost = {food = 40, wood = 60}, pop = 1, train_time = 15.0,
		trained_at = &"keep", hp = 160.0, armor = {slash = 0.2, pierce = 0.4, blunt = 0.1},
		speed = 2.6, run_speed = 3.0, sight = 10.0,
		morale = 100.0, charge = 1.0, bonus_vs = {}, formations = [&"loose"], abilities = [],
		cargo = 100.0, flammable = true,
	},
}

## Squad-level abilities. `target`: &"none" | &"point" | &"toggle".
const ABILITIES := {
	&"brace": {name = "Brace", desc = "Plant spears. Immobile; cavalry charges are reflected.", icon = &"spear",
		target = &"toggle", cooldown = 2.0},
	&"shield_wall": {name = "Shield Wall", desc = "Lock shields. Slow, but arrows mostly glance off.", icon = &"shield",
		target = &"toggle", cooldown = 2.0},
	&"volley": {name = "Volley", desc = "Loose a massed volley onto an area.", icon = &"bow",
		target = &"point", cooldown = 25.0, radius = 7.0},
	&"fire_arrows": {name = "Fire Arrows", desc = "Light arrows to burn buildings, siege engines and forests.",
		icon = &"fire", target = &"toggle", cooldown = 1.0, requires_tech = &"pitch_arrows"},
	&"pavise": {name = "Plant Pavises", desc = "Deploy standing shields: heavy frontal cover, cannot move.",
		icon = &"shield", target = &"toggle", cooldown = 4.0},
	&"charge": {name = "Charge", desc = "Gallop into the enemy. Needs a run-up; strike a flank or rear to break them.", icon = &"lance",
		target = &"point", cooldown = 30.0},
	&"rally": {name = "Rally", desc = "Routing squads nearby stand and fight again.", icon = &"banner",
		target = &"none", cooldown = 60.0, radius = 26.0},
	&"inspire": {name = "Inspire", desc = "Nearby troops fight harder for a short time.", icon = &"crown",
		target = &"none", cooldown = 90.0, radius = 22.0, duration = 20.0},
	&"fire_pot": {name = "Fire Pot", desc = "Hurl a pot of burning pitch.", icon = &"fire",
		target = &"point", cooldown = 45.0, requires_tech = &"pitch_arrows"},
}

const FORMATIONS := {
	&"line": {name = "Line", desc = "Wide ranks. Good all-round frontage.", icon = &"form_line"},
	&"column": {name = "Column", desc = "Marching order. Faster on the move, weak in a fight.", icon = &"form_column"},
	&"wedge": {name = "Wedge", desc = "Arrowhead. Stronger charge, exposed flanks.", icon = &"form_wedge"},
	&"shield_wall": {name = "Shield Wall", desc = "Tight ranks, overlapped shields.", icon = &"form_wall"},
	&"spear_wall": {name = "Spear Wall", desc = "Dense hedge of points facing front.", icon = &"form_wall"},
	&"loose": {name = "Loose", desc = "Spread out. Fewer arrows find a mark.", icon = &"form_loose"},
}

const STANCES := {
	&"aggressive": {name = "Aggressive", desc = "Pursue any enemy in sight.", icon = &"stance_aggr"},
	&"defensive": {name = "Defensive", desc = "Engage nearby enemies, then return to post.", icon = &"stance_def"},
	&"hold": {name = "Hold Ground", desc = "Never leave position. Fight only what reaches you.", icon = &"stance_hold"},
	&"skirmish": {name = "Skirmish", desc = "Ranged units fall back from melee threats.", icon = &"stance_skirm"},
}
