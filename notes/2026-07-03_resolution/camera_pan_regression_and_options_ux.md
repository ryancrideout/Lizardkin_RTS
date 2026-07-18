# Bug: Camera Pan Range Collapsed on `SingleplayerTestMap` (+ Options UX Follow-up)

**Status:** Root cause corrected 2026-07-17 after live diagnostic logging disproved the original theory below. **The map-size framing this doc originally led with was wrong — do not resize `SingleplayerTestMap`.** The actual root cause and fix are in the "Actual Root Cause" section, inserted after the (retained, now-superseded) original analysis. Jump there directly if you're re-reading this.
**Phase:** Blocking — this needs to be fixed before `resolution_and_display_settings.md`'s own manual test plan (windowed/fullscreen combinations, pause-menu round trip) or `refactor_camera.md`'s manual multiplayer test pass can be run meaningfully. Right now, testing on `SingleplayerTestMap` produces a camera that appears broken for reasons unrelated to whatever you're actually trying to test.
**Relates to:** `canvas_resize_blast_radius.md` (same underlying theme — the canvas grew, something else didn't keep up), `refactor_camera.md` (the box-selection edge case this amplifies was already flagged there as a low-priority secondary risk), `resolution_and_display_settings.md` (the `OptionsScreen` UX fix in the second half of this doc), `maps/SingleplayerTestMap/`

---

## Why this doc exists

While actually testing the in-progress resolution/display-settings feature with a custom single-player game, two things appeared broken: the camera snapped to the right on load and couldn't be panned afterward, and box selection didn't land where it visually looked like it should. Both trace back to the same root cause — confirmed by decoding `SingleplayerTestMap`'s actual tile data rather than guessing — and both are a direct, if indirect, consequence of the canvas resize this whole `2026-07-03_resolution/` batch of work already committed to.

---

## Original theory (superseded — kept for the record, see "Actual Root Cause" below): the canvas grew, `SingleplayerTestMap` didn't

`SingleplayerTestMap`'s tilemap is **35×19 tiles = 1120×608 pixels** (confirmed by parsing `SingleplayerTestMapTileMap.tscn`'s raw `tile_map_data` — `GameManager.map_width`/`map_height` are derived directly from this via `BaseMap._set_map_dimensions()`).

`Camera.gd`'s un-zoomed visible span is `viewport_size / zoom`. At the *old* 480×270 canvas with zoom 1.0, that span was 480×270 (half-width/height 240×135), leaving a comfortable pan range against this map:

- X: `[0+240, 1120-240]` = **640px of room**
- Y: `[0+135, 608-135]` = **338px of room**

Those two margins (640px and 338px) aren't a coincidence — `1120 = 480 + 640` and `608 = 270 + 338`. This map was sized with exactly that much headroom around the old canvas, on purpose or not.

Now that the canvas is 960×540 (committed 2026-07-13, see `2026-07-11_command-card-ui/command_card_layout.md`), the camera's un-zoomed visible span at zoom 1.0 is 960×540 (half-width/height 480×270) — nearly the whole map. The valid pan range collapsed to:

- X: `[0+480, 1120-480]` = **160px of room**
- Y: `[0+270, 608-270]` = **68px of room**

Nobody touched the map, the camera, or anything map-size-related when the canvas grew — this is a pure interaction effect between two changes that were each individually fine on their own. `canvas_resize_blast_radius.md` audited every *UI* file for canvas-size assumptions; this is the same category of bug, just in map data instead of a `.tscn` offset, which is why it wasn't caught by that audit.

---

## Symptom 1: camera snaps right on load, then can't be panned

On scene load, the camera's starting position doesn't land inside the new 160×68px valid window, so `_fix_out_of_bounds_camera()` (`Camera.gd:96-109`) snaps it to the clamp boundary on the very first physics frame. With `position_smoothing_enabled = true` on the `Camera2D` (`Player.tscn`), that snap renders as a visible glide to the right rather than an instant cut — matching exactly what was observed. After that, the camera is sitting at (or almost at) both edges of a 160×68px range simultaneously, so WASD and edge-scroll have almost nothing left to do — it reads as "the camera doesn't move" even though, technically, a sliver of range still exists.

---

## Symptom 2: disjointed box selection

