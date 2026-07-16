# Command Card UI: Overview

General entry point for this batch, dated 2026-07-11. Off-roadmap, and a direct continuation of groundwork already laid in `2026-07-03_resolution/notes_ui_scaling_and_command_card.md` and `2026-07-03_resolution/canvas_resize_blast_radius.md` — this batch is "when you get there" for the command card those docs were written in anticipation of.

---

## What's in this folder

| Doc | Covers |
|---|---|
| `command_card_layout.md` | The core layout: a three-zone bottom bar mirroring StarCraft (minimap / selection-info panel / command card), the canvas-size decision this finally commits to, where it lives in the scene tree, and what v1 command card content actually is given no ability/build system exists yet. **Start here.** |
| `combo_score_relocation.md` | Repositioning the score/combo/timer display *within* the top-of-screen `ScoreHUD` overlay — Combo moves from top-right to top-left to join Score, preserving the slide-in-on-increase animation (now mirrored to enter from the left), without breaking any of `GameManager.gd`'s existing `player.score_hud.*` call sites. **Updated 2026-07-13: stays at the top, does not move into the bottom command-card strip** — see that doc for why. |
| `minimap_groundwork.md` | The minimap widget itself. Nothing exists today, so this proposes a concrete, performance-conscious technical approach — and explicitly rules out the naive one, given the 400-unit stress test happening in parallel in `notes/2026-07-08_large-scale-stress-test/`. |

---

## The headline findings

**This finally cashes in a decision two other docs deliberately left open.** `notes_ui_scaling_and_command_card.md` flagged "overlay the command card vs. reserve permanent canvas space" as a real decision to make "when you get there" — this batch is that moment, and it commits to reserving space (Option B), because a usable minimap + selection panel + button grid needs real real estate, not a strip fighting the world view for visibility.

**There are two separate, previously-independent reasons to resize the canvas — do them in one pass, not two.** `canvas_resize_blast_radius.md` already audits growing the canvas purely to show more units on screen. This batch's reserved command-card strip is a second, independent reason to touch the same setting. `command_card_layout.md` proposes one combined target shape (world view grows per the blast-radius audit's numbers, plus an added strip underneath) so neither the UI math nor the camera math gets redone twice.

**The camera needs a real, small change here — not zero.** `resolution_and_display_settings.md`'s "the camera needs no changes" finding is specific to plain window resizing; growing the *internal design canvas* to reserve UI space is the different case `refactor_camera.md` already flagged as needing a small, deliberate fix to `Camera.gd`'s usable-height math. `command_card_layout.md` calls this out explicitly so it doesn't get skipped by conflating the two.

**No ability/build/train backend exists yet.** A repo-wide check confirmed units only receive commands via direct keyboard input today (Move/Attack-Move/Patrol/Hold/Stop, all in `Player.gd`). V1 command card scope is a button grid mirroring those five existing commands through shared code — not a new gameplay system. That's real, separate future work.

**Updated 2026-07-13: Score/Combo stay at the top of the screen — they do not move into the bottom command-card strip.** The original plan here argued for relocating them under the minimap to redirect attention there. That was overridden after weighing it directly: score/combo is "fluff" — observational, nothing to click, fundamentally unrelated to the command card's dense, action-oriented content — and deserves its own separate location rather than competing for space in an already-busy panel. The slide-in animation is still being kept and still moves (Combo relocates from top-right to top-left to join Score, freeing top-right for a possible future resource display), just not down into the new strip. See `combo_score_relocation.md` for the full updated plan, including a second, independent change decided in the same pass: the combo timer bar's depletion direction reverses from left-to-right to right-to-left.

**No minimap code exists anywhere in the project today.** `minimap_groundwork.md` recommends a lightweight, throttled `_draw()`-based blip renderer reading unit positions directly from the existing `"Unit"` group — explicitly **not** a second `Camera2D`/`SubViewport` rendering the full scene a second time, which would roughly double per-unit render cost in exactly the 400-unit scenario `scaling_architecture_notes.md` is worried about.

**Updated 2026-07-11: the minimap must also support click-to-navigate and click-to-issue-command, with coordinates that match the main view exactly.** This is now core v1 scope, not a deferred nice-to-have — see `minimap_groundwork.md`'s dedicated section. It requires extracting `Player.gd`'s command-issuing logic into a shared `_queue_command_at_world_position()` helper (extending the same buttons-shouldn't-duplicate-logic refactor `command_card_layout.md` already calls for) so main-view clicks, `CommandCard` buttons, and minimap clicks all issue commands through one code path instead of three.

---

## Recommended order of work

1. ~~Finish `2026-07-03_resolution/refactor_camera.md`'s `make_current()` fix~~ — code fix confirmed in place 2026-07-16 (`Player.gd:42` plus the related coordinate-drift fix). The manual 2-client LAN test verifying it actually works is the one piece still open — do that before building this batch's camera changes on top of it.
2. Commit to the combined canvas resize (`command_card_layout.md`, Core Decision 3) and apply `canvas_resize_blast_radius.md`'s fixes to the four unrelated UI files while you're already touching canvas size.
3. Build the empty three-zone `CommandCardUI` panel shell.
4. Build `minimap_groundwork.md`'s minimap widget into the left zone.
5. Do `combo_score_relocation.md`'s repositioning any time after the canvas resize lands — it's independent of the bottom panel's dimensions now that Score/Combo stay at the top of the screen, not underneath the minimap.
6. Build the selection panel (middle) and command button grid (right), the latter by refactoring the existing keyboard command branches into shared functions rather than duplicating command logic.
7. Manually verify the whole panel on `stress_test_map.md`'s 400-unit map with the profiler running.

## What's explicitly out of scope here

- A real ability/build/train system — this batch only exposes the five commands that already exist via keyboard.
- Minimap click-to-recenter and a real terrain thumbnail — tracked as follow-ups in `minimap_groundwork.md`, not blockers.
- Changing the internal design resolution for gameplay-visibility reasons (letting bigger-screen players see more world) — that's a distinct, previously-declined idea in `resolution_and_display_settings.md` for multiplayer-fairness reasons, unrelated to reserving fixed UI space here.
