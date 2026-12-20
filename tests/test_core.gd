extends "res://tests/test_case.gd"

func test_defs_consistent() -> void:
	for id in Defs.units:
		var u: Dictionary = Defs.units[id]
		check(Defs.buildings.has(u.trained_at), "%s trained_at unknown building" % id)
		check(id in Defs.buildings[u.trained_at].get("trains", []), "%s missing from trains of %s" % [id, u.trained_at])
		for a in u.abilities:
			check(Defs.abilities.has(a), "%s unknown ability %s" % [id, a])
		for f in u.formations:
			check(Defs.formations.has(f), "%s unknown formation %s" % [id, f])
	for id in Defs.buildings:
		var b: Dictionary = Defs.buildings[id]
		for t in b.get("researches", []):
			check(Defs.techs.has(t), "%s unknown tech %s" % [id, t])
			check_eq(Defs.techs[t].at, id, "tech %s 'at'" % t)
		for r in b.get("requires", []):
			check(Defs.buildings.has(r), "%s requires unknown %s" % [id, r])

func test_team_state() -> void:
	var t := TeamState.new()
	t.resources[&"wood"] = 100.0
	check(t.can_afford({wood = 60}))
	check(not t.can_afford({wood = 60, iron = 1}))
	check_eq(t.missing_for({wood = 60, iron = 1}), &"iron")
	check(t.spend({wood = 60}))
	check_near(t.get_res(&"wood"), 40.0)
	t.grant_tech(&"tempered_blades")
	check_near(t.stat_mult(&"knights", "melee_damage"), 1.15)
	t.grant_tech(&"barding")
	check_near(t.stat_mult(&"knights", "hp"), 1.2)
	check_near(t.stat_mult(&"archers", "hp"), 1.0)

func test_match_boots() -> void:
	await start_match()
	check(Game.in_match)
	check(Game.world != null and Game.units != null and Game.economy != null)
	check(Game.economy.get_keep(0) != null, "player keep exists")
	check(Game.units.get_squads(0).size() >= 1, "player has squads")
	await simulate(1.0)
