# Feature: Player-Configurable Resolution and Display Mode

**Status:** Not started — design/implementation guide.
**Phase:** Not on the existing roadmap; slot in wherever makes sense, but do `refactor_camera.md`'s `make_current()` fix first (see that doc for why).
**Relates to:** `refactor_camera.md`, `notes_multiplayer.md`, `notes_ui_scaling_and_command_card.md`

---

## The Core Design Decision, Up Front

There are two fundamentally different things people mean by "change the resolution," and they have very different scope. You need to pick one before writing any code:

1. **Change the OS window size / fullscreen state**, while the game keeps rendering internally at a fixed low-resolution canvas (480×270) that gets scaled up to fill whatever window size the player picked. This is what almost every modern pixel-art game does (Celeste, Hyper Light Drifter, Stardew Valley, etc.). The player sees *more pixels of the same content*, not more of the game world.
2. **Change the internal design resolution itself** — i.e., let a player at 1920×1080 actually see a wider slice of the map than a player in a small window, the way many classic RTS games (original StarCraft, Age of Empires II) worked before they added UI scaling.

**Recommendation: go with option 1.** Reasons:

- Your project is explicitly built around a fixed pixel-art canvas (`window/size/viewport_width=480`, `window/size/viewport_height=270`, `window/stretch/mode="viewport"`). Option 1 preserves that art direction at any window size. Option 2 means your pixel art either needs to be authored at a much higher native resolution, or you accept it looking different (more zoomed out, less detailed per unit) on larger screens.
- Option 2 creates a real multiplayer fairness question: if screen resolution controls how much of the map you can see at once, players with bigger monitors get a mechanical advantage in an RTS (more information visible without needing to scroll/pan). This is a well-known problem in the RTS genre — StarCraft II, for example, deliberately locks the camera's effective field-of-view so it can't be exploited this way, precisely because it's a competitive-integrity issue. Option 1 sidesteps this entirely: every player sees the same amount of world, just rendered at different pixel densities. Since `refactor_camera.md` confirms zoom and camera bounds are already purely client-local and safe, option 1 keeps them that way. Option 2 would turn "what resolution am I playing at" into a variable that affects competitive balance, which is a much bigger design conversation than a settings menu — flag it explicitly to yourself if you ever reconsider this.
- Option 1 is a genuinely small, bounded feature. Option 2 is closer to a camera/rendering architecture redesign.

Everything below assumes option 1. If you later decide you *do* want option 2 for some specific reason, come back and we can scope that separately — it's not a small addition to this doc, it's a different doc.

---

## Background: What `window/stretch/mode="viewport"` Already Gives You

Confirmed by reading `kobolds_rts/project.godot`:

```
[display]
window/size/viewport_width=480
window/size/viewport_height=270
window/stretch/mode="viewport"
```

There is no `window/size/window_width_override` / `window/size/window_height_override` set, which means the actual OS window currently defaults to the *design* resolution — 480×270 pixels. That's almost certainly the "GBA-sized" window you're describing: it's not that the *game* only supports 480×270, it's that nothing has ever told the OS window to be any bigger. `window/stretch/mode="viewport"` already means the game's actual rendering happens at a fixed 480×270 canvas and Godot scales that canvas up to fill the real window size, whatever that is — the missing piece is just: (a) nothing sets a sensible default window size, (b) there's no fullscreen option, and (c) there's no in-game UI to change either. `window/stretch/aspect` is also unset (defaults to `keep`), which means Godot already letterboxes/pillarboxes correctly if the window aspect ratio doesn't match 480:270 (16:9) — you don't need to add anything for that, it's already correct.

This is why `refactor_camera.md` concludes the camera needs no changes for this feature: `get_viewport().size` inside `Camera.gd` reflects the fixed design canvas, not the OS window, under this stretch mode. The window can become 1920×1080 or go fullscreen on a 4K monitor and `Camera.gd` will keep computing the exact same values it does today.

### One thing worth deciding: pixel-perfect ("integer") scaling

