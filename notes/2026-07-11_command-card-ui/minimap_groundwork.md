# Feature: Minimap Widget (Groundwork)

**Status:** Not started — design/implementation guide. Nothing exists today: a repo-wide search turned up no `Minimap` script, scene, or reference anywhere in the project. **Updated 2026-07-11: click-to-navigate and click-to-issue-command are now core v1 requirements, not deferred follow-ups** — see the dedicated section below. This is the single biggest scope increase in this doc; budget for it as a real sub-feature, not a small addition to the display widget.
**Phase:** Sub-component of `command_card_layout.md`. Also closes the loop `notes/2026-07-08_large-scale-stress-test/stress_test_map.md` deliberately left open: *"Minimap groundwork (goal 3): nothing to build now — a map this size is simply a much more honest test subject for a future minimap than the small existing test map would be."*
**Relates to:** `command_card_layout.md` (parent — this widget fills the left zone, and now also needs its command-issuing refactor extended per below), `notes/2026-07-08_large-scale-stress-test/scaling_architecture_notes.md` (the performance ceiling this widget must not make worse), `src/globals/GameManager.gd` (`map_width`/`map_height`), `src/globals/PlayerColorRegistry.gd` (per-player color, for unit blips), `src/player/Player.gd` (selection state, camera, and the command-issuing pipeline this doc now hooks into directly), `src/player/Camera.gd` (`_fix_out_of_bounds_camera()`, reused for click-to-navigate)

---

## The one decision that matters most: how the minimap actually renders

Two structurally different approaches — and the obvious one is a real performance risk given what's happening in parallel in `stress_test_map.md`.

### Option A — don't do this: a second `Camera2D` + `SubViewport` looking down at the whole map

The "obvious" minimap implementation: a small `SubViewportContainer`/`SubViewport` with its own top-down `Camera2D`, rendering the entire live map scene — every unit's sprite, every tile — into a small texture.

**Why this is the wrong call here specifically:** it renders the *entire* scene a second time, every frame. Every one of the ~400 units on `stress_test_map.md` would get drawn twice per frame — once for the main camera, once for the minimap camera — stacking directly on top of what `scaling_architecture_notes.md` Hurdle 1 already flags as the most likely first performance wall (no offscreen culling, ~23 scene-tree nodes per unit). Building the minimap this way would make the exact stress-test scenario currently being validated meaningfully worse, for a feature whose entire point is a small, low-detail overview — not a proportional cost.

### Option B — recommended: lightweight `_draw()`-based blip renderer

A `Control` that:

1. On a **throttled timer** (not every frame — e.g. every 0.1–0.2s, which is already finer-grained than a minimap needs to feel responsive), gathers live unit positions.
2. Maps each unit's world position to minimap-local pixel coordinates with a simple linear scale:
   ```gdscript
   var minimap_pos = (unit.global_position / Vector2(GameManager.map_width, GameManager.map_height)) * minimap_size
   ```
   (`GameManager.map_width`/`map_height` are already computed correctly at map load, in `BaseMap._set_map_dimensions()` — nothing new needed here.)
3. Draws one small dot per unit in `_draw()` (`draw_circle()` or a small `draw_rect()`), colored via `PlayerColorRegistry.get_option(unit.unit_owner.player_color)` — the exact same color source `Unit._apply_color_from_owner()` already uses for the unit's own sprite material, so minimap blips automatically match each player's unit tint with no new color logic.
4. Calls `queue_redraw()` after each throttled update, not continuously.

