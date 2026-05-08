# Lizardkin RTS - Exploration Readout

> Generated on 2026-05-08

## Executive Summary

| Field | Detail |
|-------|--------|
| **One-liner** | A 2D real-time strategy game with unit combat, multiplayer, save/load, and a score/combo system, built in Godot 4.6 |
| **Tech Stack** | GDScript, Godot 4.6 (Forward Plus renderer), ENet multiplayer |
| **Repo Pulse** | Active — 1 contributor (~2 git identities), ~245 commits over ~17 months at a pace of several commits per week |
| **Role in Ecosystem** | Standalone hobby/indie project; no sibling repos or external API dependencies |

### Top Callouts
- **No README exists.** There is no documentation entry point; `notes.txt` in the root is a personal reference list of YouTube tutorials and resources.
- **Single developer, bus factor 1.** All 245 commits come from one person (`ryancrideout` / `Ryan Rideout` are the same contributor under two git identities).
- **Save/Load uses unit position as identifier.** If two units ever occupy the exact same pixel position at save time, the load system will silently corrupt attack target and possible-target linkages.
- **Multiplayer is functional but early-stage.** Port is hardcoded to `8910`, the host player name is hardcoded as `"HostMasterDarius"`, and multiplayer disconnect is explicitly TODO'd.
- **Animation direction mapping has a known gap.** The `AnimationHandler` has no SW or W animation cases — those angle ranges fall through to SE or E. The comment in the code acknowledges the incomplete direction calculator.

---

## 1. Purpose & Domain Context

This is a 2D top-down real-time strategy (RTS) game in early-to-mid development. The player selects and commands units on a tile-based map, issues movement and combat orders, and earns score through kills with a combo multiplier system.

- **Target users**: Personal/hobby project; single developer making a game from scratch using tutorial resources.
- **Game modes**: Singleplayer and multiplayer (LAN/IP via ENet, up to 4 players, 2 teams).
- **Key domain concepts visible in the code**:
  - *Units* — Characters with stats (speed, attack range, damage, health, score bounty), owned by a player, operating under a state machine.
  - *Commands* — Move, Attack-Move, Patrol, Hold, Stop; issued by clicking or hotkeys; shift-queueable.
  - *State machine* — Units cycle through idle / moving / engaging / attacking / dying states.
  - *Score & Combo* — Killing enemies earns bounty; rapid kills within a 10-second window build a combo multiplier that awards a bonus on timeout.
  - *Teams* — Players belong to teams; score is tracked per team; units distinguish friend from foe by team.

---

## 2. Technology Stack

- **Languages & Frameworks**: GDScript (Godot 4.6, Forward Plus renderer). No external languages.
- **Package Manager**: None — Godot manages all assets and scenes internally. No lockfile.
- **Key Dependencies**: Godot 4.6 engine only; no third-party add-ons or plugins detected.
- **Database / Data Stores**: Flat file persistence via `user://SaveFile.json` (game save) and `user://Options.json` (options). Both use Godot's `FileAccess` with `store_var` / `get_var`.
- **Infrastructure & Deployment**: Local desktop game; no cloud, Docker, or CI/CD. Multiplayer is peer-to-peer via ENet.
- **Build Tooling**: Godot Editor export. The `.dotnet` section in `project.godot` names the assembly `Kobolds_RTS` but no C# files are present — this appears to be a leftover from a prior experiment or default setting.

---

## 3. Architecture & Structure

- **Architecture Pattern**: Scene-tree composition with autoload singletons for global state. Follows Godot's node-component model. Inheritance is used sparingly (Unit → Lizardkin, BaseMap → SingleplayerTestMap / MultiplayerTestMap).
- **Directory Layout**:

