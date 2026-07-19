# Refactor: Camera (Resolution-Readiness + Multiplayer Correctness Audit)

**Status:** Almost entirely implemented — confirmed by reading the current `Camera.gd`/`Player.gd` on `screen_resolution_adjustments` (2026-07-16). `make_current()` is in `Player.gd`, all four coordinate-conversion call sites use `get_screen_center_position()`, the zoom constants are renamed (`MOST_ZOOMED_OUT`/`MOST_ZOOMED_IN`), the flag-based zoom_in/zoom_out/lerp mechanism from the original audit no longer exists (replaced with direct clamped zoom on wheel release — cleaner than what this doc asked for), and the duplicated bounds recalculation is unified into `_recalculate_view_limits()`. **One real gap remains**, found while verifying: see the callout right after "The Bug: No Explicit 'Which Camera Is Mine' Logic" section below — `_on_viewport_size_changed()` doesn't fully do what this doc's own Step 6 asked for. The two manual-test checklist items (2-client LAN verification, smoothing-disabled diagnostic) can't be confirmed from reading code — those are still yours to actually run.
**Phase:** Do before or alongside `resolution_and_display_settings.md`. This doc is the prerequisite; the resolution work assumes the fixes below are in place.
**Relates to:** `resolution_and_display_settings.md`, `notes_multiplayer.md`, `notes_ui_scaling_and_command_card.md`

---

## Why This Doc Exists

You asked two things at once: "does the camera actually work correctly (including zoom)?" and "will it keep working if players can change the game's resolution?" Those turned out to be the same investigation, because the answer to the second question depends entirely on *how* `Camera.gd` currently computes its bounds. Reading through `src/player/Camera.gd`, `src/player/Player.gd`, `src/player/Player.tscn`, and `maps/templates/BaseMap.gd` turned up one confirmed multiplayer-relevant gap and a couple of smaller things worth cleaning up while you're in this file. None of these are hypothetical "might be nice" items — they're all things that will bite you specifically once resolution options exist, because that's when this code path gets exercised in new ways for the first time.

---

## Current Architecture

### Relevant files

| File | Role |
|---|---|
| `src/player/Camera.gd` | Extends `Camera2D`. Handles WASD/arrow scrolling, edge-of-screen scrolling, mouse-wheel zoom, middle-mouse-drag panning, and clamping the camera to map bounds. |
| `src/player/Player.gd` | Owns the `Camera2D` (`@onready var camera = $Camera2D`). Uses `camera.midpoint`, `camera.zoom`, and `camera.position` to convert mouse screen coordinates into world coordinates for command issuing and box selection. |
| `src/player/Player.tscn` | One `Player` node per participant (local **and** remote, in multiplayer — see below), each with its own `Camera2D` child. |
| `maps/templates/BaseMap.gd` | Calls `_initialize_player_cameras()` once per map load, which calls `set_camera_parameters()` on **every** player's camera — including remote players' cameras. |
| `kobolds_rts/project.godot` | `[display]` section: `window/size/viewport_width=480`, `window/size/viewport_height=270`, `window/stretch/mode="viewport"`. No `window/stretch/aspect` key is set, so it's using Godot's default (`keep`). |

### How zoom currently works

`Camera.gd` defines:

```
const ZOOM_MAX = Vector2(0.2,0.2)
const ZOOM_MIN = Vector2(6,6)
```

Every mouse-wheel tick sets a one-shot flag (`zoom_in` or `zoom_out`) which is consumed in the very next lines of the same `_physics_process()` call — so despite the `lerp()` call, this is not actually a smooth interpolation over multiple frames. `lerp(zoom, zoom - Vector2(0.1,0.1), ZOOM_SPEED)` with `ZOOM_SPEED = 1` evaluates to exactly `zoom - Vector2(0.1,0.1)` every time, because a lerp with `weight = 1` just returns the target value outright. Functionally this means: **each wheel notch is a discrete 0.1 zoom-factor step, applied instantly.** That's a legitimate design choice for an RTS (discrete zoom levels are common), but the `lerp()` call is misleading — it reads like it's supposed to animate smoothly and doesn't. If a smooth zoom transition was the intent, `ZOOM_SPEED` needs to be a per-frame interpolation weight less than 1, applied every physics frame while zoom is "in flight" toward a target zoom value, not a one-shot multiplier consumed the instant the flag is set.