**Why this is cheap regardless of unit count:** cost scales with (number of units) × (how often you redraw) — and this approach lets you control both directly. The per-unit cost is one cheap draw call, not a full sprite/animation/physics render. This is the same category of fix `scaling_architecture_notes.md` Hurdle 1 recommends for the units themselves (do less work per unit, especially work that doesn't need to happen every frame) — the minimap should be built the cheap way from day one, not need its own later optimization pass once the stress test reveals a problem.

### Nice-to-haves, still deferred past v1

- **Terrain thumbnail background.** A pre-baked low-res snapshot of the map underneath the blips. v1 can ship with a plain background color — a real terrain thumbnail is a polish pass, not a blocker.
- **Camera viewport-rect overlay.** An outline on the minimap showing the camera's current visible world-rect — same linear-scale math as the unit blips, applied to a rectangle instead of a dot, using `camera.get_screen_center_position()`/`camera.zoom`. Genuinely nice-to-have; click-to-navigate (below) gives you most of the practical benefit without it.
- **Shift-queued commands from the minimap.** Mirroring `Player.gd`'s `_read_shift_command()` shift-click-to-queue-a-move-sequence behavior. Not required to satisfy the current ask (accurate single-command issuing), and adds real complexity (drawing shift-queue lines on the minimap itself would be its own small design problem) — worth a separate pass later if you want full parity with main-view shift-queuing.

These are genuinely optional — treat them as tracked follow-ups, unlike the section below.

---

## Click-to-Navigate and Click-to-Issue-Command (core v1 requirement, not a follow-up)

Two related asks, both about making sure a minimap click resolves to the *same* world position the rest of the game would compute for that spot, and both reuse the same underlying coordinate math:

1. Clicking the minimap should move the camera there (classic RTS "jump to location").
2. If units are selected and a command is being issued via the minimap, the command must land at the world position that visually corresponds to where you clicked — not some other point.

Both are solved by inverting the exact linear-scale formula already used to place the unit blips (see above), and both need to route through the same command-issuing logic `Player.gd` already uses for main-view clicks — not a second, parallel implementation of "how do I issue a command."

### The input model — one click reused for two different purposes, disambiguated by existing state

Classic RTS minimap convention (StarCraft, Age of Empires) splits this by mouse button, and it maps cleanly onto state `Player.gd` already tracks:

- **Right-click on the minimap:** always issues a command at that world position, camera does **not** move. Mirrors `_read_and_queue_command()`'s existing `MOUSE_BUTTON_RIGHT` branch exactly: if `pending_command_type != Command.Type.NONE`, issue that command there; otherwise default to `Command.Type.MOVE`.
- **Left-click on the minimap:**
  - If `pending_command_type != Command.Type.NONE` (the player has a command armed — pressed `A`/`P`, or pressed a `CommandCard` button per `command_card_layout.md`): issue that pending command at the clicked location, exactly like a main-view left-click-with-a-pending-command already does. Camera does not move in this case, matching main-view semantics.
  - Otherwise (no command armed): recenter the camera to that world position. This is the "click takes you there" behavior, filling what would otherwise be an unused input.

This reuses `pending_command_type` as the single source of truth for "what should a click do right now" — no new state needed, and it keeps minimap input semantically identical to main-view input rather than inventing a separate rulebook.

### Coordinate math — invert the blip-placement formula

The unit-blip formula (see above) is `minimap_pos = (unit.global_position / Vector2(map_width, map_height)) * minimap_size`. A minimap click needs the inverse:

```gdscript
var world_position = (click_local_position / minimap_size) * Vector2(GameManager.map_width, GameManager.map_height)
```

Build the minimap as a proper `Control` (not a raw `_unhandled_input` listener) and read clicks via its `gui_input(event)` signal — `event.position` there already arrives in the Control's own local coordinate space, so `click_local_position` is just `event.position`, with no manual "is this click even inside the minimap's rect" math needed. Use the Control's own `size` property for `minimap_size` rather than a hardcoded constant, so this stays correct even if `command_card_layout.md`'s exact panel width changes later. (One minor, low-priority caveat: if the minimap widget's aspect ratio doesn't exactly match `map_width : map_height`, this per-axis scale will very slightly distort click accuracy near the edges — negligible for a schematic minimap at this scale, not worth solving unless it's actually noticeable in practice.)

### Why this needs a `Player.gd` refactor, not just a new signal handler

Today, `Player.gd`'s command-issuing code (`_read_and_queue_command()`, `_read_shift_command()`, `_unhandled_input()`) computes a world position from raw mouse-screen coordinates *inline*, via the camera formula (`((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position()`), and immediately uses that same `event_position` to build a `Command`. **Corrected 2026-07-16:** this formula originally read `+ camera.position` when this doc was written; `2026-07-03_resolution/refactor_camera.md`'s coordinate-drift fix has since landed and changed all seven call sites in `Player.gd` to `camera.get_screen_center_position()` instead. When you actually extract `_queue_command_at_world_position()` below, make sure you're reading the *current* formula out of `Player.gd` directly rather than copying the line above — it's shown here only to illustrate which half of the logic gets extracted, not as a literal snippet to reuse. A minimap click never has a screen-space mouse position to run through that formula — it already *has* a world position, computed above, by construction. Trying to reverse-engineer a fake `event.position` just to feed it back through the existing formula would be backwards and fragile.

**The fix: extract the "given a world position, do the command-issuing logic" half of these functions into a shared helper that takes a world position directly**, e.g.:

```gdscript
func _queue_command_at_world_position(world_position: Vector2, button_index: int, is_shift_command: bool = false) -> void:
    # The body currently duplicated inside _read_and_queue_command()'s and
    # _read_shift_command()'s MOUSE_BUTTON_LEFT/MOUSE_BUTTON_RIGHT match branches,
    # minus the screen-to-world conversion line — that line is deleted, callers
    # supply world_position directly instead.
```

- The main-view mouse handlers compute `event_position` from screen coordinates (unchanged), then call this shared helper with it.
- The minimap's click handler computes `world_position` via the inverse-scale formula above, then calls the exact same helper — skipping the screen-to-world conversion entirely, which is the whole point.

**Correction, 2026-07-19 — there's a third duplicated call site, not two.** Re-reading `Player.gd` directly (not just this doc's prior description of it): besides `_read_and_queue_command()` and `_read_shift_command()`, `_unhandled_input()` has its own inline copy of this exact pattern at the top — the block that fires an already-pending command immediately on left-click and `return`s before box-selection logic runs. `command_card_layout.md`'s Status Check (2026-07-19) has the full detail; when doing this extraction, update all three, not just the two named functions.

