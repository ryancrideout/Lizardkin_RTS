# Multiplayer: Notes on Resolution + Camera Changes

Not a refactor doc — this is a focused safety analysis for the camera cleanup (`refactor_camera.md`) and the new resolution/display settings feature (`resolution_and_display_settings.md`), specifically scoped to "will this break multiplayer." It complements the existing `notes_multiplayer.md` from `May_8th_2026`, which covers the broader RPC/authority picture; this one only covers what's new here.

---

## The short answer

**Both changes are safe for multiplayer, with one pre-existing bug to fix first that isn't caused by either change but blocks verifying that they work correctly.**

---

## Why window resolution is inherently client-local

Nothing about a player's window size, fullscreen state, or monitor needs to be known by any other peer, or sent over the network at all. This isn't a design choice being proposed here — it's already true of how rendering and input work in Godot, and it's reinforced by how this codebase already resolves input before networking it:

Every place `Player.gd` turns a mouse click into a command (`_start_box_selection`, `_finalize_box_selection`, `_read_and_queue_command`, `_read_shift_command`) does this conversion **locally, before any RPC call**:

```
var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.position)
```

By the time `issue_units_command.rpc(...)` or `_execute_box_selection.rpc(...)` fires, the payload is already a resolved world-space `Vector2`. The receiving peers never see the sender's screen coordinates, camera zoom, or window size — they just receive "move to world position (X, Y)," which means exactly the same thing regardless of what resolution the sender or receiver happens to be running at. This is the right architecture for exactly this reason, and it's why neither the camera refactor nor the resolution feature needs to touch any `@rpc` method, `MultiplayerSynchronizer`, or `SceneReplicationConfig`.

**Practical implication:** two players in the same game can run completely different window resolutions, one fullscreen and one windowed, one zoomed all the way in and one zoomed all the way out, and the shared simulation (unit positions, commands, combat) is unaffected. What differs between them is purely what they *see* and how precisely their mouse maps to world coordinates on their own screen — neither of which is transmitted.

## The fairness question, and why option 1 avoids it

`resolution_and_display_settings.md` recommends keeping the internal game resolution fixed at 480×270 and only letting players change how large a window that gets scaled into (rather than letting the design resolution itself change, which would let higher-resolution players see more of the map at once). This matters for multiplayer specifically because "how much of the map can I see without scrolling" is a real competitive variable in RTS games — it's the reason StarCraft II deliberately locks camera field-of-view regardless of a player's monitor. If you ever reconsider that recommendation, revisit this section — it stops being a purely technical decision at that point.

Zoom is a related but pre-existing and separate consideration: players already have independent client-side zoom control today, unrelated to resolution, and that's an existing feature already accepted as this game's design (unlike screen resolution, zoom is an active input a player must move the mouse wheel to change, and it trades off visible area against unit/detail visibility — a real tactical choice rather than a passive hardware advantage). Nothing in this round of work changes that trade-off; it's called out here only so it's clear the fairness discussion above is about resolution specifically, not about zoom, which was already a settled design decision before this doc.

## The one real bug: camera "current" ownership

This is fully written up in `refactor_camera.md`, repeated here because it's specifically the multiplayer risk in this batch of work: every `Player` node instantiated on a given machine — including the ones representing *other* connected players — has its own `Camera2D` child (`Player.tscn`). No code anywhere explicitly designates which one should be the "current" camera driving that machine's own view. Godot's implicit fallback behavior for un-designated cameras determines what actually happens today, and that behavior most likely resolves to "whichever `Player` node was instantiated first" (typically the host, index 0) — meaning a joining client's screen could be following the host's camera state rather than their own.

**Why this matters for this batch of work specifically:** both the camera audit and the resolution feature need to be verified in an actual multi-client session to confirm they work correctly per-player. If the wrong camera is "current" on a joining client, every subsequent multiplayer test — zoom, pan, and especially "does each player's resolution setting behave independently" — becomes impossible to interpret correctly, because you won't be able to tell whether an observed problem is caused by the thing you're testing or by this pre-existing gap.

**Fix:** `refactor_camera.md` recommends adding an explicit `camera.make_current()` call in `Player._ready()`, gated on `$MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id()` — the exact same authority check already used one function away for `score_hud.set_should_be_visible()`. Do this fix, and confirm it with the manual 2-client test in that doc, **before** running the multiplayer verification steps in `resolution_and_display_settings.md`.

**Update 2026-07-16:** the code fix is confirmed in place — `Player.gd:42` calls `camera.make_current()` under exactly that authority gate. What's still outstanding is the verification half: the manual 2-client LAN test itself isn't something a code read can confirm one way or the other. Treat this row's "Yes" answer below as "the guard is in code," not "verified live," until that test has actually been run.

---

## Test plan for this batch of work

Run in this order:

1. **Camera ownership fix verification** (from `refactor_camera.md`): 2+ client LAN session, confirm each client's scroll/zoom/pan input affects only that client's own view.
2. **Resolution independence:** same session, set each client to a *different* resolution (one at 1280×720 windowed, one fullscreen at their native resolution). Confirm both can independently issue move/attack-move/patrol/hold/stop commands and box-select units, and that click accuracy (units respond to where you actually clicked) holds up on both, regardless of resolution.
3. **Options-menu round trip during an active session:** with a game in progress, open the pause menu → options → change resolution → close options → resume, on one client while the other keeps playing. Confirm the changing client's game state isn't disrupted (this exercises `PauseMenu._on_options_pressed()`'s existing camera zoom/position reset side effect alongside the new resolution controls) and that it has zero visible effect on the other client.
4. **Disconnect/reconnect is out of scope here** — the existing known gap where returning to the main menu from a multiplayer game doesn't cleanly disconnect the ENet peer (noted in prior sessions) is unrelated to this feature and shouldn't be conflated with anything above; don't let a disconnect-related glitch during testing get misattributed to the resolution/camera work.

---

## Summary table

| Concern | Verdict | Why |
|---|---|---|
| Window resolution needs network sync | No | Never transmitted; purely local rendering/input concern |
| Camera zoom/pan needs network sync | No | Already true today; commands resolve to world-space before RPC |
| Changing OS window size affects `Camera.gd` math | No | `window/stretch/mode="viewport"` keeps `get_viewport().size` fixed regardless of window size |
| Different players at different resolutions is fair | Yes, under option 1 (fixed design resolution) | Everyone sees the same amount of world; only pixel density differs |
| Different players at different resolutions is fair | Not necessarily, under option 2 (variable design resolution) | Larger windows would show more map — a real competitive variable, flagged and not recommended |
| Any `@rpc` method needs changes for this work | No | Confirmed no touch points in `Player.gd`, `MultiplayerSynchronizer`, or `SceneReplicationConfig` |
| Camera "current" ownership is already correct today | Fixed in code (2026-07-16), live-verification still open | `Player.gd:42` now calls `camera.make_current()` under the multiplayer-authority gate. The 2-client LAN test confirming it actually works hasn't been run yet as far as a code review can tell — do that before trusting any other multiplayer camera behavior. |
