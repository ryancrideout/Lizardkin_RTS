# Bug: Movement Commands Issued by a Non-Host Peer Don't Move Units on the Host's Screen

**Status:** Diagnostic run 2026-07-18 — hypotheses 2 and 3 ruled out, hypothesis 1 walked back (see "2026-07-18 Update" below). The severe "units don't move at all" symptom from 2026-07-17 did not reliably reproduce the next day; what did show up was much milder (small position drift after combat). **Do not change `Unit.gd:49`'s hardcoded authority based on this doc's original reasoning** — that line turned out to likely be load-bearing for the 2026-07-05 death-authority fix, not an isolated bug. See the update section for the actual recommended next step.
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

## 2026-07-18 Update: diagnostic run, hypotheses re-ranked

Ran the diagnostic the next day. Every captured log line, across three separate test sessions, showed **both peers printing with matching, non-zero `selected.size()`** (e.g. `selected.size()=24` on peer `1` and the joiner's peer ID alike). This is conclusive:

- **Hypothesis 3 (RPC never arrives) is ruled out** — it arrives every time.
- **Hypothesis 2 (selection doesn't sync) is ruled out** — `selected` matches between peers every time.

That leaves hypothesis 1 as the only one of the original three still standing — but it needs walking back, not confirming as-is.

**Correction to hypothesis 1: don't change `Unit.gd:49` based on this reasoning.** Re-reading `known_bugs_and_debt` memory more carefully: the hardcoded `set_multiplayer_authority(1)` is almost certainly *load-bearing* for the 2026-07-05 fix, not an accidental leftover. `Unit.gd:241`'s `is_alive()` deliberately gates death declaration on `is_multiplayer_authority()` so that *only the host* ever declares any unit dead — the entire point of that earlier fix was making death authoritative-and-singular instead of "every peer decides independently." That only works if every unit's authority is hardcoded to the host. Changing it to owner-based authority (the original recommendation here) would directly undo that guarantee — units would become authoritative for their *own* death declarations instead, which might be fine in principle but is a real, deliberate re-architecture of a system that was carefully fixed and tested, not a drop-in one-line change. Don't make this change without also deliberately re-running the 2026-07-05 fix's own test plan (combo counting, the selection-pruning crash, stale-node errors) afterward.

**Complication: the severe symptom didn't reliably reproduce.** Retesting the same scenario multiple times on 2026-07-18 (including with camera/resolution changes layered on top) mostly worked correctly. Once, there was a small position discrepancy after units battled — not a full "didn't move at all" failure, something milder.

**New leading explanation for the original 2026-07-17 incident: a delayed (not dropped) network packet.** `issue_units_command` uses Godot's `"reliable"` RPC channel, which auto-retransmits until acknowledged — a true silent drop is unlikely. A **delayed** delivery (lost once, retransmitted, arrives late) is much more plausible, and fits the evidence better than a deterministic code bug: a real logic/authority bug should reproduce consistently, and this didn't. No diagnostic was running at the exact moment of the original 2026-07-17 incident, so there's no log to check retroactively either way.

**The milder, reproducible symptom (small post-combat position drift) is likely just inherent to this architecture, not a bug**: every peer independently simulates movement/pathfinding/avoidance, so two different machines will drift from each other by small amounts due to timing and floating-point differences. Not worth chasing unless it turns out to grow unbounded over a long fight rather than staying small.

### Revised next steps, if the severe symptom happens again

Don't jump to changing `Unit.gd:49`. Instead:

1. Add `Time.get_ticks_msec()` to the existing diagnostic print. If a future occurrence shows the host's `issue_units_command` print landing seconds later than the joiner's own execution of it, that confirms delayed delivery, not a logic bug — nothing to fix in `Unit.gd`/`UnitStateMachine.gd` at all.
2. If timestamps look normal (no meaningful delay) but movement still doesn't happen, add logging one level deeper — inside `set_movement_target()` and the `State.MOVING` branch of `_state_logic()` — printing `state`, `movement_target`, and `navigation_agent.target_position` on both peers right after a command lands. That shows directly whether the host's local state machine ever entered `MOVING`, rather than inferring it from `selected.size()` one step upstream.
3. Only consider touching the per-unit authority model if step 2 specifically implicates it — and if so, treat it as its own careful change, re-running the 2026-07-05 fix's test plan afterward, not a quick tweak.

---

## Implementation Steps

1. ✅ Add the diagnostic print above to `issue_units_command`, re-run the joiner-issues-a-command test, read the host's console output — done 2026-07-18, hypotheses 2 and 3 ruled out.
2. ⏳ **Don't act on hypothesis 1 as originally written.** The severe symptom didn't reliably reproduce, and the hardcoded authority line is likely load-bearing for the 2026-07-05 death fix (see "2026-07-18 Update" above) — changing it isn't a safe drop-in fix.
3. If the severe "doesn't move at all" symptom happens again: add `Time.get_ticks_msec()` to the existing print to check for delayed (vs. dropped) delivery, and/or add deeper logging inside `set_movement_target()`/`_state_logic()`'s `MOVING` branch per the revised next-steps above — don't jump straight to an authority-model change.
4. If only the milder post-combat position drift persists (not full non-movement), treat it as expected architecture noise unless it grows unbounded over a longer fight — not urgent.
5. Pull the leftover diagnostic `print()`s from `Player.gd`/`Camera.gd` (see Housekeeping above) — separate from this bug, just convenient to do together.

## Definition of Done

- [x] Diagnostic print run, RPC delivery and selection sync confirmed working (2026-07-18)
- [ ] Severe non-movement symptom either reproduced-and-diagnosed (via timestamp/deeper logging per the revised steps) or accepted as a one-off delayed-packet event
- [ ] If an authority-model change is ever made, the 2026-07-05 fix's own test plan (combo counting, selection-pruning crash, stale-node errors) is re-run to confirm no regression
- [ ] Manually verified: host-issued movement command still works correctly (already true in every test so far — just don't lose this)
- [ ] Leftover diagnostic `print()`s from the 2026-07-17 camera-panning fix removed from `Player.gd`/`Camera.gd`