Godot 4.1+ added `window/stretch/scale_mode`, with an `"integer"` option alongside the default `"fractional"`. With `"fractional"` (the current default), a 480×270 canvas stretched to, say, 1000×600 will show pixels of slightly uneven size — some game-pixels will be 2 screen-pixels wide, others 3, because 1000 isn't an exact multiple of 480. This is a common, usually minor, softness/shimmer artifact in pixel art games. `"integer"` scale mode instead always scales by a whole number (1x, 2x, 3x, 4x...) and letterboxes/pillarboxes the remainder, guaranteeing every game-pixel is rendered as a perfectly uniform block of screen-pixels, at the cost of a bit more unused border space at odd window sizes.

This is a purely aesthetic call — worth trying both and deciding by eye. If you want crisp, undistorted pixels (common preference for GBA-style pixel art), set:

```
window/stretch/scale_mode="integer"
```

in the `[display]` section of `project.godot`. This is a one-line project setting, not something that needs to be exposed in the options UI — it's a fixed art-direction choice, not a per-player preference.

---

## What to Build

### 1. A sensible default window size

Right now the OS window defaults to 480×270 because nothing overrides it. Set a more reasonable default directly in `project.godot`'s `[display]` section, e.g.:

```
window/size/window_width_override=1280
window/size/window_height_override=720
```

This is an integer multiple of the 480×270 canvas (exactly 2.667x — not a clean integer multiple, so if you go with `scale_mode="integer"` above, consider a default like 1440×810 or 1920×1080, both of which are exact multiples of 480×270 at 3x and 4x respectively). This override only affects the *initial* window size; it doesn't stop a player from resizing the window by dragging its edges (unless you also set `window/size/resizable=false`, which you generally don't want to for a "let players change resolution" feature — you want resizing to work, and ideally have the options menu reflect whatever size the player drags it to, or at minimum offer presets).

### 2. Options data: extend `OptionsManager.gd`

`OptionsManager` currently only tracks `scroll_rate`, saved/loaded as a flat dictionary to `user://Options.json` via `FileAccess.store_var()`/`get_var()`. Extend the saved dictionary with new display-related fields. Suggested shape:

- `window_size: Vector2i` — the chosen resolution, e.g. `Vector2i(1920, 1080)`.
- `display_mode: String` (or an int enum) — one of `"windowed"`, `"fullscreen"`, `"borderless_windowed"`. Godot's `Window` class already has a `mode` enum (`Window.MODE_WINDOWED`, `Window.MODE_FULLSCREEN`, `Window.MODE_EXCLUSIVE_FULLSCREEN`) you can map directly to/from.
- Consider whether you want a fixed list of preset resolutions (simplest, safest — e.g. 1280×720, 1600×900, 1920×1080, 2560×1440) versus a free-form width/height entry. **Recommendation: presets.** A dropdown of common resolutions is far less error-prone than free text entry (no risk of a player typing `50x50` and getting an unusable window), and covers the actual use case (people want "a bigger window" or "fullscreen," not arbitrary pixel-perfect control).

Add a method analogous to `save_options()`/`load_options()` for applying the settings to the actual `Window`:

- `apply_display_settings()` — reads the stored `window_size` and `display_mode` and calls the appropriate `get_window()` calls (see next section). This needs to be called both right after `load_options()` (so the saved preference takes effect on game launch) and immediately whenever the player changes a setting in the options UI (so they see the effect without restarting).

### 3. Applying the settings via Godot's `Window` API

From any script with access to the scene tree (the options screen script is the natural place), the current window is `get_window()` (or `get_tree().root` in older code, but `get_window()` is the current idiomatic accessor). Key calls:

- **Setting resolution (windowed):** `get_window().size = Vector2i(width, height)`. Optionally also center it: `get_window().move_to_center()`.
- **Fullscreen:** `get_window().mode = Window.MODE_FULLSCREEN` (borderless, matches desktop resolution) or `Window.MODE_EXCLUSIVE_FULLSCREEN` (true exclusive fullscreen — better performance on some setups, but slower to alt-tab). For a first pass, `MODE_FULLSCREEN` (borderless) is the friendlier default — it alt-tabs instantly and is what most modern games default to.
- **Returning to windowed:** `get_window().mode = Window.MODE_WINDOWED`, then re-apply the stored `window_size`.
- **Borderless windowed (optional, nice-to-have):** `get_window().borderless = true` while `mode` stays `MODE_WINDOWED`.