**Naming is inverted from what you'd expect.** `ZOOM_MAX = Vector2(0.2, 0.2)` is the *smallest* zoom number, which in Godot's `Camera2D` means the camera shows *more* of the world — i.e., this is actually the maximum zoomed-**out** state. `ZOOM_MIN = Vector2(6,6)` is the *largest* zoom number, meaning maximum zoomed-**in**. The variables are named for the numeric value, not the visual effect, which is backwards from how you'll want to reason about it later (e.g., when you add a "zoom sensitivity" or "invert zoom" option). Similarly, the `zoom_in` flag is set by `mouse_wheel_down` and *decreases* the zoom value — i.e., "zoom_in" actually zooms the camera **out**. This isn't a functional bug (scroll-down-to-zoom-out is a completely reasonable and common convention), but the variable names say the opposite of what they do, which will cause confusion the next time you or anyone else touches this file. Worth a rename pass: something like `ZOOM_OUT_LIMIT` / `ZOOM_IN_LIMIT`, or better, name them by effect (`MOST_ZOOMED_OUT`, `MOST_ZOOMED_IN`) so the constant name and its Vector2 magnitude can't drift out of sync again.

### How the camera's world-space bounds are computed

`set_camera_parameters()` (called once per map, from `BaseMap._initialize_player_cameras()`):

```
_set_width(viewport_size[0])
_set_height(viewport_size[1])
_set_camera_midpoint()
_set_limits(0, 0, GameManager.map_width, GameManager.map_height)
```

`viewport_size` is captured **once**, at node-ready time, via `@onready var viewport_size = get_viewport().size`. It is never refreshed after that. Every subsequent zoom step recomputes `width`/`height` by dividing this cached `viewport_size` by the current zoom factor, and re-derives the clamp limits (`limit_right`, `limit_bottom`) from `GameManager.map_width / zoom` and `GameManager.map_height / zoom`. This is the piece that matters most for the resolution work — see the next section.

### How screen-to-world conversion works (this is the multiplayer-relevant part)

`Player.gd` converts mouse clicks to world positions like this, in several places (`_start_box_selection`, `_finalize_box_selection`, `_read_and_queue_command`, `_read_shift_command`):

```
var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.position)
```

This is resolved **locally, before anything goes over the network.** By the time a command reaches `issue_units_command.rpc(...)`, it already carries a resolved world-space `Vector2`, not a screen coordinate. That's the right design — it means each client's camera, zoom level, and window resolution are free to differ from every other client's without corrupting the shared simulation. This is good news for both the camera cleanup and the resolution feature: **neither one is a multiplayer-safety risk in terms of what gets sent over RPC.** See `notes_multiplayer.md` for the full writeup, but the short version is: window resolution and camera zoom are both purely client-local presentation concerns given the current architecture, and that will remain true after these changes, as long as the fix below is made.

---

## The Bug: No Explicit "Which Camera Is Mine" Logic

This is the one that actually matters and needs hands-on verification.

In Godot, only one `Camera2D` can be the "current" camera for a given `Viewport` at a time — that's the camera that actually controls what's rendered and what `get_viewport().get_mouse_position()` etc. are measured against. Every `Player` node — **including the `Player` nodes instantiated locally to represent *remote* players in a multiplayer game** — has its own `Camera2D` child (`Player.tscn`). `BaseMap._instantiate_players()` adds every player (local and remote) as siblings under the map, in the same order on every machine, because `GameManager.Players` is populated identically on all peers via the `send_player_information` RPC broadcast in `MultiplayerSetup.gd`.

