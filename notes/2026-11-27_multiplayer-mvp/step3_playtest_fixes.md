# Step 3: Fixes from playtesting (2026-12-17)

**Branch:** `expedition_bridge_changes`, checked at `1de4d8c`.
**Tested how:** in a scratch copy with Godot 4.6.1 (the CI version), using two simulated players in one instance. A real two-instance check is still needed (Part 7).

| # | Item | Do it now? |
|---|---|---|
| 1 | Host can't click the minimap or command card | Yes |
| 2 | Co-op allies attack each other | Yes |
| 3 | Lobby map image spills over other elements | Yes |
| 4 | Map thumbnails | Yes |
| 5 | Regression tests for 1 and 2 | Yes, with the fixes |
| 6 | Existing failing tests (one is a real navmesh flaw) | Yes |
| - | Units blocked by a friendly wall | No, see `cleanup_and_extras.md` |

---

## 1. Host can't click the minimap or command card

**Cause:** every peer has a `CanvasLayer` for each player. On the host, the other player's layer is added last, so it sits on top. `CommandCardUI._hide_all_elements()` hides its three panels, but the `HBoxContainer` around them stays visible with `mouse_filter = Stop` and swallows the clicks. A joining peer's own layer is last in a 2-player game, so it works there.

**Fix:** in `Player._ready()`, hide the whole layer for remote players. The second line is new:

```gdscript
	var local := is_local()
	$CanvasLayer.visible = local
```

## 2. Co-op allies attack each other

**Cause:** the teams are correct (shared vision uses them). `VisionComponent.gd:49` compares Player nodes instead of teams, so an ally's units count as targets.

**Fix, three places.** Add to `Unit.gd`:

```gdscript
# Different team = enemy. Ownerless units are enemies of every player, but not of each other.
func is_enemy_of(other: Unit) -> bool:
	if unit_owner == null or other.unit_owner == null:
		return unit_owner != other.unit_owner
	return unit_owner.team != other.unit_owner.team
```

In `VisionComponent._scan()`, replace the NOTE comment and the `if`:

```gdscript
		if unit.is_enemy_of(body):
			possible_targets.append(body)
```

In `Unit._less_crowded_side()` (line 221), which has the same mistake and so ignores allies when picking a side:

```gdscript
		if not is_instance_valid(unit) or is_enemy_of(unit):
			continue
```

Attack-move clicked directly on an ally still attacks it. That's what `CommandIssuer.click_target_type()` intends. Picking teams in the lobby is for later.

## 3. Lobby image size

A `TextureRect` grows to fit its texture by default. On `MapPreview` in `Lobby.tscn`:

| Property | Value |
|---|---|
| Expand Mode | Ignore Size (this is what enforces the maximum) |
| Stretch Mode | Keep Aspect Centered |
| Position | (20, 50) |
| Size | (160, 160) |

Rendered at 960x540, this clears the map info and the players box. `MapPreviewTextureRect` in `MapSetup.tscn` needs the same two modes (keep its position and size). `CreateGame.tscn` is already fine.

## 4. Map thumbnails

A dev scene renders each map's tilemap to a PNG. Create `tools/MapThumbnailGenerator.tscn` with a plain `Node` root and the script below. Press F6 to run it, and again whenever a map changes. It worked for all five maps.

Then assign each PNG in `assets/map_thumbnails/` to its `MapInfo.thumbnail`. That's once per map: later runs overwrite the same file.

`tools/MapThumbnailGenerator.gd`:

```gdscript
extends Node

# Dev tool. Open MapThumbnailGenerator.tscn and press F6 to (re)write a thumbnail PNG for
# every map in MapRegistry. Renders only the tilemap: no units, no fog, no UI.

const OUTPUT_DIR := "res://assets/map_thumbnails"
const THUMBNAIL_SIZE := 256   # longest side, in pixels
const TILE_SIZE := 32

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(OUTPUT_DIR)
	for map_info in MapRegistry.maps:
		await _render(map_info)
	get_tree().quit()

func _render(map_info: MapInfo) -> void:
	# The map is never added to the tree, so BaseMap._ready() doesn't run and no match starts.
	var map: Node = load(map_info.scene_path).instantiate()
	var tile_map := _find_tile_map(map)
	if tile_map == null:
		push_warning("%s has no node in the TileMap group" % map_info.display_name)
		map.free()
		return

	var used := Rect2i()
	for layer in tile_map.get_children():
		if layer is TileMapLayer:
			used = layer.get_used_rect() if used.size == Vector2i.ZERO else used.merge(layer.get_used_rect())
	var world := Rect2(used.position * TILE_SIZE, used.size * TILE_SIZE)
	var image_scale := THUMBNAIL_SIZE / maxf(world.size.x, world.size.y)

	var viewport := SubViewport.new()
	viewport.size = Vector2i((world.size * image_scale).ceil())
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	viewport.canvas_transform = Transform2D(0.0, Vector2.ONE * image_scale, 0.0, -world.position * image_scale)
	tile_map.owner = null
	map.remove_child(tile_map)
	viewport.add_child(tile_map)

	# Two frames: one for the TileMapLayers to build, one to draw them.
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw

	var path := "%s/%s.png" % [OUTPUT_DIR, map_info.scene_path.get_file().get_basename()]
	var error := viewport.get_texture().get_image().save_png(path)
	print("%s -> %s (%s)" % [map_info.display_name, path, error_string(error)])
	viewport.queue_free()
	map.free()

func _find_tile_map(map: Node) -> Node:
	for child in map.get_children():
		if child.is_in_group("TileMap"):
			return child
	return null
```

## 5. Regression tests

Five tests. Four fail without the fixes; `test_head_to_head_opponents_are_targets` passes either way and guards against the Co-op fix going too far. All five pass with the fixes.

