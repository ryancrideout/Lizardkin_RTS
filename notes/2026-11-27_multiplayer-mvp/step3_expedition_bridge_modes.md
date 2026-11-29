# Step 3: Expedition Bridge in Head-to-Head, Co-Op and Archon (rewritten 2026-11-29)

**Branch:** `expedition_bridge_modes`, from `main` after Step 2 merges.
**Goal:** Expedition Bridge and Expedition Bridge Deathmatch can be picked in the Step 2 menu, and each mode plays to a proper end on a real map. The point is to prove the modes work, not to make the map fun.
**Not in scope:** making the map fun, 3-4 player layouts, neutral spawning over time, reinforcements, new scoring rules, single player on Expedition Bridge (all Step 4).
**Status:** plan. Code notes get written when you start this step. Step 2's 2.3 work changes `NetworkManager` first.

**What changed from the 2026-11-27 version:**
- A 2-player test layout instead of building 4 slots now.
- Deathmatch moved here from Step 4, as an inherited scene instead of a second `MapInfo` with the same `scene_path`.
- Archon's unused corner is removed.
- 3-4 player tests and single player on Expedition Bridge moved to Step 4.

---

## Where things are (checked 2026-11-29 on `revamp_multiplayer_menu`)

- `ExpeditionBridge.tscn`: root `Game` (`BaseMap`), the tilemap, one `Lizardkin` and one `LizardkinScout`, both `player_id` 0.
- `ExpeditionBridge.tres`: single player (`for_multiplayer = false`, `max_players = 1`), modes default to Head-to-Head only.
- Ownership: `BaseMap.set_unit_owner()` gives a unit an owner only if its `player_id` is in `player_map`. Any other `player_id` stays ownerless, and ownerless units are everyone's enemy (`Unit.gd:327` treats `unit_owner == null` as hostile to every team).
- Camera: `Camera.set_camera_parameters()` starts at the map midpoint unless the Player has a `starting_camera_position` (only set from save data today).
- `MatchController._winning_team()`: "last team with living, owned units wins". That's wrong for Co-Op and Archon (see 3.4).
- Every system identifies a map by its `scene_path`: the lobby (`match_settings.map_path`, `MapRegistry.get_map_by_scene_path()`), `GameManager.current_map_scene_path`, save/load, and `PauseMenu`'s restart. That's why Deathmatch gets its own scene (3.2).

---

## 3.1 The test layout

Deliberately simple. Step 4 lays the map out properly.

| Where | Units | `player_id` |
|---|---|---|
| Top-left corner | 4 Lizardkin + 4 Scouts | 0 |
| Bottom-right corner | 4 Lizardkin + 4 Scouts | 1 |
| Center | 2 Lizardkin | `NEUTRAL_PLAYER_ID` (only on Expedition Bridge, not Deathmatch) |

- **`max_players = 2`** on both maps. Two corners means two slots.
- **Neutral id.** Add a shared constant, e.g. `const NEUTRAL_PLAYER_ID := 9`, somewhere both `BaseMap` and `MatchController` can see it. Neutral units get it so they're never mistaken for an empty slot (3.3) and never get a Player. Step 4's spawned neutrals use the same id.
- **Camera start per slot.** Add a `Marker2D` in each corner named `StartSlot0` and `StartSlot1`. In `_instantiate_players()`, if the map has `StartSlot<player_id>`, set that Player's `starting_camera_position` from it. `Camera.set_camera_parameters()` already uses it. Maps without markers keep the midpoint, so the test maps don't change. Archon partners share a slot, so they share a start.
- Keep node names stable and unique (`Lizardkin`, `Lizardkin2`, ...). Multiplayer finds units by path, and the inherited scene (3.2) means names in the base scene are shared by both maps.

## 3.2 Two maps, one inherited scene

Built the StarCraft way: the base map is the plain one, and the variant adds to it.

```
maps/ExpeditionBridge/
├─ ExpeditionBridgeDeathmatch.tscn   BASE: root Game (BaseMap), tilemap, both corner armies, StartSlot markers
└─ ExpeditionBridge.tscn             INHERITS the base, adds the 2 neutral Lizardkin
```

- **Why this way around:** Godot lets an inherited scene add nodes but not delete inherited ones. Deathmatch is the subset, so it's the base.
- **How:** rename the current `ExpeditionBridge.tscn` to `ExpeditionBridgeDeathmatch.tscn` in the FileSystem dock (Godot fixes the references and the `.tres` path), edit it into the base layout, then *Scene → New Inherited Scene* from it, add the neutrals, and save that as `ExpeditionBridge.tscn`. Point `ExpeditionBridge.tres`'s `scene_path` back at the new file.
- **Each map has its own `scene_path`**, so the lobby, save/load and restart work without changes.
- **Gotcha:** renaming or moving a node in the base scene can break overrides in the inherited one. Edit unit names in the base scene only, and recheck the inherited scene after.
- Step 4's spawn director goes on `ExpeditionBridge.tscn` only, so Deathmatch doesn't need a "neutrals on/off" flag.

`MapInfo` entries:

| File | `display_name` | `scene_path` | Players | `supported_modes` |
|---|---|---|---|---|
| `ExpeditionBridge.tres` | Expedition Bridge | `.../ExpeditionBridge.tscn` | 2-2 | Head-to-Head, Co-Op, Archon |
| `ExpeditionBridgeDeathmatch.tres` (new) | Expedition Bridge Deathmatch | `.../ExpeditionBridgeDeathmatch.tscn` | 2-2 | Head-to-Head |

