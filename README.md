# Shunt (Godot 3D remake)

A 3D remake of [Shunt](../Shunt), the competitive train shunting game for
2–4 players, built with Godot 4.6. Each player drives a switching engine
around a rail yard, collecting freight cars and delivering them to the drop-off
of the matching colour. Cars come in four colours, and once you couple a car
you're locked to that colour until your consist is empty. The game ends when
every car has been delivered; most deliveries wins.

The whole yard is shown from a single fixed camera, framed automatically to fit
whichever map is loaded. Any player slot without a controller (or the keyboard)
is driven by an AI engine.

## Running

Open the folder in Godot 4.6 (or newer 4.x) and press Play, or from a shell:

```sh
/Applications/Godot.app/Contents/MacOS/Godot --path /path/to/Shunt3D
```

## Controls

| Input | Controller (Xbox naming) | Keyboard (P1, when enabled on the menu) |
|---|---|---|
| Throttle forward / reverse | Left stick ↑/↓ or D-pad ↑/↓ | W/S or ↑/↓ |
| Throw the switch you're lined up on (the ringed one) | Y | Space |
| Decouple all cars | B | X or Shift |
| Horn + boost | X | H or Enter |

The next switch in your direction of travel is marked with a ring in your
colour: solid when you can throw it, faded when it's blocked. If two engines
approach the same switch, only the closer one gets the ring. The horn spends
the red boost bar for a higher top speed; it refills slowly.

Menu: ←/→ (or LB/RB) player count, ↑/↓ (or D-pad) map, M (or D-pad ◂▸) mode,
K toggles keyboard control for P1, +/− volume, Enter/Space/A starts, Esc quits.
In game, Esc returns to the menu.

## Maps

Maps are the same JSON files the original game and the Shunt Level Editor use
(`maps/*.json`). To add one, drop a `.json` into the project's `maps` folder or
into `user://maps` (on macOS: `~/Library/Application Support/Shunt/maps`).

## Layout

- `scripts/track_graph.gd`, `physics_engine.gd`, `game_state.gd`, `game_types.gd`:
  the simulation, ported from the original C++ (track graph + JSON loader,
  track-constrained impulse physics, coupling/scoring/boost/ram-stealing rules,
  and the AI). No rendering code in here.
- `scripts/track_builder.gd`, `vehicle_factory.gd`, `mesh_baker.gd`, `materials.gd`:
  procedural 3D: ballast, sleepers and rails extruded along each segment,
  buffer stops, switch posts and route arrows, drop-off platforms, scenery,
  and the locomotives and freight cars (baked to one mesh per vehicle).
- `scripts/game_world.gd`: one game's 3D scene, fixed camera, effects and audio.
- `scripts/hud.gd`, `title_screen.gd`, `main.gd`, `sound_manager.gd`,
  `input_manager.gd`, `settings.gd`, `maps.gd`: UI, flow, sound and input.

## Tests

Headless checks that need no window:

```sh
G=/Applications/Godot.app/Contents/MacOS/Godot
$G --headless --path . --script tests/sim_test.gd      # AI-only game on every map
$G --headless --path . --script tests/random_test.gd   # random drop-off mode
MAP="New York" $G --headless --path . --script tests/stall_diag.gd  # dump the first AI stall
```

Dev hooks (environment variables): `SHUNT_AUTOSTART=1` skips the menu,
`SHUNT_MAP=<index>` picks the map, `SHUNT_SCREENSHOT=<png>` saves a frame and
quits, `SHUNT_STATS=1` prints frame timings, `SHUNT_CAM_DIST`/`SHUNT_CAM_AT`
zoom the fixed camera for inspection.

## Differences from the original

- Rendering is 3D (Godot Forward+) with a fixed camera instead of the 2D
  JUCE view; smoke is a particle system driven by the same wind simulation.
- The keyboard can drive player 1 (toggle on the menu), so the game is
  playable without a controller.
- The engine drone is synthesised into a looping sample at start-up rather
  than generated per block; the other sounds are the original CC samples
  (see `assets/sfx/CREDITS.md`).
- One AI addition: after repeated jams with no progress an engine backs off
  even when no other engine is nearby, which breaks shoving matches through
  chains of loose cars that could otherwise stall a game.

## License

AGPL-3.0, same as the original. See `LICENSE`.