```
kobolds_rts/
├── project.godot            # Godot project config; autoloads, input map, display settings
├── GameManager.gd           # Autoload: teams, players, score routing, game type
├── SaveLoadManager.gd       # Autoload: save/load to user://SaveFile.json
├── OptionsManager.gd        # Autoload: scroll rate, saved to user://Options.json
├── assets/                  # Sprite sheets and tile graphics
│   ├── lizardkin/           # Lizardkin unit spritesheet
│   └── lizardkin_scout/     # Scout unit spritesheet (newer addition)
├── maps/
│   ├── templates/
│   │   ├── BaseMap.gd/.tscn # Base class for all maps; handles player/unit instantiation
│   │   └── TileMapLayer.gd  # Blocks navigation polygons on terrain tiles
│   ├── SingleplayerTestMap/ # Extends BaseMap; SP test level
│   └── MultiplayerTestMap/  # Extends BaseMap; MP test level
├── materials/               # Two team-color shaders (light_blue, orange)
├── resources/
│   ├── UnitData.gd          # Resource class: movement_speed, attack_range, damage, max_health, score_bounty
│   └── unit_data/
│       └── lizardkin.tres   # Stat values for the Lizardkin unit type
├── src/
│   ├── components/
│   │   └── HealthComponent.gd/.tscn  # ProgressBar subclass; receive_damage() is RPC-capable
│   ├── player/
│   │   ├── Player.gd/.tscn           # Input handling, box selection, command queuing, flock offset calc
│   │   ├── Camera.gd                 # WASD/edge scroll, zoom, middle-mouse pan
│   │   └── SelectDraw.gd             # Draws selection rectangle and shift-command path lines
│   ├── score_manager/
│   │   └── ScoreManager.gd/.tscn     # Per-team score, combo timer, combo bonus calc
│   └── units/
│       ├── Unit.gd/.tscn             # Base unit: movement, combat, raycasts, vision, death
│       ├── UnitStateMachine.gd/.tscn # State machine + command processor + animation trigger
│       ├── AnimationHandler.gd/.tscn # Direction-to-animation-name mapping
│       └── lizardkin/
│           └── Lizardkin.gd/.tscn    # Extends Unit (currently empty subclass)
└── ui/
    ├── TitleScreen.gd/.tscn     # Main menu: SP, MP, Options, Exit
    ├── MultiplayerSetup.gd/.tscn# Host/Join UI, ENet peer setup
    ├── PauseMenu.gd/.tscn       # In-game pause: Resume, Options, Restart, Save, Load, Exit
    ├── OptionsScreen.gd/.tscn   # Scroll rate slider
    └── ScoreHUD.gd/.tscn        # Per-player on-screen score/combo display
```

- **Entry Points**: `res://ui/TitleScreen.tscn` is the main scene. From there: singleplayer loads `SingleplayerTestMap`, multiplayer goes through `MultiplayerSetup` then `MultiplayerTestMap`.
- **External Integrations**: None. No APIs, no analytics, no platform SDKs.
- **Inter-repo Dependencies**: None.

```plantuml
@startuml
skinparam componentStyle rectangle

package "Autoloads (Singletons)" {
  [GameManager] as GM
  [SaveLoadManager] as SLM
  [OptionsManager] as OM
}

package "UI Flow" {
  [TitleScreen] --> [SingleplayerTestMap] : SP
  [TitleScreen] --> [MultiplayerSetup] : MP
  [MultiplayerSetup] --> [MultiplayerTestMap]
  [TitleScreen] --> [OptionsScreen]
}

package "Game World" {
  [BaseMap] <|-- [SingleplayerTestMap]
  [BaseMap] <|-- [MultiplayerTestMap]
  [BaseMap] --> [Player] : instantiates
  [BaseMap] --> [Unit] : manages
  [Player] --> [Camera2D]
  [Player] --> [ScoreHUD]
  [Player] --> [PauseMenu]
}

package "Unit" {
  [Unit] <|-- [Lizardkin]
  [Unit] --> [UnitStateMachine]
  [UnitStateMachine] --> [AnimationHandler]
  [Unit] --> [HealthComponent]
  [Unit] --> [NavigationAgent2D]
}

[Player] ..> [Unit] : issues commands
[UnitStateMachine] ..> GM : receive_score_bounty
[PauseMenu] ..> SLM : save/load
[Camera2D] ..> OM : scroll_rate
@enduml
```

---

## 4. API & Interface Surface