With only 160×68px of pan room, the mouse cursor is almost always near a screen edge during normal play — which continuously triggers `_handle_mouse_movement()`'s edge-scroll (`Camera.gd:80-94`). `_start_box_selection()` and `_finalize_box_selection()` (`Player.gd:139`, `Player.gd:146`) each independently read the camera's *current* position at the instant they're called — there's no snapshot-and-reuse of a single camera transform across a drag. If the camera moves between mouse-down and mouse-up (now very likely, given how little pan room exists), the two corners of the selection rectangle are computed against two different camera positions, so the box doesn't match what's rendered on screen.

**This isn't a new bug** — `refactor_camera.md` already flagged it, in its own words, as *"a narrower, less likely secondary case"*: scrolling/zooming mid-drag can desync a selection rectangle's two corners. That assessment was correct when it was written, back when the pan range was 640×338px and hovering near an edge for an entire drag was an unusual thing to do. The resolution change didn't introduce a new bug here — it took an existing rare edge case and made it the common case, by shrinking the "safe, non-edge" zone of the screen down to almost nothing.

---

## Actual Root Cause (confirmed 2026-07-17 via diagnostic logging — supersedes everything above)

The theory above was wrong, and the developer was right to push back on it — the strongest piece of counter-evidence was that `StressTestMap` (252×252 tiles = 8064×8064px, nowhere close to undersized) showed the same broken panning. That ruled out map size as the cause and pointed at something map-size-*independent* instead.

Temporary diagnostic logging (`print()` of `event.position`, `get_viewport().size`, `get_window().size`, and `camera.midpoint`/`camera.zoom`/`camera.get_screen_center_position()` in `Player.gd`'s box-selection functions, plus range logging in `Camera.gd`'s bounds-fix function) surfaced the real bug directly:

```
win.size=(1920, 1080) ... vp.size=(1920, 1080)
[START] event.pos=(520.0, 279.5) ... cam.midpoint=(960.0, 540.0) ...
```

**`get_viewport().size` inside `Camera.gd` was returning the actual OS window size (1920×1080, whatever resolution the player picked via the new `OptionsScreen` controls) instead of the fixed 960×540 design/content-scale resolution `window/stretch/mode="viewport"` is supposed to guarantee.** This contradicts what Godot's own documentation says `Viewport.size` should do under this stretch mode — but the live logs are unambiguous, so treat the documentation summary as wrong (or not applicable to this Godot version/configuration) and the empirical data as ground truth.

Meanwhile, every logged `event.position` value stayed within roughly `0–960` (x) and `0–540` (y), even though the real window was 1920×1080 — confirming that Godot's mouse input **does** correctly stay in the fixed logical/design space. So the mismatch is entirely one-sided: `Camera.gd`'s `viewport_size` (and everything derived from it — `width`, `height`, `camera.midpoint`) was wrongly tracking the real, resizable window, while `event.position` correctly stayed pinned to the fixed 960×540 canvas.

This one bug explains both symptoms:

- **Pan-range degeneracy, independent of map size:** with `viewport_size` wrongly doubled to 1920×1080, the camera's computed visible span at zoom 1.0 became 1920×1080 instead of 960×540 — nearly twice as large as intended. Against `SingleplayerTestMap` (1120×608), that's genuinely degenerate (as the diagnostic `X range`/`Y range` logs confirmed) — but not because the map is too small; because the camera thought its own view was twice as big as it should be. The original "enlarge the map" framing was solving a problem that didn't actually exist at the intended 960×540 view size.
- **Box-selection quadrant flip:** `camera.midpoint` was `(960.0, 540.0)` (wrongly derived from the real window size) while `event.position` correctly maxes out around `(960, 540)` (the real logical canvas). Since `event.position` can never exceed `camera.midpoint` in this state, `event.position - camera.midpoint` is always negative or zero on both axes, **regardless of where on screen you actually click** — every click computes as being up-and-to-the-left of the camera's center, just by a varying amount. That's precisely "a drag in the bottom-right quarter shows up in the top-left."

### The fix

In `Camera.gd`, replace `get_viewport().size` with `get_window().content_scale_size` — the Godot API that specifically returns the fixed base/design resolution from Project Settings, unaffected by the actual OS window size or fullscreen state. Two call sites:

