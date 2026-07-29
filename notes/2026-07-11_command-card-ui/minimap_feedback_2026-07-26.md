# Minimap Session Feedback (2026-07-26)

**Purpose:** running log of feedback from the developer's minimap-implementation playtesting session, one item at a time, with root-cause analysis and complete code for each fix. First item below; more to be appended as the session continues.

**Relates to:** `command_card_status_2026-07-25.md` (this item is actually a re-surfacing of that doc's Milestone B item 7 / Note 2 — see below), `command_card_layout.md` (original `RESERVED_UI_STRIP_HEIGHT` design intent).

---

## Item 1 — Command Card swallows the bottom of the map; units can't be commanded to the very bottom

> "This is a change called out before, but now it's very obvious - the bottom of the map is swallowed by the Command Card, I can't actually tell units to go to the very bottom of the map. I believe I have a fix for this, it's just commented out - I need to just implement it."

### Don't just uncomment the existing commented-out lines — that exact fix was already tried and reverted

Read `Camera.gd` to find the commented-out fix being referred to. It's `_recalculate_view_limits()`:

```gdscript
func _recalculate_view_limits() -> void:
	_set_width(viewport_size[0] / zoom[0])
	# _set_height((viewport_size[1] - RESERVED_UI_STRIP_HEIGHT) / zoom[1])
	_set_height(viewport_size[1] / zoom[1])
	_set_limits(0, 0, GameManager.map_width, GameManager.map_height)
```

**This is the same single-variable subtraction documented in `command_card_status_2026-07-25.md`'s Note 2, which was already implemented, found to break box selection's Y-axis, and deliberately reverted.** Quoting that note directly:

> "For the box selection, I realized that if you change `_recalculate_view_limits` to subtract the threshold, then the box selection is off with regards to the Y-axis. I actually undid that change..."

The root cause: `height` does two unrelated jobs at once —
1. **Pan-limit bookkeeping** — how far the camera is allowed to scroll before showing past the map edge (`_fix_out_of_bounds_camera()`, the keyboard/mouse edge-scroll checks). This is the job that actually needs the UI-strip correction.
2. **Screen-to-world coordinate conversion** — `_set_camera_midpoint()` sets `midpoint = Vector2(width/2.0, height/2.0)`, and all seven screen-to-world call sites in `Player.gd` (box selection, move/attack-move/patrol commands) read `camera.midpoint`. This needs the *true, unadjusted* viewport height, because Godot still renders the full 960×540 viewport — the Command Card is drawn on top of it, not clipping the render — so the pixel-to-world math must match what's actually rendered, not what's visually blocked.

Subtracting `RESERVED_UI_STRIP_HEIGHT` from the one shared `height` fixes job 1 but silently corrupts job 2 — `midpoint.y` shrinks, so every screen-to-world conversion comes out Y-offset, which is exactly the box-selection bug that got reverted. **Uncommenting the line as-is will reintroduce that exact regression.** The fix needs two separate variables, not one adjusted one.

### The correct fix isn't a symmetric substitution either — only the bottom limit changes

It's tempting to introduce a second "pan height" value (`height - RESERVED_UI_STRIP_HEIGHT / zoom`) and swap it in wherever `_fix_out_of_bounds_camera()` currently uses `height` for both the top and bottom bounds. That's *closer* but still wrong, because the Command Card only reserves space at the **bottom** of the screen — the top of the viewport is never obscured. Worked through with concrete numbers (960×540 canvas, zoom 1, a 2000-tall map) to confirm:

- **Top limit is unaffected.** When the camera is scrolled all the way up, the full rendered viewport's top edge already lines up with the map's top edge with nothing hidden — so `min_y = limit_top + height / 2.0` stays exactly as it is today.
- **Bottom limit needs an *additive* correction, not a substitution.** At max scroll, we want the *true visible* portion of the screen (the part not covered by the Command Card, i.e. the top `viewport_size.y - RESERVED_UI_STRIP_HEIGHT` screen-rows) to have its bottom edge reach the map's bottom edge — not the full 540px-tall render. Working that out in world-space gives:

  ```
  max_y = limit_bottom - height / 2.0 + (RESERVED_UI_STRIP_HEIGHT / zoom.y)
  ```

  (A symmetric `pan_height/2.0` swap-in would only add *half* that reserved amount to the reachable scroll range — verified this numerically and it undershoots, leaving roughly the bottom 63 world-units still hidden in the 960×540/126px-strip case. The additive form above is the one that actually reaches the map edge.)

This asymmetry (bottom only, additive not substitutive) is the genuinely non-obvious part — worth double-checking against the numbers above if this ever needs to be re-derived later, rather than re-deriving from scratch.

### Complete fix — every touched function in full

Add one new variable that tracks the UI strip's height in current world-units (it must scale with zoom, exactly like `height` and `width` already do), computed once per `_recalculate_view_limits()` call alongside them:

```gdscript
var width
var height
var midpoint
var reserved_strip_height_world
```

`_recalculate_view_limits()` — keep `_set_height()` computing the true, unadjusted height (so `midpoint`/box-selection/command coordinates are untouched), and separately compute the new variable:

```gdscript
func _recalculate_view_limits() -> void:
	_set_width(viewport_size[0] / zoom[0])
	_set_height(viewport_size[1] / zoom[1])
	reserved_strip_height_world = RESERVED_UI_STRIP_HEIGHT / zoom[1]
	_set_limits(0, 0, GameManager.map_width, GameManager.map_height)
```

`_fix_out_of_bounds_camera()` — only `max_y` changes, `min_y` stays exactly as-is:

```gdscript
func _fix_out_of_bounds_camera():
	# Check to prevent calling this function before the camera is ready.
	if width == null or height == null:
		return
	
	var min_x = limit_left + width / 2.0
	var max_x = limit_right - width / 2.0
	if min_x > max_x:
		position.x = (limit_left + limit_right) / 2.0
	else:
		position.x = clamp(position.x, min_x, max_x)
		
	var min_y = limit_top + height / 2.0
	var max_y = limit_bottom - height / 2.0 + reserved_strip_height_world
	if min_y > max_y:
		position.y = (limit_top + limit_bottom) / 2.0
	else:
		position.y = clamp(position.y, min_y, max_y)
```

`_handle_keyboard_movement()` — only the `ui_down` branch changes, `ui_up`/`ui_left`/`ui_right` stay exactly as-is:

```gdscript
func _handle_keyboard_movement() -> void:
	# Move camera with WASD or Arrow Keys
	if Input.is_action_pressed("ui_right"):
		if position.x < (limit_right - width / 2.0):
			position.x += keyboard_step * OptionsManager.scroll_rate
	if Input.is_action_pressed("ui_left"):
		if position.x > (limit_left + width / 2.0):
			position.x -= keyboard_step * OptionsManager.scroll_rate
	if Input.is_action_pressed("ui_up"):
		if position.y > (limit_top + height / 2.0):
			position.y -= keyboard_step * OptionsManager.scroll_rate
	if Input.is_action_pressed("ui_down"):
		if position.y < (limit_bottom - height / 2.0 + reserved_strip_height_world):
			position.y += keyboard_step * OptionsManager.scroll_rate
```

`_handle_mouse_movement()` — only the bottom edge-scroll branch's *pan check* changes (the `local_mouse_position.y >` trigger-zone line is a separate, independent fix — see below); left/right/top stay exactly as-is:

```gdscript
func _handle_mouse_movement() -> void:
	# Edge scrolling when the mouse gets close to the edge
	var local_mouse_position = get_viewport().get_mouse_position()
	if local_mouse_position.x < threshold:
		if position.x > (limit_left + width / 2.0):
			position.x -= mouse_step * OptionsManager.scroll_rate
	if local_mouse_position.x > viewport_size.x - threshold:
		if position.x < (limit_right - width / 2.0):
			position.x += mouse_step * OptionsManager.scroll_rate
	if local_mouse_position.y < threshold:
		if position.y > (limit_top + height / 2.0):
			position.y -= mouse_step * OptionsManager.scroll_rate
	if local_mouse_position.y > (viewport_size.y - RESERVED_UI_STRIP_HEIGHT) - threshold:
		if position.y < (limit_bottom - height / 2.0 + reserved_strip_height_world):
			position.y += mouse_step * OptionsManager.scroll_rate
```

Note the last `if` above also uncomments and enables the *other* half of the originally-commented fix (`Camera.gd:93-94` today) — this one's parentheses were already correct in the comment, it's a genuinely independent one-liner: it moves the mouse-edge-scroll trigger zone up so it lines up with the true visible bottom of the world view instead of the physical bottom of the screen (which sits under the Command Card). This doesn't have the box-selection risk the height change had, since it only affects *where edge-scrolling kicks in*, not any coordinate math.

Everything else in `Camera.gd` (`_ready()`, `set_camera_parameters()`, `_input()`, `_set_width()`, `_set_height()`, `_set_camera_midpoint()`, `_set_limits()`, `_on_viewport_size_changed()`) is untouched.

### Why this won't repeat the Note 2 regression

`_set_camera_midpoint()` still computes off the same, unadjusted `height` it always has — nothing about `midpoint` changes, so all seven `Player.gd` screen-to-world call sites (box selection included) keep working exactly as they do today. The new `reserved_strip_height_world` variable is read *only* by the pan-limit code above, which never touches coordinate conversion.

### Manual test plan

1. Scroll (keyboard, mouse-edge, and scroll-wheel-drag/pan if applicable) all the way to the bottom of a map on a fresh load, at a few different zoom levels — confirm the map's true bottom edge becomes visible above the Command Card, not swallowed by it.
2. Re-run the specific box-selection scenario from Note 2 (drag a selection box near the bottom of the screen) — confirm it still selects correctly, with no Y-axis offset re-introduced.
3. Confirm scrolling to the *top* of the map still stops exactly at the map's top edge (unchanged behavior, sanity check that the top-side math wasn't accidentally touched).
4. Issue a move command to a point at the very bottom of the map (the original complaint) — confirm units actually path there instead of the command being silently clamped/misread.

