# `optimizations_first_pass`: wrap-up checklist (2026-10-18)

The final steps before merging. Everything in `profiling_plan_and_hypotheses.md` is applied except the scene half of 8.2 (item 1 below).

**Out of scope for this PR:** multiplayer testing, both the 1v1 double-damage smoke test and a 200v200 multiplayer run. It's deferred on purpose to Phase 8 / a follow-up PR so scope doesn't grow. The double-damage *code* fix is already in. It just hasn't been verified over a real network.

---

## 1. Finish 8.2: delete the `VisionRange` nodes

**Why this is confusing:** the step that was put on hold was **8.3** (melee crowding), which Part 10 replaced. 8.2 was never on hold:
- Part 9: "Apply 8.2 as-is in the meantime."
- Part 10: "Apply 8.2 first."

**Current state:**
- The **script** half of 8.2 is already in `Unit.gd`: `_scan_vision()`, `_vision_query`, and both `_on_VisionRange_body_*` handlers removed.
- The **scene** half was never done.
- So each unit still has a `VisionRange` Area2D that:
  - is still **monitoring** (mask 1), so it still creates the area↔body physics pairs 8.2 exists to remove, and
  - still has `body_entered`/`body_exited` connected to `_on_VisionRange_body_entered`/`_on_VisionRange_body_exited`, methods that no longer exist.

Nothing reads the node anymore, so deleting it is safe.

**Do this** in each of these scenes:
- `kobolds_rts/src/units/Unit.tscn`
- `kobolds_rts/src/units/lizardkin/Lizardkin.tscn`
- `kobolds_rts/src/units/lizardkin_scout/LizardkinScout.tscn`
- `kobolds_rts/src/units/deathknight/Deathknight.tscn`

Right-click **`VisionRange`** → **Delete Node**. That removes its `VisionCollision` child and both signal connections. Save.

**Check:** none of the 4 `.tscn` files contains `VisionRange`. Units still auto-acquire and chase enemies in a quick skirmish, because vision now comes from `_scan_vision()`.

---

## 2. Fix the `score_hud` "previously freed" crash on Exit to Main Menu

**Cause:**
- ScoreManagers are added to the **root** (`GameManager._instantiate_score_manager()`), so they outlive the map.
- `PauseMenu._on_exit_to_main_menu_pressed()` frees the map and its Players but never calls `GameManager.reset_teams()`.
- So a combo timer started by a kill in the last 10 s fires on the title screen and loops over freed Players at `GameManager.gd:65`.

This bug predates the branch.

**Root-cause fix:** `kobolds_rts/ui/PauseMenu.gd`, `_on_exit_to_main_menu_pressed()`:

```gdscript
	# Probably redundant, but I have this as a failsafe in case it's needed.
	GameManager.is_loaded_game = false
	# Free the ScoreManagers (and their combo timers) along with the old game.
	GameManager.reset_teams()
	
	# Get rid of the previous scene.
	present_scene.queue_free()
```

**Backstop:** `kobolds_rts/src/globals/GameManager.gd`. This matches the existing `is_instance_valid` safety nets in `hide_player_score_huds()`:

```gdscript
@rpc("authority", "call_local", "reliable")
func sync_score_bounty(team_id, score_bounty):
	Teams[team_id].score_manager.add_bounty(score_bounty)
	# Need to update the player's HUD display as well.
	var players = Teams[team_id].players
	for player in players:
		if is_instance_valid(player):
			player.score_hud.add_bounty_to_actual_score(score_bounty)
			player.score_hud.increment_combo()

func reset_combo_timer_for_players(team_id):
	for player in Teams[team_id].players:
		if is_instance_valid(player):
			player.score_hud.reset_combo()
			
func add_score_bounty_for_players(team_id, score_bounty):
	for player in Teams[team_id].players:
		if is_instance_valid(player):
			player.score_hud.add_bounty_to_actual_score(score_bounty)
```

**Check:**
1. On StressTestMap, let units kill each other.
2. Pause, then Exit to Main Menu within a few seconds of a kill.
3. Wait at least 10 s on the title screen. There should be no error.
4. Start a new game. The score should start at 0.

---

