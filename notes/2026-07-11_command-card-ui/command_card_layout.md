# Feature: Command Card UI (StarCraft-Style Bottom Panel)

**Status:** Not started — design/implementation guide.
**Phase:** Not on the current roadmap (Phase 5 is the main-menu overhaul). Natural next step once `2026-07-03_resolution/`'s camera + resolution work ships — this feature is the thing `2026-07-03_resolution/notes_ui_scaling_and_command_card.md` was written in anticipation of, and it finally forces the "overlay vs. reserved canvas space" decision that doc deliberately left open.
**Relates to:** `2026-07-03_resolution/notes_ui_scaling_and_command_card.md`, `2026-07-03_resolution/canvas_resize_blast_radius.md`, `2026-07-03_resolution/refactor_camera.md`, `2026-07-03_resolution/resolution_and_display_settings.md`, `combo_score_relocation.md` (sibling — the score/combo content that lives inside this panel), `minimap_groundwork.md` (sibling — the minimap widget that lives inside this panel), `notes/2026-07-08_large-scale-stress-test/scaling_architecture_notes.md` (this UI needs to stay legible and cheap at the 400-unit scale that doc is stress-testing)

---

## The Core Design Decisions, Up Front

1. **Three-zone horizontal bar, mirroring StarCraft exactly:** minimap (left) → selection/unit info panel (middle) → command card (right), anchored to the bottom of the screen.
2. **This commits to "Option B"** from `notes_ui_scaling_and_command_card.md` — permanent, reserved canvas space, not an overlay on top of the existing world view. That doc left this undecided on purpose; a command card with a real minimap, portraits, and a button grid needs dedicated space that isn't fighting the world view for visibility, which is exactly the case that doc said would eventually tip the decision toward Option B.
3. **There are two independently-motivated reasons to resize the canvas already in flight — do them together, once.** `canvas_resize_blast_radius.md` already audits growing the base canvas purely to show more units on screen without more zoom-out. This doc's need for a reserved command-card strip is a *second*, separate reason to touch the same setting. Resizing twice means redoing UI math twice (and redoing `combo_score_relocation.md`'s slide-animation numbers twice).

   **Decided and committed 2026-07-13: `960×540` total canvas.** This is already live in `project.godot` (`window/size/viewport_width=960`, `window/size/viewport_height=540`). It's a clean `2×` multiple of the original `480×270` in both axes — an even cleaner ratio than the `1.3333×` originally sketched here, so `canvas_resize_blast_radius.md`'s "scaling shortcut" for the other four UI files simplifies to **new value = old value × 2**. The final split, per the StarCraft-style bottom bar mocked up alongside this decision:
   - **World-view portion: `960×414`** (960 wide, 540 − 126 tall).
   - **Reserved command-card strip: `960×126`**, anchored to the bottom.
   - Strip's internal three-zone widths (sum to 960): **Minimap `126×126`** (left) → **Selection panel `514×126`** (middle) → **Command card `320×126`** (right).

   This also finalizes something left open above: the strip height is **not** a first-draft guess anymore (960×540's 126px remainder), and it isn't a coincidence — 126 doubles as a clean minimap width/height too, so the minimap panel is exactly square with no leftover margin to eyeball.
4. **The camera needs a real, small change here — this is not a zero-cost decision.** `refactor_camera.md`'s own Option B section already flagged this precisely: *"the portion of the canvas actually available to the camera would need to become 'canvas height minus the reserved command-card strip,' not the full canvas height... it's just changing what `set_camera_parameters()` treats as the visible game area."* Budget for this as a small, explicit change to `Camera.gd`'s height/bounds calculation — not "the camera doesn't care about UI," which is only true for the plain window-resize case `resolution_and_display_settings.md` covers, not this one.
5. **V1 command card content is intentionally small, because there's no ability/build/train backend yet.** A repo-wide check turned up no ability, training, or build-queue system anywhere — units currently only receive Move/Attack-Move/Patrol/Hold/Stop via direct keyboard input in `Player.gd`. So v1 scope is a static button grid that mirrors those five existing commands, not a StarCraft-style per-unit ability grid. A real ability/build system is a separate, future feature — don't scope-creep it into this doc.

---

## Background

### Where this lives today, structurally

`Player.tscn` already has a `CanvasLayer` holding two sibling UI scenes:

```
[node name="CanvasLayer" type="CanvasLayer" parent="." unique_id=431333102]
[node name="PauseMenu" parent="CanvasLayer" ...]
[node name="ScoreHUD" parent="CanvasLayer" ...]
```

(`Player.tscn:27-32`) The new command card panel is a third sibling here — `CommandCardUI`, instanced alongside `PauseMenu` and `ScoreHUD`. This keeps it consistent with the existing per-player UI pattern (each `Player` node — including ones representing remote players in multiplayer — has its own full UI stack, gated by multiplayer authority; see below).

### Selection data already available

`Player.gd` already tracks the exact thing a "selection panel" needs to display:
- `selected: Array` — the currently selected `Unit` instances (`Player.gd:14`)
- `weakref_selected: Array` — weakref-safe version used for movement grouping (`Player.gd:15`)

No new selection-tracking needs to be built — the panel just reads `Player.selected`.

### Unit data available for a portrait/info display — one small gap

`Unit.gd` exposes `player_id`, `selected`, `active_commander`, and a `stats: UnitData` resource. `UnitData` (`resources/UnitData.gd`) currently only has:

```gdscript
@export var movement_speed: float
@export var attack_range: float
@export var damage: float
@export var max_health: float
@export var score_bounty: float
```

There's no display name or icon field. To show a unit portrait + name in the selection panel (the middle StarCraft-style zone), you'll want to add something like `@export var display_name: String` and `@export var icon: Texture2D` to `UnitData` — a small, additive prerequisite, not a redesign of the resource. Current HP can come from the unit's existing `HealthComponent` directly; no new field needed there.

### Multiplayer visibility — reuse the existing pattern, don't reinvent it

`ScoreHUD` and (per `refactor_camera.md`'s recommended fix) the camera both gate per-player visibility/control the same way, in `Player.gd:_ready()`:

```gdscript
if $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id():
    score_hud.set_should_be_visible(true)
else:
    score_hud.set_should_be_visible(false)
```

The new `CommandCardUI` needs the identical gate — a remote player's command card shouldn't render or react to your input on your own screen, exactly like their score HUD already doesn't.

---

## What to Build

### 1. The combined canvas resize

- `project.godot`: `window/size/viewport_width=960`, `window/size/viewport_height=540` — **already applied** (confirmed in the current project file). What's still outstanding is everything downstream of that setting, below.
- Apply `canvas_resize_blast_radius.md`'s full fix list for the *other* four UI files it audited (`TitleScreen.tscn`, `MultiplayerSetup.tscn`, `PauseMenu.tscn`, `OptionsScreen.tscn`) — that doc now has the literal final offset values computed for each (updated 2026-07-16, since the ×2 committed here made the math concrete), so this is copy-paste work, not math to redo. Still not applied as of 2026-07-16 — confirmed by reading all four scene files, still at their original 480×270-era offsets. Those files are unaffected by anything in *this* doc and don't need anything different from what that doc already specifies.
- **Do not** apply that audit's specific `ScoreHUD.tscn`/`ScoreHUD.gd` fix (a mechanical ×2 rescale of the old top-left/top-right resting positions in place). Per `combo_score_relocation.md`'s 2026-07-13 update, `ScoreHUD`'s elements are being repositioned within the *top* of the screen (Combo moves from top-right to top-left, joining Score) — a real reposition, not a rescale-in-place. Don't do both.

### 2. `Camera.gd`'s usable-height adjustment

Per Core Decision 4 above: `set_camera_parameters()` (and the rest of `Camera.gd`'s height/bounds math) needs to treat the camera's usable viewport height as `viewport_size.y` minus the reserved strip height — **126px**, not the full `viewport_size.y` (960×540, giving a `960×414` usable world-view area). This fix is genuinely not done yet, not just undocumented — confirmed by reading the current code.

**Updated 2026-07-17 — read `viewport_size`'s source carefully before subtracting from it, a real bug was just found and fixed here.** This doc previously cited `Camera.gd:25` as `viewport_size = get_viewport().size`; that line number and that exact call are both stale now. `Camera.gd`'s `_ready()`/`_on_viewport_size_changed()` now read `viewport_size = get_window().content_scale_size` instead, following a fix confirmed working 2026-07-17 (full writeup in `2026-07-03_resolution/camera_pan_regression_and_options_ux.md`). The distinction matters directly for *this* feature, not just as trivia: `get_viewport().size` turned out to silently track the real OS window size rather than the fixed design resolution — invisible the whole time canvas size and window size happened to always match, but a real, confirmed bug (broken panning, offset box selection) the instant a player picked a different window size via `resolution_and_display_settings.md`'s feature. Had the 126px strip subtraction been implemented against the old, buggy value, "usable height" would have silently ballooned or shrunk any time a player changed their window size or went fullscreen — a second, command-card-specific symptom of the same root bug, avoided only because the fix landed first. **Build this subtraction on top of `content_scale_size` (already fixed), not on `get_viewport().size`** — if you ever see `get_viewport().size` reappear in `Camera.gd`, that's a regression, not a style choice. Do this alongside — not instead of — the resize-signal handling `refactor_camera.md` already recommends adding, since both touch the same recalculation path.

### 3. `CommandCardUI.tscn` — the panel shell

A `Control`, anchored to the bottom of the canvas (`anchor_top = 1.0`, `anchor_bottom = 1.0`, fixed pixel height matching the reserved strip — per `notes_ui_scaling_and_command_card.md`'s guidance to use real anchors here, not raw offsets like `ScoreHUD.tscn` originally did). Inside it, a single `HBoxContainer` splitting into three children, with the widths committed per Core Decision 3:

```
CommandCardUI (Control, bottom-anchored, 960 wide, 126 tall)
└── HBoxContainer
    ├── MinimapPanel   (126 x 126 — exactly square, see minimap_groundwork.md)
    ├── SelectionPanel (514 x 126 — fills remaining middle space)
    └── CommandCard    (320 x 126 — fixed width, right-aligned)
```

Instanced as a new sibling under `Player.tscn`'s `CanvasLayer`, alongside `PauseMenu` and `ScoreHUD` (see Background above).

### 4. `SelectionPanel` — v1 content

- If `Player.selected` is empty: show nothing (or a placeholder "no selection" state).
- If one unit is selected: show its portrait (`UnitData.icon`, once added — see Background), `display_name`, and current HP (read from that unit's `HealthComponent`).
- If multiple units are selected: show the first unit's portrait plus a `"+N more"` count — this is the standard RTS convention (StarCraft, Age of Empires) for multi-unit selection and is a reasonable v1 stopping point; a full multi-unit portrait row is a nice-to-have polish pass, not required for v1.

### 5. `CommandCard` — v1 content

A small grid of buttons — Attack-Move, Patrol, Hold, Stop — each of which, on press, does exactly what pressing that hotkey already does: sets `Player.pending_command_type` (for Attack-Move/Patrol, which wait for a follow-up click) or directly queues the command (for Hold/Stop, which apply immediately — see `Player.gd:_read_and_queue_command()`'s `KEY_H`/`KEY_S` branches). **Reuse the existing command-issuing code paths — don't build a second way to issue these same four commands.** The cleanest way to do this: refactor the keyboard `match` branches in `_read_and_queue_command()`/`_read_shift_command()` into small named functions (e.g. `_set_pending_attack_move()`, `_issue_hold()`) that both the keyboard handler and the new buttons call, rather than duplicating the command-construction logic in two places.

**This is the same refactor `minimap_groundwork.md` needs for click-to-issue-command support** — that doc extracts a `_queue_command_at_world_position()` helper from this same duplicated logic so minimap clicks can issue commands without a fake screen-space mouse event. Do both extractions together, as one pass through `Player.gd`'s command-issuing code, rather than refactoring it twice for two sibling features.

### 6. Multiplayer authority gate

Same pattern as Background's `ScoreHUD` example — gate `CommandCardUI`'s visibility/interactivity on `$MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id()` in `Player.gd:_ready()`.

---

## Common Mistakes to Avoid

**Resizing the canvas twice** — once for `canvas_resize_blast_radius.md`'s "more units visible" motivation, then again later for this panel's reserved strip. Per Core Decision 3, combine both into one target shape now.

**Assuming the camera needs zero changes because `resolution_and_display_settings.md` said so.** That doc's "camera needs no changes" finding is specific to the plain window-resize case (OS window bigger, internal canvas unchanged). Reserving canvas space for this panel is a different case — the *internal design canvas* itself is growing, which `refactor_camera.md` already flagged as requiring a small, deliberate camera change. Don't conflate the two.

**Inventing a new ability/command system for v1.** There's no build/train/ability backend today. The command card's job in this pass is to expose the *existing* five commands as clickable buttons, not to design a new gameplay system. That's real future work, scoped separately.

**Duplicating command-issuing logic between the keyboard handlers and the new buttons.** Refactor the existing `match` branches into shared named functions first, then call them from both places.

**Forgetting the multiplayer authority gate.** Every `Player` node (including ones representing remote players) gets a full `CommandCardUI` instance — without the gate, you'd see and be able to interact with other players' command cards.

**Nesting `ScoreHUD` inside this new panel scene.** See `combo_score_relocation.md` — keep it a sibling, not a child, so `Player.gd`'s `$CanvasLayer/ScoreHUD` path and `GameManager.gd`'s several `player.score_hud.*` call sites don't need to change.

---

## Implementation Steps

1. ~~Finish `2026-07-03_resolution/refactor_camera.md`'s `make_current()` fix~~ — **the code fix is confirmed in place** as of 2026-07-16 (`Player.gd:42`, gated on multiplayer authority, plus the related `get_screen_center_position()` coordinate fix at all seven call sites). What's still open is the **manual test pass**: a 2-client LAN session confirming it actually works hasn't been run yet as far as a code review can tell. Do that before building on top of this baseline — the code being in place isn't the same as it being verified.
2. Decide the final combined canvas shape (world size + reserved strip height) per Core Decision 3.
3. Update `project.godot`, then work through `canvas_resize_blast_radius.md`'s fix list for the four unrelated UI files.
4. Add the reserved-strip height subtraction to `Camera.gd`'s `set_camera_parameters()`/bounds math.
5. Add `display_name`/`icon` fields to `UnitData`, populate them for existing unit types (Lizardkin, Deathknight).
6. Build `CommandCardUI.tscn`'s three-zone shell, instanced as a new sibling under `Player.tscn`'s `CanvasLayer`.
7. Build `minimap_groundwork.md`'s minimap widget into the left zone.
8. Build `SelectionPanel` (middle zone) reading `Player.selected`.
9. Refactor the four keyboard command branches into shared named functions; build `CommandCard` (right zone) calling them.
10. Do `combo_score_relocation.md`'s repositioning once the panel's real dimensions exist.
11. Add the multiplayer authority gate to `CommandCardUI`, mirroring `ScoreHUD`'s pattern.
12. Manually verify on `stress_test_map.md`'s 400-unit map: panel renders correctly, doesn't overlap the world view, selection/command buttons work, and (with the profiler open) the new UI isn't a measurable frame-time cost.

---

## Definition of Done

- [ ] Combined canvas resize applied (world size + reserved strip), `canvas_resize_blast_radius.md`'s other four files fixed
- [ ] `Camera.gd` accounts for the reserved strip in its usable-height/bounds math
- [ ] `UnitData` has `display_name`/`icon`, populated for existing unit types
- [ ] `CommandCardUI.tscn` three-zone shell built and instanced per-player, anchored (not raw-offset) to the bottom strip
- [ ] `SelectionPanel` shows single- and multi-unit selection correctly
- [ ] `CommandCard` buttons issue the same four commands as their hotkeys, via shared code (no duplicated logic)
- [ ] Multiplayer authority gate in place — verified with a 2-client LAN session, same test methodology as `refactor_camera.md`
- [ ] Manually verified on the 400-unit stress test map with the profiler running