This is the same principle `command_card_layout.md` already applies to the `CommandCard` buttons (issue commands through shared functions, not duplicated logic) — extend that one refactor to cover *all three* new command-input sources (buttons, minimap-right-click, minimap-left-click-with-pending-command) at once, rather than doing it three separate times.

### Wiring: Minimap emits, Player interprets

Keep `Minimap.gd` itself decoupled from `Player.gd` — it shouldn't need to know what a "command" or "camera" is. Have it emit signals describing raw input, and let `Player.gd` decide what they mean:

```gdscript
# Minimap.gd
signal minimap_left_clicked(world_position: Vector2)
signal minimap_right_clicked(world_position: Vector2)
```

`CommandCardUI.gd` forwards these signals upward (so `Player.gd` only ever depends on `$CanvasLayer/CommandCardUI`'s path, not on the minimap's exact position inside `CommandCardUI`'s internal node tree — insulates `Player.gd` from any later internal restructuring of the panel). `Player.gd`'s `_ready()` connects:

```gdscript
command_card_ui.minimap_left_clicked.connect(_on_minimap_left_clicked)
command_card_ui.minimap_right_clicked.connect(_on_minimap_right_clicked)
```

- `_on_minimap_right_clicked(world_position)`: call `_queue_command_at_world_position(world_position, MOUSE_BUTTON_RIGHT)`.
- `_on_minimap_left_clicked(world_position)`:
  - if `pending_command_type != Command.Type.NONE`: call `_queue_command_at_world_position(world_position, MOUSE_BUTTON_LEFT)`.
  - else: recenter the camera (next section).

### Camera recenter mechanics — reuse the existing clamp logic, don't reinvent it

`Camera.gd` already has custom out-of-bounds correction, used today after every zoom change:

```gdscript
func _fix_out_of_bounds_camera():
    if position.x > (limit_right - width / 2.0):
        position.x = (limit_right - width / 2.0)
    ...
```

(In `Camera.gd` — dropping the specific line-number citation this section used to carry, since it has already drifted twice from further, unrelated edits to the surrounding function; check the function by name in the current file rather than trusting a cached line range here again.) A minimap-triggered recenter should set `camera.position = world_position` and then call `camera._fix_out_of_bounds_camera()` immediately after, exactly the way zoom changes already do — this guarantees a click near the map edge can't put the camera somewhere invalid, using the same clamp behavior the rest of the camera code already relies on, rather than assuming Camera2D's built-in `limit_*` properties alone are sufficient (they clamp rendering, not the `position` value itself, which is why this custom method exists in the first place). Camera smoothing (`position_smoothing_enabled = true`) means this will glide to the new position rather than snap instantly — that's a nice side effect (a "swoop over" feel instead of a jarring cut) and needs no special handling.

**Note, 2026-07-17:** `_fix_out_of_bounds_camera()`'s internals were rewritten during the camera-panning bug fix (`2026-07-03_resolution/camera_pan_regression_and_options_ux.md`) — it now uses `clamp()` against computed min/max bounds instead of the original two-`if`-per-axis pattern, and centers the camera instead of pinning to a corner when a map is genuinely too small for the current view. None of that changes anything this doc relies on — the function's contract (clamp `position` against `limit_left/top/right/bottom` and `width`/`height`, safe to call any time) is the same, just implemented more robustly. Worth knowing only so the function doesn't look unfamiliar if you go read it. The current version also still has temporary diagnostic `print()` calls in it from that bug hunt — expect those to be gone by the time you build this, and don't be surprised by console spam if they aren't yet.

---

## Data needed that doesn't have a clean single source yet

- **Map bounds:** already solved — `GameManager.map_width`/`map_height`, no changes needed.
- **Live unit list:** there's no existing single "all units currently alive, with owner" list anywhere in the project — `BaseMap.player_map` tracks players, not individual units, and the only per-unit iteration today is ad-hoc `Area2D` vision queries local to each unit. The good news: every unit scene (`Lizardkin.tscn`, confirmed at `groups=["Unit"]`) is already in Godot's built-in `"Unit"` group. **Recommendation: use `get_tree().get_nodes_in_group("Unit")` on the minimap's throttled timer.** This is free (reuses an existing group, no new bookkeeping) and, because it's already throttled to a few times a second rather than every frame, a full-group scan at 400 units is very unlikely to be a measurable cost — confirm this against the stress test's profiler rather than assuming, but don't pre-optimize past a plain group scan until that profiler actually shows a problem.
- **Unit death cleanup:** since the minimap re-queries the group each throttled tick instead of caching a list, dead/freed units simply stop appearing on the next tick automatically — one more reason the throttled-poll approach is simpler than maintaining a hand-rolled array kept in sync with unit death signals.

---

## Where it lives in the scene tree

A new `Minimap.tscn`/`.gd`, instanced as the left child of `command_card_layout.md`'s `CommandCardUI` → `HBoxContainer`. Unlike the original display-only scope, this now needs a signal path back out: `Minimap` emits `minimap_left_clicked`/`minimap_right_clicked`, `CommandCardUI.gd` forwards them, and `Player.gd` connects to `CommandCardUI`'s forwarded signals in its own `_ready()` (see "Wiring" above) — mirroring how `Player.gd` already owns `@onready var camera`/`score_hud` references and reacts to input, rather than the minimap reaching upward to find `Player` itself.

---

## Implementation Steps

1. Build `Minimap.gd`/`.tscn` as a `Control` (`mouse_filter` set to stop, so it actually receives `gui_input`) with a throttled `Timer` child (start around 0.15s, adjust by feel) for the blip redraw.
2. On the timer's `timeout`, iterate `get_tree().get_nodes_in_group("Unit")`, compute each unit's minimap-local position via the linear-scale formula above, then call `queue_redraw()`.
3. In `_draw()`, draw one dot per live unit, colored via `PlayerColorRegistry.get_option(unit.unit_owner.player_color)`.
4. Add `minimap_left_clicked`/`minimap_right_clicked` signals, emitted from `_gui_input(event)` using the inverse-scale formula on `event.position`.
5. In `CommandCardUI.gd`, forward both signals upward.
6. In `Player.gd`: extract `_queue_command_at_world_position()` from the existing duplicated logic in `_read_and_queue_command()`/`_read_shift_command()`; update those two functions to call it instead of inlining the logic; connect `CommandCardUI`'s forwarded signals to the two new handlers described in "Wiring" above.
7. Wire the left-click-with-no-pending-command path to `camera.position = world_position` followed by `camera._fix_out_of_bounds_camera()`.
8. Playtest specifically on `stress_test_map.md`'s 400-unit map with the profiler open (the same profiler pass that map's own Definition of Done already requires) — confirm the minimap's own draw calls don't show up as a meaningful frame-time cost. This is the concrete verification that Option B's cheapness argument actually held, not just a theoretical claim.
9. Playtest the full input model deliberately: right-click issues a command at the correct location without moving the camera; left-click with a command armed issues it without moving the camera; left-click with nothing armed recenters the camera; a click near the map's edge doesn't put the camera out of bounds.
10. *(Follow-up, not v1)* Static terrain thumbnail background.
11. *(Follow-up, not v1)* Camera viewport-rect overlay.
12. *(Follow-up, not v1)* Shift-queued commands from the minimap.

