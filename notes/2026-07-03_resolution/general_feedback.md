# Resolution + Camera: Overview

General entry point for this batch of notes, dated 2026-07-03. This wasn't on the existing roadmap — it came out of a request to add player-configurable resolution, which turned into a camera correctness audit once it became clear the two are entangled.

**Update 2026-07-16, on branch `screen_resolution_adjustments`:** most of "Recommended order of work" below is now done, not just planned — confirmed by reading the current code, not just git history. `refactor_camera.md`'s fixes are almost entirely implemented (one small gap remains, noted in that doc). The base canvas has grown twice since this doc was written — first to `960×540` on 2026-07-13 (a clean ×2 of the original `480×270`, decided partly for this doc's own reasons and partly to reserve space for a future command-card UI — see `2026-07-11_command-card-ui/`). `resolution_and_display_settings.md`'s feature is mid-implementation: `project.godot` and `OptionsManager.gd` are done, `OptionsScreen.tscn`/`.gd` wiring is the current in-progress piece. If you're orienting yourself in this folder now, treat the per-doc Status lines as the source of truth over this overview's original framing below — each doc has been individually re-verified against current code.

---

## What's in this folder

| Doc | Covers |
|---|---|
| `refactor_camera.md` | Audit of the current camera (zoom, panning, bounds-clamping) plus the fixes needed to make it safe for both resolution changes and multiplayer. **Start here.** |
| `resolution_and_display_settings.md` | The actual feature: letting players pick a window resolution and toggle fullscreen. Implementation guide covering `project.godot`, `OptionsManager`, and `OptionsScreen`. |
| `notes_multiplayer.md` | Focused safety analysis: why window resolution and camera changes are client-local and don't require any networking changes, plus the one real bug that needs fixing first to be able to verify that. |
| `notes_ui_scaling_and_command_card.md` | Forward-looking notes so this work doesn't box in a future command card or other persistent HUD UI. Nothing to build now — just design constraints to keep in mind. |
| `canvas_resize_blast_radius.md` | Concrete audit of every file that would need to change if you grow the base 480×270 canvas (e.g. to 640×360) to show more units without zooming out. Written because the developer is leaning toward this over just lowering default zoom. |
| `notes_positional_audio.md` | Future planning (Phase 6) — how RTS-style positional/distance-based audio works in Godot, why it depends on the camera "current" fix above, and a sound-flooding risk specific to this game's hundreds-of-units goal. Not part of this batch's actual scope, included here because it shares the camera dependency. |

## The headline finding

You asked to double-check that the camera works properly, including zoom. It mostly does — the zoom math, edge scrolling, and WASD panning all function as designed, just with a couple of naming/duplication cleanups worth doing (`refactor_camera.md`). But the investigation surfaced something more important: **there's no code anywhere in the project that explicitly designates which `Camera2D` should drive a given client's own screen in multiplayer.** Every `Player` node — including the ones representing *other* connected players — has its own camera, and nothing marks one as "current" the way `ScoreHUD` visibility is already correctly gated per-player. This is very likely why, if you haven't specifically tested it, a joining client's camera may not actually be responding to that client's own input the way it looks like it should. This needs to be fixed and verified with an actual 2-client LAN test before you can trust any other multiplayer camera behavior, including the resolution feature.

The fix is small (one `make_current()` call, mirroring a pattern already in the codebase) — see `refactor_camera.md` for the full writeup and a manual test plan.

## A second confirmed bug: command/selection coordinates drift from camera smoothing

Independently suspected by the developer and confirmed by reading the code: box selection and command issuing can land in the wrong world location, most noticeably right after zooming. The zoom-scaling math itself is correct. The actual cause is that `Camera2D`'s `position_smoothing_enabled = true` makes the visually-rendered camera position lag behind the `position` property, but `Player.gd`'s screen-to-world conversion reads the un-smoothed `position` directly instead of `get_screen_center_position()`. Zoom changes trigger a bounds-clamp that can snap `camera.position`, and clicking during the smoothing catch-up window resolves to the wrong world coordinate — an error whose visual size scales with zoom level, which is why it specifically reads as a "zoom" problem. Fix is a one-line accessor swap in four call sites; full writeup and a diagnostic test in `refactor_camera.md`.

## The other headline finding: the resolution feature is smaller than it looks

Because `project.godot` already uses `window/stretch/mode="viewport"`, the game already renders internally at a fixed 480×270 canvas and lets Godot scale that up to whatever the real window size is. The "GBA-sized" feeling isn't a hard limitation — it's that nothing currently sets a larger default window size or exposes a way to change it. Once the camera fix above is in place, adding resolution/fullscreen options is a genuinely contained feature: a project-settings default, a couple of new `OptionsManager` fields, and two new controls on the existing options screen. **No camera math needs to change, and no networking code needs to change**, as long as you keep the internal 480×270 canvas fixed and only let players resize the *window* around it — see `resolution_and_display_settings.md` for why this is also the right call for multiplayer fairness, not just the simpler implementation.

## Recommended order of work

1. `refactor_camera.md` — add the `make_current()` fix, fix the `get_screen_center_position()` coordinate bug, do the manual single-player and 2-client test pass, do the small zoom-bounds de-duplication and resize-signal defensive change while you're already in `Camera.gd`.
2. `resolution_and_display_settings.md` — implement the window size / fullscreen feature once the camera fix is confirmed working, so you have a known-good baseline to test against.
3. `notes_multiplayer.md` — re-run its test plan once both of the above are in place, specifically with two clients on different resolutions.
4. `notes_ui_scaling_and_command_card.md` — nothing to implement now; keep in mind when you eventually design the command card, particularly the anchors-vs-raw-offsets note and the "reserve canvas space vs. overlay" decision.

## What's explicitly out of scope here

- Letting the internal design resolution itself vary (i.e., higher-resolution players seeing more of the map) — considered and deliberately not recommended, for the multiplayer-fairness reason covered in `resolution_and_display_settings.md` and `notes_multiplayer.md`. Worth an explicit conversation if you ever want to revisit it.
- Building the command card itself — `notes_ui_scaling_and_command_card.md` is groundwork for that, not the design of it.
- The unrelated pre-existing multiplayer disconnect gap (returning to main menu doesn't cleanly disconnect the ENet peer) — noted in prior sessions, unrelated to this work, don't let it muddy testing.
