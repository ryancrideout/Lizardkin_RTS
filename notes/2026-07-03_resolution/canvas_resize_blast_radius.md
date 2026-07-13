# Blast Radius: Increasing the Base Design Canvas (Option B)

**Status:** Not started — audit doc, written before committing to Option B in `notes_ui_scaling_and_command_card.md`. **Note:** this doc illustrates its "scaling shortcut" math throughout using `640×360` (a ×1.3333 example) as a hypothetical target. The canvas size actually committed to and applied (2026-07-13, see `2026-07-11_command-card-ui/command_card_layout.md`) is `960×540` — a cleaner ×2 multiple of `480×270`. The methodology below is unaffected (a uniform multiple is a uniform multiple), just substitute ×2 for ×1.3333 when actually doing the fixes for the four still-outstanding UI files (`TitleScreen.tscn`, `MultiplayerSetup.tscn`, `PauseMenu.tscn`, `OptionsScreen.tscn`). The `ScoreHUD` section below is superseded by `combo_score_relocation.md` regardless of ratio — don't apply it.
**Phase:** Do this audit's fixes as one contained pass if you commit to Option B. Not on the roadmap.
**Relates to:** `refactor_camera.md`, `notes_ui_scaling_and_command_card.md`, `resolution_and_display_settings.md`

---

## Why This Doc Exists

You're leaning toward Option B (grow the internal design canvas from 480×270 to something like 640×360, keep camera zoom at 1.0) to show more units on screen without the minification artifacts of zooming out further. Before committing, you asked what that would actually break. I grepped every `.gd` and `.tscn` file in the project for hardcoded `480`/`270`/`240`/`135` and read every UI scene in full to find anything positioned assuming those specific canvas dimensions. Full results below.

**The headline: this is a contained, one-afternoon fix, confined to 5 UI files.** Nothing in the camera, save system, multiplayer, or gameplay logic needs to change.

---

## What does NOT need to change (confirmed by reading the code)

| System | Why it's safe |
|---|---|
| `src/player/Camera.gd` | Reads `get_viewport().size` and `get_viewport().get_mouse_position()` dynamically — zero hardcoded canvas dimensions anywhere in this file. Automatically picks up whatever `project.godot`'s `viewport_width`/`viewport_height` is set to. This is the single most important confirmation here: the most complex math in the project (zoom bounds, edge-scroll clamping) needs no changes. |
| `src/player/SelectDraw.gd` | Draws purely from world-space coordinates handed to it by `Player.gd`. No canvas-size assumptions anywhere in the file. |
| `src/components/HealthComponent.tscn` | Its offsets (`-16` to `16` horizontally) are relative to the unit's own local anchor point — a small bar centered above whatever unit it's attached to — not the canvas. Independent of canvas size. |
| `GameManager.map_width` / `map_height` | Derived from tile-layer size × 32px tile size in `BaseMap._set_map_dimensions()`. Entirely about the map's own dimensions, unrelated to the viewport/canvas. |
| `Player.tscn`'s `Camera2D` node — `limit_right = 928`, `limit_bottom = 512` | These look suspicious at a glance but are just editor-time placeholder values, specific to whatever test map the scene was last edited against. They're fully overwritten at runtime by `set_camera_parameters()` using the actual `GameManager.map_width`/`map_height`. Don't confuse these with canvas dimensions when scanning the scene file — they're unrelated numbers that happen to be in the same file. |
| Save files / `OptionsManager` | Canvas size isn't part of any saved data. Not affected. |
| Sprite/tile art assets | Still rendered at native pixel resolution — that's the entire point of Option B. Units and tiles don't change size; the canvas just shows more of them. |

## What DOES need to change