---

## Common Mistakes to Avoid

**Building Option A (a second camera/viewport rendering the full scene).** Tempting because it's the "just point a camera at it" approach, but it roughly doubles per-unit render cost in exactly the scenario `scaling_architecture_notes.md` is worried about. Use the blip-drawing approach instead.

**Redrawing every frame instead of throttling.** A minimap doesn't need 60Hz updates — units don't move far enough in a single frame for it to matter visually. Throttling is most of where this approach's cheapness actually comes from.

**Building a hand-rolled live-unit registry before confirming the simple group-scan is actually too slow.** Start with `get_tree().get_nodes_in_group("Unit")` on the throttled timer; only build something more elaborate if the stress-test profiler shows it's actually a cost.

**Faking a screen-space `event.position` to reuse the old inline conversion formula.** The whole point of extracting `_queue_command_at_world_position()` is that the minimap already has a real world position and should never need to round-trip through the screen-to-world formula at all. If you find yourself constructing a fake mouse event to satisfy the old function's signature, the refactor wasn't done — go back and extract the shared helper properly.

**Setting `camera.position` directly without calling `_fix_out_of_bounds_camera()` afterward.** Godot's `Camera2D.limit_*` properties clamp what's rendered, not the `position` value itself — skipping the explicit clamp call can leave the camera's tracked position outside valid bounds even though the immediate visual looks fine, causing subtly wrong behavior on the next WASD/edge-scroll input.

