# Bug: Movement Commands Issued by a Non-Host Peer Don't Move Units on the Host's Screen

**Status:** Investigation notes only — the call chain is fully traced and one hardcoded line stands out as the clear suspect, but the exact mechanism isn't confirmed live yet. **Start with the diagnostic prints in "What to Run First" below before changing any code** — they'll tell you which of the three ranked hypotheses is actually correct in about five minutes, instead of guessing.
**Phase:** Explicitly scoped by the developer as its own follow-up PR, separate from the `2026-07-03_resolution/` camera/resolution work it was discovered during.
**Relates to:** `src/units/Unit.gd`, `src/units/UnitStateMachine.gd`, `src/player/Player.gd`, `src/units/Unit.tscn`. Directly follows up on a never-actually-fixed finding from 2026-07-05 (see `known_bugs_and_debt` memory) about `Unit`'s `MultiplayerSynchronizer` defaulting to host authority.

---

## The observed symptom

2-client LAN test, 2026-07-17. The **joiner** (not host) selected their own units and issued an attack-move command toward the host's units.

- **On the joiner's own screen:** worked correctly — units moved, engaged, dealt/took damage as expected.
- **On the host's screen:** the same units' health dropped and they died on schedule, but **they never visibly moved at all.**

Movement commands issued by the host have always worked correctly in every prior test — this is specific to a non-host peer being the one to issue the command.

**Why the damage still showed up on the host despite no movement:** `HealthComponent.receive_damage` is `@rpc("any_peer", ...)` (a known, separate item — see `general_feedback.md` from the original camera/resolution batch), so damage dealt for real on the joiner's own correctly-moving simulation gets broadcast to the host regardless of authority. That's a red herring, not evidence the host's own local combat simulation ran — the host was just displaying combat that genuinely happened on the joiner's side.

---

## Confirmed facts, traced end to end from the code

**1. `issue_units_command` is correctly configured for a non-host caller.**
`Player.gd:307`: `@rpc("any_peer", "call_local", "reliable") func issue_units_command(...)`. `any_peer` means any client — not just the host — is allowed to invoke this and have it execute everywhere; `call_local` means the calling peer also runs it locally. This is not obviously wrong.

**2. The call chain, if everything works as intended:**
`Player.gd:71` (`_process`-ish loop) → `issue_units_command.rpc(...)` → (`Player.gd:307-331`) iterates `for unit in selected:` → calls `unit.state_machine.process_command(command_copy, is_shift_command)` (`Player.gd:323`/`330`) → `UnitStateMachine.gd:37` `process_command()` → `_execute_command()` (`UnitStateMachine.gd:48`) → `parent.set_movement_target(...)` (`Unit.gd:165`) sets `navigation_agent.target_position` and `movement_target`, then `_set_state(State.MOVING)` → every subsequent physics tick, `UnitStateMachine._physics_process()` (`UnitStateMachine.gd:32`, **no authority gate anywhere in this function or file** — confirmed by reading the whole file) calls `_state_logic()` → `State.MOVING` branch (`UnitStateMachine.gd:87`) → `parent.move_along_path()` (`Unit.gd:134`) → `move_and_slide()`.

**Nothing in this whole chain checks `is_multiplayer_authority()` or gates on authority in any way** — confirmed by reading `UnitStateMachine.gd` in full; the only `is_multiplayer_authority()` check anywhere in `Unit.gd` is in `is_alive()` (`Unit.gd:241`, death declaration only, from the 2026-07-05 fix). So there's no code-level rule that should prevent the host from running this chain locally for a unit it doesn't "own."

**3. Selection is populated the same way, via the same pattern.**
`_execute_box_selection` (`Player.gd:181-189`) is *also* `@rpc("any_peer", "call_local", "reliable")`, populating `selected`/`weakref_selected` and setting `unit.active_commander = self` for each selected unit. `set_movement_target()` (`Unit.gd:165`) reads `active_commander.get_movement_group()` — if selection sync didn't reach the host correctly, `active_commander` or `selected` could be wrong/empty on the host's side specifically for a non-host-initiated selection, which would silently produce zero movement with no error.

**4. The one clearly-wrong-looking line: `Unit.gd:49`.**
```gdscript
func _ready() -> void:
	$MultiplayerSynchronizer.set_multiplayer_authority(1)
```
Every unit, on every peer, unconditionally sets its own `MultiplayerSynchronizer` authority to peer `1` — which is always the host in Godot's networking model. This is **not** based on `unit_owner`/`player_id` at all — every unit, host's and joiner's alike, is host-authoritative. Compare this to `Player.gd:40`: `$MultiplayerSynchronizer.set_multiplayer_authority(network_id)` — the `Player` node correctly sets authority to the actual owning peer's ID. `Unit.gd` never does the equivalent.

**5. What that authority setting actually controls (confirmed via `Unit.tscn:18-21`):**
```
properties/0/path = NodePath(".:position")
properties/0/spawn = true
properties/0/replication_mode = 2   # ON_CHANGE
```
The *only* replicated property is `position`, in `ON_CHANGE` mode, sent by whoever holds authority (always the host, per point 4). This means: only the host's own local position changes for any unit are ever broadcast to other peers. It does **not**, by itself, prevent the host from running its own local simulation for a unit that isn't "the host's" — Godot doesn't gate arbitrary script execution on `MultiplayerSynchronizer` authority, only what that specific node auto-replicates. This is why it's a *suspect*, not a *confirmed mechanism* — it's the most obviously wrong-looking line in the whole path, and it's exactly the kind of thing that tends to have second-order effects (see hypothesis 1 below), but reading the code alone doesn't prove it's *the* cause.

