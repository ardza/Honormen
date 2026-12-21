extends RefCounted
## Difficulty profiles for AICommander. Pure data: every manager reads its knobs
## from the Dictionary returned by get_profile().
##
## Fairness: the AI never reads hidden information. It knows the map's start
## positions (as a human does after one game) and otherwise only reacts to what
## World.is_visible_to() says its team can see. The single resource "cheat" is the
## small `trickle` income on hard, listed below and nowhere else.

const PROFILES := {
	&"easy": {
		tick_scale = 1.6,            # multiplies every manager interval (slower thinking)
		reaction_delay = 4.0,        # seconds before the defence reacts to an attack
		worker_start = 6, worker_growth = 1.4, worker_cap = 16,   # target = start + growth * minutes
		max_army = 14,               # military squads
		max_sites = 2,               # concurrent construction sites
		grace = 360.0,               # no offensive before this match time (s)
		capture_party = 1, capture_start = 150.0, capture_growth = 420.0,   # holdings detachment (ai_points.gd)
		min_attack = 5,              # squads in the main army before attacking
		attack_ratio = 1.6,          # own strength / estimated enemy strength needed to launch
		retreat_ratio = 0.65,        # retreat when local own/enemy strength drops below
		regroup_time = 90.0,
		use_abilities = false,
		counters = false,            # ignores enemy composition (deliberate mistake)
		harass = false, raiders = 0,
		scouting = false,
		forward_depot = false,       # marches without a forward depot (deliberate mistake)
		depot_wait = 0.0,
		max_towers = 2,
		walls = false,
		research = 0.5,              # research eagerness (multiplier on willingness to spend)
		trade = false,
		queue_depth = 1,
		guard_size = 1,
		trickle = {},
	},
	&"normal": {
		tick_scale = 1.0,
		reaction_delay = 1.5,
		worker_start = 7, worker_growth = 2.2, worker_cap = 26,
		max_army = 24,
		max_sites = 2,
		grace = 210.0,
		capture_party = 2, capture_start = 25.0, capture_growth = 240.0,
		min_attack = 5,
		attack_ratio = 1.25,
		retreat_ratio = 0.5,
		regroup_time = 60.0,
		use_abilities = true,
		counters = true,
		harass = true, raiders = 2,
		scouting = true,
		forward_depot = true,
		depot_wait = 75.0,
		max_towers = 4,
		walls = true,
		research = 1.0,
		trade = true,
		queue_depth = 2,
		guard_size = 1,
		trickle = {},
	},
	&"hard": {
		tick_scale = 0.75,
		reaction_delay = 0.5,
		worker_start = 8, worker_growth = 3.0, worker_cap = 34,
		max_army = 32,
		max_sites = 3,
		grace = 150.0,
		capture_party = 3, capture_start = 12.0, capture_growth = 180.0,
		min_attack = 6,
		attack_ratio = 1.1,
		retreat_ratio = 0.45,
		regroup_time = 40.0,
		use_abilities = true,
		counters = true,
		harass = true, raiders = 3,
		scouting = true,
		forward_depot = true,
		depot_wait = 90.0,
		max_towers = 6,
		walls = true,
		research = 1.3,
		trade = true,
		queue_depth = 2,
		guard_size = 2,
		# The only resource bonus in the game: units per second, hard only.
		trickle = {&"food": 0.6, &"wood": 0.6, &"stone": 0.2, &"iron": 0.2, &"gold": 0.2},
	},
}


static func get_profile(difficulty: StringName) -> Dictionary:
	var p: Dictionary = PROFILES.get(difficulty, PROFILES[&"normal"])
	return p.duplicate(true)