`tests/integration/test_co_op.gd`:

```gdscript
extends "res://tests/helpers/TestGame.gd"

# Allied = same team, even when a different Player owns the unit.

func _two_players(team_of_second: int) -> Dictionary:
	return {1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, team_of_second)}

# Puts one unit of each player side by side, then waits for both to scan (every 0.2 s).
func _stand_together() -> Array:
	var mine = _game.get_node("lizardkin")
	var theirs = _game.get_node("Lizardkin")
	theirs.position = mine.position + Vector2(30, 0)
	await wait_physics_frames(15)
	return [mine, theirs]

func test_co_op_allies_are_not_targets():
	_game = await _start_test_game_with_players(_two_players(0))
	var units = await _stand_together()
	assert_true(units[0].vision.units_in_vision_range.has(units[1]), "precondition: in sight")
	assert_false(units[0].vision.possible_targets.has(units[1]))
	assert_false(units[1].vision.possible_targets.has(units[0]))

func test_head_to_head_opponents_are_targets():
	_game = await _start_test_game_with_players(_two_players(1))
	var units = await _stand_together()
	assert_true(units[0].vision.possible_targets.has(units[1]))
	assert_true(units[1].vision.possible_targets.has(units[0]))

func test_ownerless_units_are_enemies_of_players_but_not_each_other():
	_game = await _start_test_game_with_players(_two_players(0))
	var mine = _game.get_node("lizardkin")
	var neutral = _game.get_node("Lizardkin")
	neutral.unit_owner = null
	assert_true(mine.is_enemy_of(neutral))
	assert_true(neutral.is_enemy_of(mine))
	mine.unit_owner = null
	assert_false(mine.is_enemy_of(neutral))
```

`tests/integration/test_remote_player_ui.gd`:

```gdscript
extends "res://tests/helpers/TestGame.gd"

# On the host, the other player's Player node comes later in the tree, so its CanvasLayer
# sits on top. It must not swallow clicks meant for our own command card.

func test_host_can_click_its_own_minimap():
	_game = await _start_test_game_with_players(
		{1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)})
	await wait_process_frames(2)
	var minimap = _player_node(1).command_card_ui.minimap_panel
	watch_signals(minimap)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = minimap.get_global_rect().get_center()
	click.global_position = click.position
	get_tree().root.push_input(click, true)
	assert_signal_emitted(minimap, "minimap_left_clicked")

func test_only_the_local_players_ui_is_shown():
	_game = await _start_test_game_with_players(
		{1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)})
	assert_true(_player_node(1).get_node("CanvasLayer").visible)
	assert_false(_player_node(2).get_node("CanvasLayer").visible)
```

## 6. Existing failing tests

**`tests/unit/test_start_location.gd` (seven tests):** they fail on the current commit because `StartingForce.units` is now a typed dictionary. In `_start_location()`, change

```gdscript
	starting_force.units = force
```

to

```gdscript
	starting_force.units.assign(force)
```

That fixed all seven.

**`tests/integration/test_start_locations.gd` (one or two tests per run):** the failure is a Godot warning, "Navigation region synchronization had 6 edge error(s)", which GUT counts as an unexpected error. Which test it lands on varies between runs. The tests are right: the Expedition Bridge navmesh has a real flaw.

- **Cause:** some shoreline and bridge tiles have navigation shapes that miss their neighbors by a fraction of a pixel (corners at 3.82 or 4.14 instead of 4). `TileMapLayer.gd` bakes them all into one navmesh, and the mismatches become slivers thinner than 1 px. Godot matches edges on a 1 px grid, so three edges land on the same spot where at most two are allowed.
- **Fix:** round the corners to whole pixels before baking. In `maps/templates/TileMapLayer.gd`, replace `_add_tile_polygons()`:

```gdscript
func _add_tile_polygons(source: NavigationMeshSourceGeometryData2D, cell: Vector2i, nav_poly: NavigationPolygon) -> void:
	var center := map_to_local(cell)
	var vertices := nav_poly.get_vertices()
	for i in nav_poly.get_polygon_count():
		var outline := PackedVector2Array()
		for index in nav_poly.get_polygon(i):
			# Whole pixels, so neighboring tiles line up. Sub-pixel mismatches bake into
			# slivers that Godot can't connect (the "edge error(s)" warning).
			outline.append((center + vertices[index]).round())
		source.add_traversable_outline(outline)
```

| Expedition Bridge navmesh | Before | After |
|---|---|---|
| Edge spots shared by 3+ edges | 124 | 0 |
| Polygons | 991 | 816 |
| Random paths that reached their target | 398 of 400 | 399 of 400 |

The other three maps' navmeshes have the same polygon counts as before.

With everything in this file applied, all 179 tests pass, four full runs in a row.

## 7. Checklist

- [ ] Part 1: `CanvasLayer` hidden for remote players
- [ ] Part 2: `is_enemy_of()` in `Unit.gd`, used in `VisionComponent` and `_less_crowded_side()`
- [ ] Part 3: `Lobby.tscn` and `MapSetup.tscn` previews
- [ ] Part 4: generator scene, PNGs generated, thumbnails assigned
- [ ] Part 5: both test files added
- [ ] Part 6: `.assign(force)` in `test_start_location.gd`
- [ ] Part 6: `.round()` in `TileMapLayer.gd`
- [ ] Full suite: 179 of 179. Units still cross the bridges and follow shorelines normally in game.
- [ ] Two instances: the host can move the camera from the minimap, right-click it to order a move, and use every command card button. The peer still can too.
- [ ] Two instances, Bounty Co-Op: allied units ignore each other, both attack the neutrals, and the neutrals attack both.
- [ ] Two instances, Head-to-Head: opponents still fight.
