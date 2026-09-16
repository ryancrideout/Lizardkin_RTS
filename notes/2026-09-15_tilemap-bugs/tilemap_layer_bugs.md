# Tilemap Layer Bugs — Findings and Fixes (2026-09-15)

**Status:** Found while wrapping up the tilemap implementation (`add_tilemap_layer` branch). All three confirmed by reading the current code. **Bug 3 is the priority** — it's a real crash risk outside the editor/debugger, not just a console warning.

---

## Bug 3 — `Condition "tile_set.is_null()" is true` crash on the ExpeditionBridge map

**Root cause:** `kobolds_rts/maps/ExpeditionBridge/ExpeditionBridgeTileMap.tscn` has a `TerrainLayer` `TileMapLayer` node (line 519) with **no properties set at all** — no `tile_set`, no `tile_map_data`, nothing:

```
[node name="TerrainLayer" type="TileMapLayer" parent="." unique_id=316623195]

[node name="TileMapLayer" type="TileMapLayer" parent="." unique_id=1978075839]
tile_map_data = PackedByteArray(...)
tile_set = SubResource("TileSet_sa206")
```

Every other map's `TerrainLayer` (`SingleplayerTestMap`, `MultiplayerTestMap`, `StressTestMap`) has a `tile_set` assigned on **both** of its `TileMapLayer` children. `ExpeditionBridge` is the one map where `TerrainLayer` was left blank — consistent with the branch's own commit history ("still need to set the tilecolors", "still need to do the tilecolors") acknowledging this layer was never finished. This is confirmed as a genuinely missing resource in the scene file, not a wrong node reference and not a `_ready()`-order race — the scene loads synchronously and `TerrainLayer`'s `tile_set` really is null by the time anything queries it.

**Why it crashes `Minimap.gd`:** `Minimap._find_tile_map_layers()` (`ui/Minimap.gd:137-148`) collects **every** `TileMapLayer` child under the map's `"TileMap"`-grouped node, with no check that each one actually has a `tile_set`. `_sample_terrain_color()` (`ui/Minimap.gd:125-135`) then calls `layer.local_to_map(world_pos)` (line 128) on each collected layer — and Godot's `TileMapLayer.local_to_map()` asserts its `tile_set` is non-null internally. In the editor/debug build this just prints the error and returns `Vector2i()`; **in a release export, an unhandled engine-level assertion failure like this is exactly the kind of thing that can hard-crash instead of gracefully no-oping** — so this needs both parts of the fix below, not just one.

### Fix, part 1 — assign the missing TileSet resource (the actual bug)

Open `ExpeditionBridgeTileMap.tscn` in the Godot editor, select the `TerrainLayer` node, and assign a `TileSet` the same way the other three maps' `TerrainLayer` layers are set up — reuse the existing `TileSet_l7wyt`/`TileSet_sa206`-style resource (same `tile_size`, same `custom_data_layer_0` named `"minimap_color"` with `type = 20`, same navigation layer) rather than building a new one from scratch, so this map's terrain colors show up on the minimap and its boulders/obstacles (whatever `TerrainLayer` is meant to hold on this map) actually block navigation like they do elsewhere. This is the fix that makes `ExpeditionBridge`'s minimap terrain snapshot correct, not just non-crashing.

### Fix, part 2 — defensive guard in Minimap.gd (belt-and-suspenders)

Even after part 1 is done, a future map that ships with an unfinished/unassigned `TileMapLayer` would hit this exact crash again with no warning until someone tries to play that map. Worth hardening `_sample_terrain_color()` so a layer with no `TileSet` is skipped instead of asserting:

```gdscript
func _sample_terrain_color(world_pos: Vector2) -> Color:
	var color = BACKGROUND_COLOR
	for layer in _tile_map_layers:
		if layer.tile_set == null:
			continue
		var cell = layer.local_to_map(world_pos)
		var tile_data = layer.get_cell_tile_data(cell)
		if tile_data == null:
			continue
		var layer_color = tile_data.get_custom_data(TERRAIN_LAYER_CUSTOM_DATA_NAME)
		if layer_color is Color:
			color = layer_color
	return color
```