## 3. Delete the profiling debug code

Remove 3a and 3b **together**, because `StressTestMap.gd` reads `Unit.debug_path_changes`.

**3a. `kobolds_rts/maps/StressTestMap/StressTestMap.gd`:** delete everything from `# ---- DEBUG (profiling 2026-10-03)` through `# ---- END DEBUG ----`. The whole file becomes:

```gdscript
extends BaseMap
```

This also removes the `INTEGER_DIVISION` warning at `StressTestMap.gd:41`.

**3b. `kobolds_rts/src/units/Unit.gd`:** delete these three pieces.

Near the top:
```gdscript
# DEBUG (profiling 2026-10-03): count path recomputations across all units.
static var debug_path_changes := 0
```

At the end of `_ready()`:
```gdscript
	# DEBUG (profiling 2026-10-03)
	navigation_agent.path_changed.connect(_debug_on_path_changed)
```

Below `_physics_process()`:
```gdscript
# DEBUG (profiling 2026-10-03)
func _debug_on_path_changed() -> void:
	debug_path_changes += 1
```

---

## 4. Remove leftover comments and dead code

**`kobolds_rts/src/units/Unit.gd`:**
- Delete `# @onready var vision_range_collision = $VisionRange/VisionCollision`.
- Delete `_is_a_closer_than_b()`. Nothing calls it now that `closest_enemy()` uses a min-scan.

**`kobolds_rts/src/player/FogOfWar.gd`:** delete these commented-out lines:
- In `_on_update_timer_timeout()`: `# var team_units := _get_local_team_units()` and `# _rebuild_fog_texture()`
- In `_update_enemy_unit_visibility()`:
  ```gdscript
  		#if unit.unit_owner != null and unit.unit_owner.team == local_team:
  			#continue # always show my own team's units
  ```

**`kobolds_rts/maps/templates/TileMapLayer.gd`:** the top comment is stale. The radius is 8 now and ExpeditionBridge is verified. Replace it with:

```gdscript
# Per-tile navigation makes one navmesh polygon per tile (~64k on StressTestMap),
# and every path query pays for all of them (~25 ms each). Instead, merge the
# walkable tiles and bake a single navmesh once at load.
const NAV_AGENT_RADIUS := 8.0
```

The `print("[nav] %s: baked ...")` line at the end of `_bake_navigation()` is optional: keep it if bake times are useful, delete it otherwise.

**`kobolds_rts/src/player/Player.gd`, `_execute_box_selection()` area:** once item 1 is done, VisionRange no longer exists, so reword the comment above `query.collision_mask = 8`:

```gdscript
	# Scope the query to MouseDetection's own dedicated layer (4, bit value 3) so
	# other overlapping shapes never compete for the same intersect_shape()
	# result buffer.
	query.collision_mask = 8
```

---

## 5. Silence the Camera2D warning (optional)

The warning "Camera2D overridden to physics process mode due to use of physics interpolation" comes from 8.1. Godot is already doing this, so the warning is informational.

**To silence it:** in `kobolds_rts/src/player/Player.tscn`, select `Camera2D` and set **Process Callback → Physics**.

---

## 6. Parked, not for this PR

- **Navmesh "6 edge errors" warning:** logged when the next map loaded after the crash. If pathing looks fine on every map, ignore it for now. If it recurs, note which map it was.
- **Untracked `.DS_Store`:** add it to `.gitignore` whenever convenient.
- **Older commented blocks not from this branch:** `BaseMap.gd` (spawn-point loop), `GameManager.gd` (`# var score_manager = ...` in `load_data`), `Player.gd` (`#if event is InputEventMouseButton...`).
- **Multiplayer verification of this branch (Phase 8):**
  - 1v1 Lizardkin should die in 6 hits (65 HP, 12 damage).
  - Then a 200v200 multiplayer run. Watch for jitter on the joiner from physics interpolation combined with synced positions, and for bandwidth from ~400 synchronizers.

---

## Final pass before merge

Run a quick skirmish on each map. Check that:
- units acquire targets,
- the ExpeditionBridge bridge still paths, and
- Exit to Main Menu, then a new game, is clean.

Watch the Debugger → Errors tab for anything new.