**Letting a click-armed pending command also recenter the camera.** Per the input model above, a left-click that issues a pending command should *not* also move the camera — mixing the two would make command-issuing from the minimap feel inconsistent with issuing the same command from the main view (which never moves the camera either).

---

## Definition of Done

- [ ] `Minimap.gd`/`.tscn` built as a throttled `_draw()`-based blip renderer, not a second camera/viewport
- [ ] Unit blips colored correctly per `PlayerColorRegistry`
- [ ] Manually verified on `stress_test_map.md`'s 400-unit map, profiler running, with no meaningful added frame cost from the minimap
- [ ] `Player.gd`'s command-issuing logic refactored into a shared `_queue_command_at_world_position()` helper, used by both main-view input and minimap input (no duplicated logic)
- [ ] Right-click on the minimap issues a command (respecting `pending_command_type`) at the exact world position corresponding to the click, without moving the camera
- [ ] Left-click on the minimap with a pending command armed issues it at the correct location, without moving the camera
- [ ] Left-click on the minimap with no pending command recenters the camera there, correctly clamped via `_fix_out_of_bounds_camera()` near map edges
- [ ] *(Follow-up, tracked but not blocking)* terrain thumbnail background
- [ ] *(Follow-up, tracked but not blocking)* camera viewport-rect overlay + click-to-recenter