```gdscript
func _ready() -> void:
	viewport_size = get_window().content_scale_size
	get_viewport().size_changed.connect(_on_viewport_size_changed)
```

```gdscript
func _on_viewport_size_changed():
	viewport_size = get_window().content_scale_size
	_recalculate_view_limits()
	_fix_out_of_bounds_camera()
```

No map needs to be resized. No other file needs to change. Once this lands, pull the temporary `print()` diagnostics added to `Camera.gd` and `Player.gd` during this investigation — they did their job.

---

## Fix A (retracted — do not do this): enlarge `SingleplayerTestMap`

**This section is kept only so the reasoning trail is visible; do not act on it.** It was based on the wrong root cause above. `SingleplayerTestMap` (1120×608px) is already comfortably large enough for a correctly-computed 960×540 camera view — restoring the original ~640×338px pan range once `viewport_size` is fixed. No map resize is needed.

Give the map enough margin around the *new* 960×540 canvas to restore a comfortable pan range at default zoom. To match the original feel exactly (640×338px of margin, the same amount `SingleplayerTestMap` was built with originally), the map needs to be at least:

- Width: `960 + 640` = **1600px = 50 tiles**
- Height: `540 + 338` = **878px = ~28 tiles**

That's a good starting target — round up a bit for comfort (e.g. 55×30 tiles) rather than sizing to the exact minimum.

**One thing worth knowing before you resize it, so you don't have to do this twice:** the margin needed to have *any* pan room at all gets much bigger as you zoom out, since visible span is `viewport_size / zoom`. At `Camera.gd`'s `MOST_ZOOMED_OUT = Vector2(0.2, 0.2)`, the visible span is `960/0.2 × 540/0.2` = **4800×2700px** — a map would need to be *at least* that large in both axes to have any pan range whatsoever at maximum zoom-out. That's a huge map for a small hand-placed 11-unit test scenario, and probably not worth chasing here — **this isn't a new problem the canvas resize introduced** (even the *old* 480×270 canvas needed a 2400×1350px map for pan room at max zoom-out, which `SingleplayerTestMap` never had either). Sizing for comfortable pan room at *default* zoom (1.0) is the actual regression to fix; not having pan room at extreme zoom-out on a small test map is a pre-existing, lower-priority characteristic, not something this doc is asking you to also solve. `StressTestMap` (252×252 tiles = 8064×8064px) is already sized well past this threshold, which is why it isn't affected by any of this.

---

## Fix B (optional, more robust): make `Camera.gd` degrade gracefully on undersized maps

Independent of fixing this specific map, `_fix_out_of_bounds_camera()`'s current logic doesn't handle the degenerate case gracefully — worth knowing about even if you don't act on it now:

```gdscript
func _fix_out_of_bounds_camera():
	if width == null or height == null:
		return
	if position.x > (limit_right - width / 2.0):
		position.x = (limit_right - width / 2.0)
	if position.x < (limit_left + width / 2.0):
		position.x = (limit_left + width / 2.0)
	...
```

These are two independent, sequential `if` checks, not a single `clamp()`. When `limit_right - width/2.0 < limit_left + width/2.0` (map narrower than the current visible span — exactly this bug's condition), the first check can set `position.x` to one value, and the second check immediately overrides it — the camera always ends up pinned at `limit_left + width/2.0`, never anywhere else, regardless of input. That's what produced the "stuck to the right/top" feel here specifically (rather than, say, a centered but cramped view). A more graceful fallback for this case would be to detect it and center the camera on the map instead:

```gdscript
func _fix_out_of_bounds_camera():
	if width == null or height == null:
		return
	if (limit_right - width / 2.0) < (limit_left + width / 2.0):
		position.x = (limit_left + limit_right) / 2.0
	else:
		if position.x > (limit_right - width / 2.0):
			position.x = (limit_right - width / 2.0)
		if position.x < (limit_left + width / 2.0):
			position.x = (limit_left + width / 2.0)

	if (limit_bottom - height / 2.0) < (limit_top + height / 2.0):
		position.y = (limit_top + limit_bottom) / 2.0
	else:
		if position.y < (limit_top + height / 2.0):
			position.y = (limit_top + height / 2.0)
		if position.y > (limit_bottom - height / 2.0):
			position.y = (limit_bottom - height / 2.0)
```

This wouldn't restore any actual pan room on a genuinely too-small map (there still isn't any, by definition, in that case) but it presents a centered, symmetric view instead of a pinned-to-one-corner one, and it removes a footgun for any future small map or extreme zoom-out level. This is still worth keeping as defensive hardening even though it turned out not to be the fix for the main bug — the real fix is the `content_scale_size` change in the "Actual Root Cause" section above.