This is a standalone game, not a service. There is no HTTP API, GraphQL, or SDK surface.

- **User Interface**: Godot's scene tree with UI controls (title screen, pause menu, HUD, options screen).
- **Input bindings** (defined in `project.godot`):
  | Action | Input |
  |--------|-------|
  | left_click | Left mouse button |
  | right_click | Right mouse button |
  | attack_move | A key |
  | hold | H key |
  | stop | S key |
  | patrol | P key |
  | shift | Shift key |
  | escape | Escape |
  | mouse_wheel_up/down/click | Mouse wheel |
- **Multiplayer protocol**: ENet UDP peer-to-peer on port `8910`. Commands are synchronized via Godot's built-in `MultiplayerSynchronizer` and `@rpc` annotations on methods (`issue_units_command`, `_deselect_all`, `_execute_box_selection`, `HealthComponent.receive_damage`, `UnitStateMachine.set_dying_state`).
- **Auth**: None — LAN/IP only; no accounts or authentication.

---

## 5. Data Model

No relational database. All persistent state is flat JSON written to the Godot user data directory.

**Save file structure (`user://SaveFile.json`)**:
- `TileMapLocation` — resource path of the active tile map scene
- `Units[]` — one entry per live unit (position, owner, health, state machine state, command queue, attack target position, possible target positions)
- `Players[]` — player_id, color, network_id, team, camera_position
- `ScoreManagers[]` — reserved field (not currently populated)
- `GameManager{}` — game_type, player list, team list with score data

**Options file (`user://Options.json`)**:
- `scroll_rate` — camera scroll speed multiplier

**Key runtime entities and their relationships**:

```plantuml
@startuml
entity Player {
  * player_id : int
  * player_color : string
  * network_id : int
  * team : int
  selected : Unit[]
}

entity Team {
  * team_id : int
  players : Player[]
  score_manager : ScoreManager
}

entity ScoreManager {
  * team : int
  score : int
  combo : int
  combo_timer : float
}

entity Unit {
  * position : Vector2
  unit_owner_id : int
  unit_color : string
  valid_commanders : int[]
  state : enum
  command : enum
  attack_target : Unit (weakref)
  possible_targets : Unit[]
  last_attacker_team : int
  score_bounty : float
}

entity UnitData {
  movement_speed : float
  attack_range : float
  damage : float
  max_health : float
  score_bounty : float
}

Player }o--|| Team : "belongs to"
Team ||--|| ScoreManager : "owns"
Player ||--o{ Unit : "commands"
Unit }|--|| UnitData : "stats from"
Unit ||--o| Unit : "attack_target (weakref)"
Unit }o--o{ Unit : "possible_targets"
@enduml
```

**Data flow**: Units attack enemies → `HealthComponent.receive_damage()` (RPC) → `Unit.is_alive()` fails → `GameManager.receive_score_bounty()` → `ScoreManager.add_bounty()` + `ScoreHUD` update → combo timer → `ScoreManager._calculate_combo_bonus()` → final score.

---

## 6. Development & Operations

- **Local Setup**: Open `kobolds_rts/` as a project in Godot 4.6 and press Play. No build step, no package install. Requires Godot 4.6 with Forward Plus renderer support.
- **Testing**: None. No test framework, no test files, no automated test suite.
- **CI/CD**: None. No GitHub Actions, no `.github/` directory, no CI configuration of any kind.
- **Environment Config**: No `.env` files. The only user-facing config is `user://Options.json` (scroll rate). Multiplayer IP is hardcoded to `127.0.0.1` in `MultiplayerSetup.gd`; port hardcoded to `8910`.
- **Observability**: None. Debugging relies on `print()` statements scattered across multiplayer setup code. No logging framework, no error tracking, no metrics.

---

## 7. Repo Vitals & Patterns