That one-line `if layer.tile_set == null: continue` at the top of the loop is the whole fix — it turns "engine assertion / potential crash" into "that layer just doesn't contribute a color," which is the correct degraded behavior for an unfinished layer.

---

## Bug 1 — Unit sprite direction freezes at the direction computed when the command was issued

**Root cause:** the unit's facing direction is only ever computed **once**, at the moment `AnimationController._on_state_changed()` fires for the `MOVING` state (`src/units/AnimationController.gd:20-26`) — and that only fires on an actual state *transition* (command issued, patrol waypoint flip, etc.), not every frame. Meanwhile, the unit's real movement (`Unit.move_along_path()`, `src/units/Unit.gd:138-144`) runs every physics tick and re-samples the navmesh path via `navigation_agent.get_next_path_position()`, which can curve as the unit paths around obstacles — but nothing in that per-tick movement code ever touches the sprite/animation direction. So the two things are decoupled: movement re-evaluates every tick, facing does not.

There's a second, compounding issue in the same code: even the one-time calculation uses the wrong target. `_on_state_changed()`'s MOVING case computes direction as `animation_handler.determine_direction(parent.position, parent.movement_target)` — the **final** destination — rather than the immediate next waypoint the unit is actually steering toward this tick. So even a unit moving in a dead-straight line shows the direction toward where it's ultimately headed, not necessarily its true instantaneous heading once avoidance/steering nudges it off that line.

**The fix — recompute direction every physics tick while moving, using the same next-waypoint value `move_along_path()` already uses for steering.** Give `AnimationController` its own `_physics_process()` so it stays in sync with movement every tick instead of only reacting to state-change signals:

```gdscript
# AnimationController.gd

func _physics_process(_delta: float) -> void:
	match parent.state_machine.state:
		parent.state_machine.State.MOVING:
			_update_directional_facing(parent.navigation_agent.get_next_path_position(), "Walking")
		parent.state_machine.State.ENGAGING:
			if parent.has_valid_attack_target():
				_update_directional_facing(parent.attack_target.get_ref().position, "Walking")

func _update_directional_facing(target: Vector2, verb: String) -> void:
	direction_degree = animation_handler.determine_direction(parent.position, target)
	parent.sprite.flip_h = abs(direction_degree) > 90
	var animation_name = animation_handler.get_animation_name(direction_degree, verb)
	if animation_name != parent.animation_player.current_animation:
		parent.animation_player.play(animation_name)
```

