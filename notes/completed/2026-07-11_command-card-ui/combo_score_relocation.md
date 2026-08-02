# Feature: Reposition Score/Combo Display Within the Top HUD

**Status:** Not started — design/implementation guide. **Decision reversed 2026-07-13:** the original version of this doc moved Score/Combo down into the new bottom command-card strip, under the minimap. The developer overrode that after weighing both options directly: score/combo is "fluff" — information that's fundamentally unrelated to the command card, which is dense with actual gameplay/action information. It deserves its own separate location, not to be folded into an already-busy panel. **Score and Combo both stay at the top of the screen.** Combo moves from its current top-*right* resting spot to join Score at top-*left*; top-*right* is reserved for a future resource display (see below). A second, independent change was also decided in the same pass: the combo timer bar's depletion direction reverses from left-to-right to right-to-left.
**Phase:** No longer blocked on `command_card_layout.md`'s panel shell — since this display now lives in the top HUD, not inside the bottom strip, it's fully independent of the minimap/command-card work and can be done any time after the canvas resize lands.
**Relates to:** `command_card_layout.md` (canvas-size decision this depends on — the 960×540 total, not the bottom-strip internals), `2026-07-03_resolution/canvas_resize_blast_radius.md` (already documents `ScoreHUD.gd`'s canvas-size-dependent literals — this doc supersedes that section's specific fix), `ui/ScoreHUD.gd` / `ui/ScoreHUD.tscn`, `src/globals/GameManager.gd` (several `player.score_hud.*` call sites that must keep working unchanged).

---

## Why this needs its own doc, not just a reposition

The combo slide-in animation's numeric literals are split across two files — `ScoreHUD.tscn`'s resting offsets and `ScoreHUD.gd`'s `_slide_combo_display()`/`_process()` logic. `canvas_resize_blast_radius.md` already flagged this exact split as *"the one place in this whole audit where a plain visual scan of the `.tscn` file wouldn't catch the bug"* — worth repeating here because this move touches the same four numbers again, for a different reason.

**Important: don't apply that audit's mechanical ×2 rescale-in-place fix for `ScoreHUD` alongside this one.** That audit's recommendation assumed the elements stay in their existing corners at a bigger canvas. Combo is moving to a different corner entirely (top-right → top-left), which a linear rescale-in-place can't produce — do this doc's repositioning instead.

---

## What must stay exactly the same

`Player.gd:36` resolves `ScoreHUD` via a fixed path:

```gdscript
@onready var score_hud = $CanvasLayer/ScoreHUD
```

And `GameManager.gd` calls into that same reference from five separate places: `sync_score_bounty()`, `reset_combo_timer_for_players()`, `add_score_bounty_for_players()`, `resume_all_combo_timers()`, plus direct `.visible` toggles in `hide_player_score_huds()`/`reveal_player_score_huds()`.

**Recommendation: keep `ScoreHUD` exactly where it is in the scene tree** — a sibling of the new `CommandCardUI` under `Player.tscn`'s `CanvasLayer`, not nested inside it. Only reposition its *internal* `Control` children's offsets. `ScoreHUD`'s script logic (`increment_combo`, `reset_combo`, timer handling, save/load) needs no changes beyond the two items below — this is still fundamentally a repositioning task, just to a different destination than originally planned.

---

## What moves, and where to

Current positions (`ScoreHUD.tscn`, at the original 480×270 canvas):

| Element | Current position | Behavior |
|---|---|---|
| `ScoreLabel` / `ScoreBackground` | top-left, x≈39–114, y≈20–39 | Static, always in place |
| `ComboLabel` / `ComboBackground` / `ComboBar` | top-right, resting x≈369–466, y≈20–46 | Slides in from `x=490` (just off-screen right), moving left, every time `increment_combo()` fires |

**New target, at the committed 960×540 canvas:**

