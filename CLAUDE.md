# Honormen

Original medieval real-time strategy game (isometric 3D, squads of individually
simulated soldiers, base building, supply lines, destructible/flammable world).
Godot 4.6, GDScript only. **Designed controller-first for the PS5 DualSense**;
keyboard + mouse is fully supported as the second scheme.

## Commands

```bash
godot --headless --import                                   # after adding files / class_names
godot --headless --fixed-fps 30 res://tests/test_runner.tscn            # all tests
godot --headless --fixed-fps 30 res://tests/test_runner.tscn -- --only=world
godot --headless --fixed-fps 30 -- --ai-vs-ai --frames=3000 --seed=7    # soak test
xvfb-run -a -s "-screen 0 1920x1080x24" godot --fixed-fps 30 --resolution 1280x720 \
    -- --autostart --frames=90 --screenshot=/abs/path.png   # rendered screenshot
```
Screenshot/debug flags (after `--`): `--warp` (fast-forward: draw nothing until the last 10
frames; pair with `--resolution 320x180` and `--shot-size=1600x900`), `--focus=battle|home|enemy|army|holding|shrine`,
`--zoom=N`, `--pad` (DualSense glyphs), `--nofog`, `--report=N` (state summary every N frames).
`--safe-gfx` turns off post-processing, shadows and MSAA (driver troubleshooting).
The default renderer is Compatibility (OpenGL): Forward+ on Vulkan rendered garbage on a real
Windows GPU. Forward+ still works via `--rendering-method forward_plus --rendering-driver vulkan`.
Software rendering runs the full scene at ~1 fps, so always use `--warp` for mid-match shots.
Tests that need a quiet world use `start_sandbox()` (no bases, no AI) from `tests/test_case.gd`.

Any `ERROR`/`SCRIPT ERROR` line in the output is a failure (ALSA audio-driver
noise under xvfb is not).

## Layout and ownership

| Path | System |
|---|---|
| `src/core/` | autoloads `Events` (signal bus), `Defs` (data access), `Game` (match state + subsystem refs), `TeamState`, `main.gd`, `match.gd` (boots subsystems in order) |
| `src/data/` | unit / building / tech tables (ids and existing field names are frozen; add fields freely) |
| `src/world/` | `World`: terrain, grid + pathfinding, cover, trees, fog of war |
| `src/units/` | `UnitManager`, `Squad`, soldiers, formations, combat, morale, projectiles |
| `src/economy/` | `Economy`, `Building`, `ResourceNode`, construction, production, workers, supply, fire, trade |
| `src/ai/`, `src/modes/` | `AICommander`, `SkirmishRules`, `MatchDirector` (holdings, brigands, edicts, match events, domination), `ControlPoint` |
| `src/input/` | `InputHub` autoload (devices, glyphs, settings, rumble), `PlayerController` (camera, cursor, selection, commands, placement, radials) |
| `src/ui/` | `HUD`, main menu, pause/settings/end screens |
| `src/audio/`, `src/vfx/` | `Audio` autoload, `VFXManager` |
| `tests/` | `test_*.gd` extending `tests/test_case.gd` |

## Conventions

- Scenes are built **in code**. No hand-written `.tscn` beyond one-node roots. No imported
  art/audio: meshes are procedural (primitive/ArrayMesh/MultiMesh), sounds are synthesized.
- World: XZ ground plane, +Y up, map spans `[0, map_size]`; grid cell = `World.CELL` (2 m).
- Teams are ints (`0` = human by default). `Game.team(id)` → `TeamState`. Brigands are
  `Game.BANDIT_TEAM` (8): hostile to every house, not in `Game.teams`, `Game.team(8)` is null.
- Skirmish extras live in `Game.rules.director` (null in siege, sandbox, or `holdings = false`):
  control points via `get_points()`; banners via `Events.announcement`.
- Cross-system calls go through `Game.world / units / economy / player / vfx` using the public
  methods documented at the top of each class, or through `Events` signals. Reference other
  systems' objects **duck-typed** (untyped vars); don't reach into their `_private` members.
- Entities (squads, buildings, resource nodes) share: `entity_kind`, `team`, `def_id`, `def`,
  `is_alive()`, `get_center()`, `get_radius()`, `get_display_name()`, `get_health_fraction()`,
  `take_damage(amount, dmg_type, source, hit_pos)`. Validate stored references with
  `Game.is_valid_entity(e)` every time before use.
- Damage types: slash / pierce / blunt / siege / fire. Tech modifiers via
  `Game.team(t).stat_mult(def_id, "stat")` / `stat_add`.
- Gameplay nodes pause with the tree; UI that must work while paused sets
  `process_mode = PROCESS_MODE_ALWAYS`.
- Simulation runs in `_physics_process` (30 Hz); visuals interpolate in `_process`.
- Everything must run with `--headless` (no display): guard viewport/texture reads.
- Performance target: 60+ squads (~600 soldiers) per match. Use MultiMesh for soldiers,
  trees and other repeated visuals; stagger expensive AI/queries across frames.
- Tabs for indentation, typed GDScript where the type is local to the file.
