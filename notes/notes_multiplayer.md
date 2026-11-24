# Multiplayer: Notes and Findings

Not a refactor doc — this is an analysis of the current multiplayer implementation with proposed solutions. The game targets LAN co-op with trusted players, which is important context: some of these issues only matter at scale or with untrusted peers, and they're noted as such.

---

## Status check against the components refactor + right-click attack (2026-10-25)

- **Damage, death and bounty are already host-authoritative.** `HealthComponent.receive_damage`, `UnitStateMachine.set_dying_state` and `GameManager.sync_score_bounty` are all `@rpc("authority", ...)`. `Unit.deal_damage()` early-returns on non-authority peers, so only the host applies damage, the same way only the host declares deaths. Issue 1's table and the Priority Summary below are updated to match. The `request_damage` validation step is still optional future work.
- **Components refactor:** `VisionComponent`/`TargetingComponent` are plain child nodes with no RPCs, so the network surface didn't change.
- **Right-click attack adds a `NodePath` to commands** (both `ATTACK` and, since PR #79, `FOLLOW`). `Command.target_path` travels inside the `issue_units_command` dict, which works because `NodePath` is a valid RPC Variant. It is resolved with `get_node_or_null()` on each peer. This relies on the same assumption as `_execute_box_selection(unit_paths)`: every peer has identical unit node names. If unit spawning ever lets names diverge (e.g. auto-generated `@Unit@123` names from runtime spawns on different peers), selection, targeted attacks and follows all break the same way. At that point, switch to a stable per-unit network ID.
- **Determinism (Issue 3) is now actually at risk:** see the new `randf()` note there.

---

## Status check against the Command Class refactor — does it still work?

Checked this specifically for functional correctness, not best practices, per request. Short answer: **the RPC/network layer itself is untouched and still works exactly as described here.** Confirmed via diff that `command_class_refactor` only touches `Command.gd`, `Player.gd`, and `UnitStateMachine.gd` — `Player.tscn`, `HealthComponent.gd`, and `MultiplayerSetup.gd` have zero changes on the branch. No `@rpc` annotation changed. Command dictionaries still serialize over RPC exactly as before (Vector2, int, and arrays-of-dicts are all RPC-safe in Godot 4 — nothing about the refactor changed what's being sent, just how it's assembled beforehand).

**Issue 2 is now resolved, not just "needs verification."** Read `Player.tscn` directly: the `MultiplayerSynchronizer`'s `SceneReplicationConfig` sub-resource (`SceneReplicationConfig_pso28`) has zero properties listed — `command_list` is not in it. So: only the authority appends to and pops from `command_list`, `"call_local"` handles the authority's own execution, and `"any_peer"` delivers to everyone else. That's already "the correct model" this doc describes. This file wasn't touched by the command refactor either, so nothing put it at risk — safe to consider this closed rather than open. Updated the checklist below.

**The bugs in `command_refactor_progress_review.md` (shift commands don't execute; left-click command completions double-fire) aren't a new multiplayer-specific risk.** They're pure local logic bugs in `UnitStateMachine.gd` and `Player.gd`, and per this doc's own "How It Currently Works" section, every peer runs that code independently and trusts identical simulation from identical inputs. Since it's the same broken code deployed to host and every client, these bugs fail the same way everywhere — they don't create divergence *between* peers, and they don't threaten the RPC transport. Multiplayer doesn't make them worse or better; the fix described in that doc is transport-agnostic.

One nuance worth knowing but not urgent: the array-sharing bug in `issue_units_command()` (units in `selected` sharing one command-queue array instead of each getting its own copy) happens *after* RPC delivery, using whatever `selected` and the deserialized command data look like on that specific peer. `call_local` shares object references locally while remote peers get independently-deserialized copies, so the exact objects differ by peer — but the bug (units on a given peer corrupting each other's queues) fires identically on all of them regardless, so simulation consistency between peers isn't at risk, just per-peer correctness (already covered in the other doc).

**One factual correction needed below, in "How the Planned Refactors Interact With Multiplayer":** that table currently claims `issue_units_command` deserializes typed dicts via `Command.from_dict()`. It doesn't — that method is never called anywhere in the current implementation. (It has since been made `static` (`Command.gd:30`), fixing the issue in `command_refactor_progress_review.md` §3.4, but it's still unused as of 2026-11-02.) `issue_units_command` reads plain `Dictionary` values via GDScript's dot-access sugar without ever reconstructing a real `Command` object. This still works fine over RPC today — plain dictionaries need no special handling — but the claim about deserialization happening is wrong. Corrected in the table.

**Issues 1, 3, 4, 5 are untouched and still fully accurate** — none of the files they reference (`HealthComponent.gd`, `MultiplayerSetup.gd`, the RPC annotations themselves) were touched by the command refactor.

---

## How It Currently Works

Player nodes use Godot's High-Level Multiplayer API over ENet (port 8910, up to 4 players). Each `Player` node has a `MultiplayerSynchronizer` with `network_id` as its authority. Input is gated by authority check at `Player.gd:78` — only the owning peer processes input for their Player node. Commands are funneled through `@rpc` calls (`issue_units_command`, `_execute_box_selection`, etc.) with `"call_local"` so the issuing peer also executes them. Unit positions and AI state run independently on each peer with no unit-level synchronization, trusting all peers to produce identical simulation state from identical inputs.

---

## Issue 1: `any_peer` on All RPCs

**Severity: Medium for LAN with trusted players. High if online play is ever added.**

Every RPC in the project originally used `"any_peer"`. The struck-out rows are now `"authority"`; the rest still use `"any_peer"`:

| RPC | Risk |
|-----|------|
| ~~`HealthComponent.receive_damage`~~ | Fixed: now `"authority"`, and `Unit.deal_damage()` only runs on the host |
| ~~`UnitStateMachine.set_dying_state`~~ | Fixed: now `"authority"` |
| `Player._deselect_all` | Any peer can deselect another player's selection |
| `Player._execute_box_selection` | Any peer can trigger selection logic on any player's node |
| `Player.issue_units_command` | Any peer can issue commands to any player's units |
| `MultiplayerSetup.start_game` | Any client can start the game for everyone |
| `MultiplayerSetup.send_player_information` | Any peer can register or overwrite player info on the host (no `call_local`; clients send it with `rpc_id(1, ...)`) |

~~`receive_damage` is the most structurally wrong.~~ **Done:** damage now flows host-only (`deal_damage()` returns early off-host, `receive_damage` is `"authority"`). The original reasoning is kept below for context. Still not done: the host doesn't *validate* the hit (attacker alive, target in range). That only matters with untrusted peers.

For `issue_units_command` (`Player.gd:384-408`), the method only loops over that Player node's own `selected` list, so in practice a peer can only command units it selected (and selection is gated by `valid_commanders`). But nothing enforces this at the RPC level, and the method itself does no ownership check.

**Proposed fix:**

The most targeted fix is to change `receive_damage` to `"authority"` so only the host can apply damage. The flow becomes:

1. The attacking peer detects a hit (attack animation reaches the damage frame, or `_on_AnimationPlayer_animation_finished` fires)
2. Instead of calling `receive_damage.rpc()` directly, the attacking peer calls a `request_damage.rpc_id(1, ...)` to the host only
3. The host validates the request (is the attacker still alive, is the target in range?) and calls `receive_damage.rpc(...)` as the authority

For a trusted LAN game, step 3 validation is optional — you can start by just routing damage through the host without the validation pass. That alone removes the most dangerous `any_peer` surface.

`start_game` should also be changed to `"authority"` so only the host can start the session. This is a one-word change.

`_deselect_all` and `_execute_box_selection` are lower priority — they're Player-scoped (authority-checked by `MultiplayerSynchronizer`) and the only peer who calls them is the owning player. The `any_peer` here is technically wrong but in practice harmless for trusted peers.

**Interaction with Command class refactor:** After `refactor_command_class.md` is done, `issue_units_command` receives typed `Command` dicts and no longer does `type_string(typeof(...))` detection. The `any_peer` problem remains, but the method is cleaner. The `_deselect_all` simplification (unconditional deselect, gating at call site) also makes the `any_peer` surface on that method smaller.

**Interaction with Unit identity refactor:** After `refactor_unit_identity.md` is done, `_execute_box_selection` checks `unit.player_id == player_id` instead of `valid_commanders.has(player_id)`. The authorization logic is cleaner but still lives inside the `any_peer` method.

---

## Issue 2: The `command_list` Sync Mechanism Is Ambiguous

**Severity: ~~Possible silent duplicate command execution in multiplayer. Needs verification.~~ Resolved: `command_list` is not in the replication config (see the status check above).**

`Player.gd:31` declares `@export var command_list: Array = []` with a comment "Multiplayer variables." The `MultiplayerSynchronizer` is a child of `Player`. In `_physics_process`, ALL peers pop from `command_list` and call `issue_units_command.rpc(...)`.

The question is: **is `command_list` in the MultiplayerSynchronizer's replication list?**

- **If yes:** When the authority appends a command, it replicates to all peers. All peers then pop from it and call `issue_units_command.rpc()`. With `"any_peer"` and `"call_local"`, every peer fires the RPC, and the command lands on all peers from all senders. For 2 players this is 4 executions of a command that should execute once. This would be a significant bug.

- **If no:** Only the authority appends to `command_list`. Only the authority pops and fires the RPC. `"call_local"` ensures the authority also applies the command locally. This is the correct model.

**Proposed fix:**

Open the `Player.tscn` scene in the Godot editor, select the `MultiplayerSynchronizer` node, and check the replication list in the inspector. If `command_list` is in that list, remove it.

The correct architecture for this system is:
- Authority receives input → appends to local `command_list`
- Authority's `_physics_process` pops and calls `issue_units_command.rpc(...)`
- `"call_local"` applies the command on the authority
- `"any_peer"` + `"reliable"` delivers it to all other peers
- Other peers execute the command locally

`command_list` should not be synchronized — it is an input buffer local to the authority, not shared state. After the `Command` class refactor, the entries in `command_list` become dictionaries (via `Command.to_dict()`), which changes what gets synchronized if the list is still in the replication config. Check and remove it regardless.

---

## Issue 3: Unit State Is Not Synchronized — Determinism Required

**Severity: Low for current scope. Worth understanding as the game grows.**

`Unit.gd:5` has a comment acknowledging that units have no `MultiplayerSynchronizer`. Unit positions, health, and AI state are not replicated — they are computed independently on each peer. The system relies on all simulations being identical: same commands → same inputs → same state.

This works as long as GDScript physics and navigation are deterministic across machines. For simple movement and melee combat, they largely are. The fragility grows as the game becomes more complex:

- AoE damage hitting different sets of units depending on physics query timing
- NavigationAgent2D path recalculation if it differs across peers
- Multi-hit attacks where hit timing affects whether a target is still alive for the second hit
- Future abilities with random/chance elements (if any)

**Proposed fix:**

For the current scope, no action is needed. Accept the determinism assumption — it is appropriate for a LAN game of this complexity.

The longer-term option (Phase 6 or later) is to add a `MultiplayerSynchronizer` to `Unit` that replicates `position` and `health_component.value` at some tick rate. This provides a correction layer if simulations drift. The tradeoff is bandwidth and the complexity of reconciling local prediction with authoritative corrections.

One concrete step worth taking now: avoid introducing any randomness into unit behavior (random attack timing, random ability effects) without passing the random seed over the network. If you ever add `randf()` to combat logic, that's the moment determinism breaks.

**2026-10-25: this has now happened, twice.**
- `VisionComponent.initialize()` staggers scans with `_scan_cooldown = randf() * SCAN_INTERVAL`. Each peer refreshes `vision.possible_targets` on different ticks, so `TargetingComponent.best_enemy_target()`/`closest_enemy_within_range()` can pick different targets on different peers.
- `Unit._less_crowded_side()` breaks ties with `randf()`, so melee sidestep direction can differ between peers.

Damage is host-only now, so health stays correct. But positions, who-is-attacking-whom, and therefore *when* the host's `deal_damage()` fires can still drift, and clients will show different fights from the host's real one. Cheapest fix: replace both with something deterministic per unit. For example, derive the stagger from a value that's identical on every peer, like a hash of the unit's node name, and break the sidestep tie with a fixed side (or the parity of that same hash). Direct `ATTACK` and `FOLLOW` orders don't add new drift, since the target is fixed by the command, but auto-acquire is exactly what these two calls affect.

**2026-11-23: two more sources, and fixes for all four.** Every unit's `AnimationPlayer` (which drives attack timing through a method track) and its `StopTimer`/`MovementCommandTimer` run on the default **Idle** (render-frame) callback. Impact in multiplayer is small: damage is applied only on the host, and the host replicates unit positions, so health and positions stay correct. What differs between peers at different frame rates is client-side presentation (when a swing animation plays) and brief client-side state decisions before the next position update. Fixes for both `randf()` calls, plus switching those nodes to **Physics**, are in `notes/2026-11-23_more-save-load-tests/more_save_load_tests.md` Part 5.2 (A to D). They matter more there (Level 3 tests) than here.

---

## Issue 4: No Disconnect Handling

**Severity: Low for campaign/co-op. Notable for competitive multiplayer.**

`MultiplayerSetup.gd:19-20` handles `peer_disconnected` by printing to console and doing nothing else. A mid-game disconnect leaves the disconnected player's units frozen in their current state, their selection intact on the remaining peer's screen, and their Player node alive in the scene tree.

**Proposed fix:**

For the current campaign-focused scope, the minimum viable fix is:

1. In `peer_disconnected(id)`, look up which Player node has `network_id == id`
2. Transfer ownership of that player's units to a neutral state (stop all commands, transition to idle)
3. Show a notification on the remaining players' screens
4. Optionally: pause the game and prompt whether to continue or return to the lobby

This belongs in the Phase 6 lobby work, not before. The `peer_disconnected` callback is already wired up — it just needs a body. The implementation will be simpler after the unit identity refactor, since finding a player's units will be `unit.player_id == disconnected_player_id` rather than `unit.unit_owner == disconnected_player_node`.

---

## Issue 5: Lobby Is Placeholder

**Severity: Cosmetic for now. Needs real work before Phase 10.**

The host is permanently named `"HostMasterDarius"` (`MultiplayerSetup.gd:80`), and clients send the placeholder name `"Name_Name"` (`MultiplayerSetup.gd:26`). The default IP is `127.0.0.1` (the `@export` default). There is a color dropdown now (`ColorPickerDropdown`, `MultiplayerSetup.gd:5`), but there is no UI for entering a server IP or seeing who is in the lobby before the game starts. `start_game` always loads `MultiplayerTestMap`.

**Proposed fix:**

Phase 10 already has "proper multiplayer lobby with player color selection" on the roadmap. Before Phase 6 ships, the minimum courtesy fixes are:

1. Remove "HostMasterDarius" — use a configurable player name, even if it's just hardcoded in a config variable for now
2. Add an IP address text field to the join screen so testers don't have to edit the exported scene property
3. Add a "waiting for players" screen that shows who has connected before the host presses Start

The full lobby (color picker, team assignment, map selection) is Phase 10 scope.

---

## How the Planned Refactors Interact With Multiplayer

| Refactor | Impact on multiplayer |
|----------|----------------------|
| `refactor_command_class.md` | `Command.to_dict()` handles RPC serialization — custom objects can't go over RPC, dicts can, and that part works today. **Correction:** the reverse direction doesn't actually happen yet — `issue_units_command` receives plain dicts and reads them via dot-access sugar; `Command.from_dict()` is never called (it's `static` now, so it would work if it were — the §3.4 issue in `command_refactor_progress_review.md` is fixed). Functionally harmless over RPC today, but "will receive typed dicts and deserialize them" overstates what's implemented. No multiplayer-specific work needed regardless — this is the same gap in single-player. |
| `refactor_unit_state_machine.md` | State enum change is transparent over the wire — states are still ints. `set_dying_state` still exists as an RPC and still works. The `elif` fix and null guards don't affect RPC behavior. |
| `refactor_animation_controller.md` | Purely cosmetic. No interaction with multiplayer. |
| `refactor_unit_identity.md` | `valid_commanders` → `player_id` simplifies the selection authorization check. `unit_owner` resolution at load time is already the right pattern for both save/load and multiplayer reconnect scenarios. |

---

## Priority Summary

| Issue | When to fix |
|-------|-------------|
| ~~`receive_damage` → `"authority"`~~ | Done: host-only damage via `deal_damage()` + `"authority"` RPC |
| Remove `randf()` from `VisionComponent` scan stagger and `Unit._less_crowded_side()` | Before multiplayer testing of large fights (see Issue 3) |
| `start_game` → `"authority"` | Before Phase 6 (one word) |
| ~~Check `command_list` sync config~~ | Done — confirmed via `Player.tscn` that it's not in the replication list |
| Disconnect handling | Phase 6 (alongside lobby work) |
| Lobby UI | Phase 10 |
| Unit MultiplayerSynchronizer | Only if simulation drift becomes a real problem |
