# Blast Radius: Increasing the Base Design Canvas (Option B)

**Status:** Canvas resize is live, fixes are not — confirmed by reading every file below on 2026-07-16. `project.godot` has been at `960×540` since 2026-07-13, but **none of the four still-outstanding UI files have had their offsets updated yet**: `TitleScreen.tscn`, `MultiplayerSetup.tscn`, `PauseMenu.tscn`, and `OptionsScreen.tscn` all still have their original 480×270-relative offsets, verbatim, right now. This doc's original ×1.3333 (`640×360`) illustration has been replaced below with the actual committed ×2 (`960×540`) numbers — every "Fix" cell in the table below is now the literal final offset to type in, not an example to rescale yourself. The `ScoreHUD` section is superseded by `combo_score_relocation.md` — don't apply its row below — but see the callout right after the table: the current `x=490` slide-in start is no longer just stale, it's an active bug at the live canvas size. **Correction, 2026-07-17: this doc's central "`Camera.gd` needs zero changes" claim (first row of the table below) was incomplete — see the correction section right after the table before trusting that claim for any future canvas-size work.**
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
| `src/player/Camera.gd` | ~~Reads `get_viewport().size` and `get_viewport().get_mouse_position()` dynamically — zero hardcoded canvas dimensions anywhere in this file. Automatically picks up whatever `project.godot`'s `viewport_width`/`viewport_height` is set to.~~ **Corrected 2026-07-17 — see the section right after this table. `get_viewport().size` does not reliably track the design canvas; it tracks the real OS window size, which happened to always equal the design canvas until a later, unrelated feature (player-configurable window size) broke that assumption.** |
| `src/player/SelectDraw.gd` | Draws purely from world-space coordinates handed to it by `Player.gd`. No canvas-size assumptions anywhere in the file. |
| `src/components/HealthComponent.tscn` | Its offsets (`-16` to `16` horizontally) are relative to the unit's own local anchor point — a small bar centered above whatever unit it's attached to — not the canvas. Independent of canvas size. |
| `GameManager.map_width` / `map_height` | Derived from tile-layer size × 32px tile size in `BaseMap._set_map_dimensions()`. Entirely about the map's own dimensions, unrelated to the viewport/canvas. |
| `Player.tscn`'s `Camera2D` node — `limit_right = 928`, `limit_bottom = 512` | These look suspicious at a glance but are just editor-time placeholder values, specific to whatever test map the scene was last edited against. They're fully overwritten at runtime by `set_camera_parameters()` using the actual `GameManager.map_width`/`map_height`. Don't confuse these with canvas dimensions when scanning the scene file — they're unrelated numbers that happen to be in the same file. |
| Save files / `OptionsManager` | Canvas size isn't part of any saved data. Not affected. |
| Sprite/tile art assets | Still rendered at native pixel resolution — that's the entire point of Option B. Units and tiles don't change size; the canvas just shows more of them. |

## Correction (2026-07-17): the `Camera.gd` "no changes needed" claim was incomplete, and it mattered

This doc's single most confident claim — `Camera.gd` "automatically picks up whatever `project.godot`'s `viewport_width`/`viewport_height` is set to," so the camera needs zero changes for any canvas resize — was **true for the narrow case this doc audited (the design canvas changing in `project.godot` at build time) but built on a wrong mental model of *why* it was true**, and that gap turned into a real, confirmed bug once a later, unrelated feature exposed it.

**What was actually true:** `viewport_size = get_viewport().size` in `Camera.gd` does not return the fixed design/content-scale resolution the way this doc assumed. It returns the real OS window's pixel size. Before 2026-07-17, this distinction never mattered in practice, because nothing in the project ever made the window size differ from the design canvas — the window was always exactly `480×270`, then exactly `960×540`, matching `project.godot`'s settings by coincidence of there being no way to change it. `get_viewport().size` and "the design canvas" were the same number the entire time this doc was written and verified, so reading the code gave every appearance of confirming a robust, general claim ("Camera.gd adapts to any canvas size") when the actual, narrower truth was "Camera.gd's canvas-size read happens to equal the design size as long as nothing ever resizes the window."