| File | What's hardcoded | Why it breaks | Fix |
|---|---|---|---|
| `project.godot` | `window/size/viewport_width=480`, `window/size/viewport_height=270` | This is the actual setting you're changing — not a "break," but everything else in this table is downstream of it. | Set to your target size. Strongly recommend keeping the exact 16:9 aspect ratio and picking a size that's a **uniform multiple** of 480×270 in both axes — e.g. `640×360` (exactly 1.3333× in both width and height) — see "The scaling shortcut" below for why this matters. |
| `ui/TitleScreen.tscn` | `MarginContainer` at `offset_left=186, top=67, right=293, bottom=203` | These offsets happen to center the menu box in a 480×270 canvas (186–293 averages to ~240, the old horizontal center; 67–203 averages to ~135, the old vertical center). At a bigger canvas, this box stays glued to its old absolute position — no longer centered, sitting in the upper-left area instead. | Recenter for the new canvas, or better: wrap it in a `CenterContainer` / use Godot's "Center" anchor preset so it's automatically centered regardless of canvas size going forward. |
| `ui/MultiplayerSetup.tscn` | `MainMarginContainer` — identical offsets to `TitleScreen.tscn`'s box (likely copy-pasted originally). Also `BackMarginContainer` at `offset_left=17, top=230, right=98, bottom=257` | Same centering problem as `TitleScreen.tscn` for the main box. The `BackMarginContainer` is hugging the bottom-left corner (`top=230` is close to the old 270 height) — at a bigger canvas it'll float away from the corner into empty space. | Same centering fix for the main box. For the back button, switch to bottom-left corner anchoring (`anchor_top=1`, negative offset from bottom) so it stays glued to the corner regardless of canvas size. |
| `ui/PauseMenu.tscn` | `MarginContainer` at `offset_left=180, top=30, right=329, bottom=271`, with `scale = Vector2(0.8, 0.8)` on top | This spans almost the entire old canvas height (30 to 271 — nearly floor to ceiling of a 270-tall canvas). At a taller canvas, it'll only fill the top portion, leaving an obviously unfilled gap at the bottom instead of looking like a deliberately-sized menu panel. | Reposition/rescale for the new height, or switch to a "fill vertically with margin" anchor setup (`anchor_top=0, anchor_bottom=1` with fixed pixel margins) so it always spans floor-to-ceiling with consistent padding. |
| `ui/OptionsScreen.tscn` | Three separate issues: (1) `ColorRect` backdrop at `offset_right=480, offset_bottom=270` — the literal old canvas size; (2) `DoneButton` at `offset_left=410, top=220, right=459, bottom=251` — hugging the old bottom-right corner; (3) `ScrollRateLabel`/`ScrollRateSlider` near the top-left corner (**this one is fine as-is, no fix needed** — top-left elements don't need to chase a moving edge) | (1) is the most visually severe: the backdrop is supposed to fully obscure whatever's behind the options screen. At a bigger canvas it stops covering the full screen, so the paused game (or previous menu) would visibly show through around the edges. (2) floats away from the corner into empty middle space, same pattern as the other corner-anchored buttons above. | (1) Switch to `anchors_preset = 15` (full rect) — same pattern the root `Control` nodes in every other UI scene already use — so it always covers exactly the full canvas no matter what size that is. (2) Bottom-right corner anchoring, same idea as the back button above. |
| `ui/ScoreHUD.tscn` **and** `ui/ScoreHUD.gd` | `.tscn`: `ComboLabel`/`ComboBar`/`ComboBackground` resting offsets around `x=369–466` (hugging the old right edge). `ScoreLabel`/`ScoreBackground` near the left edge (~`x=39–114`) are fine as-is. `.gd`: `_slide_combo_display()` hardcodes the slide-in animation's starting position (`x=490.0`/`489.0` — just past the old 480-wide right edge, so it visibly enters from off-screen) and `_process()`'s slide-stop check (`x > 370.0`/`369.0`). | The resting position no longer hugs the right edge at a bigger canvas, leaving an odd gap. More importantly, the `.gd` file's slide values are just as canvas-size-dependent as the `.tscn` offsets, but they're easy to miss because they're in a script, not the scene file — this is the one place in this whole audit where a plain visual scan of the `.tscn` file wouldn't catch the bug. | Update the `.tscn` resting offsets **and** the four numeric literals in `ScoreHUD.gd`'s `_slide_combo_display()` and `_process()` together — they're one logical unit (a slide-in animation with a start point and a stop point) split across two files. |

---

## The scaling shortcut (if you pick a uniform multiple of 480×270)

Here's a genuinely useful trick: `640×360` is exactly `1.3333×` (4/3) of `480×270` in **both** width and height — it's a uniform scale, not just an aspect-preserving resize. If you pick a target size with this property, every hardcoded offset in the table above can be fixed mechanically: **new value = old value × 1.3333**. This works because a uniform linear scale of an entire coordinate space preserves every relative position exactly — a box centered at the old canvas's center point is still centered at the new canvas's center point after scaling all four of its offsets by the same factor, no re-eyeballing required.

Worked check, `TitleScreen.tscn`'s box: old `offset_left=186, offset_right=293` (average ≈ 239.5, the old horizontal center of 240). Scaled: `186 × 1.3333 ≈ 248`, `293 × 1.3333 ≈ 390.7` (average ≈ 319.3, the new horizontal center of 320 for a 640-wide canvas). Confirmed centered.

Worked check, `ScoreHUD.gd`'s slide animation: old offscreen-start `490`, old rest-position `370` (gap from rest position to old edge: `480 − 370 = 110`, roughly matching the label's own width plus a small margin). Scaled: offscreen-start `490 × 1.3333 ≈ 653` (still safely past the new 640-wide right edge — correct, stays off-screen), rest-position `370 × 1.3333 ≈ 493` (gap to new edge: `640 − 493 = 147`, proportionally consistent with the original margin). The math holds together correctly.

**If you pick a canvas size that ISN'T a uniform multiple of 480×270** (different aspect ratio, or a different scale factor per axis), this shortcut doesn't apply cleanly and each element needs to be repositioned by eye instead. This is one more reason to keep 16:9 and pick a clean multiple — it turns "redesign five menus" into "multiply some numbers."