---

## Ranked hypotheses

**1. (Leading suspect) The hardcoded `Unit.gd:49` authority, in some second-order way not fully traceable from static reading alone, is what's actually breaking this.** It's the only place in the whole chain that treats every unit identically regardless of owner, it's a known pre-existing gap (never fixed, only noted, back on 2026-07-05), and it's the natural place to look first. Recommended experiment: change it to derive authority from the unit's actual owner instead of hardcoding `1` — something like setting authority based on `unit_owner`'s corresponding peer/network ID once `unit_owner` is assigned (see `set_unit_owner()`, `Unit.gd:103`) — and see if that changes the observed symptom. This is worth trying even without 100%-confirmed mechanism, since it's the most likely candidate and the fix is small and self-contained.

**2. Selection didn't actually sync to the host for a non-host-initiated selection.** If `_execute_box_selection`'s RPC doesn't reach/execute correctly on the host when the *joiner* is the caller (as opposed to selection working fine when the host box-selects), `selected` would be empty on the host's local copy of the joiner's `Player` node, and `issue_units_command`'s loop would silently do nothing — zero iterations, no error, exactly matching "nothing happened, no crash." This would point at something in RPC delivery/relay specific to non-host callers, not at `Unit.gd` at all.

**3. The RPC never reaches the host at all for non-host-issued calls, for some networking/topology reason specific to this project's ENet setup.** Less likely given `any_peer` + Godot's default `server_relay = true` behavior should route a client's RPC through the host automatically, but worth ruling out directly rather than assuming.

---

## What to Run First (before writing any fix)

Add one temporary print at the very top of `issue_units_command` in `Player.gd`:

```gdscript
@rpc("any_peer", "call_local", "reliable")
func issue_units_command(issued_command, position_modifier, is_shift_command: bool = false):
	print("issue_units_command on peer ", multiplayer.get_unique_id(), " for player_id=", player_id, " selected.size()=", selected.size())
	...
```

Repeat the same joiner-issues-a-command test, and check the **host's** console output:

- **Nothing printed at all on the host** → hypothesis 3 (RPC never arrived) — the problem is in networking/RPC delivery, not in `Unit.gd`/`UnitStateMachine.gd` at all. Look at how the multiplayer peer is set up (`MultiplayerSetup.gd`, the ENet config) rather than unit code.
- **Printed, but `selected.size()=0`** → hypothesis 2 (selection didn't sync) — look at `_execute_box_selection` and whether it's actually being invoked/populating `selected` correctly on the host for a non-host caller.
- **Printed, with the correct non-zero `selected.size()`** → hypothesis 1 is confirmed as the right area to keep digging in — the RPC and selection are fine, so the break is specifically between "command handed to `unit.state_machine.process_command()`" and "unit visibly moves," which points squarely at `Unit.gd:49`'s hardcoded authority or something else specific to how the host treats a unit it doesn't consider "its own."

This one diagnostic turns three guesses into one confirmed answer before any code gets changed.

---

## Housekeeping while you're in these files

Unrelated to this bug, but worth doing in the same sitting since you'll already be looking at `Player.gd`: the temporary diagnostic `print()` from tonight's camera-panning bug hunt is still sitting in `Player.gd:39`'s `_ready()` (the `win.size=...` line) and in `Camera.gd`'s `_fix_out_of_bounds_camera()` (the `X range:`/`Y range:` prints, plus some commented-out dead code from an earlier attempt at that fix). None of that is related to the movement-authority bug — just flagging it since you'll be in the neighborhood.

---

## Implementation Steps

1. Add the diagnostic print above to `issue_units_command`, re-run the joiner-issues-a-command test, read the host's console output.
2. Based on which of the three outcomes above you see, focus the actual fix in the right place (`Unit.gd`'s authority assignment, `_execute_box_selection`, or the ENet/multiplayer setup) rather than guessing.
3. If hypothesis 1 is confirmed: change `Unit.gd:49` to derive authority from the unit's actual owning peer rather than hardcoding `1`, once `unit_owner`/`player_id` is known. Re-test the same scenario (joiner issues a command) to confirm units now move on both screens.
4. Re-test the *reverse* direction too (host issues a command affecting the joiner's units) to make sure whatever fix you land on doesn't regress the case that's always worked.
5. Pull tonight's leftover diagnostic `print()`s from `Player.gd`/`Camera.gd` while you're in there (see Housekeeping above) — separate from this bug, just convenient to do together.

## Definition of Done

- [ ] Diagnostic print run once, root cause narrowed to one of the three hypotheses
- [ ] Fix applied in the correct location based on that result
- [ ] Manually verified: joiner-issued movement command moves the correct units on *both* the joiner's and the host's screens
- [ ] Manually verified: host-issued movement command still works correctly (no regression)
- [ ] Leftover diagnostic `print()`s from the 2026-07-17 camera-panning fix removed from `Player.gd`/`Camera.gd`