**What broke it:** `resolution_and_display_settings.md`'s feature — letting a player pick a window size or go fullscreen — is exactly the kind of change that makes "window size" and "design canvas size" diverge for the first time. The instant a player picked, say, `1920×1080`, `Camera.gd`'s `viewport_size` became `1920×1080` too, while the actual rendered/interactive design canvas stayed fixed at `960×540`. That silently doubled the camera's computed visible span, which produced two confirmed symptoms during live playtesting: pan ranges collapsing to near-zero on any map not enormously larger than the real window, and box selections landing systematically offset from the true click point. Full diagnosis and fix in `camera_pan_regression_and_options_ux.md` — the fix was replacing `get_viewport().size` with `get_window().content_scale_size` (the actual fixed-design-resolution API), confirmed working by the developer.

**The general lesson, worth carrying into any future canvas-size or command-card work:** a static "grep for hardcoded canvas dimensions" audit — exactly this doc's original methodology — can correctly find zero hardcoded numbers in a file and still miss a latent bug, if the file relies on an engine API whose *behavior*, not just its *numeric output*, depends on an invariant that happens to hold today but isn't guaranteed to keep holding (here: "window size == design canvas size," which was true only because nothing had ever changed the window size yet). Before trusting "this file needs no changes" for the *next* canvas resize (e.g., `command_card_layout.md`'s reserved bottom strip), re-verify this specific claim against the *current* `Camera.gd` — it should now read `get_window().content_scale_size`, not `get_viewport().size` — rather than citing this doc's original table row as still-settled fact.

---

## What DOES need to change

All "Fix" values below are the literal final numbers for the committed `960×540` canvas (`480×270 × 2`) — confirmed against the current, unmodified state of each file on 2026-07-16.

| File | What's hardcoded now | Why it breaks | Fix — exact new value |
|---|---|---|---|
| `project.godot` | ~~`window/size/viewport_width=480`, `window/size/viewport_height=270`~~ | — | **Already done.** Confirmed in the current project file: `viewport_width=960`, `viewport_height=540`. Nothing left to do here. |
| `ui/TitleScreen.tscn` | `MarginContainer` at `offset_left=186, top=67, right=293, bottom=203` (unchanged — confirmed) | Centers the menu box in a 480×270 canvas (186–293 → old h-center 240; 67–203 → old v-center 135). At the live 960×540 canvas, still glued to its old absolute position — sitting in the upper-left quadrant, not centered. | `offset_left=372, offset_top=134, offset_right=586, offset_bottom=406` (mechanical ×2; new center: h=(372+586)/2=479≈480 ✓, v=(134+406)/2=270 ✓). Or — preferable long-term — wrap it in a `CenterContainer` per the section below, so this never needs recomputing again. |
| `ui/MultiplayerSetup.tscn` | `MainMarginContainer` — identical offsets to `TitleScreen.tscn`'s box (unchanged — confirmed, still copy-pasted). Also `BackMarginContainer` at `offset_left=17, top=230, right=98, bottom=257` (unchanged) | Same centering problem as `TitleScreen.tscn` for the main box. `BackMarginContainer` was hugging the bottom-left corner (`top=230` close to the old 270 height) — now floats well above the bottom edge with a large empty gap below it. | `MainMarginContainer`: same as `TitleScreen.tscn` above — `offset_left=372, offset_top=134, offset_right=586, offset_bottom=406`. `BackMarginContainer`: `offset_left=34, offset_top=460, offset_right=196, offset_bottom=514` (mechanical ×2) — or, better, switch to bottom-left corner anchoring (`anchor_top=1, anchor_bottom=1`, negative offset from bottom) so it's pinned regardless of canvas size going forward. |
| `ui/PauseMenu.tscn` | `MarginContainer` at `offset_left=180, top=30, right=329, bottom=271` (unchanged), `scale = Vector2(0.8, 0.8)` on top | Spans almost the entire old canvas height (30–271, nearly floor-to-ceiling of the old 270-tall canvas). At the live 540-tall canvas, still only fills the top ~50%, leaving an obviously unfilled gap at the bottom instead of a deliberately-sized panel. | Mechanical ×2 gives `offset_left=360, offset_top=60, offset_right=658, offset_bottom=542` — but note `bottom=542` overshoots the new 540-tall canvas by 2px (same relative overshoot as the original `271` vs. `270`, just doubled). Given this panel is *already* meant to span nearly the full height, this is the one row in this table where raw-offset math is close enough to the edge that it's worth skipping straight to the recommended fix below (fill-vertically anchoring) rather than typing in a number that's technically still 2px wrong. `scale = Vector2(0.8, 0.8)` is a ratio, not a pixel value — leave it unchanged either way. |
| `ui/OptionsScreen.tscn` | Confirmed still exactly as originally audited: (1) `ColorRect` backdrop at `offset_right=480, offset_bottom=270`; (2) `DoneButton` at `offset_left=410, top=220, right=459, bottom=251`; (3) `ScrollRateLabel`/`ScrollRateSlider` near the top-left corner (**fine as-is, confirmed, no fix needed**) | (1) is the most visually severe of anything in this whole audit, and it's live right now: the backdrop is supposed to fully obscure whatever's behind the options screen, but at 960×540 it only covers the top-left `480×270` quarter — the paused game or previous menu is visibly showing through the other three-quarters of the screen. (2) floats away from the corner into empty middle space. | (1) Switch to `anchors_preset = 15` (full rect) — same pattern the root `Control` already uses, and the same pattern every other root `Control` in this project's UI scenes uses. Notably, mechanically doubling `480×270` gives exactly `960×540` — i.e. today's raw numbers would happen to be numerically correct for *this* canvas, which is exactly why anchoring instead of hardcoding matters: the next canvas resize would silently reintroduce this same "doesn't cover the screen" bug if left as raw offsets. (2) `offset_left=820, offset_top=440, offset_right=918, offset_bottom=502` (mechanical ×2), or bottom-right corner anchoring per the section below. |
| `ui/ScoreHUD.tscn` **and** `ui/ScoreHUD.gd` | Confirmed still exactly as originally audited — nothing in either file has changed. | **Superseded — see the callout immediately below the table.** `combo_score_relocation.md` (2026-07-13) replaces this row entirely: Combo is relocating from top-right to top-left (joining Score), not rescaling in place, so the mechanical ×2 shortcut doesn't apply here the way it does for the other rows. | **Do not apply a ×2 fix to this file.** Implement `combo_score_relocation.md`'s repositioning instead — see below for why this is now more urgent than "still on the backlog." |

---

## Confirmed live bug: `ScoreHUD`'s slide-in no longer starts off-screen

Worth calling out on its own, separate from the table above, because it's changed category — this isn't a stale-cosmetic-offset issue like the other rows, it's an active behavioral bug that already exists at HEAD. `ScoreHUD.gd`'s `_slide_combo_display()` still hardcodes `combo_label.position.x = 490.0` / `combo_background.position.x = 489.0` as the "off-screen, about to slide in" starting point. That value was chosen because it sat just past the *old* canvas's right edge at `x=480` — a few pixels into empty space the player couldn't see. At the now-live `960`-wide canvas, `x=490` is deep inside the visible screen (roughly the middle, just past the halfway point), so right now, in the current build, triggering a combo makes the counter pop into visibility mid-screen and slide the rest of the way — not enter from off-screen the way it's designed to read. This makes implementing `combo_score_relocation.md` (which replaces these exact four numeric literals with a left-side entry point, per that doc's Step 5) less of a "nice UI polish, whenever" item and more of "the current combo animation is visibly broken until this lands."

