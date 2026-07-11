# Feature: Relocate Score/Combo Display Under the Minimap

**Status:** Not started — design/implementation guide.
**Phase:** Sub-task of `command_card_layout.md` — do this once that doc's canvas-size decision and panel layout are settled, since the new resting position depends on where the minimap panel actually ends up.
**Relates to:** `command_card_layout.md` (parent), `2026-07-03_resolution/canvas_resize_blast_radius.md` (already documents `ScoreHUD.gd`'s canvas-size-dependent literals — this doc supersedes that section's specific fix), `ui/ScoreHUD.gd` / `ui/ScoreHUD.tscn`, `src/globals/GameManager.gd` (several `player.score_hud.*` call sites that must keep working unchanged), `minimap_groundwork.md` (sibling — what this display sits underneath)

---

## Why this needs its own doc, not just a reposition

The combo slide-in animation's numeric literals are split across two files — `ScoreHUD.tscn`'s resting offsets and `ScoreHUD.gd`'s `_slide_combo_display()`/`_process()` logic. `canvas_resize_blast_radius.md` already flagged this exact split as *"the one place in this whole audit where a plain visual scan of the `.tscn` file wouldn't catch the bug"* — worth repeating here because this move touches the same four numbers again, for a different reason.

**Important: don't apply that audit's fix for `ScoreHUD` alongside this one.** That audit's recommendation was a mechanical ×1.3333 rescale to keep these elements hugging their *existing* top-left/top-right corners at a bigger canvas. This doc moves them to an entirely new location (under the minimap, bottom-left) as a deliberate redesign, not a rescale. Do this doc's repositioning instead of that audit's `ScoreHUD` fix — doing both would mean computing a rescaled position and then immediately throwing it away.

---

## What must stay exactly the same

`Player.gd:36` resolves `ScoreHUD` via a fixed path:

```gdscript
@onready var score_hud = $CanvasLayer/ScoreHUD
```

And `GameManager.gd` calls into that same reference from five separate places: `sync_score_bounty()`, `reset_combo_timer_for_players()`, `add_score_bounty_for_players()`, `resume_all_combo_timers()`, plus direct `.visible` toggles in `hide_player_score_huds()`/`reveal_player_score_huds()`.

**Recommendation: keep `ScoreHUD` exactly where it is in the scene tree** — a sibling of the new `CommandCardUI` under `Player.tscn`'s `CanvasLayer`, not nested inside it. Only reposition its *internal* `Control` children's offsets. Nesting it inside `CommandCardUI` would mean updating `Player.gd`'s path and, transitively, every one of `GameManager.gd`'s call sites — real risk for zero benefit, since a `Control` node's on-screen position doesn't depend on where it sits in the *node tree*, only on its own anchors/offsets and its `CanvasLayer`. `ScoreHUD`'s script logic (`increment_combo`, `reset_combo`, timer handling, save/load) also needs no changes — this is a pure repositioning task.

---

## What moves

Current positions (`ScoreHUD.tscn`, at the original 480×270 canvas):

| Element | Current position | Behavior |
|---|---|---|
| `ScoreLabel` / `ScoreBackground` | top-left, x≈39–114, y≈20–39 | Static, always in place |
| `ComboLabel` / `ComboBackground` / `ComboBar` | top-right, resting x≈369–466, y≈20–46 | Slides in from `x=490` (just off-screen) down to the resting x, every time `increment_combo()` fires |

New target: all five elements move to the left-hand zone of the new bottom command-card strip, stacked directly under the minimap panel (per the user's request — this is deliberately grouping "things you glance at without needing to act on them" together in one region).

### Slide direction — a real design choice, not just repositioning

The current slide is horizontal (right-to-left, sliding in from past the old right edge). Once this display lives in a fixed bottom-left zone instead of hugging a screen edge, two reasonable options:

- **(a) Keep it horizontal** — slide in from further left or right *within* the reserved bottom strip.
- **(b) Switch to vertical** — slide up from below the visible canvas into its resting spot under the minimap.

**Recommendation: (b).** It reads more naturally for something anchored to the bottom of the screen (matching the "rising up from off-screen" feel of a bottom HUD element), and it avoids sliding across/behind the minimap or selection panel, which a horizontal slide risks doing depending on final panel widths. This is a genuine aesthetic call — worth trying both by eye before committing, per this codebase's existing convention for these kinds of calls (see `resolution_and_display_settings.md`'s `scale_mode` decision for a comparable "just try it and look" recommendation).

### The actual numeric change

`ScoreHUD.gd`'s four literals (`_process()`'s two stop-check comparisons at lines 25/28, `_slide_combo_display()`'s two start-position assignments at lines 72-73) all need new values once the panel's final dimensions exist — this genuinely can't be computed on paper here, since it depends on the minimap panel's chosen width and the strip's chosen height from `command_card_layout.md`. Build the panel shell first, then come back and compute these against real numbers, the same "worked check" approach `canvas_resize_blast_radius.md` used for its own literal updates.

---

## Why this specific relocation is a good idea, not just space-finding

Worth stating plainly since it was called out as a deliberate side benefit, not an afterthought: today, the slide-in draws the eye to the top-right corner — away from both the (future) minimap and the actual battlefield. Landing it directly beside/under the minimap redirects that same "something just happened, look here" impulse toward a UI region players should already be glancing at regularly. This is a legitimate, standalone reason to make this move, independent of the panel needing the space.

---

## Implementation Steps

1. Wait for `command_card_layout.md`'s canvas size and minimap panel bounds to be finalized (this doc's exact numbers depend on them).
2. Reposition `ScoreLabel`, `ScoreBackground`, `ComboLabel`, `ComboBackground`, `ComboBar` offsets in `ScoreHUD.tscn` to sit under the minimap panel, keeping `ScoreHUD` itself a sibling of `CommandCardUI`, not a child.
3. Recompute `_slide_combo_display()`'s and `_process()`'s four numeric literals in `ScoreHUD.gd` for the new resting position and chosen slide direction (recommended: vertical, per above).
4. Playtest: trigger combo increments (kill a unit) and confirm the slide-in still reads as dynamic/eye-catching, lands correctly, and doesn't overlap the minimap or selection panel.
5. Confirm every `GameManager.gd` call site into `player.score_hud.*` still works unchanged — it should, since neither the node path nor the public API changed.

---

## Definition of Done

- [ ] Score/combo/timer elements repositioned under the minimap panel
- [ ] Slide-in-on-increase animation preserved, retargeted to the new resting position and direction
- [ ] `ScoreHUD` node path (`$CanvasLayer/ScoreHUD`) and public API unchanged — no `GameManager.gd` or `Player.gd` changes needed beyond what `command_card_layout.md` already covers
- [ ] Manually verified: combo increments still visually read as dynamic in the new location, don't overlap adjacent panels
