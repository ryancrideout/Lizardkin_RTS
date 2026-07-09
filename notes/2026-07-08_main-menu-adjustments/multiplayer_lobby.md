# Feature: Multiplayer Lobby — Color Selection Only

**Status:** Not started — design/implementation guide. Deliberately narrow scope by developer request (2026-07-08).
**Phase:** Phase 5 (color piece only). The rest of "proper multiplayer lobby" work stays Phase 10 per the existing roadmap — this doc does not pull it forward.
**Relates to:** `player_color_system.md` (this doc consumes its `ColorPickerDropdown` control and RPC design — the actual color mechanics live there, not duplicated here), `notes/notes_multiplayer.md` (Issue 5, "Lobby Is Placeholder" — this doc knowingly leaves everything else in that issue unresolved)

---

## The Core Decision, Up Front

Per explicit developer direction: **this pass only wires color selection into the existing `MultiplayerSetup` screen.** `notes_multiplayer.md`'s "Issue 5" also flags host-name customization, an IP address text field, and a waiting-for-players screen as "minimum courtesy fixes" — none of those are being built here. The developer has said they'll do "a more meaningful overhaul" of the multiplayer UI later; until then, `MultiplayerSetup.tscn` stays placeholder-grade in every respect except color. Don't scope-creep into the rest of Issue 5 just because you're already in the file.

---

## Background

### Current screen layout

```
Control
└─ MainMarginContainer
   └─ MainVBoxContainer
      ├─ Host_Game (Button)
      ├─ Join_Game (Button)
      └─ Start_Game (Button)
└─ BackMarginContainer
   └─ VBoxContainer
      └─ Back_Button (Button)
```
(`kobolds_rts/ui/MultiplayerSetup.tscn:14-49`)

Four buttons, no other controls. No host name field, no IP field, no player list, no lobby/waiting state — confirmed accurate to `notes_multiplayer.md`'s Issue 5 description ("no UI for entering a server IP, choosing player colors, or seeing who is in the lobby before the game starts").

### The color mechanics are already fully designed — this doc just places them

`player_color_system.md` already specifies everything needed to make color selection actually work over the network: the `ColorPickerDropdown` control, the extended `send_player_information(player_name, id, color)` RPC signature, and both updated call sites (`_on_host_game_pressed()`, `connected_to_server()`). That doc's step 5 says to "add a `ColorPickerDropdown` instance to the screen" without specifying exactly where — that's the one thing this doc adds: the concrete scene placement.

### There's no waiting-for-players state, so both peers pick color on the same screen, before connecting

Because there's no lobby/waiting screen (deferred, see below), a color has to be chosen *before* pressing Host Game or Join Game, not after — there's no later moment to prompt for it. Both the host and the joining player see the same initial screen and independently pick their own color locally, then press their respective button. This matches `player_color_system.md`'s design decision 7 (pick a color before hosting/joining, sent once at connection time) exactly — no new design needed here, just confirming why the dropdown has to sit above the connection buttons rather than after them.

---

## What to Build

### 1. Scene layout change

Add two new nodes as the **first two children** of `MainMarginContainer/MainVBoxContainer`, before `Host_Game`:

```
MainVBoxContainer
├─ ColorLabel        (Label, text = "Your Color:")
├─ ColorPickerDropdown   (instance of the component from player_color_system.md)
├─ Host_Game
├─ Join_Game
└─ Start_Game
```

Putting it first, above both connection buttons, is deliberate — it has to be visible and already have a valid default selection (per `ColorPickerDropdown._ready()`'s `select(0)`) before either Host or Join is ever pressed.

### 2. Script changes

Implement `player_color_system.md`'s step 5 in full, in `MultiplayerSetup.gd`:
- Extend `send_player_information`'s signature to `(player_name: String, id: int, color: String)`.
- Update `_on_host_game_pressed()` to pass `color_dropdown.get_selected_color_id()`.
- Update `connected_to_server()` to pass `color_dropdown.get_selected_color_id()`.

No other script changes. `_on_join_game_pressed()`, `_on_back_pressed()`, `peer_connected`, `peer_disconnected`, `connection_failed`, and `start_game()` are all untouched.

---

## Explicitly Out of Scope (deferred to the future full lobby overhaul)

- Host name customization — still hardcoded `"HostMasterDarius"` (`MultiplayerSetup.gd:79`)
- IP address text field — still an `@export` default, only editable in the Godot editor
- A real "waiting for players" / connected-players-list screen
- Team assignment UI
- Map selection — `start_game()` still hardcodes `MultiplayerTestMap`
- Race / Handicap controls
- Duplicate-color prevention — already deferred in `player_color_system.md` too
- Disconnect handling (`notes_multiplayer.md` Issue 4)
- RPC authority hardening (`notes_multiplayer.md` Issue 1 — `receive_damage` and `start_game` should eventually move from `"any_peer"` to `"authority"`)

---

## Common Mistakes to Avoid

**Building any of the "explicitly out of scope" items above because it feels quick while you're already in the file.** It's deliberately not part of this pass — the developer wants a dedicated overhaul for the rest of the lobby later, not an ad hoc accumulation now.

**Only updating the host's call site.** Both `_on_host_game_pressed()` and `connected_to_server()` call `send_player_information` — the joining client's color choice flows through the second one. Miss it and only the host's color ever gets set correctly.

**Placing the dropdown after the connection buttons.** It has to come first in both scene order and visual layout — color must be chosen before either Host or Join is pressed, since there's no later "waiting" moment to prompt for it.

---

## Implementation Steps

1. Implement `player_color_system.md`'s step 5 (RPC signature + both call sites) if not already done as part of that doc's own implementation pass.
2. Add the `ColorLabel` + `ColorPickerDropdown` instance to `MultiplayerSetup.tscn`, as the first two children of `MainMarginContainer/MainVBoxContainer`.
3. Manually test: host picks one color, joining client picks a different color, both connect, Start Game — confirm both peers see both players' units in their correct, distinct chosen colors. (This is the same 2-client test listed in `player_color_system.md`; re-run it here once the actual UI exists, since that doc could only verify the RPC/registry plumbing up to that point.)
4. Confirm Host Game / Join Game / Start Game / Back behavior is otherwise completely unchanged.

---

## Definition of Done

- [ ] `ColorLabel` + `ColorPickerDropdown` added to `MultiplayerSetup.tscn`, positioned before Host Game / Join Game
- [ ] `send_player_information` RPC carries and propagates color, per `player_color_system.md`
- [ ] Manually verified: 2-client LAN session, two different colors chosen, both render correctly for both peers
- [ ] Nothing else in `MultiplayerSetup.gd`/`.tscn` changed
- [ ] `notes_multiplayer.md`'s remaining Issue 5 items (host name, IP field, waiting screen) and Issues 1/4 remain explicitly tracked as future work, not silently resolved or forgotten by this pass
