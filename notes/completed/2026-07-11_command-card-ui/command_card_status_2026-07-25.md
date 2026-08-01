# Command Card UI — Status Check & Developer Notes (2026-07-25)

**Purpose:** `command_card_layout.md` has served its purpose as the original design/implementation guide, but after several revision passes it's hard to read against the current state of the project. This doc replaces it as the up-to-date reference: a from-scratch audit of what's actually implemented (verified by reading the code, not by trusting the old doc's own status claims), plus a running log of issues/ideas the developer noticed while doing the implementation work, evaluated one at a time.

**Relates to:** `command_card_layout.md` (superseded by this doc's audit section — keep the old doc around for historical design rationale, don't delete it), `minimap_groundwork.md` (next up, not started), `notes/notes_multiplayer.md` / `general_feedback.md` (multiplayer damage-authority rework, referenced in Note 1 below).

---

## Part 1 — Audit: `command_card_layout.md`'s Definition of Done, verified against current code

Confirmed by reading `Camera.gd`, `Player.gd`, `CommandCardUI.tscn`/`.gd`, `CommandCard.gd`, `SelectionPanel.gd`, `UnitData.gd`, `ScoreHUD.gd`/`.tscn` directly — not by re-reading the old doc's claims. Git history note: the last commit touching this feature is `4882e6a`, message *"Command Card is 'Done', but I need to test it out. More changes to be made in the future, as well."* — i.e. the developer's own commit flagged this as unverified, which matches what the audit found.

### The headline finding: the command card buttons don't work yet

`CommandCard.gd` defines `_on_move_button_pressed()` etc., and `Player.gd` correctly connects `CommandCard`'s own custom signals (`move_pressed`, `attack_move_pressed`, ...) to `_issue_move_command()` etc. But **nothing connects the actual `TextureButton.pressed` signal to those `_on_*_pressed()` handlers** — no `[connection]` block in `CommandCardUI.tscn`, no `_ready()` in `CommandCard.gd` to wire it in code. In Godot 4, a method named `_on_move_button_pressed` does not auto-connect just by naming convention; that only happens via an explicit signal connection (editor-generated or in code), and neither exists here.

**Practical consequence:** clicking any of the five command-card buttons currently does nothing. The hotkeys (M/A/P/H/S) work fully and correctly drive the toggled-visual feedback via `set_armed_command()` — so the keyboard-driven half of the loop works, but button-click → command is a dead link. This is the kind of gap that looks correct on a `Player.gd`-only read (all its logic is right) and only surfaces by tracing the signal graph to the scene file's `[connection]` blocks.

**Fix:** in `CommandCard.gd`, add a `_ready()` that connects each button's `pressed` signal to its handler, e.g.:
```gdscript
func _ready() -> void:
	move_button.pressed.connect(_on_move_button_pressed)
	attack_move_button.pressed.connect(_on_attack_move_button_pressed)
	patrol_button.pressed.connect(_on_patrol_button_pressed)
	hold_button.pressed.connect(_on_hold_button_pressed)
	stop_button.pressed.connect(_on_stop_button_pressed)
```
(Note: `hold_button`/`stop_button` `@onready var`s are currently commented out in `CommandCard.gd` — uncomment them too, they're needed here.)

### Full item-by-item verdicts

| Definition of Done item | Verdict | Detail |
|---|---|---|
| Combined canvas resize + 4-file blast-radius fix | **Done** | `project.godot`: 960×540, `stretch/mode="viewport"` confirmed |
| `Camera.gd` accounts for reserved strip | **Not done** | `RESERVED_UI_STRIP_HEIGHT` constant declared (`Camera.gd:22`) but unused — both intended call sites (`_recalculate_view_limits()`, edge-scroll check) still have the fix commented out, full height still used live. See "Camera.gd — two fixes needed" below. |
| `UnitData` has `display_name`/`icon`, populated | **Done** | Both fields added; `lizardkin.tres` has a real icon (`Lizardkin_Icon.png`), `deathknight.tres` uses the generic placeholder (`dummy.png`) — acceptable for v1 per the original doc |
| ScoreHUD repositioning (`combo_score_relocation.md`) | **Not done** | Combo still top-right, `fill_mode` still `1`, `_slide_combo_display()` still hardcodes `x=490.0` — confirmed still a live visual bug at the real 960-wide canvas (pops in mid-screen instead of sliding from off-screen) |
| `CommandCardUI.tscn` shell built/instanced, anchored | **Done**, minor deviations | Zone sizes (126/514/320 × 126) match exactly; zones are typed `HBoxContainer` rather than plain `Control` (harmless); instanced correctly as a `CanvasLayer` sibling of `PauseMenu`/`ScoreHUD` |
| `Player.gd` refactor: `_arm_*`/`_issue_*` + `_queue_command_at_world_position()`, no duplication at 3 call sites | **Partially done** | Arm/issue functions exist (named `_issue_move_command()` etc. rather than the doc's `_arm_move()` — functionally equivalent, just different names). `_set_pending_command_type()` setter exists and is correctly routed through every write site, confirmed at all of them. The world-position half (`_queue_command_at_world_position()`) does **not** exist yet — correctly deferred, since that's `minimap_groundwork.md`'s job, not this doc's. All three duplicated inline sites (`_read_and_queue_command()`, `_read_shift_command()`, `_unhandled_input()`) still do their own screen-to-world conversion inline, as expected until the minimap work lands. |
| `SelectionPanel` shows single/multi selection correctly | **Done**, logic-verified | Matches the spec's `update_from_selection()` almost verbatim; wired at all 3 required call sites (`_deselect_all()`, `_execute_box_selection()`, `_on_unit_died()`). See Note 1 below for a real gap: doesn't live-update on damage while a unit stays selected. |
| `CommandCard` buttons issue same commands as hotkeys | **Not done** | See headline finding above — buttons aren't connected to anything |
| `Move` hotkey (`M`) arms `Command.Type.MOVE` | **Done** | Wired in both `_read_and_queue_command()` and `_read_shift_command()` |
| Move/Attack-Move/Patrol buttons stay pressed while armed, un-press on resolve/cancel | **Partially done** | The sync mechanism (`_set_pending_command_type()` + `CommandCard.set_armed_command()`) is correctly built and works when arming happens via keyboard — but since button clicks don't fire yet, a user can't trigger this by clicking in the first place |
| Placeholder button art (5 commands × 3 states, 64×42, no dead space) | **Not done** | Reusing unrelated existing project textures (`boulder.png`/`grass.png`); buttons are 42×42, not 64×42 (leaves visible dead space in the 320px-wide zone: 5×42=210px vs. the intended 5×64=320px) |
| Hotkey-letter overlay visible, `mouse_filter=2` confirmed | **Partially done** | Labels with correct letters (M/A/P/H/S) exist, but `mouse_filter = 2` is **not set** on any of them — exactly the click-swallowing risk the original doc called "not optional" |
| Multiplayer authority gate on `CommandCardUI` | **Not done** | No equivalent to `ScoreHUD.set_should_be_visible()` exists for `CommandCardUI` at all; button-signal connections in `Player.gd:_ready()` run unconditionally, outside the authority `if`/`else`. As-is, every remote player's command card would be visible and interactive on your own screen. |
| Manually verified on 400-unit stress map w/ profiler | **No evidence found** | Consistent with the "need to test it out" commit message |

### `Camera.gd` — two fixes needed, one has a latent bug waiting in it

Both intended fixes are present only as comments:
```gdscript
# Camera.gd:126-130
func _recalculate_view_limits() -> void:
	_set_width(viewport_size[0] / zoom[0])
	# _set_height(viewport_size[1] - RESERVED_UI_STRIP_HEIGHT / zoom[1])
	_set_height(viewport_size[1] / zoom[1])
	_set_limits(0, 0, GameManager.map_width, GameManager.map_height)
```
**The commented-out line has a latent operator-precedence bug** — GDScript evaluates `/` before `-`, so as written it would compute `viewport_size[1] - (RESERVED_UI_STRIP_HEIGHT / zoom[1])`, not the intended `(viewport_size[1] - RESERVED_UI_STRIP_HEIGHT) / zoom[1]`. Uncommenting it as-is would silently produce a slightly-wrong (zoom-dependent) usable height rather than the correct one. Needs parentheses added at the same time it's uncommented:
```gdscript
_set_height((viewport_size[1] - RESERVED_UI_STRIP_HEIGHT) / zoom[1])
```
Same "planned but not applied" pattern in the edge-scroll check (`Camera.gd:93-94`):
```gdscript
# if local_mouse_position.y > (viewport_size.y - RESERVED_UI_STRIP_HEIGHT) - threshold:
if local_mouse_position.y > viewport_size.y - threshold:
```
This one's parenthesization is already correct in the comment — just needs uncommenting.

### What's genuinely solid

The `_set_pending_command_type()` setter, `SelectionPanel`'s selection-display logic, `UnitData`'s new fields, the `Move` hotkey, and the scene shell/anchoring all match the original design closely and are correctly implemented. The gaps above are concentrated in exactly the places the original doc called "small, self-contained, do anytime" (camera strip, ScoreHUD, multiplayer gate) plus one wiring gap in the feature's actual headline interaction (button clicks).

---

## Part 2 — Developer Notes (evaluated one at a time)

### Note 1 — Selected units' health doesn't update in real time; is this tangled up with the multiplayer damage rework?

> "If you have units selected, when they take damage, the damage values aren't updated, I would like the units health to get updated in real time... but I'm wondering if this feeds into the damage rework that we have talked about for Multiplayer. This is maybe a bigger rework."

**Root cause, confirmed:** `SelectionPanel.update_from_selection()` is only called on selection *change* (`_deselect_all()`, `_execute_box_selection()`, `_on_unit_died()` — all three confirmed in Part 1's audit). Nothing calls it when a still-selected unit takes damage, so the panel goes stale until reselected.

**This is a small, separable fix — not the multiplayer rework.** `HealthComponent extends ProgressBar` (`HealthComponent.gd:1`), and Godot's built-in `Range` (which `ProgressBar` extends) automatically emits `value_changed(new_value)` any time `.value` is set — including the plain `value -= damage_value` in `receive_damage()` (`HealthComponent.gd:9-11`). No new signal needs to be invented. `SelectionPanel` just needs to connect to the currently-displayed unit's `health_component.value_changed` inside `update_from_selection()` (updating the health label on that signal), and disconnect from the previously-displayed unit first so connections don't accumulate across reselections.

**The multiplayer item you're thinking of is a different, already-tracked problem:** `HealthComponent.receive_damage` being `@rpc("any_peer", ...)` instead of `"authority"` (tracked in `notes/notes_multiplayer.md` and `general_feedback.md` item 11 — the fix is a host-validated request/apply RPC flow, scoped "before Phase 6"). That's about *who's allowed to apply damage and whether it's validated*, not about *whether the UI reflects the current value*. Whichever authority model eventually lands, `value -= damage_value` still fires `value_changed` identically — so the live-update fix doesn't need to wait for, or be bundled into, the multiplayer rework.

**Recommendation:** do this now, as its own small fix — it's unrelated in scope to the multiplayer damage-authority rework and shouldn't get stuck behind it.

### Note 2 — Applying the `RESERVED_UI_STRIP_HEIGHT` subtraction broke box selection's Y-axis; reverted for now since the panel is currently transparent

> "For the box selection, I realized that if you change `_recalculate_view_limits` to subtract the threshold, then the box selection is off with regards to the Y-axis. I actually undid that change, because with how the command card is currently rigged up, it's transparent so you can actually still see that part of the map - so I think it's okay to have box selection there. I think this is something that could change with player feedback though."

**Root cause, confirmed:** every screen-to-world conversion in `Player.gd` (`_start_box_selection`, `_finalize_box_selection`, `_read_and_queue_command`, `_read_shift_command`, `_unhandled_input` — 7 call sites total) uses `camera.midpoint`, which is `Vector2(width/2.0, height/2.0)` (`Camera.gd:123-124`). `width`/`height` are the *same* variables `_recalculate_view_limits()` sets and that `_fix_out_of_bounds_camera()`'s pan/zoom-limit clamp math also reads — one pair of variables is doing two distinct jobs:
1. **Pan/zoom-limit bookkeeping** (how far the camera can scroll before hitting the map edge) — this is what `RESERVED_UI_STRIP_HEIGHT` is actually meant to correct.
2. **Screen-to-world coordinate conversion** (`midpoint` needs to be the true on-screen pixel location of the camera's center, in the same space `event.position` is measured in). The camera still renders the full 540px-tall viewport — the command card is drawn on top of it, not clipping it — so this calculation needs the *unadjusted* height.

Subtracting the strip height from the shared `height` fixes job 1 but corrupts job 2: `midpoint.y` shrinks, so every screen-to-world conversion (box selection included) comes out Y-offset. This is a real architectural coupling, not a fluke — any future attempt to apply the strip subtraction as originally written will hit the identical bug.

**On "it's okay because the panel's transparent":** confirmed by reading `CommandCardUI.tscn` — there is no `Panel`/`ColorRect`/`StyleBox` background anywhere in the scene, just bare `Control`/`HBoxContainer` nodes. The transparency is the default appearance of a panel that hasn't gotten background art yet, not a deliberate design choice. So "this could change with player feedback" undersells it slightly — it will almost certainly change once real button art and a background panel are added (per `command_card_layout.md`'s original placeholder-art plan), at which point box-selecting through an opaque bar would be a real, visible problem, and the camera's scroll limits genuinely should reserve that space.

**Recommended real fix, for whenever this gets revisited:** stop overloading one `height` field for both purposes. Keep `_set_camera_midpoint()` computing off the true, unadjusted viewport height so screen-to-world conversions stay correct, and apply `RESERVED_UI_STRIP_HEIGHT` only to a separate value used by `_fix_out_of_bounds_camera()`'s clamp math (e.g. a distinct `pan_height` alongside `height`, rather than one variable meaning two things).

**Current status:** correctly reverted for now — leaving box selection working correctly over the whole screen is the right call while the panel is still transparent placeholder art. Revisit once real background art lands.

### Note 3 — Future per-unit-type command cards (builders, buildings like Barracks/Graveyard); is the current architecture keeping the door open?

> "In the future, different units could have different command cards. I think the easiest example is attacking units versus builders - builders will need a command card that shows building option types. Buildings would have their own command cards ... so eventually, this is something I'd want to build out. Don't know if it's worth doing now (I only have attacking units), but at the very least I would like the architecture I have now to keep this in mind."

**Not a bug — an architecture forward-look, and there's one small piece worth doing now.** Today `CommandCard.gd` has one hardcoded signal per command (`move_pressed`, `attack_move_pressed`, `patrol_pressed`, `hold_pressed`, `stop_pressed`), each individually connected to its own handler in `Player.gd._ready()`. That's fine while every unit shares one universal command set, but it doesn't scale: a future Barracks (`train_lizardkin_pressed`, `train_deathknight_pressed`) or Graveyard would each need a new named signal, a new `@onready var`, a new connect line, and a new handler, in two files, per command, forever. Cheap to fix now (5 signals); costly to unwind later once code depends on the specific names.

**Recommended now, while the button-wiring is already being fixed (Part 1's headline finding — the buttons aren't connected to anything yet):** collapse the five named signals into one generic signal carrying the command as data, instead of writing the five-signal version for the first time.

```gdscript
# CommandCard.gd
extends Control

signal command_pressed(command_type: Command.Type)

@onready var move_button = $ButtonGridContainer/MoveButton
@onready var attack_move_button = $ButtonGridContainer/AttackMoveButton
@onready var patrol_button = $ButtonGridContainer/PatrolButton
@onready var hold_button = $ButtonGridContainer/HoldButton
@onready var stop_button = $ButtonGridContainer/StopButton

func _ready() -> void:
	move_button.pressed.connect(func(): command_pressed.emit(Command.Type.MOVE))
	attack_move_button.pressed.connect(func(): command_pressed.emit(Command.Type.ATTACK_MOVE))
	patrol_button.pressed.connect(func(): command_pressed.emit(Command.Type.PATROL))
	hold_button.pressed.connect(func(): command_pressed.emit(Command.Type.HOLD))
	stop_button.pressed.connect(func(): command_pressed.emit(Command.Type.STOP))

func set_armed_command(command_type: Command.Type) -> void:
	move_button.set_pressed_no_signal(command_type == Command.Type.MOVE)
	attack_move_button.set_pressed_no_signal(command_type == Command.Type.ATTACK_MOVE)
	patrol_button.set_pressed_no_signal(command_type == Command.Type.PATROL)
```

```gdscript
# Player.gd — replace the five separate .connect() calls in _ready() with one:
command_card_ui.command_card.command_pressed.connect(_on_command_card_pressed)

# New dispatcher function:
func _on_command_card_pressed(command_type: Command.Type) -> void:
	match command_type:
		Command.Type.MOVE:
			_issue_move_command()
		Command.Type.ATTACK_MOVE:
			_issue_attack_move_command()
		Command.Type.PATROL:
			_issue_patrol_command()
		Command.Type.HOLD:
			_issue_hold_command()
		Command.Type.STOP:
			_issue_stop_command()
```

Adding a sixth command later means one more button, one more `emit()` line, one more `match` branch — not a new signal threaded through two files.

**Explicitly deferred — do not build now:** an actual data-driven "which commands does this unit/building type expose" system (a `command_set` resource field, selection-aware button repopulation/re-rendering). No builder or building types exist yet to design that shape against. This also already lines up with `command_card_layout.md`'s Core Decision 7, which reserved 10 empty `GridContainer` slots specifically for "Phase 10's base-building/production/per-unit-ability system" — the eventual home for this is already anticipated in the current layout, just correctly not built yet. When Phase 10 arrives, the natural landing spot is a resource-driven command list per unit/building type, mirroring the existing `UnitData` pattern (`display_name`/`icon`/stats today, a `command_set` array later) — worth remembering as the shape to reach for rather than sketching out prematurely.

---

### Note 4 — Square command-card buttons (SC-style 3×3 / AoE-style 5×3 reference), and adding real backgrounds to Selection Panel / Command Card

> "I think the buttons in the command card should be squares, not rectangles ... For reference, Starcraft uses a 3x3 matrix, and Age of Empires uses a 5x3 matrix. I think all this is is a matter of resizing the command card, which will also impact the Selection Panel ... I also want to know - is there any way to put a background for the different panels?"

**Squares — the buttons already are square; the container around them wasn't updated to match.** Confirmed in `CommandCardUI.tscn:65` etc.: buttons are already `42×42`, not the original design doc's `64×42` spec. But `CommandCard`'s zone is still sized `320×126` (sized for the old rectangular spec), so `5 × 42 = 210px` leaves `110px` of dead space to the right of the button row. The fix is exactly what you guessed — resize `CommandCard` down to fit its already-square buttons exactly, and hand the freed width to `SelectionPanel`. Row/column count (5×3, matching the Age of Empires reference) is unchanged — this was already committed in `command_card_layout.md`'s Core Decision 7.

| Zone | Current | New |
|---|---|---|
| `MinimapPanel` | 126×126 | unchanged |
| `SelectionPanel` | 514×126 | **624×126** |
| `CommandCard` | 320×126 | **210×126** (5 × 42, exact fit) |

Three `custom_minimum_size` edits, no button/label changes needed:
```
# SelectionPanel node
custom_minimum_size = Vector2(624, 126)

# CommandCard node
custom_minimum_size = Vector2(210, 126)

# ButtonGridContainer node (inside CommandCard)
custom_minimum_size = Vector2(210, 126)
```

**Backgrounds — yes, via `PanelContainer`, with one structural wrinkle.** `SelectionPanel`/`CommandCard` are currently `HBoxContainer` — a pure layout container that draws nothing, which is why they're transparent (not a missing-texture accident). `PanelContainer` is the Godot-native "draw a themed `StyleBoxFlat` background behind my child" container — but it only overlaps a *single* child full-rect; it doesn't row-arrange multiple children the way `HBoxContainer` does.

- **`CommandCard` is a trivial swap** — it has exactly one child (`ButtonGridContainer`) today, so just retype it `HBoxContainer` → `PanelContainer`. No script changes; `CommandCard.gd`'s `$ButtonGridContainer/...` paths are untouched.
- **`SelectionPanel` needs one extra nesting level**, since its four children (`PortraitRectangle`/`NameLabel`/`HealthLabel`/`MoreLabel`) need to stay row-arranged. Retype `SelectionPanel` itself to `PanelContainer` (background only), and add a new `HBoxContainer` child (`Content`) to hold the four existing children, moved one level deeper:

```
[node name="SelectionPanel" type="PanelContainer" parent="HBoxContainer" unique_id=217373907]
custom_minimum_size = Vector2(624, 126)
layout_mode = 2
script = ExtResource("1_ku302")

[node name="Content" type="HBoxContainer" parent="HBoxContainer/SelectionPanel"]
layout_mode = 2

[node name="PortraitRectangle" type="TextureRect" parent="HBoxContainer/SelectionPanel/Content"]
custom_minimum_size = Vector2(126, 126)
layout_mode = 2
stretch_mode = 4

[node name="NameLabel" type="Label" parent="HBoxContainer/SelectionPanel/Content"]
layout_mode = 2

[node name="HealthLabel" type="Label" parent="HBoxContainer/SelectionPanel/Content"]
layout_mode = 2

[node name="MoreLabel" type="Label" parent="HBoxContainer/SelectionPanel/Content"]
visible = false
layout_mode = 2
```

```gdscript
# SelectionPanel.gd — only the four onready paths change (add "Content/"); update_from_selection() itself is untouched
extends PanelContainer

@onready var portrait_rect = $Content/PortraitRectangle
@onready var name_label = $Content/NameLabel
@onready var health_label = $Content/HealthLabel
@onready var more_label = $Content/MoreLabel
```

Once each is a `PanelContainer`, assign the actual visual via the Inspector's **Theme Overrides → Styles → Panel → New StyleBoxFlat** — best done live in-editor (color/border/corner-radius preview instantly) rather than hand-typed.

**Decide the Mouse Filter explicitly — this is the moment Note 2 flagged as "revisit once real background art lands."** `HBoxContainer`/`GridContainer` don't intercept mouse input by default, which is why box-selection currently reaches through these zones to the world underneath. Don't assume `PanelContainer`'s default behaves the same — explicitly set its **Mouse → Filter** property: **Stop** if clicking/dragging on the now-visually-solid panel should stop falling through to box-selection (the natural choice once there's a real background), or **Ignore** to deliberately keep click-through despite the visible background. Check in the editor rather than assuming either way.

---

### Note 5 — Foundational changes now to support rebindable keys later (accessibility, "non-negotiable" per developer, but not needed yet)

> "I saw in the notes that you mentioned that the hotkey labels wouldn't play nice with rebindable keys - I do think it's necessary for accessibility to have rebindable keys ... if it's possible to make foundational changes to help support rebindable keys in the future, I'm open to making those changes ... I'm of the opinion that they're 'non-negotiable'."

**Good news: `project.godot`'s Input Map already has named actions for all five commands** — `move` (M), `attack_move` (A), `patrol` (P), `hold` (H), `stop` (S) — plus `left_click`/`right_click`/`mouse_wheel_click`/`mouse_wheel_up`/`mouse_wheel_down`/`escape`/`shift`. These look purpose-built for exactly this. **But `Player.gd` doesn't read them for the command hotkeys** — `_read_and_queue_command()` and `_read_shift_command()` both do `match event.keycode: KEY_M: ...` (`Player.gd:311-323`, `243-261`), checking the literal physical key and bypassing the Input Map entirely. Meanwhile `shift`/`escape` in the same file (lines 83, 106, 110, 117) *do* correctly go through `Input.is_action_pressed(...)` — the action-based pattern is already used elsewhere in this exact file, just not applied to M/A/P/H/S.

**Concrete consequence today:** changing `move`'s binding in Project Settings → Input Map right now would do nothing — the game would keep responding to M regardless, since the code never consults that action. The Input Map is currently decorative for these five entries.

**This is the foundational fix — do now, small and self-contained.** Converting the two keycode-`match` blocks to check the existing actions makes all five hotkeys rebindable via Godot's built-in `InputMap` API (`action_erase_events()`/`action_add_event()`) with zero further changes to `Player.gd` — a future rebind system just edits the Input Map, and the game already listens correctly.

```gdscript
func _read_and_queue_command(event):
	if event is InputEventKey:
		if event.is_action_pressed("move"):
			_issue_move_command()
		elif event.is_action_pressed("attack_move"):
			_issue_attack_move_command()
		elif event.is_action_pressed("patrol"):
			_issue_patrol_command()
		elif event.is_action_pressed("hold"):
			_issue_hold_command()
		elif event.is_action_pressed("stop"):
			_issue_stop_command()
	elif event is InputEventMouseButton:
		var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				# If the pending command is NONE, then no action is needed.
				if pending_command_type != Command.Type.NONE:
					command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
					command_list.append({"command": command_issued.to_dict(), "is_shift": false})
					# Reset pending command type for future commands
					# pending_command_type = Command.Type.NONE
					_set_pending_command_type(Command.Type.NONE)
			MOUSE_BUTTON_RIGHT:
				# If we don't have a pending_command_type, make it a move command.
				if pending_command_type == Command.Type.NONE:
					# pending_command_type = Command.Type.MOVE
					_set_pending_command_type(Command.Type.MOVE)
				command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
				# Reset pending command type for future commands
				# pending_command_type = Command.Type.NONE
				_set_pending_command_type(Command.Type.NONE)
				command_list.append({"command": command_issued.to_dict(), "is_shift": false})
```

```gdscript
func _read_shift_command(event):
	if event is InputEventKey:
		if event.is_action_pressed("move"):
			_issue_move_command()
		elif event.is_action_pressed("attack_move"):
			_issue_attack_move_command()
		elif event.is_action_pressed("patrol"):
			_issue_patrol_command()
		elif event.is_action_pressed("hold"):
			# pending_command_type = Command.Type.NONE
			_set_pending_command_type(Command.Type.NONE)
			command_issued = Command.new(Command.Type.HOLD, Vector2.ZERO, Time.get_ticks_msec())
			shift_command_queue.append(command_issued.to_dict())
		elif event.is_action_pressed("stop"):
			# pending_command_type = Command.Type.NONE
			_set_pending_command_type(Command.Type.NONE)
			command_issued = Command.new(Command.Type.STOP, Vector2.ZERO, Time.get_ticks_msec())
			shift_command_queue.append(command_issued.to_dict())
	elif event is InputEventMouseButton:
		# If we're working with shift commands, we draw lines from the units to where the commands
		# are going. TODO: Put this in a separate function at some point.
		var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
		if previous_mouse_location == null:
			for unit in selected:
				#
				# TODO - We need a check to see if the unit is still valid.
				#        I ran into an error where the unit previously died.
				#
				select_draw.queue_shift_line(unit.position, event_position)
				select_draw.draw_shift_lines()
		else:
			select_draw.queue_shift_line(previous_mouse_location, event_position)
			select_draw.draw_shift_lines()
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				if pending_command_type != Command.Type.NONE:
					command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
					shift_command_queue.append(command_issued.to_dict())
				previous_mouse_location = event_position
				# Reset pending command type for future commands
				# For shift commands specifically it MIGHT be worth it to not
				# reset the pending_command_type for ease of queuing more shift
				# commands, but then that's inconsistent behavior so I'm not sure
				# about that.
				# pending_command_type = Command.Type.NONE
				_set_pending_command_type(Command.Type.NONE)
			MOUSE_BUTTON_RIGHT:
				if pending_command_type == Command.Type.NONE:
					# pending_command_type = Command.Type.MOVE
					_set_pending_command_type(Command.Type.MOVE)
				command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
				# Reset pending command type for future commands
				# pending_command_type = Command.Type.NONE
				_set_pending_command_type(Command.Type.NONE)
				shift_command_queue.append(command_issued.to_dict())
				previous_mouse_location = event_position
```

**Incidental behavior change worth knowing about, not a regression:** the original `match event.keycode:` has no `event.pressed` check, so it fires on both key-down *and* key-up (harmless today — re-arming an already-armed command is a no-op — but technically double-firing per press). `is_action_pressed()` only fires on the down-stroke, so this conversion also quietly tightens that up.

**Same unused-action gap exists for mouse buttons, if ever wanted:** `_unhandled_input()` checks `event.button_index == MOUSE_BUTTON_LEFT` directly (`Player.gd:83`) instead of the already-defined `left_click`/`right_click` actions — identical pattern, identical fix, relevant only if mouse-button remapping ever becomes a goal. Not urgent, just noting the parallel.

**Explicitly deferred — real, separate work, not needed now:** the actual rebind-UI screen (lets a player pick a new key, calls `InputMap.action_erase_events()`/`action_add_event()`), persisting custom bindings across sessions (natural home: `OptionsManager`, where other player-configurable settings already live), and making the hotkey-letter labels (`M`/`A`/`P`/`H`/`S`, hardcoded in `CommandCardUI.tscn`) read from the Input Map dynamically instead of being hardcoded text — `command_card_layout.md` already flagged that last one. Today's fix just ensures all of that has something correct to plug into later, instead of needing a second refactor first.

### Note 6 — Future work (mental note, not a spec): SC/AoE-style multi-unit selection grid, paginated, with live health bars; tab-cycling deferred further still

> "For the selection panel, when you select multiple units, I would like it to behave like it does in StarCraft / Age of Empires where you see a grid of the unit icons you have selected (and maybe up to 60 units per 'page' with different tabs / the option to scroll ... 36, 40, etc.) as well as some visual indicator of how healthy they are ... health bars ... would also need to be updated in real time. I would also like ... 'tab' to cycle through the different units, but that will be a 'down the road' item ... 'tabbing' isn't a concept that exists in the first place."

**Scope, correctly light-touch — this is the deferred polish pass `command_card_layout.md` already named and punted on for v1** ("a full multi-unit portrait row is a nice-to-have polish pass, not required for v1"). Today's single-portrait-plus-"+N more" `SelectionPanel` is exactly that v1 floor; this note gives the eventual real version its shape (paginated icon grid, ~36-40/page, per-unit health bars) without asking to build it now.

**Directly reusable once it's time:** per-icon health bars need the same live-update mechanism as Note 1's fix — connect to each displayed unit's `health_component.value_changed`, update on signal. Note 1's version is one connection for one displayed unit; this version is N connections for N visible grid icons, connected/disconnected as the visible page changes. Worth building Note 1's fix as a small reusable connect/disconnect helper (rather than one-off inline code specific to a single unit) so this doesn't re-solve "keep a health display in sync" from scratch later.

**Layout tension to keep in mind whenever this gets designed for real:** per Note 4, `SelectionPanel` is `624×126`. A 36-40 icon grid at any reasonable size is a meaningfully different shape than one 126×126 portrait plus a label row — likely wants its own dedicated space or display mode rather than just cramming more into the current panel. A real design question for later, not something to pre-solve now.

**Tab-cycling — your own scoping is right, nothing to add.** `Player.selected` is a plain `Array` with no "active index" concept today; cycling through it is naturally separate, later work once the grid UI exists to cycle *through*. Only worth noting that `selected`'s current array order would be the natural starting point for a "next" ordering, whenever this is picked up.

---

*(All 6 developer notes captured above.)*

---

## Part 3 — Consolidated Priority List

Folds Part 1's Definition-of-Done gaps together with the 6 developer notes into one ordered work plan, grouped by natural work session (same files, causally linked) rather than strictly by severity.

### Milestone A — Make the command card actually functional
Currently: clicking any button does nothing (Part 1 headline finding); hotkeys work but ignore the Input Map (Note 5). Same files, same pass:
1. Rewrite `CommandCard.gd` with the generic `command_pressed(command_type)` signal (Note 3) instead of five named signals — this both fixes the dead button wiring *and* gives future unit/building-specific command sets a scalable shape from the start, at no extra cost since `_ready()` is being written for the first time either way.
2. In the same `Player.gd` pass, convert `_read_and_queue_command()`/`_read_shift_command()`'s `KEY_M`-style `match` blocks to `event.is_action_pressed("move")`-style checks against the Input Map actions that already exist (Note 5) — makes all five hotkeys rebindable-ready with zero further code changes later.
3. Add the multiplayer authority gate to `CommandCardUI` (Part 1, Definition of Done) — small, and naturally sits in this same `Player.gd._ready()` editing session.

### Milestone B — Make the command card visually real
Triggered together because opaque backgrounds are what actually make Note 2's "box selection reaches through the transparent panel" situation need resolving:
4. Resize `SelectionPanel`/`CommandCard`/`ButtonGridContainer` to fit the already-square 42×42 buttons exactly (624/210/210 width split — Note 4).
5. Convert `SelectionPanel`/`CommandCard` to `PanelContainer` and add real `StyleBoxFlat` backgrounds (Note 4) — remember `SelectionPanel` needs the extra `Content` nesting level; `CommandCard` is a trivial retype.
6. Explicitly set Mouse Filter (Stop vs. Ignore) on the new background panels (Note 4) — this is the actual resolution to Note 2's deferred question.
7. Do the proper `Camera.gd` fix for `RESERVED_UI_STRIP_HEIGHT` while here: split the shared `height` into an unadjusted value (for `_set_camera_midpoint()`, keeps screen-to-world conversion correct) and a separate strip-adjusted value (for `_fix_out_of_bounds_camera()`'s pan/zoom-limit clamp) — this is the architecture fix Note 2 diagnosed, not the naive single-variable subtraction that broke box selection the first time. Fix the matching edge-scroll threshold check at the same time (same commented-out-fix pattern, Part 1).
8. Set `mouse_filter = 2` on the five hotkey `Label`s (Part 1 Definition of Done, currently missing) — cheap, same file, easy to forget otherwise.
9. Replace the placeholder button art (currently reused `boulder.png`/`grass.png`) with dedicated art, even simple flat-color squares for now — lowest-effort item in this milestone, can slip if art time is tight.

### Milestone C — Small independent items, no dependencies, any order
10. `SelectionPanel` live health-bar update via `health_component.value_changed` (Note 1) — build it as a small reusable connect/disconnect helper (not one-off inline code) since Note 6's future grid view will need the same mechanism multiplied across N units.
11. `ScoreHUD` repositioning/fill_mode/slide-fix (`combo_score_relocation.md`, Part 1) — fully unrelated file, currently a live visual bug, pure independent win, safe to do whenever convenient.

### Milestone D — Verification
12. Manual playtest of the full input model (right-click issues without moving camera, left-click-with-armed-command issues without moving camera, box selection accurate at screen edges).
13. 2-client LAN verification of the new multiplayer authority gate.
14. `stress_test_map.md`'s 400-unit map, profiler open, confirming the finished command card isn't a measurable frame-time cost (original Definition of Done item, still unverified).

### Parking lot — explicitly not scheduled, for awareness only
- Note 3's data-driven per-unit/building-type command sets (Phase 10).
- Note 5's actual rebind-UI screen + persisted bindings via `OptionsManager`.
- Note 6's paginated multi-unit selection grid + tab-cycling.
- `minimap_groundwork.md` — the next major feature after this one, already reviewed and updated (2026-07-25) separately.

---

## Part 4 — Follow-up Implementation Answers (2026-07-25, second pass)

Milestone A (button wiring, rebindable-key-ready hotkeys, multiplayer authority gate) landed as implemented and verified in code — `CommandCard.gd` now has the generic `command_pressed(command_type)` signal from Note 3's recommendation, and `Player.gd:_ready()` correctly gates `command_card_ui.set_should_be_visible()`/`_hide_all_elements()` on multiplayer authority. The developer raised five follow-up items while implementing Milestone B; answers below, verified against the current code.

### F1 — Detailed wiring for Note 1 (live health update)

Confirmed: `HealthComponent extends ProgressBar` (`kobolds_rts/src/components/HealthComponent.gd:1`), so `value_changed(value: float)` fires automatically from the built-in `Range` any time `receive_damage()` does `value -= damage_value`. `Unit.gd:40` exposes it as `@onready var health_component = $HealthComponent`, so `first_unit.health_component` is the correct handle — no new signal needed.

The part that isn't obvious from a one-line "just connect it" description: connect/disconnect bookkeeping. Every time `update_from_selection()` runs, the panel needs to stop listening to whichever unit's health it was previously tracking and start listening to the new one — otherwise a connection leaks on every selection change. This is also the reusable connect/disconnect shape Note 6 will need multiplied across N units for the future multi-unit grid.

Full rewrite of `kobolds_rts/ui/SelectionPanel.gd` (this also folds in F3 below — see `_clear_display()` and the removed `visible = false` lines):

```gdscript
extends Control

@onready var portrait_rect = $SelectionPanelContent/PortraitRectangle
@onready var name_label = $SelectionPanelContent/NameLabel
@onready var health_label = $SelectionPanelContent/HealthLabel
@onready var more_label = $SelectionPanelContent/MoreLabel

var _tracked_health_component: HealthComponent = null

func update_from_selection(selected: Array) -> void:
	var first_unit = selected[0] if not selected.is_empty() else null
	if first_unit != null and not is_instance_valid(first_unit):
		first_unit = null

	if first_unit == null:
		_untrack_health_component()
		_clear_display()
		return

	portrait_rect.texture = first_unit.stats.icon
	name_label.text = first_unit.stats.display_name
	_track_health_component(first_unit.health_component)
	_update_health_label()

	if selected.size() > 1:
		more_label.visible = true
		more_label.text = "+%d more" % (selected.size() - 1)
	else:
		more_label.visible = false

func _clear_display() -> void:
	portrait_rect.texture = null
	name_label.text = ""
	health_label.text = ""
	more_label.visible = false

func _track_health_component(new_health_component: HealthComponent) -> void:
	if new_health_component == _tracked_health_component:
		return
	_untrack_health_component()
	_tracked_health_component = new_health_component
	_tracked_health_component.value_changed.connect(_on_tracked_health_changed)

func _untrack_health_component() -> void:
	if _tracked_health_component != null and is_instance_valid(_tracked_health_component):
		_tracked_health_component.value_changed.disconnect(_on_tracked_health_changed)
	_tracked_health_component = null

func _on_tracked_health_changed(_new_value: float) -> void:
	_update_health_label()

func _update_health_label() -> void:
	health_label.text = "%d / %d" % [_tracked_health_component.value, _tracked_health_component.max_value]
```

No changes needed at the three call sites (`_deselect_all()`, `_execute_box_selection()`, `_on_unit_died()` in `Player.gd`) — confirmed they already call `update_from_selection(selected)` with the post-mutation array, which is exactly what this needs.

### F2 — StarCraft-style full mouse block, not AoE-style partial block

Developer's own research/reasoning, confirmed against the current layout: this project's command card is StarCraft-style (a full-width bottom bar, not AoE's ~60%-width bar with more game-world visible), so it should get StarCraft's full-block mouse behavior, not AoE's click-through behavior — the two reference games differ here specifically *because* their command cards occupy different fractions of the screen.

Root cause of the current click-through, confirmed: in `CommandCardUI.tscn`, the root `HBoxContainer` (parent="." unique_id=272323720 — spans the full 960px width, holds `MinimapPanel`/`SelectionPanel`/`CommandCard`) has `mouse_filter = 2` (Ignore). Ignore makes that whole container invisible to mouse hit-testing, so drags fall straight through to `Player.gd`'s `_unhandled_input` — this is the same mechanism Note 2 already diagnosed for box selection specifically, just confirmed here to apply to the *whole* bar, not just the transparent-panel case Note 2 called out.

**Fix — one value, one node:**
```
[node name="HBoxContainer" type="HBoxContainer" parent="." unique_id=272323720]
...
mouse_filter = 0
```
Change `mouse_filter` from `2` to `0` (Stop) on just that root `HBoxContainer`. Since it's the topmost container spanning the whole strip, Stop absorbs any click/drag anywhere in that rect before it reaches `_unhandled_input`, regardless of what `MinimapPanel`/`SelectionPanel`/`CommandCard`/`ButtonGridContainer` have set (they can stay at `2`, it doesn't matter — Stop on the ancestor is sufficient). The buttons (`mouse_filter = 1`, Pass) still get their own click detection first — Pass only affects whether the event keeps propagating *after* the button handles it, and now that propagation stops at the root instead of leaking through.

**Incidental bug fix, worth knowing about:** today, because every ancestor between a button and the root is `Ignore`/`Pass` and none of them is `Stop`, a button click is never marked "handled" — meaning clicking a command-card button currently *also* reaches `Player.gd`'s `_unhandled_input` as an unhandled click, which could register as a world click or box-selection start underneath the button at the same time. Setting the root to `Stop` closes this gap as a side effect, not just the box-selection-through-the-bar issue that prompted the question.

### F3 — Selection Panel always visible with default grey box when nothing selected

Covered by the `SelectionPanel.gd` rewrite in F1 above: both `visible = false` lines from the original `update_from_selection()` are removed, so the `PanelContainer`'s own grey `StyleBoxFlat` background (`StyleBoxFlat_30ego`, `bg_color = (0.42, 0.42, 0.42, 1)`, already assigned in `CommandCardUI.tscn`) stays on-screen at all times. When nothing's selected, `_clear_display()` just blanks the portrait/name/health text and hides "+more" — no scene changes needed, script-only.

### F4 — `CommandCard` sliding left when Selection Panel goes invisible

Root cause, confirmed: Godot containers (`HBoxContainer`) skip invisible children entirely when packing children left-to-right — a hidden child reserves zero width, so trailing siblings shift over to fill the gap. That's exactly why `CommandCard` slid left whenever `SelectionPanel.visible` flipped to `false`.

**Resolved by F3, no separate fix needed.** Since F3 removes the `visible = false` toggle entirely (`SelectionPanel` is now always visible, just with cleared content), it always reserves its full `624×126` in the `HBoxContainer` layout, so `CommandCard` never moves. The developer's own instinct in Note 4 ("this might not be a problem if the Selection Panel is always visible") was correct — no additional anchoring/positioning change needed on `CommandCard` itself.

One related, unaffected case: `CommandCardUI.gd`'s `_hide_all_elements()` (used for the non-authoritative multiplayer view, per Milestone A's authority gate) still sets `selection_panel.visible = false` along with the other two panels. That's intentional and out of scope here — it hides the *entire* bar for a player who isn't the authority, not just the selection panel, so there's no partial-layout-shift concern there.

### F5 — 38×38 buttons

Confirmed against current `CommandCardUI.tscn`: all five `TextureButton`s (`MoveButton`, `AttackMoveButton`, `PatrolButton`, `HoldButton`, `StopButton`) already show `custom_minimum_size = Vector2(38, 38)`, consistent with Note 4's "square buttons, resize the zone to fit exactly" recommendation (5 × 38 + inter-column spacing ≈ fits the 210px `ButtonGridContainer` cleanly). **Confirmed no action needed** — bookkeeping only, not a live gap.

---

## Part 5 — Follow-up (third pass, 2026-07-25): Hold/Stop highlight isn't mutually exclusive with the other commands

> "I notice that when I click on the command card, that if I click on the HOLD and STOP commands, both of them will stay highlighted - Ideally if you click on a different command card command, the new command will overwrite the old command, and the old command will stop being highlighted."

### F6 — Root cause

`CommandCard.gd`'s `set_armed_command()` only ever managed `move_button`/`attack_move_button`/`patrol_button` (a leftover from before the button-wiring fix, when Hold/Stop were assumed to have no "armed" state worth tracking):

```gdscript
# CommandCard.gd, current
func set_armed_command(command_type: Command.Type) -> void:
	move_button.set_pressed_no_signal(command_type == Command.Type.MOVE)
	attack_move_button.set_pressed_no_signal(command_type == Command.Type.ATTACK_MOVE)
	patrol_button.set_pressed_no_signal(command_type == Command.Type.PATROL)
```

`hold_button`/`stop_button` are `toggle_mode = true` `TextureButton`s with no `ButtonGroup` assigned, so Godot's built-in toggle behavior sets `button_pressed = true` the instant one is clicked — but nothing ever sets it back to `false`. Not even each other: click HOLD, then STOP, and Godot only touches STOP's own pressed state, so HOLD stays visually stuck highlighted. Clicking MOVE afterward wouldn't clear it either, since `set_armed_command` never touched Hold/Stop in either direction.

### F7 — Fix: make `set_armed_command` the single source of truth for all five buttons

`CommandCard.gd` — expand the method to cover Hold/Stop too:

```gdscript
func set_armed_command(command_type: Command.Type) -> void:
	move_button.set_pressed_no_signal(command_type == Command.Type.MOVE)
	attack_move_button.set_pressed_no_signal(command_type == Command.Type.ATTACK_MOVE)
	patrol_button.set_pressed_no_signal(command_type == Command.Type.PATROL)
	hold_button.set_pressed_no_signal(command_type == Command.Type.HOLD)
	stop_button.set_pressed_no_signal(command_type == Command.Type.STOP)
```

`Player.gd`'s `_issue_hold_command()`/`_issue_stop_command()` must keep resetting `pending_command_type` to `NONE` directly (not via `_set_pending_command_type()`, which would call `set_armed_command(NONE)` and immediately un-highlight the button just clicked) — but must separately call `set_armed_command()` with the real type so the UI highlights it:

```gdscript
func _issue_hold_command() -> void:
	pending_command_type = Command.Type.NONE
	command_card_ui.command_card.set_armed_command(Command.Type.HOLD)
	command_issued = Command.new(Command.Type.HOLD, Vector2.ZERO, Time.get_ticks_msec())
	command_list.append({"command": command_issued.to_dict(), "is_shift": false})

func _issue_stop_command() -> void:
	pending_command_type = Command.Type.NONE
	command_card_ui.command_card.set_armed_command(Command.Type.STOP)
	command_issued = Command.new(Command.Type.STOP, Vector2.ZERO, Time.get_ticks_msec())
	command_list.append({"command": command_issued.to_dict(), "is_shift": false})
```

This keeps `pending_command_type` at `NONE` so the next map click doesn't accidentally re-issue Hold/Stop at a target location (the existing gating logic in `_unhandled_input`/`_read_and_queue_command`/`_read_shift_command` is untouched), while the highlight itself is now driven entirely by one function that always un-presses the other four buttons whenever any type is set — including `NONE`, which correctly clears all five when a move/attack-move/patrol command actually fires at a target.

### F8 — Sanity check: `_read_shift_command`'s keyboard hold/stop branches need the identical manual fix; `_read_and_queue_command` does not

Traced every call site that can trigger Hold/Stop (button click, and both keyboard-shortcut input functions):

- **`_read_and_queue_command()`** (lines 351–354) calls `_issue_hold_command()`/`_issue_stop_command()` directly — already covered by the F7 fix above, no separate change needed here.
- **`_read_shift_command()`** (the shift-queue input path) does **not** call those helpers for Hold/Stop — it duplicates the logic inline, because it needs to append to `shift_command_queue` instead of `command_list`:

```gdscript
# _read_shift_command, current — duplicates _issue_hold_command/_issue_stop_command's body
elif event.is_action_pressed("hold"):
	_set_pending_command_type(Command.Type.NONE)
	command_issued = Command.new(Command.Type.HOLD, Vector2.ZERO, Time.get_ticks_msec())
	shift_command_queue.append(command_issued.to_dict())
elif event.is_action_pressed("stop"):
	_set_pending_command_type(Command.Type.NONE)
	command_issued = Command.new(Command.Type.STOP, Vector2.ZERO, Time.get_ticks_msec())
	shift_command_queue.append(command_issued.to_dict())
```

Because this duplicates the body instead of calling the shared helper, it also duplicates the bug — it only ever resets to `NONE` and never calls `set_armed_command(HOLD)`/`set_armed_command(STOP)`. Shift-queuing a Hold or Stop via keyboard would still leave the command card unhighlighted (or stuck on whatever was last highlighted by a *different* path), inconsistent with the same shortcut going through `_read_and_queue_command()`. Needs the same manual `set_armed_command()` call added:

```gdscript
elif event.is_action_pressed("hold"):
	pending_command_type = Command.Type.NONE
	command_card_ui.command_card.set_armed_command(Command.Type.HOLD)
	command_issued = Command.new(Command.Type.HOLD, Vector2.ZERO, Time.get_ticks_msec())
	shift_command_queue.append(command_issued.to_dict())
elif event.is_action_pressed("stop"):
	pending_command_type = Command.Type.NONE
	command_card_ui.command_card.set_armed_command(Command.Type.STOP)
	command_issued = Command.new(Command.Type.STOP, Vector2.ZERO, Time.get_ticks_msec())
	shift_command_queue.append(command_issued.to_dict())
```

**Summary of files touched by this pass:** `CommandCard.gd` (`set_armed_command()`, one method), `Player.gd` (`_issue_hold_command()`, `_issue_stop_command()`, and `_read_shift_command()`'s hold/stop branches — three spots, same pattern each time).
