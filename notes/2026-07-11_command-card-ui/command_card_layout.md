# Feature: Command Card UI (StarCraft-Style Bottom Panel)

**Status:** Not started (no `CommandCardUI`/`Minimap` scene or script exists anywhere in the repo — confirmed 2026-07-19) — but its prerequisites are now mostly clear of blockers. See "Status Check — 2026-07-19" below before starting; a few load-bearing details changed since this doc was first written, and it now has concrete code, not just an implementation sketch.
**Phase:** Phase 6, current phase — see `[[roadmap]]`/`resolution_and_camera_feature` memory; this is not off-roadmap side work (that framing below was accurate 2026-07-03, stale since).
**Relates to:** `2026-07-03_resolution/notes_ui_scaling_and_command_card.md`, `2026-07-03_resolution/canvas_resize_blast_radius.md` (now in `notes/completed/`), `2026-07-03_resolution/refactor_camera.md`, `2026-07-03_resolution/resolution_and_display_settings.md`, `combo_score_relocation.md` (sibling — the score/combo content, now confirmed **not yet implemented**, see below), `minimap_groundwork.md` (sibling — the minimap widget that lives inside this panel), `notes/2026-07-08_large-scale-stress-test/scaling_architecture_notes.md` (this UI needs to stay legible and cheap at the 400-unit scale that doc is stress-testing)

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

## Status Check — 2026-07-19 (verified by reading the current code, not re-reading old notes)

You asked for this pass because the resolution/blast-radius work is now done. Here's exactly what that means for this doc, confirmed file-by-file:

**Genuinely done, no more action needed:**
- `project.godot`: `960×540` canvas, `window/stretch/mode="viewport"` — live.
- `Camera.gd`: reads `get_window().content_scale_size`, not the buggy `get_viewport().size` — the 2026-07-17 fix is in place.
- `TitleScreen.tscn`, `MultiplayerSetup.tscn`, `PauseMenu.tscn`, `OptionsScreen.tscn`: all four confirmed converted to real anchors (`CenterContainer`-style center anchoring, bottom-left/bottom-right corner presets, full-rect backdrop) — not just mechanically doubled offsets. This is actually better than `canvas_resize_blast_radius.md`'s minimum bar ("mechanical ×2, anchors optional-but-recommended") — you did the anchor conversion, which is exactly the pattern this doc's Background section recommends reusing for the command card itself.

