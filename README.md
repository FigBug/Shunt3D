# Shunt (Godot 3D remake)

A 3D remake of [Shunt](https://github.com/Figbug/Shunt), the competitive train shunting game for
2–4 players, built with Godot 4.6. Each player drives a switching engine
around a rail yard, collecting freight cars and delivering them to the drop-off
of the matching colour. Cars come in four colours, and once you couple a car
you're locked to that colour until your consist is empty. The game ends when
every car has been delivered; most deliveries wins.

The whole yard is shown from a single fixed camera, framed automatically to fit
whichever map is loaded. Any player slot without a controller (or the keyboard)
is driven by an AI engine. Play locally on one machine with controllers, or
online against friends through a small dedicated server (no port forwarding
needed on anyone's side).

![Four engines working the Chicago yard](docs/gameplay.png)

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

Menu: ↑/↓ (or D-pad) selects, ◂/▸ changes a value, Enter (or A) confirms,
Esc (or B) goes back. In game, Esc returns to the menu.

## Playing online

Pick **Play Online** on the menu, set your name, then **Create Game** (choose
players, map and mode) or **Join Game** with the four-letter code the host sees
in the lobby. Seats nobody fills are driven by AI. When an online game ends the
host picks the next map and mode from the standings panel and everyone plays
again; anyone can leave with Esc/B. If a player drops out mid-game, the AI
takes over their engine.

The sim runs on the server at 60 Hz; clients send their inputs and render
interpolated 30 Hz snapshots, so nobody needs to open ports. The default
server is `rabiensoftware.com:7777`; it can be changed in `settings.cfg`
(`[online] server_address` / `server_port`) in the user data folder. Maps are
sent by the host when the game is created, so custom maps in `user://maps`
work online too.

### Running your own server

Any Linux box with an open UDP port will do. `deploy/deploy.sh [user@host]`
rsyncs the project to the host and, via sudo, installs Godot 4.6.1, syncs it
into `/opt/shunt3d`, and installs and restarts the `shunt3d-server` systemd
unit (`deploy/shunt3d-server.service`, UDP 7777). To run one by hand:

```sh
SHUNT_SERVER=1 godot --headless --path /path/to/Shunt3D     # or: godot --headless --path . -- --server
```

`SHUNT_PORT` overrides the port. Logs go to stdout (journald under systemd).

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
- `scripts/net.gd` (the `Net` autoload: RPC surface shared by both ends),
  `game_server.gd` (rooms, lobby, fixed-tick sim, snapshots),
  `net_snapshot.gd` (binary state/event encoding and interpolation),
  `net_client.gd` (input sending, snapshot buffering): online play.
- `deploy/`: systemd unit and scripts to stand up the dedicated server.
- `installer/`: `build.sh` plus the macOS package and Inno Setup resources;
  `export_presets.cfg` holds the Godot export presets it uses.
- `.github/workflows/`: the Build and Release pipelines.

## Tests

Headless checks that need no window:

```sh
G=/Applications/Godot.app/Contents/MacOS/Godot
$G --headless --path . --script tests/sim_test.gd      # AI-only game on every map
$G --headless --path . --script tests/random_test.gd   # random drop-off mode
MAP="New York" $G --headless --path . --script tests/stall_diag.gd  # dump the first AI stall
HOST=rabiensoftware.com PORT=7777 $G --headless --path . --script tests/net_probe.gd  # can we reach a server?
```

Dev hooks (environment variables): `SHUNT_AUTOSTART=1` skips the menu,
`SHUNT_MAP=<index>` picks the map, `SHUNT_PLAYERS=<2-4>` sets the player
count, `SHUNT_SCREENSHOT=<png>` saves a frame and
quits, `SHUNT_STATS=1` prints frame timings, `SHUNT_CAM_DIST`/`SHUNT_CAM_AT`
zoom the fixed camera for inspection.

Online, without touching the menu: `SHUNT_ONLINE=create` or
`SHUNT_ONLINE=join:CODE` with `SHUNT_SERVER_ADDR`, `SHUNT_PORT`, `SHUNT_NAME`,
`SHUNT_PLAYERS`; a creating client starts the game once `SHUNT_ONLINE_MIN`
players are in. `SHUNT_ONLINE_SHOT=<png>` saves the standings screen,
`SHUNT_ONLINE_REPLAY=1` makes the host pick the next map automatically and
`SHUNT_ONLINE_QUIT_AFTER=<s>` quits. On the server, `SHUNT_SERVER_TIMESCALE=<n>`
steps the sim n times per tick and `SHUNT_SERVER_ENDAFTER=<s>` forces game
over, to exercise the end-of-game flow quickly. A full local round trip:

```sh
SHUNT_SERVER=1 SHUNT_PORT=7790 SHUNT_SERVER_ENDAFTER=12 $G --headless --path . &
SHUNT_ONLINE=create SHUNT_SERVER_ADDR=127.0.0.1 SHUNT_PORT=7790 SHUNT_ONLINE_MIN=1 \
  SHUNT_PLAYERS=3 SHUNT_ONLINE_REPLAY=1 SHUNT_ONLINE_QUIT_AFTER=40 $G --path .
```

## Releases

`installer/build.sh` builds the installer for the platform it runs on: it
downloads Godot 4.6.1 and the export templates into `.godot-ci/` (set
`GODOT` / `GODOT_TEMPLATES_TPZ` to reuse local copies), exports the release
build and packages it into `bin/`:

- macOS: `Shunt3D.pkg` installing `Shunt 3D.app` to /Applications, signed with
  the Developer ID certificates and notarized when the credentials are present.
- Windows: `Shunt3D.exe`, an Inno Setup installer, with the game and installer
  signed through Microsoft Trusted Signing when the Azure credentials are present.
- Linux: `Shunt3D_Linux.tar.gz` with a single executable (pack embedded).

GitHub Actions runs the script on every push (`Build`, artifacts kept 30 days)
and on every tag (`Release`, which also creates the GitHub release from the
matching section of `Changelist.txt`). To cut a release: bump `VERSION`, add
the section to `Changelist.txt`, commit, then run `./tag.sh`.

Signing needs these repository secrets: `APPLICATION` and `INSTALLER`
(base64 Developer ID .p12 files), `APPLE_USER` / `APPLE_PASS` (notarization),
and `AZURE_TENANT_ID` / `AZURE_CLIENT_ID` / `AZURE_CLIENT_SECRET` (Trusted
Signing). Without them the build still succeeds, unsigned.

## Differences from the original

- Rendering is 3D (Godot Forward+) with a fixed camera instead of the 2D
  JUCE view; smoke is a particle system driven by the same wind simulation.
- The keyboard can drive player 1 (toggle on the menu), so the game is
  playable without a controller.
- The engine drone is synthesised into a looping sample at start-up rather
  than generated per block, and each player slot has its own horn model
  (single, two, three and five-chime) so engines can be told apart by ear;
  the other sounds are the original CC samples (see `assets/sfx/CREDITS.md`).
- Online multiplayer through an authoritative dedicated server, with a lobby
  and game codes, which the original doesn't have.
- One AI addition: after repeated jams with no progress an engine backs off
  even when no other engine is nearby, which breaks shoving matches through
  chains of loose cars that could otherwise stall a game.

## License

AGPL-3.0, same as the original. See `LICENSE`.