### Confirmed regression when this was first implemented (2026-07-17) — get the Y-axis condition direction right

This doc originally left the y-axis as "mirror the same pattern above" without spelling it out, and that mirroring is a genuine trap: for X, `left` is the small-value bound and `right` is the large-value bound, so the degenerate check reads `right-side < left-side`. For Y, `top` is the small-value bound and `bottom` is the large-value bound — same roles, different names — so the correct mirror is `bottom-side < top-side`, **not** a literal text-swap of `right→top, left→bottom`.

When this was first applied, the y-axis condition was written as `(limit_top + height/2.0) < (limit_bottom - height/2.0)` — which is true precisely when a valid vertical range *exists* (the normal, common case, true on virtually every real map including a large one). That means the "center the camera" branch fired on *every* map with a normal vertical extent, and the real clamp logic only ran in the (rare) degenerate case — exactly backwards. Confirmed effect: `position.y` got force-reset to the map's exact vertical center every physics frame, on every map, everywhere — including maps with plenty of room, like `StressTestMap` (252×252 tiles = 8064×8064px). This is a much bigger, map-size-*independent* bug than anything Fix A addresses, and it's what actually explained "can't scroll to reach units" on a map that's nowhere close to undersized. The code block above has the corrected condition — double check your own copy matches `bottom-side < top-side`, not the inverted form.

---

## Fix C (optional): make box selection immune to mid-drag camera movement, regardless of map size

Even after the `content_scale_size` fix restores correct pan room, a player *can* still hover near a screen edge deliberately (to select units near the edge of the visible area) and trigger the same desync on any map, any time. If you want this class of bug fully closed rather than just made rare again:

- **Snapshot the camera transform once at drag-start and reuse it for both corners**, instead of re-deriving `camera.midpoint`/`camera.zoom`/`camera.get_screen_center_position()` independently in `_start_box_selection()` and `_finalize_box_selection()`. Store the values (or a small helper struct) when the drag begins, and use those same cached values when it ends, so both corners are always computed against one consistent camera state.
- **Or, simpler:** temporarily suppress edge-scroll while `is_selecting` is true (a one-line guard at the top of `_handle_mouse_movement()`), so the camera simply can't move mid-drag at all. This is a smaller change and matches how some RTS games behave (box-selecting locks the camera briefly) — worth trying by eye to see if it feels right before committing to the more involved snapshot approach.

Not required to unblock testing — the `content_scale_size` fix already does that for the reported case — but worth doing at some point since it's a real gap that isn't map-size-dependent.

---

## Implementation Steps

1. In `Camera.gd`, change `viewport_size = get_viewport().size` to `viewport_size = get_window().content_scale_size` in both `_ready()` and `_on_viewport_size_changed()` — this is the actual fix, per "Actual Root Cause" above.
2. Remove the temporary diagnostic `print()` statements added to `Camera.gd` (`_fix_out_of_bounds_camera()`'s range logging) and `Player.gd` (`_start_box_selection()`/`_finalize_box_selection()`'s logging) once the fix is confirmed working.
3. Manually verify on `SingleplayerTestMap` (no resize needed): camera doesn't snap on load, WASD/edge-scroll/middle-mouse-drag panning all work across a comfortable range, matching the original ~640×338px feel.
4. Manually verify on `StressTestMap`: panning reaches the Lizardkin units correctly on both axes.
5. Manually verify: box-select units anywhere on screen, including near corners, and confirm the selection rectangle matches what's rendered and what was actually dragged.
6. Keep Fix B's degenerate-bounds handling in `Camera.gd` (already applied, using `clamp()`) as defensive hardening for any future undersized map or extreme zoom-out — it's correct now and still worth having even though it wasn't the actual bug.
7. *(Optional)* Apply Fix C to make box selection immune to mid-drag camera movement regardless of map size.
8. Re-run `resolution_and_display_settings.md`'s manual test plan (Step 7 onward) now that the camera itself isn't a confounding variable.

