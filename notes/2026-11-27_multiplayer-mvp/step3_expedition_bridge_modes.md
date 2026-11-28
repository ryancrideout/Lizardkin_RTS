# Step 3: Expedition Bridge in Head-to-Head, Co-Op and Archon (2026-11-27)

**Branch:** `expedition_bridge_modes`, from `main` after Step 2 merges.
**Goal:** Expedition Bridge can be picked in the Step 2 menu and played in all three modes, so each mode is proven on a real map before the MVP rules go on top.
**Not in scope:** neutral spawning over time, reinforcements, new scoring rules (all Step 4).
**Status:** plan. Code gets written out when you start this step.

---

## Where Expedition Bridge is today (2026-11-27)

- `ExpeditionBridge.tscn` has the tilemap, one `Lizardkin` and one `LizardkinScout`, both `player_id` 0.
- `resources/map_info/ExpeditionBridge.tres`: single player, `for_multiplayer = false`, `max_players = 1`.
- It extends `BaseMap`, so lobby players, authority, synced start, disconnects and `MatchController` already apply.

## 3.1 Player slots on the map

Recommendation: **build for 4 slots now** (`player_id` 0-3), even though Co-Op and Archon may only use 2 in this step. Step 4's Head-to-Head wants up to 4, and laying out spawn areas is easier once than twice.

- One starting area per slot, each with a `Marker2D` (e.g. `StartSlot0` … `StartSlot3`) for the camera start. Check how `Player.camera` picks its start position today; it probably uses the map midpoint.
- Hand-place each slot's starting army in the scene (`player_id` 0-3), same as `MultiplayerTestMap`. Runtime spawning waits for Step 4, where neutrals and reinforcements need it anyway.
- **Empty slots:** today, units whose slot nobody fills stay on the map ownerless, and they act as enemies (that's how the test maps give you something to fight). On Expedition Bridge that would leave 1-3 leftover armies. Add a `BaseMap` export, e.g. `@export var remove_units_for_empty_slots := false`, and when it's on, free units for unfilled `player_id`s 0-3 in `_ready()` *before* any other setup. Every peer has the same lobby, so every peer removes the same units and node names still match.
- **Neutrals:** give pre-placed enemies a dedicated `player_id` (e.g. `const NEUTRAL_PLAYER_ID := 9` somewhere shared) so they're never removed as an empty slot and never get a Player. Step 4's spawned neutrals use the same id.
- Check before relying on it: how an ownerless unit decides who's hostile. The test maps show they fight players. Confirm they don't fight each other, and that auto-acquire, right-click-attack and fog all treat them as enemies of every team.

## 3.2 What each mode looks like here

| Mode | Players | Slots used | Enemies |
|---|---|---|---|
| Head-to-Head | 2-4 | one each | each other, plus pre-placed neutral camps (H2H with neutrals is Step 4's main mode) |
| Co-Op | 2-4 | one each, all team 0 | pre-placed neutral camps |
| Archon | 2 (or 4 as 2 pairs, see open questions) | partners share one | pre-placed neutral camps |

A few static neutral camps are enough to test Co-Op and Archon in this step. Step 4 replaces them with spawn waves.

`ExpeditionBridge.tres`: `for_multiplayer = true`, `min_players = 1`, `max_players = 4`, `supported_modes` = all three. (Single player keeps working through Skirmish if `MapSetup`'s filter is changed to "maps that support 1 player" instead of `!for_multiplayer`. Decide with Step 4, where single player on this map becomes the main mode.)

## 3.3 Match rules per mode (this one is a real bug, not polish)

`MatchController` today: "last team with living, **owned** units wins". In Co-Op and Archon everyone is on team 0, so only one team is alive from the first check, and the match ends after one second. Single player has the same problem today (it's harmless only because `end_match` has no UI yet).

Make the rule depend on the mode. `BaseMap` passes the mode in when it adds the controller (from `NetworkManager.match_settings`, or single player in SP):

| Mode | Win | Lose |
|---|---|---|
| Head-to-Head | last player team with living units | your team has no living units |
| Co-Op / Archon | no neutral units left | no player units left |
| Single player (until Step 4) | no neutral units left | no player units left |

Keep it a single function with a `match` on mode. Step 4 adds score/timer rules, and that's the point to split rules out if it gets messy.

Disconnects: count a team as out in H2H if every player on it is disconnected (`multiplayer_sync.md` 1.4 already leaves their units in place).

## 3.4 Minimal end screen

To test match end you need to see it. Smallest useful version: on `match_ended`, each local Player shows "Victory" / "Defeat" (compare `winning_team` to `player.team`) and a "Back to menu" button that calls `NetworkManager.leave()` in multiplayer and goes to the Multiplayer Menu (title screen in SP). Pause input but not the tree, so the other peers' screens keep updating. Final art and stats screen are Phase 8 polish.

## 3.5 Testing

Run `multiplayer_sync.md` Part 4's matrix here, with Expedition Bridge instead of the test map:

- [ ] H2H at 2, 3 and 4 players (4 instances on one machine is fine for function; use a second machine for the bad-network row).
- [ ] Co-Op at 2 and 4.
- [ ] Archon at 2: conflicting orders from both partners, last one wins on every peer.
- [ ] Empty slots removed, same units on every peer (desync monitor quiet at start).
- [ ] Each mode ends with the right winner and the end screen shows on every peer.
- [ ] Disconnect and exit-to-menu rows from the matrix.
- [ ] 100 ms / 2% loss row.
- [ ] Single player on Expedition Bridge still works. GUT green.

When the matrix passes, move `multiplayer_sync.md` to `notes/completed/`.

## Open questions

| Question | Recommendation |
|---|---|
| Archon with 4 players: one army with 4 controllers, or 2 pairs on 2 slots? | 2 pairs vs. neutrals (Archon Co-Op). 2v2 Archon H2H can come later if it's fun. |
| Same starting army size in every mode? | Yes for now. Tune in Step 4 along with neutral strength. |
| Can 4 starting areas fit on the current Expedition Bridge layout? | Check the map. If not, this is where the map gets bigger. |
