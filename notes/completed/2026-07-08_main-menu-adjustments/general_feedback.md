# Main Menu + Single Player Menu: Overview

General entry point for this batch of notes, dated 2026-07-08. This comes directly off the back of the Unit Identity refactor (`notes/completed/2026-05-08/refactor_unit_identity.md`), which was completed as designed but had a visible side effect: unit color is no longer set per-player anywhere, so every player in multiplayer now renders orange. Rather than patch that in isolation, the developer used it as the trigger to pull forward the Phase 5 roadmap item "change the main menu UI and build out a real Single Player menu," and this batch is the design work for that.

`valid_commanders` (the other unfinished item from the unit identity refactor) is intentionally **not** part of this batch — it's being deliberately deferred until "Archon Mode" (StarCraft II-style two-players-share-one-army co-op) is designed, since the natural fix for `valid_commanders` and the natural design for Archon Mode are the same piece of work.

---

## What's in this folder

| Doc | Covers |
|---|---|
| `main_menu_and_single_player_menu.md` | The actual first feature: restructuring `TitleScreen` and building a real Single Player menu (Campaign / Load Saved Game / View Replay / Skirmish / Custom Scenario), including a shared map-setup screen with map selection and a player-settings panel. **Start here.** |
| `player_color_system.md` | The real fix for the color regression: a parameterized player-color shader (replacing the one-`.gdshader`-per-color approach) plus a reusable `ColorPickerDropdown` UI component (actual color swatches, not text) shared by the Skirmish/Custom Scenario setup screen and `MultiplayerSetup.tscn`, driven by an expanded 9-color palette. Supersedes the disabled Color stub from `main_menu_and_single_player_menu.md`. |
| `multiplayer_lobby.md` | **Deliberately narrow scope, per developer request (2026-07-08).** Only wires the `player_color_system.md` color picker into the existing 4-button `MultiplayerSetup.tscn` screen. Host name, IP field, a real waiting-for-players screen, team assignment, map selection, and RPC authority hardening (`notes/notes_multiplayer.md` Issues 1, 4, 5) are all explicitly deferred to a future full lobby overhaul, not built now. |

Camera/zoom/resolution work ("make the camera + zoom in work at all levels, maybe figure out screen resolutions") is **not** part of this batch — it's already fully designed in `notes/2026-07-03_resolution/refactor_camera.md` and `notes/2026-07-03_resolution/resolution_and_display_settings.md`. If that work hasn't shipped yet, it can proceed independently of everything in this folder.

## The headline finding

The color regression isn't the only thing silently broken by index-based player setup. `BaseMap._instantiate_players()` (`kobolds_rts/maps/templates/BaseMap.gd:44-48`) unconditionally sets `current_player.team = index` and overwrites `GameManager.Players[player_id].team = index`, with an existing `# TODO: Setup proper team management.` comment right above it. That means **Team has the exact same "no way to actually set it" problem as Color does** — a Team dropdown in a new Skirmish setup screen would be just as cosmetic as the current hardcoded orange, unless this is fixed too. `main_menu_and_single_player_menu.md` covers this in detail and recommends building the Team *control* now (since the roadmap explicitly lists it) but stubbing its actual effect, consistent with how Color and Race are being stubbed — real team assignment is flagged as a fast-follow, not in scope for this batch, since fixing it properly also touches `GameManager.instantiate_teams()`.

## Another finding worth knowing before you start building Skirmish

There is currently **no AI opponent code anywhere in the project** (confirmed by search — no `AIController`, no bot/computer player logic of any kind). `main_menu_and_single_player_menu.md` scopes "Skirmish" accordingly: for this batch, it's a "configure a map and play" flow, not "play against a computer." The player-settings panel is designed as a single-row-per-human-player setup for now, but built with an explicit slot-type concept so a future "Computer" slot type doesn't require reworking the screen — see that doc's design decisions section.

## Recommended order of work

1. `main_menu_and_single_player_menu.md` — restructure `TitleScreen`, build the Single Player submenu and Skirmish setup screen, add the map registry.
2. `player_color_system.md` (to be written) — fix the actual color regression and give the Skirmish/Multiplayer color controls something real to drive.
3. `multiplayer_lobby.md` — wire the color picker from `player_color_system.md` into `MultiplayerSetup.tscn`. Everything else about that screen (host name, IP field, map selection, a real waiting-for-players state) is intentionally left for a future, more meaningful lobby overhaul.

## What's explicitly out of scope here

- `valid_commanders` cleanup — deliberately deferred to Archon Mode design, per the developer.
- Camera/zoom/resolution — already covered by the 2026-07-03 batch, unrelated to menu work.
- Any AI/computer-opponent implementation — no such system exists yet; not being designed in this batch.
- Replay recording/viewing ("View Replay") — the roadmap itself flags this as likely deferred for a long time pending a command-recording design; not addressed here.
- Multi-slot / campaign-aware save games — the existing single-slot `SaveLoadManager` is reused as-is; the older roadmap note that campaign save/load needs its own design before the first campaign mission still stands and isn't resolved by this batch.