---

## Item 2 — Minimap background color + dynamically drawing terrain onto the minimap

> "I've implemented all of the other minimap change, and I think for the most part it's pretty good. Two things though - one, it is possible to add a background color to the mini map panel, just so we know it exists? ... The other thing - is it possible to draw the terrain data onto the minimap? ... I realize there's no color data for the tile map layer ... I wonder if it's just easier to have a 'minimap.png' image for each individual map ... but it would be nice if we could dynamically draw terrain layer data onto the minimap as it could open the door for changing maps in the future (E.G., a bridge collapses or there's a rockslide)."

Good progress check first: `minimap_groundwork.md` originally listed "terrain thumbnail background" under **Nice-to-haves, still deferred past v1** ("v1 can ship with a plain background color — a real terrain thumbnail is a polish pass, not a blocker"). This is that deferred item coming back around, not new scope creep — the groundwork doc already anticipated exactly this.

### Part A — background color (small, no scene changes needed)

`MinimapPanel` (`CommandCardUI.tscn`) is a plain `Control` with `Minimap.gd` attached directly — same "just a canvas for `_draw()`" pattern `minimap_implementation_2026-07-25.md`'s Correction 1 established for this node (unlike `SelectionPanel`/`CommandCard`, which are `PanelContainer`s with a `StyleBoxFlat` theme override). The simplest fix that matches this node's existing pattern: draw the background as the *first* thing in `_draw()`, rather than retyping the node to a `PanelContainer` and adding a StyleBox resource. No `.tscn` editing required at all — it's a pure `Minimap.gd` change, folded into the same file Part B already needs to touch. See the complete rewritten file below.

