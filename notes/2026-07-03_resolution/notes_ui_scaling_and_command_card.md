# Notes: UI Scaling and the Future Command Card

Not a refactor doc — this is forward-looking guidance so the resolution work doesn't box you into a corner when you eventually add a command card or other persistent HUD chrome. Nothing here needs to be built now; it's here so the resolution feature is designed with this in mind rather than needing rework later.

---

## The good news: UI already scales correctly with window resolution, structurally

Because `project.godot` uses `window/stretch/mode="viewport"`, every `Control`/`CanvasLayer` node in the game — including `ScoreHUD` and `PauseMenu` — is drawn into the same fixed 480×270 canvas as the game world, and that whole canvas (world + UI together) gets scaled up as one image to fill the real window. This means: **as long as new UI is placed using canvas-space coordinates within the existing 480×270 design, it will automatically scale correctly at any window resolution or fullscreen state introduced by `resolution_and_display_settings.md`, with zero extra work.** You do not need to write any "make the command card scale with the window" logic — that's already handled by the stretch mode, for the same reason the camera doesn't need changes for it (see `refactor_camera.md`).

## The catch: existing UI uses raw pixel offsets, not anchors

`ui/ScoreHUD.tscn` positions its elements like this:

```
[node name="ScoreLabel" type="Label" parent="."]
layout_mode = 0
offset_left = 40.0
offset_top = 20.0
...
[node name="ComboLabel" type="Label" parent="."]
layout_mode = 0
offset_left = 370.0
...
```

`layout_mode = 0` means these are raw, unanchored pixel offsets — `ScoreLabel` is hardcoded near the left edge, `ComboLabel` is hardcoded near `x=370` because that's close to the right edge *of a 480-wide canvas specifically*. This works fine today because the canvas width is fixed and known. It becomes a liability the moment either of these becomes true:

1. **The design canvas size itself ever changes** (e.g., if you decide later to widen it from 480×270 to something like 640×270 specifically to make room for a command card without shrinking the world viewport — see below). Every hardcoded offset computed relative to the old width would need to be manually re-positioned.
2. **You want the same UI element to reposition itself relative to an edge automatically** — e.g., a command card that should always hug the bottom of the canvas regardless of canvas height, without someone needing to recompute its `offset_top` by hand if that height ever changes.

Godot's anchor system (`anchor_left`/`anchor_top`/`anchor_right`/`anchor_bottom`, expressed as 0.0–1.0 fractions of the parent's size, plus `offset_*` for a pixel-precise nudge from that anchor point) solves exactly this. `PauseMenu.tscn`, for comparison, already does this correctly for its root `Control`:

```
[node name="PauseMenu" type="Control"]
anchors_preset = 15
anchor_right = 1.0
anchor_bottom = 1.0
grow_horizontal = 2
grow_vertical = 2
```

`anchors_preset = 15` is Godot's "Full Rect" preset — this `Control` always fills its parent exactly, no matter the parent's size. That's the pattern worth following for any new persistent UI (including a command card), rather than `ScoreHUD`'s raw-offset approach.

**This isn't something you need to go fix in `ScoreHUD.tscn` right now** — it works today and there's no resolution-related reason it will break, precisely because the canvas size itself isn't changing under the recommended plan in `resolution_and_display_settings.md`. This section exists so that when you build the command card, you reach for anchors from the start instead of copying `ScoreHUD`'s pattern, and so you know *why* `ScoreHUD` would need rework if the canvas size ever became a variable.

## Two shapes a command card could take, and how each interacts with resolution

When you get to designing the command card itself, there are two structurally different approaches, and this is worth deciding deliberately rather than by default:

### Option A: Overlay the command card on top of the existing 480×270 world view

Same approach `ScoreHUD` already uses — the command card is a `Control` drawn on top of the game world, occupying some region of the existing canvas (e.g., anchored to the bottom edge, spanning some or all of the width). The world underneath it is either fully visible everywhere (card floats semi-transparently) or partially obscured (opaque card covers whatever world content is behind it).

- **Pros:** No changes to the design canvas, camera math, or anything in `refactor_camera.md`/`resolution_and_display_settings.md`. Purely additive — build the card, anchor it correctly, done.
- **Cons:** At 480×270, screen real estate is tight. A command card wide/tall enough to hold a meaningful number of ability icons will cover a proportionally large chunk of the already-small world view, more than it would in a game designed at a higher native resolution.

### Option B: Grow the design canvas to reserve permanent space for the command card

Increase the base canvas (e.g., from 480×270 to something like 480×320, adding a dedicated strip at the bottom) so the command card has its own reserved region and the world-view portion stays exactly 480×270 regardless of the card's presence.

- **Pros:** World view is never obscured by UI; command card gets first-class, dedicated space, similar to how classic RTS games (Age of Empires, Warcraft III) reserve a fixed-height command panel strip.
- **Cons:** This *is* a change to `window/size/viewport_width`/`viewport_height` in `project.godot` — the exact kind of "internal design resolution changes" scenario flagged as needing camera rework in `refactor_camera.md`. Specifically: `GameManager.map_width`/`map_height` and the camera's clamp limits are computed against `viewport_size`, and the *portion* of the canvas actually available to the camera would need to become "canvas height minus the reserved command-card strip," not the full canvas height. This is a small, well-scoped change if you get to it deliberately (it's just changing what `set_camera_parameters()` treats as the visible game area), but it's not nothing, and it should be done as its own pass, informed by `refactor_camera.md`'s "Making the Camera Resolution-Safe" section, rather than as a rushed side effect of adding the command card.

~~**Recommendation for now: don't decide this yet, but lean toward Option B when you get there**~~ — **this has since been decided.** Superseded 2026-07-13: Option B was committed to in full, in `2026-07-11_command-card-ui/command_card_layout.md` — a `960×540` total canvas (world view `960×414` + a reserved `960×126` bottom strip for the minimap/selection/command-card three-zone bar). That doc also already accounts for the camera-usable-region adjustment this section anticipated (its Core Decision 4), which as of 2026-07-16 is still an open TODO in `Camera.gd` — confirmed by reading the current file: `set_camera_parameters()`/`_recalculate_view_limits()` still treat the full `viewport_size` as usable, with no strip subtraction yet. That's tracked as `command_card_layout.md`'s own outstanding item, not something missing from this doc.

**Update, now historical:** the canvas growth this section speculated about did happen — `project.godot` has been at `960×540` (a clean ×2 of `480×270`, not the `640×360` figure floated here originally) since 2026-07-13. `canvas_resize_blast_radius.md` has since been updated with the actual final offset values for every affected UI file, so that doc no longer needs the "reusable starting point" hedge this paragraph originally offered — the real numbers are there now.

## What this means for the resolution work right now

Nothing changes in `resolution_and_display_settings.md`'s implementation as a result of this doc — it's included so that:

1. The resolution feature is built on the assumption that the design canvas stays fixed at 480×270 (Option 1 in that doc), which is also the correct assumption for Option A above, and is compatible with revisiting Option B later without having to undo any resolution-feature work — growing the canvas later is orthogonal to how window scaling/fullscreen is implemented.
2. Any options-menu UI you add for resolution/fullscreen controls (the new `OptionButton`s in `OptionsScreen.tscn`) should itself be anchored rather than raw-offset-positioned, on the same reasoning as above — it's new UI being added right now, so there's no reason not to do it the more durable way from the start.
