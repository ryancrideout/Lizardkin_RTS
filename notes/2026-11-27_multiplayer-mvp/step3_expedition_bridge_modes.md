# Step 3: Expedition Bridge and Expedition Bridge Bounty (rewritten 2026-11-29)

**Branch:** `expedition_bridge_changes`, from `main` after Step 2 merged (PR #90).
**Goal:** both maps can be picked in the Step 2 menu, and every mode plays to a proper end on a real map: **Expedition Bridge** (Head-to-Head) and **Expedition Bridge Bounty** (Head-to-Head, Co-Op, Archon). The point is to prove the modes and how a match ends, not to make the map fun.
**Not in scope:** making the map fun, 3-4 player layouts, neutral spawning over time, light AI, reinforcements, new scoring rules, single player on these maps (all Step 4).
**Status (2026-12-13):** 3.1 and 3.3 done (via start locations), 3.2 in progress (MapInfo + Bounty scene left). Code notes for 3.4-3.6: `step3_match_end_code.md` (it changes 3.4 to pick rules by team count, not mode name; see its Part 2). High score screen idea: `high_scores.md` (Step 4).

> **Changed 2026-12-17:** Bounty's neutrals are built in Step 4, not here. Where sections 3.1-3.4 mention neutrals on Bounty, that's Step 4 work now. The 3.7 checklist is updated.

**Naming (dev, 2026-11-29):** the **base map is the plain one**. *Expedition Bridge* is just the map, starting units in each corner, and the base match rules, which is what used to be called "Deathmatch". *Expedition Bridge Bounty* is the base map **plus** what the Mercenaries-style mode needs: neutrals now, and in Step 4 the spawn director, light AI and reinforcements. Code follows the same split: what every map gets lives in `BaseMap` / `MatchController`; Bounty only adds.

**What changed from the earlier 2026-11-29 version:**
- "Expedition Bridge Deathmatch" is now just **Expedition Bridge** (the base). The neutral variant is **Expedition Bridge Bounty**.
- This means the existing `ExpeditionBridge.tscn` stays the base. No rename.
- **Match countdown timer** added (3.5). It ends every match, in every mode, as a failsafe against stalls.
- `end_match` carries a reason instead of magic team numbers (3.4).

---

## Where things are (checked 2026-11-29 on `main` @ `93dbba1`)

- `ExpeditionBridge.tscn`: root `Game` (`BaseMap`), the tilemap, one `Lizardkin` and one `LizardkinScout`, both `player_id` 0.
- `ExpeditionBridge.tres`: single player (`for_multiplayer = false`, `max_players = 1`), modes default to Head-to-Head only.
- Ownership: `BaseMap.set_unit_owner()` gives a unit an owner only if its `player_id` is in `player_map`. Any other `player_id` stays ownerless, and ownerless units are everyone's enemy (`Unit.gd:327` treats `unit_owner == null` as hostile to every team).
- Camera: `Camera.set_camera_parameters()` starts at the map midpoint unless the Player has a `starting_camera_position` (only set from save data today).
- `MatchController._winning_team()`: "last team with living, owned units wins", checked once a second on the host. Wrong for Co-Op and Archon (see 3.4). No timer.
- Every system identifies a map by its `scene_path`: the lobby (`match_settings.map_path`, `MapRegistry.get_map_by_scene_path()`), `GameManager.current_map_scene_path`, save/load, and `PauseMenu`'s restart. That's why Bounty gets its own scene (3.2).

---

## 3.1 The test layout

Deliberately simple. Step 4 lays the map out properly.

> **Changed 2026-12-09:** the corner armies come from **Start Location** nodes now, not hand-placed units, and the force is **6 Lizardkin + 2 Scouts**. Start locations also replace the `StartSlot` camera markers below and all of 3.3. Full notes: `step3_start_locations.md`. The rest of this section is kept for history; where it conflicts, the start locations file wins.

| Where | Units | `player_id` | On which map |
|---|---|---|---|
| Top-left corner (`StartLocation0`) | 6 Lizardkin + 2 Scouts | 0 | both |
| Bottom-right corner (`StartLocation1`) | 6 Lizardkin + 2 Scouts | 1 | both |
| Center | 2 Lizardkin | `NEUTRAL_PLAYER_ID` | Bounty only |

- **`max_players = 2`** on both maps. Two corners means two slots.
- **Neutral id.** Add a shared constant, e.g. `const NEUTRAL_PLAYER_ID := 9`, somewhere both `BaseMap` and `MatchController` can see it. Neutral units get it so they're never mistaken for an empty slot (3.3) and never get a Player. Step 4's spawned neutrals use the same id.
- **Camera start per slot.** Add a `Marker2D` in each corner named `StartSlot0` and `StartSlot1`. In `_instantiate_players()`, if the map has `StartSlot<player_id>`, set that Player's `starting_camera_position` from it. `Camera.set_camera_parameters()` already uses it. Maps without markers keep the midpoint, so the test maps don't change. Archon partners share a slot, so they share a start.
- Keep node names stable and unique (`Lizardkin`, `Lizardkin2`, ...). Multiplayer finds units by path, and with an inherited scene (3.2), names in the base scene are shared by both maps.

## 3.2 Two maps, one inherited scene

Built the StarCraft way: the base map is the plain one, and the variant adds to it.

```
maps/ExpeditionBridge/
├─ ExpeditionBridge.tscn         BASE: root Game (BaseMap), tilemap, both corner armies, StartSlot markers
└─ ExpeditionBridgeBounty.tscn   INHERITS the base, adds the 2 neutral Lizardkin (Step 4: spawn director, AI, reinforcements)
```

- **Why this way around:** Godot lets an inherited scene add nodes but not delete inherited ones. The base map is the subset, so it's the base scene. It also matches the naming: Bounty only ever adds.
- **How:** edit the existing `ExpeditionBridge.tscn` into the base layout (it keeps its name and path, so nothing that points at it breaks). Then *Scene → New Inherited Scene* from it, add the neutrals, and save that as `ExpeditionBridgeBounty.tscn`.
- **Each map has its own `scene_path`**, so the lobby, save/load and restart work without changes.
- **Gotcha:** renaming or moving a node in the base scene can break overrides in the inherited one. Edit unit names in the base scene only, and recheck the inherited scene after.
- Step 4's spawn director goes on `ExpeditionBridgeBounty.tscn` only, so the base map doesn't need a "neutrals on/off" flag.

`MapInfo` entries:

| File | `display_name` | `scene_path` | Players | `supported_modes` |
|---|---|---|---|---|
| `ExpeditionBridge.tres` (existing, edited) | Expedition Bridge | `.../ExpeditionBridge.tscn` | 2-2 | Head-to-Head |
| `ExpeditionBridgeBounty.tres` (new) | Expedition Bridge Bounty | `.../ExpeditionBridgeBounty.tscn` | 2-2 | Head-to-Head, Co-Op, Archon |

Both `for_multiplayer = true`. Add the new `.tres` to `MapRegistry.tscn`.

The base map is Head-to-Head only because it has nothing for Co-Op or Archon to fight.

**Single player:** `MapSetup.gd:23` hides `for_multiplayer` maps, so Expedition Bridge leaves Skirmish for this step. That's expected. Single player comes back in Step 4 (on Bounty).

## 3.3 Removing units for empty slots

> **Superseded 2026-12-09 by `step3_start_locations.md`.** A start location whose slot has no player spawns nothing, so there's nothing to remove: no `remove_units_for_empty_slots` export, no `free()`. The table at the end of this section still describes the result.

Archon puts both players on slot 0, so slot 1's corner army would be left ownerless, and ownerless units are enemies. **Decision: remove it.** Archon on Bounty is then 2 players vs. the 2 neutrals.

- `BaseMap` export: `@export var remove_units_for_empty_slots := false`. On for both Expedition Bridge maps (set it in the base scene; Bounty inherits it), off for the test maps (their ownerless army is what you fight).
- When on, after `_instantiate_players()` and before the loop that sets owners: free every `Unit` child whose `player_id` isn't in `player_map` and isn't `NEUTRAL_PLAYER_ID`. This doesn't need to know how many slots the map has, so it still works when Step 4 goes to 4 slots.
- Use `free()`, not `queue_free()`, so the rest of `_ready()` (owners, selection, the desync monitor's first snapshot) never sees them. Remove from the parent first if `free()` complains while the parent is busy.
- Every peer has the same lobby, so every peer removes the same units and the remaining node names match.
- Skip this when `GameManager.is_loaded_game` is true. A save already has only the units that exist.

| Map / mode | Slot 0 | Slot 1 | Center |
|---|---|---|---|
| Expedition Bridge, Head-to-Head | player A | player B | none |
| Bounty, Head-to-Head | player A | player B | neutrals |
| Bounty, Co-Op | player A (team 0) | player B (team 0) | neutrals |
| Bounty, Archon | A + B together | **removed** | neutrals |

## 3.4 Match rules per mode (a real bug, not polish)

Co-Op and Archon put everyone on team 0, so "last team with living owned units" sees one team alive on its first check and ends the match after a second.

`BaseMap` passes the mode to `MatchController` when it adds it (`NetworkManager.match_settings.mode`). One function with a `match` on the mode, plus the timer (3.5) for every mode:

| Mode | Ends early when | Result |
|---|---|---|
| Head-to-Head | one team has the only living owned units | that team wins |
| Co-Op / Archon | no neutral units left | players win |
| Co-Op / Archon | no owned units left | players lose |
| Any | **the timer runs out** (3.5) | see 3.5 |

- **Neutrals don't count toward Head-to-Head.** They're unowned, so on Bounty they're just in the way. On the base map there aren't any.
- **Disconnects:** in Head-to-Head, a team counts as out when every player on it has disconnected (their units stay in place per `multiplayer_sync.md` 1.4, so "has living units" alone won't end it).

**`end_match` gets a reason.** Today it only sends `winning_team`, which can't say "everyone lost", "draw" or "time's up". Instead of more magic numbers, send both:

- `enum EndReason { LAST_TEAM_STANDING, NEUTRALS_CLEARED, PLAYERS_ELIMINATED, TIME_UP }` on `MatchController`.
- `end_match(reason: int, winning_team: int)`, where `winning_team = -1` means "no single winner" (players eliminated, a draw, or Co-Op/Archon time up).
- `match_ended(reason, winning_team)`, and the end screen (3.6) reads both.

`test_match_controller.gd` (T5) covers the default rule today. Add one test per mode and one for each timer outcome.

Step 4 adds score rules. If this function gets messy then, split it per mode at that point.

## 3.5 Match countdown timer (dev, 2026-11-29)

Every match has a time limit. Two jobs:
1. **Pressure.** Players take risks to score before time runs out (Step 4's Bounty design leans on this).
2. **Failsafe.** A match can't stall forever: two players turtling, one unit stuck somewhere, a Co-Op team that can't finish the last neutral.

It's base behavior: it lives in `MatchController`, so every map gets it, including Expedition Bridge.

**Where the length comes from:** `MapInfo`, e.g. `@export var time_limit_sec := 0`, where `0` means no limit (the test maps, and single player until Step 4 decides). For this step's test layout, something short like **180 s** so you can test time-up without waiting. Step 4 picks the real number, and whether the host can change it in the lobby.

**Who owns it:** the host, like every other match decision.
- The countdown starts at `begin_match` (everyone has loaded and the tree unpauses), not when the scene loads.
- The host counts down in `MatchController._physics_process` and calls `end_match.rpc(TIME_UP, ...)` at zero.
- Clients count down **only for display**, starting when their own `begin_match` arrives. Nothing extra needs sending: the limit is in `MapInfo`, which every peer has. Each client's clock is behind the host's by the latency (a few to ~100 ms), which nobody can see. The match ends when the host's `end_match` arrives, not when a client's display hits zero.
- `MatchController` already stops checking after `_ended`. Stop the countdown there too.

**What happens at zero:**

| Mode | At time up |
|---|---|
| Head-to-Head | The team with the **highest score** wins. Equal scores: a draw (`winning_team = -1`). The score is the bounty score already in `GameManager.Teams[team].score_manager`. |
| Co-Op / Archon | The match ends. "Time's up" with the team's score. Not a defeat. In Bounty this is the normal way a match ends, and the score is the result. |

The one score question this step needs answered: H2H uses the score that exists today (bounty from kills), with no new rules. Step 4 decides whether killing other players' units should score, time bonuses, rank grades, etc.

**HUD:** a countdown label at the top center of each local Player's `CanvasLayer`, next to the score HUD. `M:SS`. Make it stand out in the last 30 seconds (color change is enough). Hidden when the map has no time limit.

**Pause:** multiplayer never pauses mid-match. In single player (Step 4), the pause menu pauses the tree, and the countdown should stop with it. That happens on its own if `MatchController` keeps the default (pausable) process mode.

## 3.6 Minimal end screen

To test how a match ends, you have to see it. Smallest useful version, per local Player, on `match_ended(reason, winning_team)`:

| Situation | Headline |
|---|---|
| `winning_team == player.team` | Victory |
| H2H, someone else won | Defeat |
| `PLAYERS_ELIMINATED` | Defeat |
| H2H `TIME_UP`, `winning_team == -1` | Draw |
| Co-Op/Archon `TIME_UP` | Time's up |

Under the headline, the reason in plain words ("Time's up", "Last team standing", "All neutrals defeated") and the team's score.

- A "Back to menu" button: `NetworkManager.leave()` and the Multiplayer Menu in multiplayer, the title screen in single player.
- Stop input but don't pause the tree, so the other peers keep getting updates until they leave.

Final art and a stats screen are Phase 8 polish.

## 3.7 Testing

`multiplayer_sync.md` Part 4's matrix, cut to 2 players:

- [ ] Both maps show up in Create Game with the right modes (Expedition Bridge: Head-to-Head only).
- [ ] Expedition Bridge, H2H: no neutrals on either peer. Last team standing wins.
- [ ] Bounty, H2H: last team standing wins.
- [ ] Bounty, Co-Op: both players on team 0, and allied units don't attack each other. The match runs until time up (no neutrals yet).
- [ ] `MultiplayerTestMap`, Archon: killing slot 1's ownerless army shows Victory on both peers; losing every unit shows Defeat on both.
- [ ] Bounty, Archon: slot 1's corner is gone on both peers, both partners command the same army, conflicting orders end the same on both peers.
- [ ] Each player's camera starts on their own corner.
- [ ] Desync monitor quiet at the start of every mode (same units removed on every peer).
- [ ] **Timer:** both peers show the same countdown (within a second). Let it run out in H2H: highest score wins, and equal scores show Draw. Let it run out in Co-Op: "Time's up" with the score on both peers.
- [ ] **Timer starts at `begin_match`:** with a slow-loading peer, the host's clock doesn't start until both have loaded.
- [ ] The end screen shows on both peers, and Back to menu lands on the Multiplayer Menu with the peer closed.
- [ ] Disconnect and exit-to-menu rows from the matrix.
- [ ] 100 ms / 2% loss row. Also recheck the position-gap item on the watch list in `cleanup_and_extras.md`.
- [ ] `MultiplayerTestMap` still works (it keeps its ownerless enemy army: `remove_units_for_empty_slots` is off; no time limit). GUT green.

**Moved to Step 4:** Bounty's neutrals and every check that needs them (2026-12-17, `step4_mercenaries_mvp.md` 4.1a), H2H at 3-4 players, Co-Op at 4, Archon as two pairs, single player on Bounty.

`multiplayer_sync.md` moves to `notes/completed/` when Step 4's 3-4 player rows pass, not at the end of this step.

## Open questions

| Question | Recommendation |
|---|---|
| Where does `NEUTRAL_PLAYER_ID` live? | Wherever `BaseMap` and `MatchController` can both reach it without a new autoload. `GameManager` is the obvious spot. Decide when writing the code notes. |
| Should 2 neutrals be strong enough to make Co-Op/Archon a real fight? | No. They only have to exist and die. Balance is Step 4. |
| Should the time limit be in `MapInfo` or a lobby setting? | `MapInfo` for now (one number, no UI). A lobby dropdown is a Step 4 question once you know what lengths feel right. |
| H2H draw on equal score: is a draw OK, or sudden death? | A draw. Sudden death is a design choice for Step 4, if draws turn out to be common. |