I checked every `.gd` and `.tscn` file in the project for `current`, `make_current`, or any equivalent — there is **no code anywhere that explicitly marks a specific `Camera2D` as the active one.** Compare this to `ScoreHUD`, where the equivalent problem (each client should only see their *own* score HUD, not every player's) is explicitly solved in `Player._ready()`:

```
if $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id():
    score_hud.set_should_be_visible(true)
else:
    score_hud.set_should_be_visible(false)
```

Nothing analogous exists for the camera. Whichever `Camera2D` ends up "current" is left entirely to Godot's implicit fallback behavior for un-designated cameras. Depending on Godot's exact fallback rule (generally: the first enabled `Camera2D` added to the tree for a given viewport becomes current if no camera has explicitly claimed the slot), this most likely means **every client's view is being driven by whichever `Player` node happens to be instantiated first** — typically index 0 in `GameManager.Players`, i.e. the host — rather than each client's own player. If that's what's happening, every joining client would see the game scrolled/zoomed to match the host's camera, not their own, and their own WASD/edge-scroll/zoom input would be silently fighting over control of a camera that isn't "theirs" in any code sense (it would just happen to be current because nothing else claimed the slot first).

**I cannot verify this from static analysis alone** — it depends on the exact Camera2D fallback semantics in your installed Godot 4.6 build and needs to be confirmed in-editor or via an actual 2-client LAN session. But regardless of what the implicit default turns out to be doing right now, this is fragile either way: there's no code guaranteeing "my own camera drives my own screen," which is a correctness requirement, not an optimization. It should be made explicit rather than left to fall out of add-order.

### The fix

Mirror the `score_hud` pattern in `Player.gd` `_ready()`:

```
if $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id():
    camera.make_current()
```

This should happen unconditionally — including in single-player, where there's only one `Player`/`Camera2D` pair and this is a no-op safety net. Do **not** gate this on `game_type == MULTI_PLAYER`; there's no reason to special-case single-player here and it removes one thing to keep in sync later.

### Manual test plan (do this before touching anything else in this doc)

1. **Single-player, current behavior:** Start a singleplayer game. Confirm WASD, edge scrolling, middle-mouse drag panning, and mouse-wheel zoom (both directions) all work and feel correct. Zoom in until you hit `ZOOM_MIN` (most zoomed in) and confirm it stops instead of overshooting or letting the camera clip out of map bounds. Zoom out until you hit `ZOOM_MAX` (most zoomed out) and confirm the same.
2. **Multiplayer, current behavior — this is the important one:** Host a LAN game and join with a second client on a different machine (or a second instance on the same machine, if you can run two Godot instances against one project — the Godot editor's "run multiple instances" debug option is the fastest way to test this without needing two physical machines). On the **joining client**, try scrolling and zooming. Does the joining client's screen move/zoom the way *their own* input suggests it should, or does it seem to be reacting to the host's camera state, or not responding at all to camera changes from other clients? This directly tests the bug above.
3. **After applying the `make_current()` fix:** repeat step 2 and confirm each client's camera now independently follows only that client's own scroll/zoom/pan input, with no cross-talk.

This test plan matters independent of the resolution work — it's a pre-existing correctness question your explicit ask ("does the camera work properly?") surfaced. But it's also a hard prerequisite for the resolution feature: if you ship resolution options while this is unresolved, you won't be able to tell whether a camera problem a player reports is caused by their resolution setting or by this pre-existing issue.

---

## The Bug: Command/Selection Coordinates Drift From Camera Smoothing (Worst Right After Zoom Changes)

Raised by the developer as a suspicion ("zooming in/out throws a wrench into command coordinates") and confirmed by reading the code — this is a real bug, not a misperception, though the root cause is smoothing, not the zoom-scaling math itself.

The screen-to-world conversion formula used in all four coordinate-conversion call sites in `Player.gd` (`_start_box_selection`, `_finalize_box_selection`, `_read_shift_command`, `_read_and_queue_command`) is:

```
var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.position)
```

The `/ camera.zoom` term is correct — dividing a screen-space offset from center by the current zoom factor to get a world-space offset is the right formula at any zoom level, and I could not find a flaw in that part of the math.

The actual bug is the `+ camera.position` term. `Player.tscn`'s `Camera2D` node has `position_smoothing_enabled = true`, which means Godot renders the camera at a smoothed position that lags behind and interpolates toward whatever `position` is set to — it does not snap instantly. Reading `camera.position` from script returns the **target** position you (or the clamping logic) most recently set, not the position actually being rendered on screen at that instant. The correct accessor for "where is the camera actually centered on screen right now" is `camera.get_screen_center_position()`, which none of the four call sites use.

**Why this shows up specifically around zoom changes:** every zoom step recalculates the camera's valid position bounds and calls `_fix_out_of_bounds_camera()`, which can clamp/snap `camera.position` to a new value if the old position is no longer valid at the new zoom level. With smoothing enabled, the screen takes several frames to visually catch up to that snap. If a player clicks during that catch-up window — a very natural thing to do, since zooming and then immediately clicking on newly-visible content is a normal sequence of actions — the formula resolves the click using where the camera is *heading*, not where it's *currently rendered*, producing a world-space error. That error is a fixed amount of world distance, but its on-screen visual impact scales with zoom: the more zoomed in, the more that same world-space error is magnified into a click that visibly lands in the wrong place. This is why it reads as "zoom breaks the coordinates" even though zoom itself isn't the flawed term in the formula.

One corroborating data point: `PauseMenu.gd`'s `handle_pause_call()` already explicitly sets `camera.position_smoothing_enabled = false` when the pause menu opens (restoring it to `true` on resume) — evidence that camera smoothing has already caused at least one other unwanted-behavior situation elsewhere in this same script, in a different context (residual drift while paused).

There is also a narrower, less likely secondary case worth knowing about: if a player scrolls the mouse wheel to zoom *while* mid-drag on a box selection (holding the left mouse button down), `_start_box_selection` and `_finalize_box_selection` each independently resolve their own screen event to world space using whatever zoom/position was live *at that exact moment* — which is individually correct for each point, but if a zoom-triggered position clamp happens mid-drag, the two ends of the selection rectangle were computed against different camera states. This is a narrow edge case (requires scrolling and dragging simultaneously) and almost certainly not the dominant cause of the day-to-day feeling being described, but worth being aware of as a secondary contributor.

**The fix:** replace `camera.position` with `camera.get_screen_center_position()` in all four `Player.gd` coordinate-conversion call sites. This preserves the visual smoothing (still a nice polish feature for camera movement) while making the actual hit-testing math always agree with what's currently on screen, regardless of whether the camera is mid-transition from a recent zoom, pan, or edge-scroll.

**How to confirm before committing to the fix:** temporarily set `position_smoothing_enabled = false` on the `Camera2D` node and see if the box-selection/command-issuing misalignment goes away, especially right after zooming. If it does, that confirms smoothing lag as the mechanism, and the `get_screen_center_position()` fix above is the right one (since it fixes the math without sacrificing the smoothing visual). If some misalignment persists even with smoothing off, that would point at something else and is worth reporting back.

---

## Making the Camera Resolution-Safe

This is the part that's actually good news: **because `project.godot` uses `window/stretch/mode="viewport"`, the internal game resolution (480×270) is decoupled from the actual OS window size already, and Godot handles the scaling between them automatically.** With this stretch mode, `get_viewport().size` inside `Camera.gd` reports the fixed *design* resolution (480×270) — not the real window pixel dimensions — regardless of what size window the player has, whether they're in fullscreen, or what monitor resolution they're on. That means:

- **If the resolution feature only changes the OS window size / fullscreen state** (the recommended scope — see `resolution_and_display_settings.md`), **`Camera.gd` needs zero changes to keep working.** `viewport_size`, `width`, `height`, and all the zoom-limit math stay correct without modification, because none of those inputs change when the window is resized. This is the single most important finding in this doc for scoping the resolution work: you do not need to touch camera math to let players resize the window or go fullscreen.
- **If you ever decide to let the *design* resolution itself change** (e.g., an accessibility "UI scale" option, or widening the base canvas to fit a command card — see `notes_ui_scaling_and_command_card.md`), **then** `Camera.gd` needs to react to that change, and the current code will not, because `viewport_size` is captured once at `@onready` time and never refreshed.

### Recommended defensive change (do this regardless of which resolution approach you pick)

Even though the plain "just resize the window" approach doesn't strictly require it, it costs little and removes a footgun: connect to the viewport's resize signal and re-run the parameter setup.

In `Camera.gd`, replace the `@onready var viewport_size = get_viewport().size` line with a `_ready()` that does the initial capture *and* connects a handler:

- Connect `get_viewport().size_changed` to a new method, e.g. `_on_viewport_size_changed()`.
- That method should re-read `get_viewport().size` into `viewport_size`, then call the same width/height/midpoint/limit recalculation that `set_camera_parameters()` already does for the un-zoomed case, but applied at the *current* zoom level (not reset to 1.0) — i.e., extract the body of the zoom-limit recalculation (the four lines repeated in both the `zoom_in` and `zoom_out` blocks: `_set_width(...)`, `_set_height(...)`, and the two `_set_limits(...)` calls) into a single shared private method, say `_recalculate_bounds()`, and call that from both the zoom handlers and the new resize handler. Right now that block is duplicated verbatim between `zoom_in` and `zoom_out` — pulling it into one method also fixes that duplication while you're there.
- After recalculating, also re-run `_fix_out_of_bounds_camera()` once, in case the new bounds put the camera position outside the (possibly now-smaller) valid range.

With `window/stretch/mode="viewport"`, this signal should never actually fire from a plain window resize (that's the whole point of that stretch mode) — but it's cheap insurance if you ever add a "UI scale" or "internal render resolution" option later, or if you change the stretch mode itself for any reason. Without it, that future change would silently reintroduce stale-bounds bugs that would be confusing to debug months from now, because the camera would *mostly* work and only misbehave at the edges of the map.

### Confirmed gap in the current implementation (2026-07-16)

The resize-signal connection described above **is wired up, but incompletely.** Reading the current `Camera.gd`:

```gdscript
func _on_viewport_size_changed():
	viewport_size = get_viewport().size
	_fix_out_of_bounds_camera()
```

This updates `viewport_size` and re-clamps the camera's *position*, but never calls `_recalculate_view_limits()` (the method this same refactor correctly extracted to de-duplicate the zoom-handler bounds math — see Implementation Step 5 below, which **is** done). Since `width`/`height` are derived from `viewport_size[0] / zoom[0]` and `viewport_size[1] / zoom[1]` inside `_recalculate_view_limits()`, skipping that call means `width`/`height` — and therefore every keyboard/edge-scroll clamp that reads them (`_handle_keyboard_movement()`, `_handle_mouse_movement()`, `_fix_out_of_bounds_camera()` itself) — silently keep using stale values computed against the *old* `viewport_size` after a resize.

**Fix:** call `_recalculate_view_limits()` before `_fix_out_of_bounds_camera()` in `_on_viewport_size_changed()`:

```gdscript
func _on_viewport_size_changed():
	viewport_size = get_viewport().size
	_recalculate_view_limits()
	_fix_out_of_bounds_camera()
```

**Practical severity right now: low, but worth closing anyway.** Under `window/stretch/mode="viewport"`, `get_viewport().size` reports the fixed design canvas (currently `960×540`), which doesn't change from OS window resizing or fullscreen toggling — so in the game's current architecture, this signal likely never actually fires during normal play, and the stale-`width`/`height` bug never surfaces. This is exactly the "cheap insurance" scenario the original doc described, not a live bug today. It would matter the moment anything changes the design canvas at runtime (there's no such feature planned currently) — until then, this is a one-line gap worth closing while the file is fresh in mind, not an urgent fix.

---

## Implementation Steps

1. ✅ **Add the `make_current()` fix to `Player.gd` `_ready()`** — done, confirmed at `Player.gd:42`, correctly gated on multiplayer authority.
2. ⏳ **Run the manual test plan** (single-player + 2-client LAN, before and after the fix) — can't be confirmed from reading code. If this hasn't actually been run with two connected clients yet, it's still the one thing standing between "the fix is in" and "the fix is verified."
3. ⏳ **Confirm the smoothing/coordinate-drift bug's mechanism** via the temporarily-disabled-smoothing diagnostic — same caveat, this is a runtime observation, not something code-reading can confirm either way.
4. ✅ **Replace `camera.position` with `camera.get_screen_center_position()`** in all four `Player.gd` coordinate-conversion call sites — done, confirmed at all four (plus three more call sites that also got the fix: 7 total occurrences of `get_screen_center_position()` in the current file, zero remaining uses of raw `camera.position` for coordinate math).
5. ✅ **Extract the duplicated zoom-bounds recalculation** into a single method — done, as `_recalculate_view_limits()`, called from `set_camera_parameters()` and both zoom-in/zoom-out branches in `_physics_process()`.
6. ⚠️ **Add the `get_viewport().size_changed` connection** — done, but incompletely: it re-clamps position without first recalculating `width`/`height` via `_recalculate_view_limits()`. See the confirmed-gap callout above for the one-line fix.
7. ✅ **(Optional, cleanup only) Rename the zoom constants** — done: `MOST_ZOOMED_OUT`/`MOST_ZOOMED_IN`. The `zoom_in`/`zoom_out` flag variables this note also flagged as confusingly-named no longer exist at all — the whole one-shot-flag/lerp mechanism was replaced with a direct clamped zoom on wheel release, which is a cleaner fix than the rename this step originally asked for.
8. **Do not start (or continue) `resolution_and_display_settings.md` implementation until steps 2–3 above are actually run**, not just code-complete. The code fixes for both bugs are in, but neither bug's *fix* has a confirmed test pass behind it yet per a from-code review — worth actually doing steps 2–3 before trusting multiplayer camera behavior while other work (the resolution feature, the command-card UI) builds on top of it.

---

## Common Mistakes to Avoid

**Gating the `make_current()` call on game type.** Don't wrap it in `if GameManager.get_game_type() == GameManager.MULTI_PLAYER`. Call it unconditionally in `_ready()` for every `Player` — in single-player there's exactly one camera and one authority, so the authority check trivially passes and the call is a harmless no-op.

**Forgetting this runs for remote players too.** `Player._ready()` executes for every `Player` node instantiated on a given machine, including the ones representing other people. The authority check is what prevents a client from making a *remote* player's camera current on their own screen — don't remove or weaken that check thinking it's redundant.

**Testing only in single-player.** The bug this doc identifies is invisible in single-player by construction (there's only one camera, so it's trivially "current" no matter what). You must test with at least two connected peers to observe or confirm-fixed this issue.

**Confusing "camera doesn't need to change for resolution" with "camera doesn't need any changes at all."** The `make_current()` fix and the resize-signal defensive change are both still worth doing — they're just independent of *why* you originally asked about resolution. Don't skip them because the stretch-mode finding says the window-resize case is already safe.

**Fixing the smoothing/coordinate bug by disabling smoothing instead of fixing the accessor.** Setting `position_smoothing_enabled = false` permanently would "fix" the misalignment, but it also removes a real visual polish feature (smooth camera follow) that has nothing to do with the underlying bug. The correct fix is swapping to `get_screen_center_position()`, not disabling smoothing — use disabling smoothing only as a temporary diagnostic step to confirm the bug's mechanism, not as the shipped fix.

---

## Definition of Done

- [x] `Player.gd` explicitly calls `camera.make_current()` gated on multiplayer authority, in `_ready()` — confirmed 2026-07-16
- [ ] Manual test confirms (pre-fix) whether the "every client sees Player 0's camera" bug is real — moot now that the fix already shipped; if you never ran this, there's no way to retroactively confirm the bug existed, only that it's guarded against now
- [ ] Manual test confirms (post-fix) each client's camera responds only to that client's own input in a 2+ client LAN session — **not yet confirmed from code; this is the one open item that actually matters**
- [ ] Diagnostic test (smoothing temporarily disabled) confirms the command/selection coordinate-drift bug's mechanism — same caveat, unconfirmed from code
- [x] All four `Player.gd` coordinate-conversion call sites use `camera.get_screen_center_position()` instead of `camera.position` — confirmed done (7 call sites total, not just the original 4)
- [ ] Re-confirmed with smoothing re-enabled: box selection and command issuing land accurately immediately after zooming — playtest-only, unconfirmed
- [x] Zoom-bounds recalculation logic is de-duplicated into a single method shared by zoom-in/zoom-out — confirmed as `_recalculate_view_limits()`
- [~] `Camera.gd` connects to `get_viewport().size_changed` and recalculates bounds + re-clamps position on that signal — **partially done**: connects and re-clamps, but doesn't recalculate bounds first (see confirmed-gap callout above)
- [x] (Optional) Zoom constants and flags renamed for clarity — confirmed done, and the flag mechanism itself was replaced outright