Both `for_multiplayer = true`. Add the new `.tres` to `MapRegistry.tscn`.

**Single player:** `MapSetup.gd:23` hides `for_multiplayer` maps, so Expedition Bridge leaves Skirmish for this step. That's expected. Single player comes back in Step 4.

## 3.3 Removing units for empty slots

Archon on this map puts both players on slot 0, so slot 1's corner army would be left ownerless, and ownerless units are enemies. **Decision: remove it.** Archon is then 2 players vs. the 2 neutrals.

- `BaseMap` export: `@export var remove_units_for_empty_slots := false`. On for both Expedition Bridge maps, off for the test maps (their ownerless army is what you fight).
- When on, after `_instantiate_players()` and before the loop that sets owners: free every `Unit` child whose `player_id` isn't in `player_map` and isn't `NEUTRAL_PLAYER_ID`. This doesn't need to know how many slots the map has, so it still works when Step 4 goes to 4 slots.
- Use `free()`, not `queue_free()`, so the rest of `_ready()` (owners, selection, the desync monitor's first snapshot) never sees them. Remove from the parent first if `free()` complains while the parent is busy.
- Every peer has the same lobby, so every peer removes the same units and the remaining node names match.
- Skip this when `GameManager.is_loaded_game` is true. A save already has only the units that exist.

| Mode | Slot 0 | Slot 1 | Center |
|---|---|---|---|
| Head-to-Head (Expedition Bridge) | player A | player B | neutrals |
| Co-Op | player A (team 0) | player B (team 0) | neutrals |
| Archon | A + B together | **removed** | neutrals |
| Head-to-Head (Deathmatch) | player A | player B | none |

## 3.4 Match rules per mode (a real bug, not polish)

Co-Op and Archon put everyone on team 0, so "last team with living owned units" sees one team alive on its first check and ends the match after a second.

`BaseMap` passes the mode to `MatchController` when it adds it (`NetworkManager.match_settings.mode`). One function with a `match` on the mode:

| Mode | Win | Lose |
|---|---|---|
| Head-to-Head | last team with living owned units | your team has no living units |
| Co-Op / Archon | no neutral units left | no owned units left |

- **Deathmatch is just Head-to-Head.** The neutrals in the center don't count toward H2H's rule, because they're unowned.
- **Co-Op/Archon "lose" means everyone loses.** Pass something like `winning_team = -2` for "the neutrals won" and have the end screen read it as Defeat for everyone. Keep `-1` as "keep playing".
- **Disconnects:** in H2H, a team counts as out when every player on it has disconnected (their units stay in place per `multiplayer_sync.md` 1.4, so "has living units" alone won't end it).
- `test_match_controller.gd` (T5) covers the default rule today. Add one test per mode.

Step 4 adds score and timer rules. If this function gets messy then, split it per mode at that point.

## 3.5 Minimal end screen

To test how a match ends, you have to see it. Smallest useful version:

- On `match_ended`, each local Player shows "Victory" or "Defeat" (`winning_team == player.team`; `-2` is Defeat for everyone).
- A "Back to menu" button: `NetworkManager.leave()` and the Multiplayer Menu in multiplayer, the title screen in single player.
- Stop input but don't pause the tree, so the other peers keep getting updates until they leave.

Final art and a stats screen are Phase 8 polish.

## 3.6 Testing

`multiplayer_sync.md` Part 4's matrix, cut to 2 players:

- [ ] Both maps show up in Create Game with the right modes (Deathmatch: Head-to-Head only).
- [ ] H2H on Expedition Bridge: corners fight, neutrals are hostile to both, last team standing wins.
- [ ] H2H on Deathmatch: no neutrals on either peer.
- [ ] Co-Op: both players on team 0, killing the neutrals wins, losing every unit is Defeat for both.
- [ ] Archon: slot 1's corner is gone on both peers, both partners command the same army, conflicting orders end the same on both peers.
- [ ] Each player's camera starts on their own corner.
- [ ] Desync monitor quiet at the start of every mode (same units removed on every peer).
- [ ] The end screen shows on both peers, and Back to menu lands on the Multiplayer Menu with the peer closed.
- [ ] Disconnect and exit-to-menu rows from the matrix.
- [ ] 100 ms / 2% loss row.
- [ ] `MultiplayerTestMap` still works (it keeps its ownerless enemy army: `remove_units_for_empty_slots` is off). GUT green.

**Moved to Step 4:** H2H at 3-4 players, Co-Op at 4, Archon as two pairs, single player on Expedition Bridge.

`multiplayer_sync.md` moves to `notes/completed/` when Step 4's 3-4 player rows pass, not at the end of this step.

## Open questions

| Question | Recommendation |
|---|---|
| Where does `NEUTRAL_PLAYER_ID` live? | Wherever `BaseMap` and `MatchController` can both reach it without a new autoload. `GameManager` is the obvious spot. Decide when writing the code notes. |
| Should 2 neutrals be strong enough to make Co-Op/Archon a real fight? | No. They only have to exist and die. Balance is Step 4. |
| Do Deathmatch and H2H on Expedition Bridge need different rules here? | No. Same H2H rule; the neutrals just don't count. Step 4 can change that. |