- **Commit Cadence**: Active — ~245 commits over ~17 months (Dec 2024 – May 2026), averaging roughly 3–4 commits per week. Development appears consistent with no long gaps.
- **Contributor Spread**: Effectively 1 developer. `ryancrideout` (195 commits) and `Ryan Rideout` (50 commits) are the same person with two git identities. Bus factor: 1.
- **Branch Strategy**: Feature branches merged to `main` via pull requests. 49 PRs merged as of the latest commit. Branches are descriptive (e.g., `add_lizardkin_scout_asset`, `implement_camera_options`).
- **Release Pattern**: No tagged releases. Continuous integration into `main`; no versioning scheme.
- **Age & Evolution**: Project started 2024-12-21. The git log shows a clear progression: basic unit movement → combat → save/load → multiplayer → camera improvements → new sprites. The project name in code is `Kobolds_RTS` though the repo is `Lizardkin_RTS`, suggesting a rename at some point.
- **Size**: ~85 files total (including `.import` metadata). ~40 GDScript files. Rough LOC: ~2,000 lines of meaningful GDScript. Largest modules: `Player.gd` (~355 lines), `UnitStateMachine.gd` (~308 lines), `SaveLoadManager.gd` (~239 lines).

---

## 8. Codebase Health & Risk Signals

- **Documentation Quality**: Poor by conventional standards, but appropriate for a solo project. No README at all. `notes.txt` is a personal research bookmark list. Inline comments are conversational and explain intent well in complex areas (flock movement, save/load unit identity). Multi-line docstring-style comments appear in a few places (GDScript triple-quoted strings used as comments, which is a minor style inconsistency).

- **Dependency Freshness**: No external dependencies to track. Godot 4.6 is a recent engine version (the commit notes mention a migration from 4.4 to 4.6).

- **TODO/FIXME Density**: 9 `TODO` comments across 5 files. Notable ones:
  - `Unit.gd:7` — Replace `unit_owner_id`, `unit_color`, `valid_commanders` with proper `unit_owner` values (structural refactor pending)
  - `BaseMap.gd:46` — Setup proper team management (teams are currently just sequential integers)
  - `Player.gd:240` — Box selection area lookup "seems error prone"
  - `PauseMenu.gd:24,48` — Multiplayer disconnect not yet handled

- **Security Posture**: Not applicable for a local game. No user authentication, no network server, no web exposure. Save files are not sanitized on load — a crafted `SaveFile.json` could pass unexpected types into `load_data()` calls, but this is only a local threat.

- **Tech Debt Signals**:
  1. **Unit identity fragility**: `SaveLoadManager` uses `unit.position` (a `Vector2`) as the dictionary key for resolving attack targets and possible targets on load. If any two units share the exact same position at save time, the relationships are misassigned. This is the most concrete latent bug in the codebase.
  2. **Incomplete animation directions**: `AnimationHandler.play_directional_animation()` maps angles in the SW quadrant (112.5°–157.5°) to `_SE` and the W direction (157.5°–180°) to `_E`, effectively mirroring rather than having dedicated SW/W animations. The comment in the code flags this as needing a proper direction calculator.
  3. **Hardcoded multiplayer values**: IP `127.0.0.1`, port `8910`, and the host player name `"HostMasterDarius"` are hardcoded in `MultiplayerSetup.gd`. A UI for configuring the IP exists (the `ip_address` export), but it's not connected to a text input field.
  4. **`unit_owner` vs `unit_owner_id` split**: Units carry both a `unit_owner` (a live `Player` node reference) and a `unit_owner_id` / `unit_color` / `valid_commanders` as parallel identity fields. The TODO in `Unit.gd` acknowledges these should be consolidated.
  5. **`player_id` vs `team` conflation**: In `BaseMap._instantiate_players()`, `player_id` and `team` are set to the same index. There's a TODO noting proper team management is needed for scenarios where multiple players share a team.

- **Dead Code / Vestigial Patterns**:
  - The `[dotnet]` section in `project.godot` (`project/assembly_name="Kobolds_RTS"`) suggests C# was explored but never used; all code is GDScript.
  - `SaveLoadManager.contents_to_save` includes a `ScoreManagers` key that is never populated during save.
  - Commented-out spawn point logic in `BaseMap._instantiate_players()` (player spawn points exist in the scene but the positioning code is disabled because it "breaks camera").
  - `Player.gd` has a commented-out cursor animation block.