Order matters a little: if you're switching *out* of fullscreen, set `mode = Window.MODE_WINDOWED` before re-applying `size`, since some platforms ignore a `size` assignment while the window is still in a fullscreen mode.

### 4. UI: extend `OptionsScreen.tscn` / `OptionsScreen.gd`

`OptionsScreen.tscn` currently has a `ScrollRateSlider` and a `DoneButton`. Add:

- A resolution dropdown (`OptionButton` in Godot), populated with your chosen presets, e.g. "1280x720", "1600x900", "1920x1080", "2560x1440". Store the actual `Vector2i` for each entry (via `OptionButton.set_item_metadata()` or a parallel array) so you're not parsing display strings back into numbers.
- A display-mode control — either a second `OptionButton` ("Windowed" / "Fullscreen" / "Borderless Windowed") or, if you want to keep it simpler for a first pass, a single `CheckButton` for "Fullscreen" and treat unchecked as windowed.
- Wire both controls' change signals (`item_selected` for `OptionButton`, `toggled` for `CheckButton`) to update `OptionsManager`'s in-memory values and immediately call `apply_display_settings()`, mirroring how `_on_ScrollRateSlider_drag_ended` currently updates `OptionsManager.scroll_rate` directly. Applying immediately (rather than only on "Done") lets the player see the effect right away and adjust if they don't like it — standard UX for display settings, and avoids needing a separate "Apply"/"Revert" flow.
- On `_ready()`, alongside the existing `scroll_rate_slider.value = OptionsManager.scroll_rate` line, set the new controls' initial state to reflect the currently-loaded `OptionsManager` values, so reopening the options screen shows the actual current settings rather than resetting to a default every time.

### 5. Persistence and load-time application

- `OptionsManager.save_options()` needs the new fields added to the `options_to_save` dictionary.
- `OptionsManager.load_options()` needs to read them back (with sane fallbacks for save files written *before* this feature existed — see the migration note below).
- `TitleScreen.gd`'s `_ready()` currently only calls `OptionsManager.load_options()`. It needs to also call `OptionsManager.apply_display_settings()` immediately after, so a saved display preference takes effect at game launch rather than only the next time the player visits the options screen.

### Migration note: existing `Options.json` files on your own dev machine

`load_options()` currently does `scroll_rate = data.scroll_rate` unconditionally. Once you add new keys, any *existing* saved `Options.json` file (from before this change) won't have `window_size` or `display_mode` in it, and a plain `data.window_size` access on a `Dictionary` missing that key will error. Guard each new field individually, e.g. `if data.has("window_size"): ... else: <default>`, the same pattern you'd want for any dictionary that might have been written by an older version of the game. This is the same category of forward-compatibility issue the save-game system doesn't currently handle well either (see the "known bugs" notes from prior sessions on `SaveLoadManager`) — worth being deliberate about it here even if you don't go back and fix the save-game version of the problem right now.

---

## Multiplayer Considerations

Short version, expanded fully in `notes_multiplayer.md`: **this feature is entirely client-local and requires no networking changes.** Each peer's window size, fullscreen state, and internal camera zoom are independent presentation choices that never need to be communicated to other peers, because (per `refactor_camera.md`) all mouse-to-world coordinate math is resolved locally before anything goes over an RPC. Nothing here touches `Player.gd`'s command-issuing code, `MultiplayerSynchronizer`, or any `@rpc` method. The one thing this feature *does* depend on being correct is the `refactor_camera.md` `make_current()` fix — if a client's camera isn't actually the one driving their own viewport, then that client's resolution/window settings won't visibly do anything useful for them regardless of how correctly this feature is implemented, because they'd be looking through someone else's camera. That's the concrete reason to sequence that fix first.