**Still outstanding — these are real prerequisites for what you're about to build, not nice-to-haves:**
1. **`Camera.gd`'s reserved-strip subtraction (Core Decision 4 / Step 4 below) is not done.** Confirmed by reading `_recalculate_view_limits()` today: it still computes `height = viewport_size[1] / zoom[1]` against the full `540`, with no subtraction for the panel's `126px`. This is the one piece of "camera needs a small change" that's specific to *this* feature (not the plain window-resize case, which needed nothing) — see the fully worked fix below.
2. **`ScoreHUD.tscn`/`ScoreHUD.gd` — `combo_score_relocation.md`'s repositioning is not applied.** Confirmed: `ScoreLabel` is still at `offset_left=40` (pre-doubling), `ComboLabel`/`ComboBackground`/`ComboBar` are still at their old top-*right* position (`offset_left≈369-370`), `ComboBar.fill_mode` is still `1`, and `_slide_combo_display()` still hardcodes `x=490.0`. Per `canvas_resize_blast_radius.md`'s own callout, that last one is a **currently-live visual bug**, not just stale-but-harmless: at the real 960-wide canvas, `x=490` is mid-screen, so triggering a combo pops the counter into view around the horizontal center and slides it the rest of the way, instead of entering from off-screen. This is independent of the command card (it doesn't block anything below), but it's the one piece of "resolution changes" that's genuinely unfinished, and it's cheap to knock out before or alongside the command card work — see `combo_score_relocation.md` for the full fix, unchanged from when it was written.
3. **`UnitData` has no `display_name`/`icon` fields yet.** Confirmed: `resources/UnitData.gd` only has `movement_speed`/`attack_range`/`damage`/`max_health`/`score_bounty`. Both `lizardkin.tres` and `deathknight.tres` exist as resource instances that'll need these populated once the fields exist.
4. **`Player.gd`'s command-issuing logic has *three* duplicated call sites, not two.** Both this doc and `minimap_groundwork.md` describe the refactor target as "`_read_and_queue_command()` and `_read_shift_command()`" — reading the current file shows a third: `_unhandled_input()`'s own top-level `MOUSE_BUTTON_LEFT` handler (the block that fires a pending command immediately and `return`s before the box-selection logic even runs) does the exact same screen-to-world conversion + `Command.new()` + `command_list.append()` pattern inline, a third time. The shared helper below accounts for all three.

Nothing here blocks starting the command card — items 1 and 3 are small and self-contained, item 2 is fully independent (do it whenever), item 4 is the refactor this doc already calls for, just scoped correctly now.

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

- `project.godot`: `window/size/viewport_width=960`, `window/size/viewport_height=540` — **done.**
- `canvas_resize_blast_radius.md`'s full fix list for the other four UI files it audited (`TitleScreen.tscn`, `MultiplayerSetup.tscn`, `PauseMenu.tscn`, `OptionsScreen.tscn`) — **done, confirmed 2026-07-19**, and done via real anchor conversions rather than the doc's fallback mechanical-×2 offsets. Nothing left here.
- `ScoreHUD.tscn`/`ScoreHUD.gd` — **not done, still outstanding.** Per `combo_score_relocation.md`'s 2026-07-13 update, `ScoreHUD`'s elements need repositioning within the *top* of the screen (Combo moves from top-right to top-left, joining Score) — a real reposition, not the mechanical ×2 rescale-in-place `canvas_resize_blast_radius.md` originally suggested for it. **Do not apply that rescale-in-place fix even now** — implement `combo_score_relocation.md`'s actual repositioning instead. See the Status Check above for why this is worth doing soon rather than leaving on the backlog.

### 2. `Camera.gd`'s usable-height adjustment

Per Core Decision 4 above: `_recalculate_view_limits()` needs to treat the camera's usable viewport height as `viewport_size.y` minus the reserved strip height — **126px**, not the full `viewport_size.y` (960×540, giving a `960×414` usable world-view area). **Confirmed still not done as of 2026-07-19** — the function currently reads:

```gdscript
func _recalculate_view_limits() -> void:
	_set_width(viewport_size[0] / zoom[0])
	_set_height(viewport_size[1] / zoom[1])
	_set_limits(0, 0, GameManager.map_width, GameManager.map_height)
```

Build the fix on top of `content_scale_size` (already fixed 2026-07-17, confirmed live) — not on `get_viewport().size`, which is what broke panning last time a canvas-size assumption baked into `Camera.gd` turned out to be narrower than it looked. A named constant, not a magic `126.0` inline, keeps it obviously tied to `command_card_layout.md`'s Core Decision 3 if that height ever changes:

```gdscript
const RESERVED_UI_STRIP_HEIGHT = 126.0

func _recalculate_view_limits() -> void:
	_set_width(viewport_size[0] / zoom[0])
	_set_height((viewport_size[1] - RESERVED_UI_STRIP_HEIGHT) / zoom[1])
	_set_limits(0, 0, GameManager.map_width, GameManager.map_height)
```

This alone gives the camera a correct *visible-span* (`width`/`height`, used by zoom and by `_fix_out_of_bounds_camera()`'s clamp math) that stops 126px short of the bottom of the screen, matching where the command card panel will actually sit. **One more thing this needs that the original doc didn't call out:** `_handle_mouse_movement()`'s bottom-edge-scroll check still compares the raw mouse position against the full `viewport_size.y`:

```gdscript
if local_mouse_position.y > viewport_size.y - threshold:
```

That's unaffected by the constant above (it's a separate check, not part of `_recalculate_view_limits()`), and it's a genuinely minor, low-priority quirk rather than a bug worth blocking on: it means hovering the very bottom `threshold`-px sliver of the command card panel itself (not the world view) would still trigger downward edge-scroll, since `_handle_mouse_movement()` polls raw mouse position every physics tick rather than reacting to input events the UI could consume. Worth a one-line fix later (`if local_mouse_position.y > (viewport_size.y - RESERVED_UI_STRIP_HEIGHT) - threshold:`, matching the world-view's actual bottom edge instead of the screen's), but not blocking — the panel's buttons/portraits will absorb the actual click, this only affects a few pixels of edge-scroll sensitivity.

### 3. `CommandCardUI.tscn` — the panel shell

A `Control`, anchored to the bottom of the canvas using Godot's "Bottom Wide" preset (`anchors_preset = 12`: `anchor_left=0, anchor_top=1, anchor_right=1, anchor_bottom=1`), with `offset_top = -126.0` to pull the top edge up by exactly the strip height and all other offsets at `0` — this is the same anchor-not-raw-offset pattern you already applied to the other four UI files in the blast-radius pass, extended to a new file instead of retrofitted onto an old one. Inside it, an `HBoxContainer` filling the full rect (`anchors_preset = 15`) with `theme_override_constants/separation = 0` (so the three children's widths sum exactly to 960 with no gaps), each child given a fixed `custom_minimum_size` and `size_flags_horizontal = 0` (don't let `HBoxContainer` stretch them past their minimum):

```
[gd_scene format=3]

[node name="CommandCardUI" type="Control"]
layout_mode = 3
anchors_preset = 12
anchor_left = 0.0
anchor_top = 1.0
anchor_right = 1.0
anchor_bottom = 1.0
offset_top = -126.0
offset_bottom = 0.0
grow_horizontal = 2
grow_vertical = 0

[node name="HBoxContainer" type="HBoxContainer" parent="."]
layout_mode = 1
anchors_preset = 15
anchor_right = 1.0
anchor_bottom = 1.0
grow_horizontal = 2
grow_vertical = 2
theme_override_constants/separation = 0

[node name="MinimapPanel" type="Control" parent="HBoxContainer"]
layout_mode = 2
size_flags_horizontal = 0
custom_minimum_size = Vector2(126, 126)

[node name="SelectionPanel" type="Control" parent="HBoxContainer"]
layout_mode = 2
size_flags_horizontal = 0
custom_minimum_size = Vector2(514, 126)

[node name="CommandCard" type="Control" parent="HBoxContainer"]
layout_mode = 2
size_flags_horizontal = 0
custom_minimum_size = Vector2(320, 126)
```

`MinimapPanel` is where `minimap_groundwork.md`'s `Minimap.tscn` gets instanced as a child (that doc's own `Control`/`Timer`/`_draw()` setup lives one level down — this shell just reserves the space). `SelectionPanel` and `CommandCard` get their own scripts, below.