### Part B — dynamically drawing terrain

**Answering the color-data question directly: Godot already has a built-in mechanism for exactly this, called a TileSet Custom Data Layer** — a named, typed (e.g. `Color`) field you define once per `TileSet`, then set per-tile in the TileSet editor. This is the "how do we know what color should be associated with what terrain" piece that's currently missing, and it's a few editor clicks, not a new system to build. Recommending this over the static `minimap.png` idea, specifically *because* of the future-map-changes goal — a baked image can't reflect a rockslide/bridge-collapse without regenerating the art by hand, while reading live `TileMapLayer` cell data every time the snapshot rebuilds picks up any runtime terrain change for free, which is the actual thing being asked for ("keep the door open").

**Confirmed by reading the current tilemap scene files** (`SingleplayerTestMapTileMap.tscn`, and the equivalent `StressTestMapTileMap.tscn`/`MultiplayerTestMapTileMap.tscn`): each map has two `TileMapLayer` children under its `TileMap`-grouped root node — a base `TileMapLayer` (grass, walkable, z_index 0) and a `TerrainLayer` on top (boulders, obstacles, z_index 1, the same layer `TileMapLayer.gd` already reads via `terrain_layer.get_used_cells()` to carve out navigation). **Each layer has its own separate embedded `TileSet` sub-resource** (not one shared `TileSet` for the whole map) — so a Custom Data Layer has to be added to *each* of the two `TileSet` resources per map, and this whole setup has to be repeated per map file (three maps today, same steps each time).