---

## Implementation Steps

1. Decide on and set a sensible default window size in `project.godot` (`window/size/window_width_override` / `window_height_override`).
2. Decide on `window/stretch/scale_mode` — try `"fractional"` (default) vs `"integer"` at a few window sizes and pick by eye.
3. Extend `OptionsManager.gd`: add `window_size` and `display_mode` fields, update `save_options()`/`load_options()` with the has-key guards described above, add `apply_display_settings()`.
4. Extend `OptionsScreen.tscn`: add a resolution `OptionButton` and a fullscreen/display-mode control.
5. Extend `OptionsScreen.gd`: initialize the new controls from `OptionsManager` in `_ready()`, wire their signals to update `OptionsManager` and call `apply_display_settings()` immediately.
6. Update `TitleScreen.gd`'s `_ready()` to call `OptionsManager.apply_display_settings()` right after `load_options()`.
7. Manually test the full matrix: each preset resolution, windowed and fullscreen, from both the title screen's options and the in-game pause menu's options (note `PauseMenu._on_options_pressed()` also opens `OptionsScreen.tscn` — same screen, same code path, so this should "just work," but verify it, especially since that entry point also resets camera zoom/position as a side effect unrelated to this feature — see `refactor_camera.md`'s notes on `PauseMenu.gd:32-33`).
8. Confirm a saved resolution/fullscreen preference persists across a full game restart (quit via `_on_exit_game_pressed()`, which already calls `OptionsManager.save_options()` — confirm the new fields are included in that save).
9. Run the multiplayer manual test plan from `refactor_camera.md` again, this time with two clients running *different* chosen resolutions, to visually confirm both players see the same amount of world (option 1's whole point) and that command issuing / box selection accuracy isn't affected by either player's window size.

---

## Common Mistakes to Avoid

**Reading dictionary keys that might not exist in an older save file.** See the migration note above — guard every new `OptionsManager` field individually when loading.

**Applying settings only in the options UI, not at launch.** If `apply_display_settings()` is only ever called from `OptionsScreen.gd`, a player's saved preference silently does nothing until they revisit the options screen after every launch. It must also run once at startup, right after `load_options()`.

**Assuming `window/stretch/mode="viewport"` needs to change.** It doesn't. Changing it (e.g., to `"canvas_items"` or `"disabled"`) would be the path toward option 2 (changing the effective design resolution) discussed at the top of this doc, and would require revisiting the camera math in `refactor_camera.md` that currently relies on `get_viewport().size` being fixed. Don't touch this setting as part of implementing option 1.

**Forgetting the window can still be manually resized by dragging its edges**, independent of anything the options menu does, unless you explicitly set `window/size/resizable=false`. If you leave it resizable (recommended — no reason to prevent it), decide whether the options screen's resolution dropdown should update itself to reflect a manual resize (nice-to-have, not required for a first pass) or just represents "the last resolution explicitly chosen via the menu," and be consistent about which reading it can trust.

---

## Definition of Done

- [ ] `project.godot` has a sane default window size (`window/size/window_width_override`/`window_height_override`)
- [ ] A `window/stretch/scale_mode` choice has been made deliberately (fractional vs. integer), not left as an accident of the default
- [ ] `OptionsManager.gd` persists `window_size` and `display_mode`, with has-key guards for forward compatibility with older save files
- [ ] `OptionsManager.apply_display_settings()` exists and correctly drives `get_window().size` / `get_window().mode`
- [ ] `OptionsScreen.tscn`/`.gd` expose resolution and fullscreen controls, initialized from current settings, applying immediately on change
- [ ] `TitleScreen.gd` applies saved display settings at launch, not just when the options screen is opened
- [ ] Manually verified: every preset resolution + windowed/fullscreen combination, from both the title screen and in-game pause menu options entry points
- [ ] Manually verified: a 2-client LAN session with each client on a different resolution behaves identically from a gameplay-fairness standpoint (per `notes_multiplayer.md`)
- [ ] `refactor_camera.md`'s `make_current()` fix is in place and verified before this feature ships