Instanced as a new sibling under `Player.tscn`'s `CanvasLayer`, alongside `PauseMenu` and `ScoreHUD` (see Background above):

```
[node name="CommandCardUI" parent="CanvasLayer" instance=ExtResource("path/to/CommandCardUI.tscn")]
```

### 4. `SelectionPanel` — v1 content

First, the `UnitData` prerequisite from Background — confirmed still missing, add it:

```gdscript
# resources/UnitData.gd — add alongside the existing five @export vars
@export var display_name: String
@export var icon: Texture2D
```

Then populate `display_name`/`icon` on both existing resource instances, `resources/unit_data/lizardkin.tres` and `resources/unit_data/deathknight.tres` (open each in the Inspector, fill in the two new fields — `icon` needs a portrait texture to exist first; a placeholder rect/color is fine for v1 if real portrait art isn't ready).

`SelectionPanel.gd` reads `Player.selected` directly (no new selection-tracking, per Background) and rebuilds its display whenever selection changes:

```gdscript
extends Control

@onready var portrait_rect = $PortraitRect
@onready var name_label = $NameLabel
@onready var health_label = $HealthLabel
@onready var more_label = $MoreLabel

func update_from_selection(selected: Array) -> void:
	if selected.is_empty():
		visible = false
		return

	visible = true
	var first_unit = selected[0]
	if not is_instance_valid(first_unit):
		visible = false
		return

	portrait_rect.texture = first_unit.stats.icon
	name_label.text = first_unit.stats.display_name
	health_label.text = "%d / %d" % [first_unit.health_component.value, first_unit.health_component.max_value]

	if selected.size() > 1:
		more_label.visible = true
		more_label.text = "+%d more" % (selected.size() - 1)
	else:
		more_label.visible = false
```

- If `Player.selected` is empty: `update_from_selection` hides the whole panel.
- If one unit is selected: portrait (`stats.icon`), `stats.display_name`, and current/max HP straight off `HealthComponent` (it `extends ProgressBar`, so `value`/`max_value` are already the current/max HP — no new field needed, confirming Background's claim).
- If multiple units are selected: first unit's portrait plus a `"+N more"` label — standard RTS convention (StarCraft, Age of Empires), reasonable v1 stopping point. A full multi-unit portrait row is a nice-to-have polish pass, not required for v1.

**Wiring:** `Player.gd` needs to call `command_card_ui.selection_panel.update_from_selection(selected)` any time `selected` changes — i.e. at the end of `_execute_box_selection()`, in `_deselect_all()`, and in `_on_unit_died()`. This is the one place `Player.gd` needs a new outbound call (as opposed to the inbound signal wiring `minimap_groundwork.md` adds) — a plain function call, not a signal, since `Player` already owns the reference and there's no reason to decouple this one.

### 5. `CommandCard` — v1 content

A small grid of buttons — Attack-Move, Patrol, Hold, Stop — each of which, on press, does exactly what pressing that hotkey already does. **Reuse the existing command-issuing code paths — don't build a second way to issue these same four commands.**

**The `Player.gd` refactor, in full.** Per the Status Check above, there are three duplicated inline sites today, not two: the keyboard `match` blocks inside `_read_and_queue_command()` and `_read_shift_command()`, plus a third inline block at the top of `_unhandled_input()` that fires an already-pending command immediately on left-click. Pull the four commands' construction logic out into named functions that don't care *how* they were triggered:

```gdscript
func _arm_attack_move() -> void:
	pending_command_type = Command.Type.ATTACK_MOVE

func _arm_patrol() -> void:
	pending_command_type = Command.Type.PATROL

func _issue_hold() -> void:
	pending_command_type = Command.Type.NONE
	command_issued = Command.new(Command.Type.HOLD, Vector2.ZERO, Time.get_ticks_msec())
	command_list.append({"command": command_issued.to_dict(), "is_shift": false})

func _issue_stop() -> void:
	pending_command_type = Command.Type.NONE
	command_issued = Command.new(Command.Type.STOP, Vector2.ZERO, Time.get_ticks_msec())
	command_list.append({"command": command_issued.to_dict(), "is_shift": false})
```

Then update the three existing keyboard `match` branches to call these instead of inlining them (shown for `_read_and_queue_command()`; `_read_shift_command()`'s `KEY_A`/`KEY_P` branches change identically, its `KEY_H`/`KEY_S` branches push to `shift_command_queue` instead of `command_list` and are intentionally left as-is — a shift-queued Hold/Stop isn't something the v1 buttons need to support):

```gdscript
func _read_and_queue_command(event):
	if event is InputEventKey:
		match event.keycode:
			KEY_A:
				_arm_attack_move()
			KEY_P:
				_arm_patrol()
			KEY_H:
				_issue_hold()
			KEY_S:
				_issue_stop()
	elif event is InputEventMouseButton:
		...
```

`CommandCardUI.gd` (or a small `CommandCard.gd` on the right-zone node) wires its four buttons directly to these — no signal indirection needed here, since buttons live under the same `Player` node tree and a direct `@onready var player = get_node("../../..")`-style reference (or, cleaner, `Player.gd` connects the buttons' `pressed` signals itself in `_ready()`, the same way it'll connect the minimap's signals) works fine:

```gdscript
# In Player.gd's _ready(), alongside the minimap signal connections minimap_groundwork.md adds:
command_card_ui.command_card.attack_move_pressed.connect(_arm_attack_move)
command_card_ui.command_card.patrol_pressed.connect(_arm_patrol)
command_card_ui.command_card.hold_pressed.connect(_issue_hold)
command_card_ui.command_card.stop_pressed.connect(_issue_stop)
```

```gdscript
# CommandCard.gd — the right-zone Control, one Button per command
extends Control

signal attack_move_pressed
signal patrol_pressed
signal hold_pressed
signal stop_pressed

func _on_attack_move_button_pressed(): attack_move_pressed.emit()
func _on_patrol_button_pressed(): patrol_pressed.emit()
func _on_hold_button_pressed(): hold_pressed.emit()
func _on_stop_button_pressed(): stop_pressed.emit()
```

This mirrors `minimap_groundwork.md`'s "widget emits, `Player.gd` interprets" wiring pattern exactly, for the same reason: `CommandCard.gd` shouldn't need to know what a `Command.Type` is any more than `Minimap.gd` should need to know what a camera is.

**The world-position half of the refactor** (the part `_queue_command_at_world_position()` covers) is `minimap_groundwork.md`'s job, not this doc's — that helper handles the mouse-button `MOUSE_BUTTON_LEFT`/`MOUSE_BUTTON_RIGHT` branches (all three duplicated sites' *other* half, the part that needs a world position rather than just arming/firing a zero-position command). Do both extractions in one pass through `Player.gd` — they touch the same three functions.

### 6. Multiplayer authority gate

Same pattern as Background's `ScoreHUD` example — gate `CommandCardUI`'s visibility/interactivity on `$MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id()` in `Player.gd:_ready()`.

---

## Common Mistakes to Avoid

**Resizing the canvas twice** — once for `canvas_resize_blast_radius.md`'s "more units visible" motivation, then again later for this panel's reserved strip. Per Core Decision 3, combine both into one target shape now.

**Assuming the camera needs zero changes because `resolution_and_display_settings.md` said so.** That doc's "camera needs no changes" finding is specific to the plain window-resize case (OS window bigger, internal canvas unchanged). Reserving canvas space for this panel is a different case — the *internal design canvas* itself is growing, which `refactor_camera.md` already flagged as requiring a small, deliberate camera change. Don't conflate the two.

**Inventing a new ability/command system for v1.** There's no build/train/ability backend today. The command card's job in this pass is to expose the *existing* five commands as clickable buttons, not to design a new gameplay system. That's real future work, scoped separately.

**Duplicating command-issuing logic between the keyboard handlers and the new buttons.** Refactor the existing `match` branches into shared named functions first, then call them from both places. **Don't stop at two call sites** — `_unhandled_input()` has a third inline duplicate (the immediate-fire block at the top, before box-selection logic runs) that's easy to miss since it's not inside either of the two named functions this doc and `minimap_groundwork.md` originally called out.

**Forgetting the multiplayer authority gate.** Every `Player` node (including ones representing remote players) gets a full `CommandCardUI` instance — without the gate, you'd see and be able to interact with other players' command cards.

**Nesting `ScoreHUD` inside this new panel scene.** See `combo_score_relocation.md` — keep it a sibling, not a child, so `Player.gd`'s `$CanvasLayer/ScoreHUD` path and `GameManager.gd`'s several `player.score_hud.*` call sites don't need to change.

---

## Implementation Steps

Steps 1–3 below are all confirmed **done** as of 2026-07-19 — listed for continuity with the Definition of Done checklist, not because there's anything left to do:

1. ~~Finish `2026-07-03_resolution/refactor_camera.md`'s `make_current()` fix~~ — confirmed in place (`Player.gd:42`, gated on multiplayer authority, plus the `get_screen_center_position()` coordinate fix at all seven call sites). The 2-client LAN verification test is still the one open item here, tracked in `[[known_bugs_and_debt]]` — not something this feature needs to wait on, just don't assume it's been run.
2. ~~Combined canvas shape decided and applied~~ — `960×540` live in `project.godot`, confirmed.
3. ~~`canvas_resize_blast_radius.md`'s four-file fix list~~ — done, and done as real anchor conversions (not just doubled offsets) for all four: `TitleScreen.tscn`, `MultiplayerSetup.tscn`, `PauseMenu.tscn`, `OptionsScreen.tscn`.

Remaining work, in a sensible order (1 and 2 are small and independent, safe to do first or interleaved with anything else you're doing):

4. Add the `RESERVED_UI_STRIP_HEIGHT` subtraction to `Camera.gd`'s `_recalculate_view_limits()` — see the fully-worked diff above. Small, self-contained, no dependency on anything else in this list.
5. Add `display_name`/`icon` fields to `UnitData`, populate them for Lizardkin and Deathknight's `.tres` resources — see the fully-worked diff above. Also small and self-contained.
6. (Independent of everything else here — do whenever) Implement `combo_score_relocation.md`'s ScoreHUD repositioning, fill_mode flip, and slide-direction fix. Confirmed not yet done, and per `canvas_resize_blast_radius.md` the current slide-in is an active visual bug at the live canvas size, not just a stale-but-harmless leftover.
7. Build `CommandCardUI.tscn`'s three-zone shell (concrete anchor values above), instanced as a new sibling under `Player.tscn`'s `CanvasLayer`.
8. Do the `Player.gd` refactor as one pass: extract `_arm_attack_move()`/`_arm_patrol()`/`_issue_hold()`/`_issue_stop()` (this doc, above) *and* `_queue_command_at_world_position()` (`minimap_groundwork.md`) together, since both touch the same three duplicated call sites (`_read_and_queue_command()`, `_read_shift_command()`, and the inline block in `_unhandled_input()`).
9. Build `minimap_groundwork.md`'s minimap widget into `MinimapPanel`.
10. Build `SelectionPanel.gd` (middle zone) reading `Player.selected` — code above. Wire `Player.gd` to call `update_from_selection()` from `_execute_box_selection()`, `_deselect_all()`, and `_on_unit_died()`.
11. Build `CommandCard.gd` (right zone) emitting the four button signals; connect them in `Player.gd._ready()` to the four functions from step 8.
12. Add the multiplayer authority gate to `CommandCardUI`, mirroring `ScoreHUD`'s pattern (`Player.gd:_ready()`).
13. Manually verify on `stress_test_map.md`'s 400-unit map: panel renders correctly, doesn't overlap the world view, selection/command buttons work, and (with the profiler open) the new UI isn't a measurable frame-time cost.

---

## Definition of Done

- [x] Combined canvas resize applied (world size + reserved strip), `canvas_resize_blast_radius.md`'s other four files fixed — confirmed 2026-07-19, done via real anchors
- [ ] `Camera.gd` accounts for the reserved strip in its usable-height/bounds math — confirmed still outstanding 2026-07-19
- [ ] `UnitData` has `display_name`/`icon`, populated for existing unit types — confirmed still outstanding 2026-07-19
- [ ] *(Independent, do anytime)* `combo_score_relocation.md`'s ScoreHUD repositioning — confirmed still outstanding 2026-07-19, and its slide-in animation is a currently-live visual bug, not just backlog
- [ ] `CommandCardUI.tscn` three-zone shell built and instanced per-player, anchored (not raw-offset) to the bottom strip
- [ ] `Player.gd`'s command-issuing logic refactored into shared named functions at all three duplicated call sites (`_read_and_queue_command()`, `_read_shift_command()`, `_unhandled_input()`'s inline block) — no duplicated logic left
- [ ] `SelectionPanel` shows single- and multi-unit selection correctly
- [ ] `CommandCard` buttons issue the same four commands as their hotkeys, via the shared functions above (no duplicated logic)
- [ ] Multiplayer authority gate in place — verified with a 2-client LAN session, same test methodology as `refactor_camera.md`
- [ ] Manually verified on the 400-unit stress test map with the profiler running