**Editor steps (per map — repeat for `SingleplayerTestMapTileMap.tscn`, `StressTestMapTileMap.tscn`, `MultiplayerTestMapTileMap.tscn`):**
1. Open the map's `...TileMap.tscn` in the Godot editor.
2. Select the base `TileMapLayer` node → in the Inspector, open its `Tile Set` resource → click the TileSet to open the TileSet editor at the bottom panel.
3. Go to the **Custom Data Layers** tab (in the TileSet editor's left-side panel list, alongside Physics Layers/Navigation Layers/etc.) → add a new layer named `minimap_color`, type `Color`.
4. Switch to the **Tiles** tab, select the grass tile → in its per-tile inspector (right side), find the new `minimap_color` field under Custom Data → set it to a green, e.g. `Color(0.25, 0.55, 0.2, 1)`.
5. Select the `TerrainLayer` node → repeat steps 2–3 for *its* `TileSet` (it's a separate resource) → set the boulder tile's `minimap_color` to a gray/brown, e.g. `Color(0.45, 0.42, 0.38, 1)`.
6. Save the scene.

The custom data layer name (`minimap_color`) must match exactly what `Minimap.gd` reads below (`TERRAIN_LAYER_CUSTOM_DATA_NAME`). If a tile's `minimap_color` is never explicitly set in step 4/5, it reads back as `Color` type's default (transparent black) rather than erroring — worth double-checking each tile actually got a value set, since a forgotten tile will silently render as black/transparent on the minimap rather than failing loudly.

**Why render to a cached texture instead of resampling every tile on every redraw:** terrain doesn't change frame-to-frame in current gameplay (and even a future rockslide/bridge-collapse would be a rare, one-off event, not continuous) — so the right design is to build the terrain picture *once* into a small `Image`/`ImageTexture` and just blit that cached texture every `_draw()`, rebuilding it only when the map's draw rect changes (window resize) or when terrain data is ever changed later. This matters given this project's own history of tick-rate costs that are fine at a handful of units/tiles and expensive at the 200-400 unit / large-map stress-test scale (see `[[known_bugs_and_debt]]`'s `closest_enemy()` and `_check_for_colliders_reaching_target()` findings) — resampling every tile on `StressTestMap` (8064×8064 world units, hundreds of tiles per side) on the existing 0.15s `RedrawTimer` would scale with map size and get expensive; building the snapshot by looping over the **minimap's own output pixels** (bounded by the 126×126 panel size, regardless of map size) and mapping each one *backward* to a world position keeps the cost constant no matter how big a future map gets.

**Complete rewritten `kobolds_rts/ui/Minimap.gd`** (background fill + terrain snapshot + snapshot-rebuild wiring; unit-blip drawing and the click/drag input handling are unchanged from the current file, included here so the whole file can be pasted in at once):

```gdscript
extends Control


signal minimap_left_clicked(world_position: Vector2)
signal minimap_right_clicked(world_position: Vector2)

@onready var redraw_timer = $RedrawTimer

var draw_rectangle: Rect2 = Rect2()
var is_dragging_camera: bool = false
var is_command_armed: bool = false
# const BLIP_RADIUS: float = 2.0
const BLIP_LENGTH: float = 2.0
const BACKGROUND_COLOR: Color = Color(0.1, 0.1, 0.12, 1.0)
const TERRAIN_LAYER_CUSTOM_DATA_NAME: String = "minimap_color"

var terrain_texture: ImageTexture = null
var _tile_map_layers: Array = []

func _ready() -> void:
	redraw_timer.timeout.connect(_on_redraw_timer_timeout)
	_tile_map_layers = _find_tile_map_layers()

# Called externally by BaseMap._initialize_player_cameras(), after
# GameManager.map_width/map_height are set — see minimap_implementation_2026-07-25.md
# Correction 2 for why this can't run from _ready() instead.
func recalculate_draw_rect() -> void:
	if GameManager.map_width == null or GameManager.map_height == null:
		return
	var map_size = Vector2(GameManager.map_width, GameManager.map_height)
	var draw_scale = min(size.x / map_size.x, size.y / map_size.y)
	var box_size = map_size * draw_scale
	var box_origin = (size - box_size) / 2.0
	draw_rectangle = Rect2(box_origin, box_size)
	_rebuild_terrain_snapshot()
	queue_redraw()

func _on_redraw_timer_timeout() -> void:
	queue_redraw()

func _draw() -> void:
	if GameManager.map_width == null or GameManager.map_height == null:
		return
	draw_rect(Rect2(Vector2.ZERO, size), BACKGROUND_COLOR)
	if terrain_texture != null:
		draw_texture_rect(terrain_texture, draw_rectangle, false)
	var map_size = Vector2(GameManager.map_width, GameManager.map_height)
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit):
			continue
		var minimap_pos = draw_rectangle.position + (unit.global_position / map_size) * draw_rectangle.size
		var blip_color: Color
		if unit.unit_owner == null:
			blip_color = Color.DIM_GRAY
		else:
			var color_option = PlayerColorRegistry.get_option(unit.unit_owner.player_color)
			if color_option == null:
				continue
			blip_color = color_option.material.get_shader_parameter("base_color")
		var square_size = Vector2(BLIP_LENGTH * 2, BLIP_LENGTH * 2)
		# Offset the position so the square is centered on the unit coordinates
		var square_pos = minimap_pos - (square_size / 2)
		# draw_circle(minimap_pos, BLIP_LENGTH, blip_color)
		draw_rect(Rect2(square_pos, square_size), blip_color)

# Renders the map's terrain into a small cached Image once, instead of re-sampling
# every tile on every redraw. Call again any time terrain actually changes at
# runtime (e.g. a future rockslide/bridge-collapse mutates a TileMapLayer's cells)
# to refresh the snapshot on demand.
func _rebuild_terrain_snapshot() -> void:
	if draw_rectangle.size.x < 1.0 or draw_rectangle.size.y < 1.0:
		return
	if _tile_map_layers.is_empty():
		return
	var map_size = Vector2(GameManager.map_width, GameManager.map_height)
	var image_size = Vector2i(ceili(draw_rectangle.size.x), ceili(draw_rectangle.size.y))
	var image = Image.create_empty(image_size.x, image_size.y, false, Image.FORMAT_RGBA8)
	for y in image_size.y:
		for x in image_size.x:
			var fraction = Vector2(x, y) / Vector2(image_size)
			var world_pos = fraction * map_size
			image.set_pixel(x, y, _sample_terrain_color(world_pos))
	terrain_texture = ImageTexture.create_from_image(image)

# Checks each layer at this world position and keeps the last (highest z_index,
# visually "on top") one that actually has a tile there — so TerrainLayer's
# boulders correctly paint over the grass base layer where both exist.
func _sample_terrain_color(world_pos: Vector2) -> Color:
	var color = BACKGROUND_COLOR
	for layer in _tile_map_layers:
		var cell = layer.local_to_map(world_pos)
		var tile_data = layer.get_cell_tile_data(cell)
		if tile_data == null:
			continue
		var layer_color = tile_data.get_custom_data(TERRAIN_LAYER_CUSTOM_DATA_NAME)
		if layer_color is Color:
			color = layer_color
	return color

func _find_tile_map_layers() -> Array:
	var tile_map_nodes = get_tree().get_nodes_in_group("TileMap")
	if tile_map_nodes.is_empty():
		return []
	var layers = []
	for child in tile_map_nodes[0].get_children():
		if child is TileMapLayer:
			layers.append(child)
	# Sort so a higher z_index (visually on top, e.g. TerrainLayer) is sampled last
	# and wins over a lower one (e.g. the grass base) at the same cell.
	layers.sort_custom(func(a, b): return a.z_index < b.z_index)
	return layers

func _local_to_world(local_position: Vector2) -> Vector2:
	var local = local_position - draw_rectangle.position
	return (local / draw_rectangle.size) * Vector2(GameManager.map_width, GameManager.map_height)

func set_command_armed(armed: bool) -> void:
	is_command_armed = armed

#func _gui_input(event: InputEvent) -> void:
	#if event is InputEventMouseButton and event.is_pressed():
		#if not draw_rectangle.has_point(event.position):
			#return
		#if event.button_index == MOUSE_BUTTON_LEFT:
			#minimap_left_clicked.emit(_local_to_world(event.position))
		#elif event.button_index == MOUSE_BUTTON_RIGHT:
			#minimap_right_clicked.emit(_local_to_world(event.position))

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if not draw_rectangle.has_point(event.position):
			return
		if event.is_pressed():
			if not is_command_armed:
				is_dragging_camera = true
			minimap_left_clicked.emit(_local_to_world(event.position))
		else:
			is_dragging_camera = false
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.is_pressed():
		if draw_rectangle.has_point(event.position):
			minimap_right_clicked.emit(_local_to_world(event.position))
	elif event is InputEventMouseMotion and is_dragging_camera:
		if draw_rectangle.has_point(event.position):
			minimap_left_clicked.emit(_local_to_world(event.position))
			# minimap_right_clicked.emit(_local_to_world(event.position))
```

**What changed, concretely:** two new constants (`BACKGROUND_COLOR`, `TERRAIN_LAYER_CUSTOM_DATA_NAME`), two new vars (`terrain_texture`, `_tile_map_layers`), one new line in `_ready()` (find the layers once), one new call in `recalculate_draw_rect()` (rebuild the snapshot whenever the draw rect changes), a background-fill line plus a texture-draw line at the top of `_draw()`, and three new small functions (`_rebuild_terrain_snapshot`, `_sample_terrain_color`, `_find_tile_map_layers`). Everything else — the blip loop, `_local_to_world`, `set_command_armed`, and all click/drag handling in `_gui_input` — is byte-for-byte what's in the file today.

### On the "minimap.png per map" alternative

Not recommended as the primary approach given the stated goal (dynamic terrain changes), but since it was raised directly: if this were ever done instead, the practical way to generate one accurately (rather than eyeballing it in an image editor, which would drift out of sync with the real tile grid) is to temporarily point a full-map `Camera2D`/`SubViewport` at the whole tilemap once, capture that viewport's texture via `get_texture().get_image()`, and `save_png()` it to disk as a one-time authoring step (not at runtime) — that guarantees pixel-accurate alignment with the actual tile layout. This is a legitimate approach for a map that's genuinely done changing shape, just not this codebase's current situation.

### Manual test plan

1. Load each of the three maps and confirm the minimap panel now shows a visible background (not blending into the rest of the Command Card) even before the terrain snapshot exists on the very first frame.
2. Confirm the terrain snapshot shows green where the grass base layer is and gray/brown squares where `TerrainLayer` boulders are placed, roughly matching the real tilemap's layout.
3. Resize the game window (triggers `_on_viewport_size_changed` → camera recalculates, and separately confirm `recalculate_draw_rect()`'s own resize path still rebuilds the terrain snapshot at the new size without stretching/distorting).
4. Zoom/pan the main camera around and confirm unit blips still draw in the correct position relative to the terrain features under them (e.g. a unit standing next to a boulder should show its blip next to the boulder's minimap square, not offset from it).
5. Confirm minimap click-to-navigate/click-to-command still works unchanged (this item didn't touch `_gui_input` or `_local_to_world`).

---

## Item 3 — Grey rectangle on the minimap showing the camera's current view

> "There's one more quality of life adjustment I'd like to make - I'd like there to be a grey rectangle on the minimap that denotes where the camera is currently looking - this would help players know what area on the map they're currently looking at."

### `Minimap.gd` has no reference to its own camera today — wire it the same way `recalculate_draw_rect()` already is

Confirmed by reading `BaseMap.gd`'s `_initialize_player_cameras()`, the one place `Minimap.gd` is already handed things externally:

```gdscript
func _initialize_player_cameras():
	for player_id in player_map:
		player_map[player_id].camera.set_camera_parameters()
		player_map[player_id].command_card_ui.minimap_panel.recalculate_draw_rect()
```

`player_map[player_id]` is a `Player`, and `.camera` (`Player.gd`: `@onready var camera = $Camera2D`) and `.command_card_ui.minimap_panel` are both reachable off that same `Player` node — each player has their own `Camera2D` and their own `Minimap` instance (confirmed: no shared/singleton camera, `Player.gd` distinguishes local vs. remote via `MultiplayerSynchronizer` authority and calls `camera.make_current()` only for the local one). So this is the same "BaseMap hands the minimap something it needs after the map is set up" pattern `recalculate_draw_rect()` already documents in `Minimap.gd`'s own comment — just add one more call in the same loop, no group/singleton lookup needed:

```gdscript
func _initialize_player_cameras():
	for player_id in player_map:
		player_map[player_id].camera.set_camera_parameters()
		player_map[player_id].command_card_ui.minimap_panel.recalculate_draw_rect()
		player_map[player_id].command_card_ui.minimap_panel.set_camera(player_map[player_id].camera)
```

No camera-moved signal exists anywhere in `Camera.gd` (confirmed by grep — position/zoom are mutated by direct field writes in `_physics_process`/`_input`, nothing emits). That's fine: the minimap already polls everything else (unit blips) on its existing 0.15s `RedrawTimer`, so the camera box just needs to read current camera state each time `_draw()` runs — no new timer or signal required.

### Use `get_screen_center_position()`, not the camera's raw `position` — they genuinely diverge every frame while panning

`Player.tscn`'s `Camera2D` node has `position_smoothing_enabled = true`. That means `camera.position` is the *smoothing target* — where the camera is easing toward — not what's actually rendered on screen at any given instant. `Player.gd` already works around exactly this: all seven of its screen-to-world conversions (box selection, move/attack-move/patrol commands) read `camera.get_screen_center_position()`, never raw `position`, for this reason. Using `position` here would make the grey rectangle visibly jump ahead of the real camera during a pan instead of tracking what's on screen — worth avoiding the same mistake in the minimap.

### The view rect's world-space bounds — trim the bottom by the reserved UI strip, not just camera width/height

`camera.width` / `camera.height` (set in `_recalculate_view_limits()`: `viewport_size / zoom`) describe the *full* rendered frame — but the bottom `RESERVED_UI_STRIP_HEIGHT` screen-pixels of that frame are visually covered by the Command Card (per Item 1, Godot still renders under it, the Command Card just draws on top). A box using the full, untrimmed height would tell the player "the camera is looking here" for an area they can't actually see. Since the goal is literally "denotes where the camera is currently looking," trim it — same asymmetry as Item 1 (top unaffected, bottom pulled in), using the same `reserved_strip_height_world` variable Item 1 already added to `Camera.gd` for exactly this kind of correction:

```gdscript
var center = camera_ref.get_screen_center_position()
var visible_height = camera_ref.height - camera_ref.reserved_strip_height_world
var world_view_rect = Rect2(
	Vector2(center.x - camera_ref.width / 2.0, center.y - camera_ref.height / 2.0),
	Vector2(camera_ref.width, visible_height)
)
```

(If a plain full-viewport box is preferred instead — simpler, but will show a sliver of map the Command Card is actually covering — just drop `reserved_strip_height_world` from `visible_height` and use `camera_ref.height` directly. Everything else below is unaffected either way.)

### Converting to minimap space — same formula the unit blips already use, applied to a corner and a size instead of a point

The existing blip loop converts a world point with `draw_rectangle.position + (unit.global_position / map_size) * draw_rectangle.size`. A rect needs the same scale-and-offset applied to its position, and the scale (no offset) applied separately to its size:

```gdscript
var map_size = Vector2(GameManager.map_width, GameManager.map_height)
var minimap_view_rect = Rect2(
	draw_rectangle.position + (world_view_rect.position / map_size) * draw_rectangle.size,
	(world_view_rect.size / map_size) * draw_rectangle.size
)
```

### The clipping gotcha — Item 1's shipped fix lets the camera scroll past the map's real bottom edge on purpose

Reading the `Camera.gd` that's actually in the repo now (not the draft `max_y` formula earlier in this same note — the version that shipped took a different, simpler route): `_recalculate_view_limits()` sets

```gdscript
_set_limits(0, 0, GameManager.map_width, GameManager.map_height + reserved_strip_height_world)
```

i.e. `limit_bottom` itself is padded by `reserved_strip_height_world`, and `_fix_out_of_bounds_camera()`/the keyboard/mouse edge checks were left reading the plain, unadjusted `height` (their `reserved_strip_height_world`-aware lines are commented back out). Net effect is the same goal as Item 1 (the map's true bottom edge can clear the Command Card at max scroll), but it means `camera.position.y` / `get_screen_center_position().y` can legitimately sit up to `reserved_strip_height_world` world-units *past* the map's actual bottom edge when scrolled all the way down.

Translated through the conversion above, that pushes `minimap_view_rect`'s bottom edge past `draw_rectangle`'s bottom edge — outside the terrain thumbnail, and at some map/panel aspect ratios (wherever `draw_rectangle` is flush against the `MinimapPanel` `Control`'s own edge in that axis) potentially past the panel's edge entirely. One call fixes it — clamp to `draw_rectangle` before drawing:

```gdscript
minimap_view_rect = minimap_view_rect.intersection(draw_rectangle)
```

### Complete addition to `Minimap.gd`

New constants/var, alongside the existing ones:

```gdscript
const CAMERA_VIEW_COLOR: Color = Color(0.85, 0.85, 0.85, 0.9)
const CAMERA_VIEW_BORDER_WIDTH: float = 1.0

var camera_ref: Camera2D = null
```

New setter, next to `set_command_armed()`:

```gdscript
func set_camera(camera: Camera2D) -> void:
	camera_ref = camera
```

New function, and one new call site in `_draw()` (placed after the terrain texture draw, before the unit-blip loop, so the box sits between the terrain and the blips):

```gdscript
func _draw() -> void:
	if GameManager.map_width == null or GameManager.map_height == null:
		return
	draw_rect(Rect2(Vector2.ZERO, size), BACKGROUND_COLOR)
	if terrain_texture != null:
		draw_texture_rect(terrain_texture, draw_rectangle, false)
	_draw_camera_view_rect()
	var map_size = Vector2(GameManager.map_width, GameManager.map_height)
	for unit in get_tree().get_nodes_in_group("Unit"):
		# ...unchanged...

# Draws a grey outline over the portion of the map the local camera is
# currently rendering (minus the strip the Command Card covers), so the
# minimap can be read against the main view. Polled from _draw() on the
# existing RedrawTimer cadence — Camera.gd emits no movement signal.
func _draw_camera_view_rect() -> void:
	if camera_ref == null or camera_ref.width == null or camera_ref.height == null:
		return
	var center = camera_ref.get_screen_center_position()
	var visible_height = camera_ref.height - camera_ref.reserved_strip_height_world
	var world_view_rect = Rect2(
		Vector2(center.x - camera_ref.width / 2.0, center.y - camera_ref.height / 2.0),
		Vector2(camera_ref.width, visible_height)
	)
	var map_size = Vector2(GameManager.map_width, GameManager.map_height)
	var minimap_view_rect = Rect2(
		draw_rectangle.position + (world_view_rect.position / map_size) * draw_rectangle.size,
		(world_view_rect.size / map_size) * draw_rectangle.size
	)
	minimap_view_rect = minimap_view_rect.intersection(draw_rectangle)
	draw_rect(minimap_view_rect, CAMERA_VIEW_COLOR, false, CAMERA_VIEW_BORDER_WIDTH)
```

And the one-line `BaseMap.gd` wiring change from above. Everything else in both files — terrain snapshot, unit blips, `_gui_input`, click/drag handling — is untouched.

### Manual test plan

1. Load a map, confirm a grey rectangle appears on the minimap roughly where the visible viewport sits relative to the terrain.
2. Pan with keyboard, mouse-edge scroll, and middle-mouse drag — confirm the box tracks smoothly (no jump/lag mismatch against the actual camera pan, which would indicate `position` got used instead of `get_screen_center_position()`).
3. Zoom in and out — confirm the box resizes (smaller box when zoomed in, larger when zoomed out) and stays aligned with the terrain under it.
4. Scroll all the way to the bottom of the map — confirm the box's bottom edge stops flush with `draw_rectangle`'s bottom edge and never draws outside the terrain thumbnail or the panel itself.
5. Scroll to all four extremes (top-left, top-right, bottom-left, bottom-right) — confirm the box stays fully within the terrain thumbnail at each.
6. In multiplayer, confirm each client only ever sees their own camera's box on their own minimap (this falls out of each `Player` owning its own `Camera2D` + `Minimap` pair, but worth a sanity check since it's new behavior).