## Definition of Done

- [ ] `Camera.gd` uses `get_window().content_scale_size` instead of `get_viewport().size` for `viewport_size`, in both call sites
- [ ] Temporary diagnostic `print()` statements removed from `Camera.gd` and `Player.gd`
- [ ] Manually verified: camera doesn't snap on load, pans smoothly across the full expected range on both `SingleplayerTestMap` and `StressTestMap` — no map resize involved
- [ ] Manually verified: box selection lands accurately anywhere on screen, including near corners
- [x] `Camera.gd` handles degenerate/narrow bounds by centering rather than pinning to one corner (Fix B — already applied correctly)
- [ ] *(Optional)* Box selection immune to mid-drag camera movement, independent of map size

---

# Follow-up: Grey Out the Resolution Dropdown When Not Windowed

Separate, much smaller issue surfaced during the same testing pass: changing the resolution dropdown while `display_mode` is Fullscreen or Exclusive Fullscreen visibly does nothing. That's expected — see the reasoning below — but the UI should reflect that rather than silently ignoring the input.

## Why this happens (not a bug)

Once `display_mode` is `Window.MODE_FULLSCREEN` or `Window.MODE_EXCLUSIVE_FULLSCREEN`, the OS forces the window to the monitor's native resolution, and `Window.size` assignments are ignored in that state — standard windowing behavior on every platform, not specific to Godot or this project. On top of that, this project already renders internally at a fixed `960×540` canvas (`window/stretch/mode="viewport"`) regardless of window size, so the resolution dropdown only ever controlled how big that fixed image gets upscaled to on the desktop. Fullscreen already maximizes that upscale target — there's no lower-fidelity "fullscreen at 1280×720" concept for this architecture to expose. The dropdown genuinely has nothing to do while a fullscreen mode is selected.

## The fix: disable the resolution `OptionButton` outside Windowed mode

`OptionButton` (like all `BaseButton`-derived controls) has a `disabled` property — setting it to `true` both greys it out visually (via the default theme) and blocks interaction, no custom styling needed.

In `OptionsScreen.gd`, add a small helper and call it from both `_ready()` and the display-mode change handler:

```gdscript
func _ready():
	scroll_rate_slider.value = OptionsManager.scroll_rate
	_populate_resolution_options()
	_populate_display_mode_options()
	_update_resolution_control_availability()

func _update_resolution_control_availability() -> void:
	screen_resolution_option_button.disabled = (OptionsManager.display_mode != Window.MODE_WINDOWED)

func _on_display_mode_option_button_item_selected(index: int) -> void:
	OptionsManager.display_mode = display_mode_option_button.get_item_metadata(index)
	OptionsManager.apply_display_settings()
	_update_resolution_control_availability()
```

Calling it from `_ready()` matters just as much as calling it from the change handler — without that, reopening the options screen while already in a fullscreen mode would show the resolution dropdown as enabled until the player touched the display-mode dropdown once, which would be a confusing, easy-to-miss inconsistency.

**Optional polish, not required:** a short `tooltip_text` on the resolution `OptionButton` (e.g. `"Only applies in Windowed mode"`) makes the *why* discoverable instead of just visually implied by the greyed-out state. Cheap to add at the same time, in the same `.tscn` edit pass, if you're already there.

## Implementation Steps

1. Add `_update_resolution_control_availability()` to `OptionsScreen.gd`, per the snippet above.
2. Call it once at the end of `_ready()`.
3. Call it at the end of `_on_display_mode_option_button_item_selected()`.
4. *(Optional)* Add a `tooltip_text` to `ScreenResolutionOptionButton` in `OptionsScreen.tscn` explaining why it's disabled outside Windowed mode.
5. Manually verify: open Options, select each display mode, confirm the resolution dropdown is enabled only for Windowed, and correctly reflects that state on a fresh open (not just after touching the display-mode dropdown once).

## Definition of Done

- [ ] Resolution `OptionButton` is disabled whenever `display_mode != Window.MODE_WINDOWED`
- [ ] Correct disabled/enabled state shown immediately on `_ready()`, not just after changing display mode once
- [ ] *(Optional)* Tooltip explains why the control is disabled
