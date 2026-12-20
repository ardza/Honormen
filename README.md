# Honormen

An original medieval real-time strategy game built in Godot 4.6. Command squads of
individually simulated soldiers, raise a walled settlement, keep your supply lines open
and break the enemy keep. Designed controller-first for the PS5 DualSense; keyboard and
mouse are fully supported.

## Running

Open the folder in **Godot 4.6 or newer** and press Play (F5). Connect a DualSense by
USB or Bluetooth before launching and the game starts in controller mode; touching the
mouse or keyboard switches prompts instantly.

## Features

- **Squads, not blobs** - every soldier is simulated: formations (line, column, wedge,
  shield wall, spear wall, loose), stances, flanking, cavalry charges, braced spears,
  morale that wavers, breaks and rallies, veterancy.
- **Eleven unit types** - peasants, levy spearmen, men-at-arms, longbowmen, crossbowmen
  with pavises, hobelars, knights, the Banner Lord, battering rams, mangonels, supply carts.
- **Economy and base building** - five resources, eighteen buildings, eleven technologies,
  farms, markets with drifting prices, palisades, stone walls and gates.
- **Supply lines** - troops away from the keep or a stocked depot run out of food and
  arrows; carts haul supplies forward and can be raided.
- **A world that burns and breaks** - fire arrows, spreading forest and building fires,
  collapsing structures, felled trees.
- **Procedural maps** - seeded, symmetric maps with rivers, fords, ridges, forests and
  roads; fog of war.
- **AI opponent** - builds, techs, counters your army, raids, sieges; three difficulties.
- **Modes** - Skirmish (destroy the enemy keep) and Hold the Keep (survive the assault).
- Everything is procedural: models are built in code and all sound and music is synthesized.

## Controls

| | DualSense | Keyboard + mouse |
|---|---|---|
| Pan / orbit / zoom camera | Left stick / right stick | WASD or edge scroll / Q E / wheel |
| Select | Cross (hold to paint a selection circle, double-tap for all of type) | Left click, drag box, double-click |
| Whole army | R1 (double-tap: off-screen too) | Ctrl+A |
| Command (move, attack, gather, build) | Square (hold + left stick to set facing) | Right click (hold + drag to set facing) |
| Attack-move | Triangle | F, then click |
| Orders wheel (formation, stance, abilities) | Hold R2, aim right stick, release | Hold C |
| Build wheel | Hold L2 | Hold B |
| Queue orders / keep placing | Hold L1 | Hold Shift |
| Control groups | D-pad up / left / right (hold to assign) | 1-3 (Ctrl to assign) |
| Jump to last alert / keep / idle worker | D-pad down / L3 / R3 | Space / H / . |
| Tactical map / pause | Touchpad / Options | M / Esc |
| Cancel | Circle | Esc or right click |

The full reference for both devices is in the pause menu under Controls.

## Development

See `CLAUDE.md` for architecture, conventions and the test, soak and screenshot commands.
