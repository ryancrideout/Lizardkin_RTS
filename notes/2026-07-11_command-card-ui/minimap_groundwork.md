# Feature: Minimap Widget (Groundwork)

**Status (2026-07-25): implementation started.** See `minimap_implementation_2026-07-25.md` for the actual build plan — it corrects two things this doc got wrong (the minimap is a script attached directly to the existing `MinimapPanel` node, not a separately instanced `.tscn`; and `GameManager.map_width`/`map_height` aren't set yet when a naive `_ready()` would want them, requiring the same explicit-call pattern `Camera.gd` already uses) and gives complete, session-by-session code for every file touched. Keep this doc for the design rationale (Option A vs B, the input model, the aspect-ratio math) — the implementation doc doesn't repeat it.

**Status (superseded framing below):** Not started — design/implementation guide. Nothing exists today: a repo-wide search turned up no `Minimap` script, scene, or reference anywhere in the project. **Updated 2026-07-11: click-to-navigate and click-to-issue-command are now core v1 requirements, not deferred follow-ups** — see the dedicated section below. This is the single biggest scope increase in this doc; budget for it as a real sub-feature, not a small addition to the display widget.

**Reviewed against external (Gemini) feedback, 2026-07-25 — verdict: Option B stands, three real refinements adopted, one suggestion rejected.** The developer ran this doc's Option A/B decision past Gemini for a second opinion; Gemini independently agreed Option B is the industry-standard approach and offered five implementation nuggets. Checked each against the current code, not just accepted at face value:
- **Adopted:** aspect-ratio-correct letterboxing (map dimensions are NOT guaranteed square — see the new section below; the original "low priority caveat" framing undersold this).
- **Adopted:** left-click-drag camera panning (see the updated input model below) — and it turns out `Camera.gd` already has an almost-identical pattern for middle-mouse-button panning (`Camera.gd:51-60`, a `panning` bool + `mouse_start_position`/`screen_start_position`), so this isn't a new pattern for the codebase, just a second input path reusing the same idea.
- **Confirmed already covered, no change needed:** `mouse_filter = MOUSE_FILTER_STOP` (already in Implementation Steps #1) and a throttled ~0.1–0.2s timer (already spec'd at 0.15s).
- **Rejected: a `MinimapRegistry` autoload with manual `register_unit()`/`unregister_unit()` calls.** Gemini's reasoning (avoid scene-tree traversal, don't loop 400+ units) is sound for engines/scales where group membership isn't already indexed — but Godot's `get_tree().get_nodes_in_group("Unit")` already *is* a maintained registry (the engine tracks group membership on add/remove internally; this is not a scene-tree walk). Building a second, hand-rolled registry on top would add a new manual bookkeeping surface — every unit spawn/death path now must remember to call `register_unit()`/`unregister_unit()`, and forgetting the unregister call on death is a new, easy-to-introduce bug (dangling reference held forever) — for a performance win that's very unlikely to be measurable at this doc's own 400-unit ceiling on a 0.15s throttle (roughly 6-7 group scans per second, each O(n) over already-indexed nodes). Keeping `get_nodes_in_group()` per the original plan; this doc's own Definition of Done already requires profiling on the stress-test map before any further optimization, which is the right gate for revisiting this, not a second opinion in the abstract.
- **Noted but deliberately not built yet:** a fog-of-war visibility hook. No `FogManager` or fog-of-war system exists anywhere in the codebase today (confirmed by repo-wide search) — Gemini's suggestion to structure the draw loop so a visibility check *could* slot in later is good hygiene, but writing a stub interface for a system that doesn't exist yet is speculative. The draw loop below is already a simple `for unit in units: draw_circle(...)` — trivial to add an `if FogManager.is_position_visible(...)` guard whenever fog of war actually gets built. Not tracked as a separate to-do.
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

   **Correction 2026-07-25 — "no new color logic" isn't quite right.** `get_option()` returns a `PlayerColorOption` whose `.material` field is a `ShaderMaterial` (confirmed: `Unit._apply_color_from_owner()` at `Unit.gd:95-98` assigns `material = color_option.material` straight onto the sprite). `draw_circle()` needs an actual `Color`, not a `ShaderMaterial`, so the real call is one level deeper:
   ```gdscript
   var color_option = PlayerColorRegistry.get_option(unit.unit_owner.player_color)
   var blip_color = color_option.material.get_shader_parameter("base_color")
   ```
   Confirmed every `materials/player_colors/*.tres` resource has this parameter (e.g. `gold.tres`: `shader_parameter/base_color = Color(0.843, 0.647, 0.157, 1)`). Still cheap — one extra method call, no new fields, no new registry — just not literally zero new code as originally written here.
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

### Left-click-drag panning (added 2026-07-25, per external review)

A single left-click already recenters the camera (above). Modern RTS convention extends this: holding the left mouse button down and dragging across the minimap should continuously scroll the camera to follow the cursor, not just jump once on release. This is a genuine UX improvement over click-only — it makes scanning the map by dragging feel fluid instead of a series of discrete jumps — and it's cheap to add since `Camera.gd` already has the identical pattern for its own middle-mouse-button pan (`Camera.gd:51-60`: an `is_pressed()`/`is_released()` pair toggling a bool, plus an `InputEventMouseMotion` branch gated on that bool). `Minimap.gd`'s version is the same shape, just emitting a signal instead of moving the camera directly:

```gdscript
# Minimap.gd
var is_dragging_camera: bool = false

func _gui_input(event: InputEvent) -> void:
    if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
        if not draw_rect.has_point(event.position):
            return
        if event.is_pressed():
            if pending_command_type_is_armed():  # see note below
                minimap_left_clicked.emit(_local_to_world(event.position))
            else:
                is_dragging_camera = true
                minimap_left_clicked.emit(_local_to_world(event.position))
        else:
            is_dragging_camera = false
    elif event is InputEventMouseMotion and is_dragging_camera:
        if draw_rect.has_point(event.position):
            minimap_left_clicked.emit(_local_to_world(event.position))
```

Two things to get right:
- **Only drag when no command is armed.** If a command is armed (`pending_command_type != Command.Type.NONE`), a left-click-drag should not also drag the camera — that would fight with "issue the pending command at the clicked position" semantics from a single decisive click. `pending_command_type_is_armed()` above is a placeholder name for whatever check `Minimap.gd` uses to know this — since `Minimap.gd` is deliberately decoupled from `Command.Type` (per the "Wiring" section below), the cleanest way to keep that decoupling is to have `Player.gd` tell the minimap once, via a simple setter, whenever `pending_command_type` changes (the same `_set_pending_command_type()` setter `command_card_layout.md` already introduces for the command-card button highlighting — one more call site, `command_card_ui.minimap.set_command_armed(new_type != Command.Type.NONE)`, not a second mechanism).
- **Reuse `minimap_left_clicked`, don't add a third signal.** `Player.gd`'s existing `_on_minimap_left_clicked(world_position)` handler already does the right thing per the input model above (recenter if nothing's armed, issue the command if something is) — emitting the same signal on every drag-motion event, not just on initial press, means drag-panning is just "the existing recenter handler firing repeatedly," not new `Player.gd` logic.

### Coordinate math — invert the blip-placement formula

The unit-blip formula (see above) is `minimap_pos = (unit.global_position / Vector2(map_width, map_height)) * minimap_size`. A minimap click needs the inverse:

```gdscript
var world_position = (click_local_position / minimap_size) * Vector2(GameManager.map_width, GameManager.map_height)
```

Build the minimap as a proper `Control` (not a raw `_unhandled_input` listener) and read clicks via its `gui_input(event)` signal — `event.position` there already arrives in the Control's own local coordinate space, so `click_local_position` is just `event.position`, with no manual "is this click even inside the minimap's rect" math needed. Use the Control's own `size` property for `minimap_size` rather than a hardcoded constant, so this stays correct even if `command_card_layout.md`'s exact panel width changes later.

### Aspect ratio correction (upgraded from "low priority caveat", 2026-07-25)

The original version of this doc dismissed aspect-ratio distortion as a negligible edge case, on an unstated assumption that maps are roughly square. Checked against the actual data, that assumption is wrong for 2 of the 3 existing maps: `BaseMap._set_map_dimensions()` (`maps/templates/BaseMap.gd:119-131`) computes `GameManager.map_width`/`map_height` dynamically per map from each `TileMapLayer.get_used_rect().size * 32`, and decoding the real tile data gives:

| Map | `map_width × map_height` | Square? |
|---|---|---|
| `SingleplayerTestMap` | 1120 × 608 | No — 1.84:1 |
| `StressTestMap` | 8096 × 8096 | Yes |
| `MultiplayerTestMap` | 1376 × 768 | No — 1.79:1 |

Only the stress-test map happens to be square; both actual gameplay-sized test maps are meaningfully rectangular (~1.8:1). `command_card_layout.md`'s `MinimapPanel` is a fixed `126×126` square, so a straight per-axis scale (`unit.position / Vector2(map_width, map_height) * minimap_size`) would stretch blips and click coordinates by nearly 2x more on one axis than the other on both of the maps players actually spend time on today — not a rare edge case, the common case.

The fix is a standard letterbox/pillarbox calculation, done once (cache it, don't recompute per blip) whenever the map loads or the panel resizes:

```gdscript
# Minimap.gd
var draw_rect: Rect2  # the largest map-aspect-ratio box that fits inside `size`, centered

func _recalculate_draw_rect() -> void:
    var map_size = Vector2(GameManager.map_width, GameManager.map_height)
    var scale = min(size.x / map_size.x, size.y / map_size.y)
    var box_size = map_size * scale
    var box_origin = (size - box_size) / 2.0
    draw_rect = Rect2(box_origin, box_size)
```

Every blip-placement and click-inversion calculation below uses `draw_rect.position` and `draw_rect.size` instead of the Control's raw `size` and `Vector2.ZERO`:

```gdscript
# Placing a blip:
var minimap_pos = draw_rect.position + (unit.global_position / Vector2(GameManager.map_width, GameManager.map_height)) * draw_rect.size

# Inverting a click:
var local = event.position - draw_rect.position
var world_position = (local / draw_rect.size) * Vector2(GameManager.map_width, GameManager.map_height)
```

Two details that matter in practice:
- **Clicks outside `draw_rect` (in the letterbox margin) should be ignored**, not clamped to a map edge — check `draw_rect.has_point(event.position)` before doing anything else in `_gui_input()`, otherwise clicking the empty margin area silently issues a command/recenter at whatever edge the math happens to clamp to.
- **Call `_recalculate_draw_rect()` on map load and keep it cached** — recomputing it every throttled tick (or worse, every blip) is pointless work; `GameManager.map_width`/`map_height` don't change after a map loads.

This is a few extra lines, not a redesign — worth doing correctly from the start rather than retrofitting once a genuinely non-square map exists and someone notices minimap clicks landing off-target near the edges.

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
2. Implement `_recalculate_draw_rect()` (aspect-ratio letterbox section above), called once on map load / panel resize and cached — not recomputed per blip or per tick.
3. On the timer's `timeout`, iterate `get_tree().get_nodes_in_group("Unit")`, compute each unit's minimap-local position via `draw_rect`-relative linear-scale formula above, then call `queue_redraw()`.
4. In `_draw()`, draw one dot per live unit, colored via `PlayerColorRegistry.get_option(unit.unit_owner.player_color).material.get_shader_parameter("base_color")` (corrected color-lookup call, above).
5. Add `minimap_left_clicked`/`minimap_right_clicked` signals, emitted from `_gui_input(event)` using the `draw_rect`-relative inverse-scale formula on `event.position` — ignoring clicks outside `draw_rect` (letterbox margin).
6. Add left-click-drag camera panning (section above): `is_dragging_camera` bool, gated off whenever a command is armed, re-emitting `minimap_left_clicked` on drag motion rather than adding a new signal.
7. In `CommandCardUI.gd`, forward both click signals upward.
8. In `Player.gd`: extract `_queue_command_at_world_position()` from the existing duplicated logic in `_read_and_queue_command()`/`_read_shift_command()`; update those two functions to call it instead of inlining the logic; connect `CommandCardUI`'s forwarded signals to the two new handlers described in "Wiring" above.
9. Wire the left-click-with-no-pending-command path to `camera.position = world_position` followed by `camera._fix_out_of_bounds_camera()`.
10. Wire `Player.gd`'s `_set_pending_command_type()` setter (from `command_card_layout.md`) to also call the minimap's `set_command_armed()`, so left-click-drag correctly disables itself while a command is armed.
11. Playtest specifically on `stress_test_map.md`'s 400-unit map with the profiler open (the same profiler pass that map's own Definition of Done already requires) — confirm the minimap's own draw calls don't show up as a meaningful frame-time cost. This is the concrete verification that Option B's cheapness argument actually held, not just a theoretical claim.
12. Playtest the full input model deliberately: right-click issues a command at the correct location without moving the camera; left-click with a command armed issues it without moving the camera; left-click with nothing armed recenters the camera and dragging pans it smoothly; a click near the map's edge doesn't put the camera out of bounds; a click in the letterbox margin (on `SingleplayerTestMap`/`MultiplayerTestMap`, both non-square) does nothing rather than clamping to an edge.
13. *(Follow-up, not v1)* Static terrain thumbnail background.
14. *(Follow-up, not v1)* Camera viewport-rect overlay.
15. *(Follow-up, not v1)* Shift-queued commands from the minimap.

---

## Common Mistakes to Avoid

**Building Option A (a second camera/viewport rendering the full scene).** Tempting because it's the "just point a camera at it" approach, but it roughly doubles per-unit render cost in exactly the scenario `scaling_architecture_notes.md` is worried about. Use the blip-drawing approach instead.

**Redrawing every frame instead of throttling.** A minimap doesn't need 60Hz updates — units don't move far enough in a single frame for it to matter visually. Throttling is most of where this approach's cheapness actually comes from.

**Building a hand-rolled live-unit registry before confirming the simple group-scan is actually too slow.** Start with `get_tree().get_nodes_in_group("Unit")` on the throttled timer; only build something more elaborate if the stress-test profiler shows it's actually a cost.

**Faking a screen-space `event.position` to reuse the old inline conversion formula.** The whole point of extracting `_queue_command_at_world_position()` is that the minimap already has a real world position and should never need to round-trip through the screen-to-world formula at all. If you find yourself constructing a fake mouse event to satisfy the old function's signature, the refactor wasn't done — go back and extract the shared helper properly.

**Setting `camera.position` directly without calling `_fix_out_of_bounds_camera()` afterward.** Godot's `Camera2D.limit_*` properties clamp what's rendered, not the `position` value itself — skipping the explicit clamp call can leave the camera's tracked position outside valid bounds even though the immediate visual looks fine, causing subtly wrong behavior on the next WASD/edge-scroll input.

**Letting a click-armed pending command also recenter the camera.** Per the input model above, a left-click that issues a pending command should *not* also move the camera — mixing the two would make command-issuing from the minimap feel inconsistent with issuing the same command from the main view (which never moves the camera either).

**Scaling blips/clicks against the Control's raw `size` instead of the aspect-ratio-corrected `draw_rect`.** `SingleplayerTestMap` (1120×608) and `MultiplayerTestMap` (1376×768) are both meaningfully non-square — only `StressTestMap` happens to be square. Skipping the letterbox math because "the minimap looks fine" on a quick square-map test will silently break click accuracy the first time someone plays on a rectangular map.

---

## Definition of Done

- [ ] `Minimap.gd`/`.tscn` built as a throttled `_draw()`-based blip renderer, not a second camera/viewport
- [ ] `draw_rect` aspect-ratio letterbox calculated and cached; blips and click math both use it instead of raw Control `size`
- [ ] Unit blips colored correctly per `PlayerColorRegistry`, via `color_option.material.get_shader_parameter("base_color")`
- [ ] Manually verified on `stress_test_map.md`'s 400-unit map, profiler running, with no meaningful added frame cost from the minimap
- [ ] `Player.gd`'s command-issuing logic refactored into a shared `_queue_command_at_world_position()` helper, used by both main-view input and minimap input (no duplicated logic)
- [ ] Right-click on the minimap issues a command (respecting `pending_command_type`) at the exact world position corresponding to the click, without moving the camera
- [ ] Left-click on the minimap with a pending command armed issues it at the correct location, without moving the camera
- [ ] Left-click on the minimap with no pending command recenters the camera there, correctly clamped via `_fix_out_of_bounds_camera()` near map edges
- [ ] Left-click-drag on the minimap (no command armed) pans the camera smoothly; correctly disabled while a command is armed
- [ ] Verified on a non-square map (`SingleplayerTestMap` or `MultiplayerTestMap`, not just `StressTestMap`) that blips and clicks land in the correct place with no stretch distortion, and clicks in the letterbox margin are ignored rather than clamped
- [ ] *(Follow-up, tracked but not blocking)* terrain thumbnail background
- [ ] *(Follow-up, tracked but not blocking)* camera viewport-rect overlay + click-to-recenter