- **Score stays top-left.** Since it isn't relocating — only the canvas grew — the mechanical ×2 rescale from `canvas_resize_blast_radius.md` applies cleanly here: `ScoreLabel` → `offset_left=80, top=40, right=228, bottom=86`; `ScoreBackground` → `offset_left=78, top=50, right=228, bottom=78`.
- **Combo joins Score at top-left, stacked directly beneath it** — both are "glance at it, don't act on it" elements, so grouping them together in one corner is the point. A reasonable starting point (same left margin as Score, positioned just below its bottom edge):
  - `ComboLabel`: `offset_left=80, top=94, right=272, bottom=140`
  - `ComboBackground`: `offset_left=78, top=104, right=272, bottom=132`
  - `ComboBar`: directly beneath `ComboLabel`, mirroring its original relative offset to the label (`+22` at the old scale → `+44` at 2×) — `offset_left=80, top=138, right=270, bottom=146`
  
  **Treat these as a first-draft starting point, not committed pixels** — same "build the shell, then tune by eye" approach this project already uses for comparable calls (see `resolution_and_display_settings.md`'s `scale_mode` decision). Build it, glance at it next to Score, adjust.
- **Top-right is reserved for a future resource display** (e.g. something like the pasted design reference's `[W: 400 | M: 150]`). **Nothing to build here now** — a repo-wide check confirms no resource-gathering/economy system exists anywhere in this codebase yet (consistent with `known_bugs_and_debt`'s note that there's no unit production/training/build system either — that's Phase 10 base-building scope). This is just a placeholder reservation so a future resource HUD has an obvious, already-agreed-upon home and doesn't end up competing for the same top-left corner Score/Combo now occupy.

---

## Two independent fixes, not one

It's worth being explicit that this pass actually contains two separable decisions — do both, but don't conflate them:

### 1. Reposition (see above)
Move Combo from top-right to top-left, stacked under Score.

### 2. Reverse the combo timer bar's depletion direction

Independent of position — this is about which edge the bar drains from. `ComboBar` in `ScoreHUD.tscn` currently has `fill_mode = 1` (Godot's `FILL_END_TO_BEGIN`): the bar's value counts down from `default_timer_duration` (10.0) to 0 as the combo timer runs out, and with `fill_mode = 1` the filled region stays anchored to the bar's *right* edge and shrinks from the *left* inward — visually, the remaining-time fill drains left-to-right (its left edge marches rightward until nothing's left).

**Fix:** flip `fill_mode` to `0` (`FILL_BEGIN_TO_END`) in `ScoreHUD.tscn`. With the fill anchored to the *left* edge instead, the same countdown now drains from the *right* inward — right-to-left, as requested. This is a single property change on the `ComboBar` node; nothing in `ScoreHUD.gd`'s value-setting logic (`_process()`'s `combo_bar.value = ...` lines) needs to change, since `fill_mode` only affects which direction the same underlying value visually fills from.

### The slide-in animation direction — needs to flip to match the new corner

`ScoreHUD.gd`'s `_slide_combo_display()`/`_process()` today slide Combo in from off-screen *right* (`x=490`), moving *left*, toward a rest position that used to be near the right edge. Now that the rest position is near the *left* edge instead, sliding in from the right no longer makes sense (it would cross behind/over Score on its way in). Mirror the existing mechanic instead of inventing a new one — enter from off-screen *left*, moving *right*:

```gdscript
# _slide_combo_display(): start further left than the new rest position, e.g.:
combo_label.position.x = -100.0
combo_background.position.x = -101.0

# _process(): flip the comparison and direction to match:
if combo_label.position.x < 80.0:      # new rest x, see above
    combo_label.position.x += 20.0
if combo_background.position.x < 78.0:
    combo_background.position.x += 20.0
```

This is the minimal-change option — same mechanic, mirrored. A vertical slide-down-from-above is also worth trying by eye (arguably reads even more naturally for a top-anchored element than sliding sideways does), but isn't the default recommendation here since it would mean writing new logic rather than mirroring what's already proven to work.

---

## Why staying at the top (not moving to the bottom strip) is a good call, not just the original layout by default

Worth stating plainly, since the original version of this doc argued the opposite: keeping Score/Combo at the top separates two genuinely different categories of UI. The bottom command-card strip (minimap, selection panel, command buttons) is where a player looks to *act* — dense, click-heavy, referenced constantly during micro. Score/Combo is purely observational — nothing to click, nothing that changes what you do next, just a running readout. Keeping it at the top, out of the action-oriented strip, means it never competes for attention or space with the things that actually need a decision made. It also keeps it in a player's peripheral vision during fast action (kills, combos ticking up) without requiring an eye trip all the way down to the bottom of the screen, which the original bottom-strip plan would have required.

---

## Implementation Steps

1. Confirm the canvas resize (960×540, per `command_card_layout.md`) is applied — this doc's numbers assume it.
2. Reposition `ScoreLabel`/`ScoreBackground` per the ×2 mechanical rescale above (top-left, unchanged corner).
3. Reposition `ComboLabel`/`ComboBackground`/`ComboBar` to the new top-left, stacked-under-Score starting point above.
4. Flip `ComboBar.fill_mode` from `1` to `0` in `ScoreHUD.tscn`.
5. Update `ScoreHUD.gd`'s `_slide_combo_display()` and `_process()` per the mirrored slide-in logic above (or try the vertical alternative by eye).
6. Playtest: trigger combo increments (kill a unit) and confirm the slide-in still reads as dynamic/eye-catching, lands correctly next to Score, doesn't overlap anything, and the timer bar visibly drains right-to-left.
7. Confirm every `GameManager.gd` call site into `player.score_hud.*` still works unchanged — it should, since neither the node path nor the public API changed.

---

## Definition of Done

- [ ] Score stays top-left, rescaled ×2 for the new canvas
- [ ] Combo relocated to top-left, stacked under Score (not top-right, not under the minimap)
- [ ] Top-right corner left empty, reserved for a future resource display
- [ ] `ComboBar.fill_mode` flipped so the timer bar depletes right-to-left
- [ ] Slide-in-on-increase animation preserved, retargeted to enter from the new direction toward the new resting position
- [ ] `ScoreHUD` node path (`$CanvasLayer/ScoreHUD`) and public API unchanged — no `GameManager.gd` or `Player.gd` changes needed beyond what `command_card_layout.md` already covers
- [ ] Manually verified: combo increments still visually read as dynamic in the new location, don't overlap Score, timer bar drains in the correct direction
