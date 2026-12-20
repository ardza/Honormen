extends RefCounted
## Technologies. Owned by the Economy agent (same rules as buildings.gd).
## effects: [{key = "<scope>.<stat>", mult = x} | {key, add = x}]
##   scope: "all" | unit category | unit id | "building" | "economy"
##   Looked up through TeamState.stat_mult()/stat_add().

const TECHS := {
	&"drill": {name = "Drill", desc = "Infantry hold formation and nerve: +15 morale.", icon = &"banner",
		at = &"barracks", cost = {food = 150, gold = 50}, time = 35.0,
		effects = [{key = "infantry.morale", add = 15.0}]},
	&"veteran_sergeants": {name = "Veteran Sergeants", desc = "New squads muster as veterans; all squads gain experience faster.",
		icon = &"star", at = &"barracks", requires = [&"drill"], cost = {food = 200, gold = 120}, time = 50.0,
		effects = [{key = "all.xp_gain", mult = 1.5}, {key = "all.start_veterancy", add = 1.0}]},
	&"bodkin_points": {name = "Bodkin Points", desc = "Arrows and bolts bite through armour: +20% ranged damage.",
		icon = &"bow", at = &"archery_range", cost = {wood = 120, iron = 100}, time = 40.0,
		effects = [{key = "ranged.ranged_damage", mult = 1.2}]},
	&"pitch_arrows": {name = "Pitch & Tow", desc = "Unlocks fire arrows and fire pots.", icon = &"fire",
		at = &"archery_range", cost = {wood = 150, gold = 60}, time = 40.0, effects = []},
	&"barding": {name = "Barding", desc = "Armoured horses: cavalry +20% health.", icon = &"horse",
		at = &"stable", cost = {iron = 150, gold = 60}, time = 45.0,
		effects = [{key = "cavalry.hp", mult = 1.2}]},
	&"tempered_blades": {name = "Tempered Blades", desc = "+15% melee damage for all troops.", icon = &"sword",
		at = &"blacksmith", cost = {iron = 150, gold = 50}, time = 40.0,
		effects = [{key = "all.melee_damage", mult = 1.15}]},
	&"mail_hauberks": {name = "Mail Hauberks", desc = "Infantry and ranged troops take 12% less damage.", icon = &"shield",
		at = &"blacksmith", cost = {iron = 180, gold = 60}, time = 45.0,
		effects = [{key = "infantry.damage_taken", mult = 0.88}, {key = "ranged.damage_taken", mult = 0.88}]},
	&"plate_harness": {name = "Plate Harness", desc = "Heavy troops and cavalry take a further 12% less damage.",
		icon = &"shield", at = &"blacksmith", requires = [&"mail_hauberks"], cost = {iron = 300, gold = 150}, time = 60.0,
		effects = [{key = "men_at_arms.damage_taken", mult = 0.88}, {key = "cavalry.damage_taken", mult = 0.88},
			{key = "hero.damage_taken", mult = 0.88}]},
	&"counterweights": {name = "Counterweights", desc = "Mangonels throw farther and reload faster.", icon = &"catapult",
		at = &"siege_workshop", cost = {wood = 200, iron = 120}, time = 50.0,
		effects = [{key = "mangonel.range", mult = 1.2}, {key = "mangonel.cooldown", mult = 0.8}]},
	&"wheelbarrows": {name = "Wheelbarrows", desc = "Peasants carry more and move faster.", icon = &"cart",
		at = &"market", cost = {wood = 150, food = 100}, time = 35.0,
		effects = [{key = "worker.carry", mult = 1.5}, {key = "worker.speed", mult = 1.1}]},
	&"guilds": {name = "Guilds", desc = "Better prices at market; farms yield 20% more.", icon = &"coin",
		at = &"market", cost = {food = 150, gold = 100}, time = 45.0,
		effects = [{key = "economy.trade_rate", mult = 1.25}, {key = "economy.farm_rate", mult = 1.2}]},
}
