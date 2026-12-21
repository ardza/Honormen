extends Node
## Global signal bus (autoload "Events"). Systems talk to each other through
## these signals instead of holding references. Do not add state here.

# --- match flow ---------------------------------------------------------
signal start_match_requested(config: Dictionary)   # menu -> main
signal quit_to_menu_requested()
signal match_started(config: Dictionary)
signal match_ended(winner_team: int, reason: String)
signal pause_changed(paused: bool)

# --- entities -----------------------------------------------------------
signal squad_spawned(squad)
signal squad_destroyed(squad)                 # last soldier died / removed
signal soldier_killed(squad, pos: Vector3, killer)
signal squad_routed(squad)
signal squad_rallied(squad)
signal squad_promoted(squad, veterancy: int)
signal building_placed(building)              # foundation laid
signal building_completed(building)
signal building_damaged(building, amount: float)
signal building_destroyed(building)
signal resource_node_depleted(node)
signal tree_felled(pos: Vector3)
signal entity_attacked(victim, attacker)      # throttled by emitter (>=1s per victim)

# --- holdings, edicts and match events (MatchDirector, src/modes/) ---------
signal control_point_captured(point, old_team: int, new_team: int)   # new_team -1 = neutralised
signal bounty_started(team: int, bounty: Dictionary)      # {id, title, desc, reward, goal, time_limit}
signal bounty_completed(team: int, bounty: Dictionary)
signal bounty_expired(team: int, bounty: Dictionary)
signal match_event_started(event: Dictionary)             # {id, title, text, pos, ends_at}
signal match_event_ended(event: Dictionary, outcome: StringName)
signal domination_changed(team: int, seconds_left: float) # team -1 = nobody is dominating
signal announcement(title: String, text: String, kind: StringName, pos: Vector3)
#   Banner for match-shaping news. kinds: &"event" &"warn" &"good" &"edict". pos ZERO = nowhere to jump.

# --- combat feedback (consumed by VFX / audio / rumble) -------------------
signal projectile_fired(pos: Vector3, kind: StringName, team: int)
signal projectile_impact(pos: Vector3, kind: StringName, hit: bool)
signal melee_hit(pos: Vector3, weapon: StringName, blocked: bool)
signal charge_impact(pos: Vector3, strength: float)
signal ability_used(squad, ability_id: StringName)
signal fire_started(pos: Vector3)
signal fire_extinguished(pos: Vector3)
signal structure_collapsed(pos: Vector3, size: float)

# --- economy ------------------------------------------------------------
signal resources_changed(team: int)
signal population_changed(team: int)
signal tech_researched(team: int, tech_id: StringName)
signal production_queued(building, def_id: StringName)
signal production_finished(building, def_id: StringName, squad)
signal supply_low(squad)
signal supply_cart_lost(team: int, pos: Vector3)

# --- player / UI ----------------------------------------------------------
signal selection_changed(selection: Array)
signal hover_changed(entity)                   # entity or null
signal input_device_changed(device: StringName)   # &"gamepad" | &"kbm"
signal prompts_changed(prompts: Array)         # [{action: StringName, label: String, hold: bool}]
signal radial_opened(radial_id: StringName, title: String, items: Array)
#   items: [{id, name, desc, icon: StringName, cost: Dictionary, enabled: bool, reason: String}]
signal radial_highlighted(index: int)          # -1 = none
signal radial_closed(chosen_index: int)        # -1 = cancelled
signal placement_started(def_id: StringName)
signal placement_ended(placed: bool)
signal control_group_assigned(index: int)
signal alert(kind: StringName, text: String, pos: Vector3)
#   kinds: &"under_attack" &"building_complete" &"unit_trained" &"research_done"
#          &"supply_low" &"not_enough" &"cant_place" &"pop_cap" &"info"
signal camera_focus_requested(pos: Vector3)
signal camera_shake_requested(strength: float, pos: Vector3)
signal rumble_requested(weak: float, strong: float, duration: float)
signal settings_changed()

# --- battle moments (appended; consumed by VFX callouts / audio; HUD and AI may listen) ---
signal squad_charged(squad, target)            # a charge begins (run-up started); target may be null
signal squad_flanked(squad, attacker, side: int)   # 1 = flank, 2 = rear; throttled per victim
signal combat_callout(pos: Vector3, kind: StringName, team: int)
#   kinds: &"charge" &"flanked" &"rear" &"routed" &"rallied" &"spears_hold" &"shield_wall"
#          &"exhausted" &"volley" &"wiped_out"; team = the squad the moment happened to / belongs to
