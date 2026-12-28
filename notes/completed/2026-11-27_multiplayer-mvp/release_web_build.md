# Release: Web Build of Single Player (plan, 2026-12-18)

**Goal (dev, 2026-12-18):** a "play in browser" build of single player on itch.io, next to the desktop downloads. Mainly for the job search: people click Play, few download.
**Scope:** single player only. Multiplayer stays desktop-only (browsers can't open the UDP sockets ENet uses).
**Checked against:** `main` @ `47765f6`, Godot 4.6.1.
**Replaces:** the "What to do" and "Code" parts of `step4_mercenaries_mvp.md` 4.5. That section now points here.

---

## Is it worth it?

**Probably yes, and you'll know after Phase 0 (under an hour).** Phase 0 is a test export that changes no code. It tells you exactly what breaks. If it's only the things below, the whole job is one or two evenings. If something unexpected and big shows up (a renderer problem you can't work around, unplayable performance), stop there. You'll have lost an hour and still have the desktop builds.

| Phase | What | Estimate | Needed? |
|---|---|---|---|
| 0 | Test export, see what breaks | 30-60 min | Yes, it's the decision point |
| 1 | Make it start: networking code, display settings | 1-2 h | Yes |
| 2 | Make it play right: menus, edge scrolling, options saving, check list | 1-2 h | Yes |
| 3 | itch.io page | ~1 h | Yes |
| 4 | Export from CI | 1-2 h | No, later |

Estimates assume nothing exotic turns up in Phase 0.

**Side benefit:** Phases 1 and 2 also fix two desktop bugs: options are only saved when you press Exit, and edge scrolling keeps going when the mouse leaves a windowed game.

---

## Phase 0: The test export

1. **Export templates:** Editor > Manage Export Templates > Download and Install (4.6.1).
2. **Web preset:** Project > Export > Add... > Web.
   - **Variant > Thread Support: off** (the default). Then the page needs no special server headers: itch.io's "SharedArrayBuffer support" can stay off, and Safari works.
   - **Variant > Extensions Support: off.**
   - **VRAM Texture Compression: For Desktop** on (the default). Leave "For Mobile" off: this build isn't for phones.
   - Tick **Runnable**.
   - Export path: `builds/web/index.html`, outside `kobolds_rts/` so Godot doesn't import it. Add `builds/` to `.gitignore`.
3. **Run it:** with a runnable Web preset, the editor's top-right toolbar gets a "Run in Browser" button (the HTML5 icon, next to the play buttons). It exports, starts a small local server and opens the browser. Opening `index.html` straight from disk (`file://`) doesn't work; it needs a server.
4. **Open the browser console** (F12 > Console) before the game finishes loading, and play: title screen, Single Player > Custom Scenario > a test map, and Bounty if it's built by then.

**What to write down:** every red error in the console, and anything that looks wrong. Compare with the expected list:

| You'll probably see | Fix |
|---|---|
| A parse/compile error in `NetworkManager.gd` naming `ENetMultiplayerPeer`, `ENetConnection` or `UPNP`, then errors everywhere `NetworkManager` is used | Phase 1a |
| Errors or a weird canvas size at startup from window size / fullscreen | Phase 1b |
| Units in plain grey instead of player colors | Phase 1c |
| The camera drifting when the mouse leaves the game area | Phase 2b |

**About the first row:** I couldn't confirm from the docs whether the web templates leave out the ENet and UPnP classes or include them as stubs that don't work. If the class is missing, `NetworkManager.gd` won't compile, and since it's an autoload, little else works either. If you **don't** see that error, skip Phase 1a; the Multiplayer button is hidden anyway (Phase 2a).

**Renderer:** the project is set to Forward+, and browsers only run the Compatibility renderer. Godot uses Compatibility for web exports. To check, turn on Advanced Settings in Project Settings > Rendering > Renderer and look at Rendering Method's overrides: there should be a `web` one set to `gl_compatibility`, or none, in which case Godot falls back by itself. If the game renders at all in Phase 0, this part is fine. To preview the desktop game under Compatibility, run the editor with `--rendering-method gl_compatibility`.

---

## Phase 1: Make it start

### 1a. Keep ENet and UPnP out of `NetworkManager.gd` (only if Phase 0 shows the parse error)

**The idea:** a script that's never loaded is never compiled. Move every line that names `ENetMultiplayerPeer`, `ENetConnection` or `UPNP` into a new script, and have `NetworkManager` load it by path only off the web. No `class_name` on the new script: naming it from `NetworkManager` would make `NetworkManager` compile it too.

New file `src/globals/EnetTransport.gd`:

```gdscript
extends RefCounted

# Everything that needs ENet or UPnP. Web export templates may not have those classes, so
# NetworkManager loads this script by path only off the web (release_web_build.md 1a).
# A script that's never loaded is never compiled.
# No class_name on purpose: naming this script from another one would compile it there too.

# [peer or null, Error]
static func create_server(port: int, max_clients: int) -> Array:
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_server(port, max_clients)
	if error != OK:
		return [null, error]
	peer.get_host().compress(ENetConnection.COMPRESS_RANGE_CODER)
	return [peer, OK]

# [peer or null, Error]
static func create_client(ip: String, port: int) -> Array:
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_client(ip, port)
	if error != OK:
		return [null, error]
	peer.get_host().compress(ENetConnection.COMPRESS_RANGE_CODER)
	return [peer, OK]

# Runs on NetworkManager's UPnP thread: discover() can block for a couple of seconds.
# [the UPNP object, the external address or "" if it didn't work]
static func open_port(port: int) -> Array:
	var upnp := UPNP.new()
	if upnp.discover() == UPNP.UPNP_RESULT_SUCCESS \
			and upnp.get_gateway() != null and upnp.get_gateway().is_valid_gateway() \
			and upnp.add_port_mapping(port, port, "Lizardkin RTS", "UDP") == UPNP.UPNP_RESULT_SUCCESS:
		return [upnp, upnp.query_external_address()]
	return [upnp, ""]

static func close_port(upnp, port: int) -> void:
	upnp.delete_port_mapping(port, "UDP")
```

Changes in `NetworkManager.gd`:

Near the other constants:

```gdscript
const ENET_TRANSPORT_PATH := "res://src/globals/EnetTransport.gd"
```

Replace the `_upnp` declaration (untyped now, because `UPNP` may not exist):

```gdscript
var _upnp = null             # an UPNP object while a port mapping is open (untyped: see EnetTransport.gd)
var _enet: GDScript = null   # EnetTransport.gd, or null where ENet isn't available (web)
```

At the end of `_ready()`:

```gdscript
	if not OS.has_feature("web"):
		_enet = load(ENET_TRANSPORT_PATH)
```

A helper the menus can use:

```gdscript
# False in the web build: no ENet in a browser.
func can_play_online() -> bool:
	return _enet != null
```

The first lines of `host()`, up to `multiplayer.multiplayer_peer = peer`:

```gdscript
func host(player_name: String, color: String, settings: Dictionary, port := DEFAULT_PORT) -> Error:
	if not can_play_online():
		return ERR_UNAVAILABLE
	var result: Array = _enet.create_server(port, MAX_CLIENTS)
	if result[1] != OK:
		return result[1]
	multiplayer.multiplayer_peer = result[0]
```

The first lines of `join()`, the same way:

```gdscript
func join(ip: String, player_name: String, color: String, port := DEFAULT_PORT) -> Error:
	if not can_play_online():
		return ERR_UNAVAILABLE
	var result: Array = _enet.create_client(ip, port)
	if result[1] != OK:
		return result[1]
	multiplayer.multiplayer_peer = result[0]
```

The UPnP section:

```gdscript
# Runs on the thread: discover() can block for a couple of seconds.
func _upnp_setup(port: int) -> void:
	var result: Array = _enet.open_port(port)
	_upnp_done.call_deferred(result[0], port, result[1])

func _upnp_done(upnp, port: int, address: String) -> void:
	_upnp_thread.wait_to_finish()
	_upnp_thread = null
	if address == "":
		print("[UPnP] Didn't work. Port forwarding or Tailscale still do.")
	elif phase == Phase.NONE:
		# The host left while UPnP was still working. Close the port again.
		_enet.close_port(upnp, port)
		return
	else:
		_upnp = upnp
		print("[UPnP] Port %d open. Internet address: %s" % [port, address])
	upnp_finished.emit(address)

func _stop_upnp() -> void:
	if _upnp != null:
		_enet.close_port(_upnp, _port)
		_upnp = null
```

`_start_upnp()` doesn't change. It's only reached from `host()`, which returns early on the web.

**Check on desktop first:** run the GUT suite, then a two-instance host/join, before exporting for the web again. This change touches the multiplayer path, so it has to be proven there, not only in the browser.

**Optional test**, `tests/unit/test_network_manager.gd` (or add it to `test_lobby.gd`):

```gdscript
extends GutTest

func test_desktop_can_play_online():
	# GUT runs on desktop (and in CI on Linux), where ENet exists.
	assert_true(NetworkManager.can_play_online())
```

### 1b. Don't touch the window on the web

`TitleScreen._ready()` calls `OptionsManager.load_options()`, which calls `apply_display_settings()`. Its default is fullscreen, and browsers only allow fullscreen right after a click or key press, so this fails at startup. Windowed mode sets a window size and centers it, which means nothing in a browser tab. In `OptionsManager.apply_display_settings()`, first lines:

```gdscript
func apply_display_settings() -> void:
	# The browser owns the page: the game fills its canvas, and fullscreen comes from
	# itch.io's fullscreen button (release_web_build.md 1b).
	if OS.has_feature("web"):
		return
```

### 1c. Player colors (only if units are grey)

`player_color.gdshader` recolors pixels whose color is *exactly* the grey base or shadow color (`==`). Under Compatibility, a tiny rounding difference could make that miss, and every unit would show the grey base color. I'd expect it to work (both renderers read the same 8-bit texture with nearest filtering), so only change it if Phase 0 shows grey units. Then compare with a small tolerance:

```glsl
shader_type canvas_item;

uniform vec4 base_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 shadow_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);

const vec3 BASE_KEY = vec3(100.0, 100.0, 100.0) / 255.0;
const vec3 SHADOW_KEY = vec3(90.0, 75.0, 75.0) / 255.0;
// Under half a step of an 8-bit channel (1/255 = 0.0039), so no other sprite color matches.
const float KEY_TOLERANCE = 0.002;

void fragment() {
	vec4 current_color = texture(TEXTURE, UV);
	if (current_color.a == 1.0 && distance(current_color.rgb, BASE_KEY) < KEY_TOLERANCE) {
		COLOR = base_color;
	}
	if (current_color.a == 1.0 && distance(current_color.rgb, SHADOW_KEY) < KEY_TOLERANCE) {
		COLOR = shadow_color;
	}
}
```

Do the same in `rescuable.gdshader` (`step4_code_spawning.md` 6d) if you change this one. It's harmless on desktop, so one version of the shader serves both.

---

## Phase 2: Make it play right

### 2a. Hide what the browser can't do

`TitleScreen.gd`:

```gdscript
func _ready() -> void:
	OptionsManager.load_options()
	if not NetworkManager.can_play_online():
		$MarginContainer/VBoxContainer/MultiPlayer.visible = false
	if OS.has_feature("web"):
		# quit() can't close a browser tab.
		$MarginContainer/VBoxContainer/Exit.visible = false
```

(If you skipped 1a, use `OS.has_feature("web")` for the Multiplayer button too.)

`PauseMenu.gd`, a new `@onready` next to the others, and two lines at the end of `_ready()`:

```gdscript
@onready var exit_game_button = $MarginContainer/VBoxContainer/ExitGame
```

```gdscript
	if OS.has_feature("web"):
		exit_game_button.visible = false
```

`OptionsScreen.gd`, the resolution and display mode controls do nothing in a browser. At the end of `_ready()`:

```gdscript
	if OS.has_feature("web"):
		for node in [$ScreenResolutionLabel, screen_resolution_option_button,
				$DisplayModeLabel, display_mode_option_button]:
			node.visible = false
```

### 2b. Edge scrolling when the mouse leaves the game

`Camera._handle_mouse_movement()` reads the last mouse position. When the mouse leaves the game area, that position stays where it left, usually right at the edge, so the camera keeps scrolling. In a browser that happens all the time (the game sits in a frame on the itch.io page). It happens on desktop in windowed mode too.

`MouseCursor` already listens for the window's `mouse_exited` and `mouse_entered`. Do the same in `Camera.gd`:

```gdscript
var _mouse_in_window := true
```

In `_ready()`:

```gdscript
	get_window().mouse_exited.connect(func(): _mouse_in_window = false)
	get_window().mouse_entered.connect(func(): _mouse_in_window = true)
```

First lines of `_handle_mouse_movement()`:

```gdscript
func _handle_mouse_movement() -> void:
	# The last mouse position stays put when the mouse leaves the window (or the browser
	# canvas), often right at an edge. Don't keep scrolling toward it.
	if not _mouse_in_window:
		return
```

### 2c. Save options when they change, not only on Exit

`OptionsManager.save_options()` is only called from the Exit buttons. Phase 2a hides those on the web, so web players would lose their options every visit. On desktop, a crash or Alt+F4 loses them too. In `OptionsScreen._on_DoneButton_pressed()`, first line:

```gdscript
	OptionsManager.save_options()
```

The player name and color are saved through the multiplayer menu today; check that nothing else stores an option without saving. On the web build that's only the scroll rate, which is on this screen.

### 2d. Things to check by playing (no code yet)

| Check | What to expect / do if it's wrong |
|---|---|
| **Ctrl+1..9 (set control group)** | Chrome and Firefox use Ctrl+1..9 to switch tabs, and a page may not be able to stop that. If the browser takes them, accept it for the web build and say so on the itch.io page ("Ctrl+number may switch browser tabs; play fullscreen or use the download"). A second binding for setting groups is possible later. Recalling a group (plain 1..9) is fine. |
| **Escape** | In browser fullscreen, the first Escape always leaves fullscreen (browsers don't let pages stop that); the second opens the pause menu. Nothing to fix. |
| **Right-click** | Should give orders, never the browser's context menu. Godot stops the menu on its canvas; just confirm. |
| **Custom cursor** | `Input.MOUSE_MODE_HIDDEN` hides the system cursor in browsers too. Confirm the sprite cursor follows the mouse with no visible lag. |
| **Performance** | Web builds are single-threaded (Thread Support off) and slower than desktop. Play a full 7-minute Bounty run, and try `StressTestMap`. If Bounty is smooth, ship it. If the late waves stutter, that's a reason to cap neutrals alive (`step4_code_spawning.md`), not to drop the web build. |
| **Leaderboard and saves** | `user://` lives in the browser's storage (IndexedDB). Set a score, reload the page, check it's still there. |
| **Loading** | First load downloads the engine (several MB). The boot splash covers it. Fine. |

---

## Phase 3: itch.io

1. **Export** Web, Windows, Linux and macOS from the same commit.
2. **Zip the web export folder** so `index.html` is at the top of the zip, not in a subfolder.
3. **Create the project** (Kind of project: HTML). Upload the web zip and tick **"This file will be played in the browser"**. Upload the desktop zips as downloadable files on the same page.
4. **Embed options:**
   - Viewport: **1280 x 720** (16:9 like the game's 960x540 canvas, big enough on a laptop without scrolling the page).
   - **Fullscreen button: on.**
   - **Mobile friendly: off.** It needs a mouse and keyboard.
   - **SharedArrayBuffer support: off** (not needed with Thread Support off).
5. **Visibility:** start as **Restricted** or **Draft** and check the page from another browser or an incognito window. Make it public when it's ready.
6. **Page text:** say up front that the browser version is single player, and multiplayer needs the download. Add the Ctrl+number note if 2d found it. The "Playing online" section from `multiplayer_sync.md` 3.2 goes with the downloads.
7. **macOS download:** unsigned, so Gatekeeper warns. Tell players: right-click the app, Open, then Open. Signing needs a paid Apple developer account; not worth it for the MVP.

**For the job search:** the itch.io link (playable in one click) plus the GitHub repo link on the same page is the pair to put on a resume.

---

## Phase 4 (optional, later): export from CI

`.github/workflows/tests.yaml` already downloads Godot 4.6.1 and imports the project. A second job could, on a version tag, download the export templates, run `godot --headless --export-release "Web" ../builds/web/index.html`, and push it to itch.io with `butler` (an itch.io API key in a repository secret).

One catch: `export_presets.cfg` is in `.gitignore`, so CI can't see the presets. Godot 4 keeps signing passwords and keys in `.godot/export_credentials.cfg`, not in `export_presets.cfg`, so committing the presets file is safe. Check it for anything private before you do.

Not needed for the first release. Worth it once you're publishing builds regularly, and it's a good talking point.

---

## Done when

- [ ] Phase 0 export runs. Every console error is explained or fixed.
- [ ] Desktop: GUT green, two-instance host/join still works after 1a.
- [ ] Web: title screen has no Multiplayer or Exit button, Options has no resolution or display mode.
- [ ] Web: a full solo Bounty run plays smoothly, with colors right, the leaderboard surviving a reload, and no camera drift when the mouse leaves.
- [ ] itch.io page: web build plays in the page and in fullscreen, desktop downloads are there, checked from a second browser.