---

## The better long-term fix (worth doing while you're already in these files)

The scaling shortcut above is the fast, mechanical way to get back to a correct layout at the new size. But it doesn't prevent this exact audit from needing to happen again — if you ever grow the canvas a second time (e.g., `notes_ui_scaling_and_command_card.md`'s "Option B" for the future command card, which is this same kind of change), every one of these hardcoded values would need to be recomputed again.

Since you're already going to open each of these five files to fix them, consider converting the corner/center-anchored elements to actual Godot anchors instead of recomputing raw offsets:
- `TitleScreen.tscn` / `MultiplayerSetup.tscn`'s main menu boxes → a `CenterContainer` or centered anchor preset.
- `MultiplayerSetup.tscn`'s back button, `OptionsScreen.tscn`'s Done button → corner anchor presets (bottom-left, bottom-right respectively).
- `OptionsScreen.tscn`'s backdrop `ColorRect` → full-rect anchor preset (`anchors_preset = 15`), matching what every root `Control` in the project already correctly does.
- `PauseMenu.tscn`'s menu panel → a "fill vertically with fixed margins" anchor setup.

Do this once now, and the *next* canvas resize (command card, or anything else) costs you nothing for these five files — anchored elements reposition themselves automatically. This is the same recommendation `notes_ui_scaling_and_command_card.md` already makes for any *new* UI you build going forward; this is the opportunity to also retrofit the *existing* UI while you have every one of these files open anyway.

---

## One more thing to playtest, not fix

Buttons, labels, and other themed UI controls (everything inside a `VBoxContainer` with `layout_mode = 2`) auto-size based on their text and the default theme's font size — none of that is expressed in raw canvas pixels the way the container offsets are, so there's nothing to "fix" there code-wise. But it does mean **text and buttons stay the same absolute pixel size as the canvas grows**, which is consistent with the whole point of Option B (native, unscaled rendering) — but it also means that same fixed-pixel-size text occupies a smaller *fraction* of the final displayed image the bigger the canvas gets, since the canvas is stretched to fill the same window either way. At `640×360` this is probably imperceptible; if you push the canvas size much further in the future, menu text and buttons may start looking small/hard-to-read relative to the rest of the screen, and the fix at that point would be a font/theme change, not a positioning fix. Worth a quick eyeball check after implementing, not a blocking concern now.

---

## Implementation Steps

1. Pick a target canvas size. Recommend a uniform multiple of 480×270 (e.g. `640×360`) for the scaling-shortcut math above to apply cleanly.
2. Update `project.godot`'s `window/size/viewport_width`/`viewport_height`.
3. Fix `ui/TitleScreen.tscn`'s `MarginContainer` (recenter, or convert to `CenterContainer`).
4. Fix `ui/MultiplayerSetup.tscn`'s `MainMarginContainer` (same fix as above) and `BackMarginContainer` (corner-anchor).
5. Fix `ui/PauseMenu.tscn`'s `MarginContainer` (reposition/rescale, or convert to fill-vertically anchoring).
6. Fix `ui/OptionsScreen.tscn`'s `ColorRect` backdrop (full-rect anchor), `DoneButton` (corner-anchor). Leave `ScrollRateLabel`/`ScrollRateSlider` alone — confirmed fine as-is.
7. Fix `ui/ScoreHUD.tscn`'s `ComboLabel`/`ComboBar`/`ComboBackground` resting offsets **and** `ui/ScoreHUD.gd`'s `_slide_combo_display()`/`_process()` numeric literals together — don't fix one and forget the other, they're the same animation split across two files.
8. Playtest: does the combo counter still slide in from fully off-screen and land in the right resting spot? Do all four menus (title, multiplayer setup, pause, options) look correctly centered/cornered at the new size? Does the options backdrop fully cover the screen with no gaps?
9. Confirm — per `refactor_camera.md` — that `Camera.gd`'s bounds/zoom behavior is unaffected (it should be, with zero changes made to that file, but worth a quick sanity check as part of this pass).

## Definition of Done

- [ ] Target canvas size chosen and set in `project.godot`
- [ ] `TitleScreen.tscn` menu box correctly centered at the new size
- [ ] `MultiplayerSetup.tscn` menu box centered and back button correctly cornered
- [ ] `PauseMenu.tscn` panel correctly fills its intended vertical space at the new height
- [ ] `OptionsScreen.tscn` backdrop fully covers the new canvas with no gaps; Done button correctly cornered
- [ ] `ScoreHUD.tscn` combo elements rest at the correct position relative to the new right edge
- [ ] `ScoreHUD.gd`'s slide-in animation still starts fully off-screen and stops at the correct resting position
- [ ] Camera zoom/bounds behavior confirmed unaffected (no `Camera.gd` changes needed or made)
- [ ] (Optional but recommended) Repositioned elements converted to anchors rather than left as newly-recomputed raw offsets, so the next canvas resize doesn't repeat this audit