## New since this audit was originally written: `OptionsScreen.tscn`'s two resolution/display-mode controls

`ScreenResolutionOptionButton` and `DisplayModeOptionButton` were added to `OptionsScreen.tscn` as part of the in-progress display-settings feature (see `resolution_and_display_settings.md`), after this blast-radius audit was originally written — so they were never covered by the table above. Confirmed by reading the current scene file: both sit near the top-left (`offset_top` in the 72–140 range), the same corner as `ScrollRateLabel`/`ScrollRateSlider`, which this audit already established doesn't need to chase a moving edge. **No canvas-resize fix needed for these two.** (They do have an unrelated sizing bug — both are only 32px wide, too narrow to display their own label text like "1920x1080" — but that's a separate, already-tracked issue in `resolution_and_display_settings.md`, not a canvas-resize regression.)

---

## The scaling shortcut, applied to the committed `960×540`

`960×540` is exactly `2×` of `480×270` in **both** width and height — a uniform scale, not just an aspect-preserving resize, and a cleaner ratio than the `1.3333×` (`640×360`) this doc originally illustrated with before the canvas size was decided. Every hardcoded offset in the table above is fixed mechanically: **new value = old value × 2**. This works because a uniform linear scale of an entire coordinate space preserves every relative position exactly — a box centered at the old canvas's center point is still centered at the new canvas's center point after doubling all four of its offsets, no re-eyeballing required (`PauseMenu.tscn` above is the one near-exception, where the panel's original bottom offset already slightly overshot the old canvas — see that row).

Worked check, `TitleScreen.tscn`'s box: old `offset_left=186, offset_right=293` (average ≈ 239.5, the old horizontal center of 240). Doubled: `372`, `586` (average = 479, the new horizontal center of 480 for a 960-wide canvas). Confirmed centered.

Worked check, `ScoreHUD.gd`'s slide animation (illustrative only — **don't apply this one**, see the callout above): old offscreen-start `490`, old rest-position `370` (gap from rest position to old edge: `480 − 370 = 110`). Doubled: offscreen-start would be `980` — actually now *past* the 960-wide canvas's right edge entirely, which is a coincidence worth noting: a plain ×2 rescale-in-place would have accidentally still worked for the old top-right resting corner. It's not being applied only because `combo_score_relocation.md` independently decided to relocate Combo to a different corner (top-left), not because the mechanical rescale itself would have failed here.