With this in place, `_on_state_changed()`'s `MOVING` and `ENGAGING` cases (`AnimationController.gd:20-38`) no longer need to compute direction themselves — `_physics_process()` will do it on the very next tick regardless. You can leave `ATTACKING`'s direction calc in `_on_state_changed()` as-is (a stationary attack doesn't need per-tick recompute the same way movement does), or fold it into the same helper for consistency — your call.

**Perf note — why this recomputes every tick but only calls `.play()` on an actual direction change.** Recomputing `direction_degree`/`flip_h` every tick for every `MOVING`/`ENGAGING` unit is cheap (a `direction_to()` + `.angle()` + a few comparisons — trivial next to the already-tracked `closest_enemy()` unthrottled-sort and `movement_group` linear-scan hotspots in the bugs list). But calling `AnimationPlayer.play()` with the *same* animation name every tick while a unit walks in a straight line is pure waste — harmless (Godot doesn't restart an already-playing animation on a same-name `.play()` call), but still a redundant call 60+ times a second per moving unit for no behavior change. The fix above guards it with `animation_name != parent.animation_player.current_animation`, so `.play()` only actually fires when the unit crosses into a new direction octant.

To make that comparison possible without duplicating the octant-angle-to-name logic in two places (which is exactly the kind of drift that caused the separately-tracked SW/W animation gap), split `AnimationHandler.play_directional_animation()` into a pure name-lookup helper plus a thin play wrapper — one source of truth for the angle→name mapping either way:

```gdscript
# AnimationHandler.gd

func get_animation_name(direction_degree: float, verb: String) -> String:
	if direction_degree <= 22.5 and direction_degree >= -22.5:
		return "%s_E" % verb
	elif direction_degree <= 67.5 and direction_degree >= 22.5:
		return "%s_SE" % verb
	elif direction_degree <= 112.5 and direction_degree >= 67.5:
		return "%s_S" % verb
	elif direction_degree <= 157.5 and direction_degree >= 112.5:
		return "%s_SE" % verb
	elif direction_degree <= 180.0 and direction_degree >= 157.5:
		return "%s_E" % verb
	elif direction_degree >= -67.5 and direction_degree <= -22.5:
		return "%s_NE" % verb
	elif direction_degree >= -112.5 and direction_degree <= -67.5:
		return "%s_N" % verb
	elif direction_degree >= -157.5 and direction_degree <= -112.5:
		return "%s_NE" % verb
	elif direction_degree >= -180.0 and direction_degree <= -157.5:
		return "%s_E" % verb
	return ""

func play_directional_animation(direction_degree: float, animation_player: AnimationPlayer, verb: String):
	animation_player.play(get_animation_name(direction_degree, verb))
```

`play_directional_animation()` itself is unchanged in behavior (still just plays, unconditionally) — it's still there for any caller that wants that, like `_on_state_changed()`'s `ATTACKING` case if you leave that one as-is. `_update_directional_facing()` above is the only caller that uses the new `get_animation_name()` directly, since it's the one that needs to compare before deciding whether to call `.play()` at all.

**Don't take this further than this.** No need to also guard the `flip_h` assignment or throttle the `direction_degree` recompute itself (e.g. every-other-tick) — those are already effectively free, and adding throttling logic there would be optimizing before there's any profiler evidence it's needed, same as the standing "confirm via the stress test's profiler first" call on the `closest_enemy()` item above.

**Related, already-tracked, don't re-fix as part of this:** `AnimationHandler.play_directional_animation()` (`src/units/AnimationHandler.gd:34-56`) has no `_SW`/`_W` animations and maps those angle ranges to `_SE`/`_E` instead — that's the pre-existing "Animation direction gap" item already in the bugs list, unrelated to this staleness bug and not something this fix touches.

---

## Bug 2 — Minimap click pans the camera smoothly; should snap instantly

**Root cause:** `Player._on_minimap_left_clicked()` (`src/player/Player.gd:255-260`) already does a direct, instant assignment — `camera.position = world_position` — there's no tween or manual lerp in this code path:

```gdscript
func _on_minimap_left_clicked(world_position: Vector2) -> void:
	if pending_command_type != Command.Type.NONE:
		_queue_command_at_world_position(world_position, MOUSE_BUTTON_LEFT)
	else:
		camera.position = world_position
		camera._fix_out_of_bounds_camera()
```

The smoothing you're seeing is **Camera2D's own built-in interpolation**, not application code: `Player.tscn`'s `Camera2D` node has `position_smoothing_enabled = true` set directly in the scene file. That's a single node-level flag — it applies to every write to `camera.position` uniformly (WASD panning, edge-scroll, and this minimap click alike), so setting `position` directly doesn't bypass it; Godot always lerps the rendered camera toward whatever `position` currently holds.

There's already a precedent for exactly this "snap instantly for one specific action, keep smoothing for everything else" need elsewhere in the codebase: `PauseMenu.gd` toggles `camera.position_smoothing_enabled` off before its own instant camera snap and back on afterward (off at line 114, on again at line 22 on resume).

**The fix — same pattern, applied to the minimap click:**

```gdscript
func _on_minimap_left_clicked(world_position: Vector2) -> void:
	if pending_command_type != Command.Type.NONE:
		_queue_command_at_world_position(world_position, MOUSE_BUTTON_LEFT)
	else:
		camera.position = world_position
		camera.reset_smoothing()
		camera._fix_out_of_bounds_camera()
```

`Camera2D.reset_smoothing()` is the built-in Godot method for exactly this: it immediately snaps the camera's internal smoothed position to match `position`, without having to toggle `position_smoothing_enabled` off and back on around the assignment. (The toggle-off/on approach `PauseMenu.gd` uses works too and is the more literal mirror of that existing precedent — either is correct; `reset_smoothing()` is just the one-line version of the same idea.)