**If you ever grow the canvas again to a size that ISN'T a uniform multiple of 480×270** (different aspect ratio, or a different scale factor per axis), this shortcut won't apply cleanly and each element will need repositioning by eye instead — one more reason the anchor-conversion recommended below is worth doing now, so a future resize doesn't need this math redone a third time.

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

1. ~~Pick a target canvas size~~ — **done.** `960×540` is live in `project.godot`, confirmed 2026-07-16.
2. ~~Update `project.godot`~~ — **done**, same confirmation.
3. Fix `ui/TitleScreen.tscn`'s `MarginContainer`: set `offset_left=372, offset_top=134, offset_right=586, offset_bottom=406`, or convert to `CenterContainer` (preferred — see above).
4. Fix `ui/MultiplayerSetup.tscn`'s `MainMarginContainer` (same values as step 3) and `BackMarginContainer` (`offset_left=34, offset_top=460, offset_right=196, offset_bottom=514`, or corner-anchor — preferred).
5. Fix `ui/PauseMenu.tscn`'s `MarginContainer` — go straight to fill-vertically anchoring rather than raw offsets here (see that row's note above on why the mechanical ×2 value is a couple pixels off anyway).
6. Fix `ui/OptionsScreen.tscn`'s `ColorRect` backdrop (`anchors_preset = 15`, full-rect — required, not optional, since this one is a visible gap in the paused-game cover-up right now) and `DoneButton` (`offset_left=820, offset_top=440, offset_right=918, offset_bottom=502`, or corner-anchor). Leave `ScrollRateLabel`/`ScrollRateSlider` and the two `OptionButton` controls (`ScreenResolutionOptionButton`/`DisplayModeOptionButton`, added since this audit) alone — all confirmed fine as-is, top-left corner.
7. Implement `combo_score_relocation.md`'s repositioning for `ui/ScoreHUD.tscn`/`ui/ScoreHUD.gd` — **not** a ×2 fix. Treat this with real priority, not backlog priority — the current slide-in animation is actively broken at the live canvas size (see the callout above), not just stale.
8. Playtest: does the combo counter slide in from genuinely off-screen and land at its new top-left resting spot next to Score? Do all four menus (title, multiplayer setup, pause, options) look correctly centered/cornered at 960×540? Does the options backdrop fully cover the screen with zero gaps around the edges?
9. Confirm — per `refactor_camera.md` — that `Camera.gd`'s bounds/zoom behavior is unaffected by these five files' changes (it should be; `Camera.gd` itself is untouched by this branch's diff so far). Note this is a separate question from whether `Camera.gd` needs updating for the *reserved command-card strip* — it does, per `command_card_layout.md`'s Core Decision 4, but that's out of scope for this doc specifically.

## Definition of Done

- [x] Target canvas size chosen and set in `project.godot` — `960×540`, confirmed live 2026-07-16
- [ ] `TitleScreen.tscn` menu box correctly centered at 960×540
- [ ] `MultiplayerSetup.tscn` menu box centered and back button correctly cornered
- [ ] `PauseMenu.tscn` panel correctly fills its intended vertical space at 540 tall
- [ ] `OptionsScreen.tscn` backdrop fully covers 960×540 with no gaps; Done button correctly cornered
- [ ] `combo_score_relocation.md`'s ScoreHUD repositioning implemented (supersedes a plain ×2 fix here) — treat as urgent, not backlog, since the slide-in is currently broken
- [ ] Camera zoom/bounds behavior confirmed unaffected by these five files' changes (no `Camera.gd` changes needed or made for *this* doc's scope)
- [ ] (Optional but recommended) Repositioned elements converted to anchors rather than left as newly-recomputed raw offsets, so the next canvas resize (e.g. the command-card strip) doesn't repeat this audit
