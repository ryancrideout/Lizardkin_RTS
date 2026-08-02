# Feature: Fog of War (Explored vs. Visible, Team-Shared, Visual-Only)

**Status:** Core fog system (steps 1-6) and minimap unit-blip filtering (step 7, partial — see note below) implemented and confirmed working. Remaining: minimap terrain/tile dimming (new section below, "Minimap terrain overlay — the last piece").
**Phase:** 6, first item after the command-card/minimap/resolution work already shipped.
**Two architecture decisions were made explicitly before writing this doc, both recorded here so they don't get silently re-litigated later:**
1. **Visual-only fog, not true data-hiding.** Every peer keeps receiving full replicated state for every unit (as today); fog only controls what gets *drawn* locally. This is the same model StarCraft/Brood War and the original Age of Empires (Genie engine) actually used — both are lockstep-deterministic, so every client already has the entire map's true state in memory at all times, and fog of war in those games is purely a rendering layer on top of that. (It's also *why* "maphacks" were a decades-long problem in both games — a maphack just reads state that was already present locally. Neither game re-architected around this; it was an accepted tradeoff.) Given [[roadmap]]'s explicit stance — not chasing competitive/anti-cheat-grade netcode, campaign-first, 1v1 multiplayer "an afterthought" — this project is making the same call those games made, for the same reason: it's dramatically simpler and the tradeoff it accepts isn't one this project's goals are exposed to.
2. **Team-shared vision, not per-player.** Visibility is the union of every unit's vision on a player's *team*, not just that player's own units. Right now every player is solo on their own team (`BaseMap._instantiate_players()` sets `team = index` per player), so this is currently indistinguishable from per-player — but it's the right foundation for Co-Op/Archon mode (Phase 7), where two players share a team and are expected to see what each other's units see.

**Relates to:** `src/units/Unit.gd` (existing `VisionRange` groundwork, reused here), `resources/UnitData.gd` + `resources/unit_data/*.tres` (new `vision_range` stat), `src/player/Player.tscn`/`Player.gd` (new `FogOfWar` node, same local-only-visibility pattern already used for `ScoreHUD`/`CommandCardUI`), `maps/templates/BaseMap.gd` (`_initialize_player_cameras()` — same map-dimensions-ordering gotcha `minimap_groundwork.md` already flagged and fixed once), `ui/Minimap.gd` (must also respect fog — unit-blip filtering done, terrain-dimming overlay still open, see below), `notes/2026-07-08_large-scale-stress-test/stress_test_map.md` (`8096×8096` map — the reason tile-fog computation must be bounded per-unit, not a full-map scan).

---

## What's already there, and what isn't

Every unit (`Lizardkin.tscn`, `Deathknight.tscn`) already has a `VisionRange` `Area2D` with a `CircleShape2D` (`radius = 100.0` for both today), wired to `body_entered`/`body_exited` in `Unit.gd`. **This is currently used only for auto-attack targeting** (`_on_VisionRange_body_entered` appends to `possible_targets` when `body.unit_owner != unit_owner`) — nothing about vision/fog exists yet. This doc reuses the same `Area2D`/radius groundwork for fog, but adds a **separate, additive** tracking list rather than repurposing `possible_targets` — see below for why.

**No building/structure system exists anywhere in the codebase** (confirmed by repo-wide search — consistent with [[known_bugs_and_debt]]'s note that base-building is Phase 10 scope). The roadmap's "hide units but reveal buildings" line has nothing to reveal yet. This doc designs the explored/visible model so that rule falls out for free once buildings exist (see "Buildings, later" below) — nothing building-specific needs to be built now.

**A pre-existing latent bug, noticed while reading this code, unrelated to fog:** `_on_VisionRange_body_entered`'s targeting check (`body.unit_owner != unit_owner`) compares individual `Player` node identity, not team. Once Co-Op/Archon puts two players on the same team, their units would treat each other as valid auto-attack targets. Not fixing this here — it's existing combat logic, out of scope for a new feature — but worth a line in your own bug-tracking notes since it'll bite exactly when Co-Op lands. Fog's own "is this an enemy" check (below) is written correctly against `team` from the start, so it won't inherit this bug.

---

## Data model: what "explored vs. visible" actually means here

Per tile (32×32, matching `TileMapLayer`'s tile size and `GameManager.map_width`/`map_height`'s existing `* 32` convention), three states:

- **Unexplored** — never seen by this team. Fully opaque black.
- **Explored, not currently visible** — terrain/structures remembered, dimmed. Units are *not* shown here even though the terrain is remembered — the classic genre convention (and what "explored vs. visible" means) is that units vanish the instant vision breaks; only static terrain/structures are remembered.
- **Currently visible** — fully revealed, no overlay at all.

**Only the local player's own team's fog needs to be computed or stored, ever.** Since this is visual-only and only one camera is ever active per client instance (`camera.make_current()` in `Player.gd`'s `_ready()`, gated on multiplayer authority), a client never needs another team's fog data — there's nothing to render it for.

---

## New stat: `vision_range` on `UnitData`

`VisionRange`'s radius is currently just a baked `CircleShape2D` value sitting inside each unit's `.tscn` — not driven by `UnitData` the way `attack_range`/`damage`/`movement_speed` already are. Fog needs an explicit, per-unit-type radius it can read in script (`unit.stats.vision_range`), and this also gives you a clean, tunable place to set the Scout's (larger) vision radius once you build it, instead of hand-editing a new scene's collision shape from scratch.

**`resources/UnitData.gd`** — add one field:

```gdscript
extends Resource

class_name UnitData

@export var movement_speed: float
@export var attack_range: float
@export var damage: float
@export var max_health: float
@export var score_bounty: float
@export var display_name: String
@export var icon: Texture2D
@export var vision_range: float
```

**`resources/unit_data/lizardkin.tres`** and **`resources/unit_data/deathknight.tres`** — add, matching the existing baked radius so this is a non-behavior-changing addition for both current units:

```
vision_range = 100.0
```

**`src/units/Unit.gd`** — set the `VisionRange` shape from the stat in `_initialize_stats()`, alongside the other stat assignments already there. The shape resource must be duplicated per-instance first — `CircleShape2D` sub-resources can end up shared across instances of the same scene, and mutating `.radius` on a shared resource would silently resize every unit's vision at once:

```gdscript
@onready var vision_range_collision = $VisionRange/VisionCollision

func _initialize_stats():
	movement_speed = stats.movement_speed
	attack_range = stats.attack_range
	damage = stats.damage
	score_bounty = stats.score_bounty
	health_component.initialize_healthbar(stats.max_health)
	vision_range_collision.shape = vision_range_collision.shape.duplicate()
	vision_range_collision.shape.radius = stats.vision_range
```

**When you build the Scout:** give it its own `UnitData` `.tres` (copy `lizardkin.tres`'s shape) with a larger `vision_range` — a scouting unit should see meaningfully further than a line unit. Treat any specific number as a first-draft starting point, not a committed value — same "build the shell, then tune by eye" approach this project already uses for comparable calls (`combo_score_relocation.md`'s combo-position offsets, `resolution_and_display_settings.md`'s `scale_mode`). Something like `220.0`–`250.0` (roughly 2–2.5× Lizardkin's) is a reasonable place to start eyeballing from.

---

## Vision computation: two different problems, two different techniques

### 1. "Which enemy units are currently visible" — reuse the Area2D, don't do distance math

Add a **new, separate** tracking list to `Unit.gd` alongside (not replacing) `possible_targets` — deliberately not reusing `possible_targets` itself, since that list is filtered by individual `unit_owner` identity (combat-targeting semantics) and fog needs a team-based, unfiltered "everything currently inside my vision circle" list. Keeping them separate means fog's correctness never depends on the pre-existing owner-vs-team bug noted above, and this new feature never touches working combat code:

```gdscript
# Unit.gd
var units_in_vision_range: Array = []

func _on_VisionRange_body_entered(body: Node2D) -> void:
	if body.is_in_group("Unit"):
		if body.unit_owner != unit_owner:
			possible_targets.append(body)
		units_in_vision_range.append(body)

func _on_VisionRange_body_exited(body: Node2D) -> void:
	if possible_targets.has(body):
		possible_targets.erase(body)
	if units_in_vision_range.has(body):
		units_in_vision_range.erase(body)
```

This reuses Godot's physics broad-phase (already doing this overlap detection every physics tick for targeting purposes) rather than a second, manually-written distance check against every unit in the scene.

### 2. "Which tiles are explored/currently visible" — bounded per-unit stamping, not a full-map scan

`StressTestMap` is `8096×8096` (253×253 tiles) — a naive "check every tile against every unit" loop is exactly the kind of full-map-scan cost `scaling_architecture_notes.md` already flags as the wrong shape of solution at this project's scale. Instead, for each of the local team's units, only touch the small bounding box of tiles actually within its vision radius:

```gdscript
const TILE_SIZE := 32.0

func _stamp_vision(team_units: Array) -> void:
	currently_visible_cells.clear()
	for unit in team_units:
		if not is_instance_valid(unit):
			continue
		var center_cell := Vector2i(unit.global_position / TILE_SIZE)
		var radius_cells := int(ceil(unit.stats.vision_range / TILE_SIZE))
		for y in range(center_cell.y - radius_cells, center_cell.y + radius_cells + 1):
			for x in range(center_cell.x - radius_cells, center_cell.x + radius_cells + 1):
				var cell := Vector2i(x, y)
				if cell.x < 0 or cell.y < 0 or cell.x >= grid_size.x or cell.y >= grid_size.y:
					continue
				var cell_center := Vector2(cell) * TILE_SIZE + Vector2(TILE_SIZE, TILE_SIZE) / 2.0
				if cell_center.distance_to(unit.global_position) <= unit.stats.vision_range:
					currently_visible_cells[cell] = true
					explored_cells[cell] = true
```

`explored_cells` only ever grows (never cleared) — that's what makes it "explored," as opposed to `currently_visible_cells`, which is fully rebuilt every tick.

---

## Rendering: same Image/ImageTexture-caching technique `Minimap.gd` already uses

`Minimap._rebuild_terrain_snapshot()` already establishes the right pattern for this codebase: sample into a small `Image` once, convert to an `ImageTexture`, redraw on a throttled timer rather than every frame. Fog reuses the exact same idiom, one pixel per tile:

```gdscript
# FogOfWar.gd
extends Node2D
class_name FogOfWar

const TILE_SIZE := 32.0
const UNEXPLORED_COLOR := Color(0, 0, 0, 1.0)
const EXPLORED_COLOR := Color(0, 0, 0, 0.55)
const VISIBLE_COLOR := Color(0, 0, 0, 0.0)

@onready var update_timer = $UpdateTimer

var local_team: int = 0
var should_be_visible := true
var grid_size := Vector2i.ZERO
var explored_cells: Dictionary = {}
var currently_visible_cells: Dictionary = {}
var visible_enemy_units: Dictionary = {}
var fog_texture: ImageTexture = null

func _ready() -> void:
	update_timer.timeout.connect(_on_update_timer_timeout)
	update_timer.stop() # started explicitly by initialize(), once map dimensions are known

# Called externally by BaseMap._initialize_player_cameras(), same reason
# Camera.set_camera_parameters()/Minimap.recalculate_draw_rect() are called from
# there instead of _ready() — GameManager.map_width/map_height aren't set yet
# this early. See minimap_groundwork.md's Correction 2 for the original bug this avoids.
func initialize(team: int) -> void:
	local_team = team
	grid_size = Vector2i(ceili(GameManager.map_width / TILE_SIZE), ceili(GameManager.map_height / TILE_SIZE))
	if should_be_visible:
		update_timer.start()
		_on_update_timer_timeout()

func set_should_be_visible(value: bool) -> void:
	should_be_visible = value
	visible = value

func _on_update_timer_timeout() -> void:
	var team_units := _get_local_team_units()
	_stamp_vision(team_units)
	_update_enemy_unit_visibility(team_units)
	_rebuild_fog_texture()

func _get_local_team_units() -> Array:
	var units := []
	for unit in get_tree().get_nodes_in_group("Unit"):
		if is_instance_valid(unit) and unit.unit_owner != null and unit.unit_owner.team == local_team:
			units.append(unit)
	return units

func _update_enemy_unit_visibility(team_units: Array) -> void:
	visible_enemy_units.clear()
	for unit in team_units:
		for seen in unit.units_in_vision_range:
			if is_instance_valid(seen):
				visible_enemy_units[seen] = true
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit):
			continue
		if unit.unit_owner != null and unit.unit_owner.team == local_team:
			continue # always show my own team's units
		unit.visible = visible_enemy_units.has(unit)

func _rebuild_fog_texture() -> void:
	var image := Image.create_empty(grid_size.x, grid_size.y, false, Image.FORMAT_RGBA8)
	for y in grid_size.y:
		for x in grid_size.x:
			var cell := Vector2i(x, y)
			var color: Color
			if currently_visible_cells.has(cell):
				color = VISIBLE_COLOR
			elif explored_cells.has(cell):
				color = EXPLORED_COLOR
			else:
				color = UNEXPLORED_COLOR
			image.set_pixel(x, y, color)
	fog_texture = ImageTexture.create_from_image(image)
	queue_redraw()

func _draw() -> void:
	if fog_texture == null:
		return
	draw_texture_rect(fog_texture, Rect2(Vector2.ZERO, Vector2(GameManager.map_width, GameManager.map_height)), false)
```

**Update cadence:** start the `UpdateTimer` around 0.15–0.2s, matching `Minimap.gd`'s own `RedrawTimer` cadence — fog doesn't need frame-perfect precision either, and this is a heavier per-tick computation than the minimap's (bounded box-stamping per unit), so err toward the slower end and tune by feel.

**Hiding enemy units directly (`unit.visible = false`) is safe here:** confirmed by checking `Unit.tscn`'s `SceneReplicationConfig` — the only replicated property is `.:position`. `visible` isn't synced at all, so toggling it locally per-client has zero multiplayer side effects and can never get stomped by an incoming replication update.

**Known bug (found in playtesting, root-caused after the fact): enemy death animations get cut off ~2 frames in, every time.** This is a stricter version of the v1 caveat originally noted here — it isn't a rare "unit organically leaves vision while dying" edge case, it fires on essentially every enemy death. Root cause, confirmed by reading the code:

1. `UnitStateMachine.set_dying_state()` sets `parent.collision_shape.disabled = true` on the same frame the death animation starts.
2. That's the unit's own `CollisionShape2D` (`collision_layer = 2`) — the same layer every other unit's `VisionRange` Area2D (`collision_mask = 2`) uses to detect it.
3. Disabling it makes every enemy `VisionRange` fire `body_exited` for the dying unit almost immediately — a false "left vision" signal, not a real one.
4. `Unit._on_VisionRange_body_exited` erases it from `units_in_vision_range` right away.
5. The next `UpdateTimer` tick (0.2s cadence) rebuilds `visible_enemy_units` without it, and `_update_enemy_unit_visibility()` sets `unit.visible = false` mid-animation — the 0.2s tick landing inside Death_Normal's ~0.6s/6-keyframe length is exactly why it looks like "cut off after about 2 frames."

Only affects enemy units — own-team units are always shown regardless of fog state (the `continue` in `_update_enemy_unit_visibility()` above), so this never affects your own units dying.

**The fix — make `_update_enemy_unit_visibility()` dying-aware, so a unit that was visible stays visible until its death animation actually finishes, but a unit that died while shrouded still never renders:**

```gdscript
# FogOfWar.gd — replaces _update_enemy_unit_visibility()
func _update_enemy_unit_visibility(team_units: Array) -> void:
	var currently_seen: Dictionary = {}
	for unit in team_units:
		for seen in unit.units_in_vision_range:
			if is_instance_valid(seen):
				currently_seen[seen] = true

	var next_visible_enemy_units: Dictionary = {}
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit):
			continue
		if unit.unit_owner != null and unit.unit_owner.team == local_team:
			continue # always show my own team's units

		var should_show := currently_seen.has(unit)
		if not should_show and unit.is_dying() and visible_enemy_units.has(unit):
			# Was visible last tick and is now mid-death-animation — don't let the
			# collision-driven vision-range drop (see bug write-up above) cut the
			# animation short. A unit that died while already shrouded never enters
			# visible_enemy_units in the first place, so it correctly stays hidden.
			should_show = true

		unit.visible = should_show
		if should_show:
			next_visible_enemy_units[unit] = true

	visible_enemy_units = next_visible_enemy_units
```

This isn't a band-aid over the collision-layer bug — "a unit that was visible when it died gets to finish dying on screen" is a real, standalone rule (same genre convention this doc already leans on elsewhere), and Fog of War is the only place that can correctly enforce the shroud half of it too, since only fog knows whether a unit was actually visible the moment it started dying.

**One accepted narrow edge case:** a dying unit doesn't move, so the only way its real vision status could change during the ~0.6s death animation is the *observer* moving away. This fix's grace period doesn't account for that — a unit that was visible when it started dying stays visible for the rest of the animation even if every observer that could see it wanders out of range in the meantime. Same order of magnitude as the animation length itself, judged not worth the extra bookkeeping to close.

**Deferred, tracked separately as known debt, not done here:** the actual root cause is that `VisionRange` detection and physical body-blocking share one collision layer, so disabling one to stop a corpse from blocking movement/targeting also (wrongly) fires as a vision-loss signal. See `notes/2026-07-25_bug-check/small_confirmed_bugs.md`, Bug 8, for the full writeup and the case for *not* doing it yet.

---

## Where it lives in the scene tree

`FogOfWar` is a new `Node2D` (not a `CanvasLayer` child — it needs to live in world space so it naturally pans and zooms with the camera, the same reason `SelectDraw` is a plain `Node2D` sibling rather than UI), added directly under `Player.tscn`'s root, alongside `Camera2D`/`SelectDraw`:

```
[node name="FogOfWar" type="Node2D" parent="." z_index=20]
script = ExtResource("path/to/FogOfWar.gd")

[node name="UpdateTimer" type="Timer" parent="FogOfWar"]
wait_time = 0.2
```

(`z_index=20`, one above `SelectDraw`'s `19`, so the overlay draws above units/terrain but doesn't fight the selection-rectangle drawing.)

**`Player.gd` wiring** — same local-only-visibility gate `ScoreHUD`/`CommandCardUI` already use:

```gdscript
@onready var fog_of_war = $FogOfWar

func _ready():
	$MultiplayerSynchronizer.set_multiplayer_authority(network_id)
	if $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id():
		score_hud.set_should_be_visible(true)
		command_card_ui.set_should_be_visible(true)
		fog_of_war.set_should_be_visible(true)
		...
		camera.make_current()
	else:
		score_hud.set_should_be_visible(false)
		command_card_ui.set_should_be_visible(false)
		fog_of_war.set_should_be_visible(false)
```

**`BaseMap.gd`'s `_initialize_player_cameras()`** — `initialize(team)` needs `GameManager.map_width`/`map_height` already set, so it's called from here, not `Player._ready()`, exactly like `camera.set_camera_parameters()` and `minimap_panel.recalculate_draw_rect()` already are:

```gdscript
func _initialize_player_cameras():
	for player_id in player_map:
		player_map[player_id].camera.set_camera_parameters()
		player_map[player_id].command_card_ui.minimap_panel.recalculate_draw_rect()
		player_map[player_id].command_card_ui.minimap_panel.set_camera(player_map[player_id].camera)
		player_map[player_id].fog_of_war.initialize(player_map[player_id].team)
		player_map[player_id].command_card_ui.minimap_panel.set_fog_of_war(player_map[player_id].fog_of_war)
```

---

## Minimap must also respect fog — this is a required change, not optional

`Minimap.gd`'s `_draw()` today iterates every unit in the `"Unit"` group unconditionally and draws a colored blip for it — including enemy units, regardless of vision. Shipping Fog of War on the main view while the minimap keeps leaking full enemy positions would defeat the point of the feature. Add a fog reference and filter the loop:

```gdscript
# Minimap.gd
var fog_of_war_ref: FogOfWar = null

func set_fog_of_war(fog: FogOfWar) -> void:
	fog_of_war_ref = fog
```

```gdscript
# In _draw()'s unit loop, before computing minimap_pos/blip_color:
for unit in get_tree().get_nodes_in_group("Unit"):
	if not is_instance_valid(unit):
		continue
	if unit.unit_owner == null:
		continue
	var is_own_team = fog_of_war_ref != null and unit.unit_owner.team == fog_of_war_ref.local_team
	if not is_own_team and (fog_of_war_ref == null or not fog_of_war_ref.visible_enemy_units.has(unit)):
		continue
	# ...existing minimap_pos / blip_color / draw_rect code, unchanged
```

**Current state (as implemented):** this part is done — `Minimap.gd` has `fog_of_war_ref`/`set_fog_of_war()`, and `_draw()`'s unit loop is filtered by `visible_enemy_units` substantially as designed above. One small piece of housekeeping worth doing next time this file is touched: the loop currently has a leftover `var is_own_team: bool` declaration followed by two commented-out lines duplicating the real `is_own_team`/`continue` check that now lives a few lines down (right before `blip_color = color_option...`). Harmless dead code, but worth deleting so a future read of this function doesn't have to reconcile two copies of the same check.

---

## Minimap terrain overlay — the last piece (tile dimming/hiding)

Unit-blip filtering above only solves half of "the minimap leaks information despite fog" — it stops enemy blips from showing, but `_rebuild_terrain_snapshot()` still samples and draws **every** tile's terrain color unconditionally, regardless of whether the local team has ever seen it. Right now the minimap shows the entire map's terrain fully revealed from the start of the match, fog or no fog.

**The good news: this is genuinely a small addition, not a new fog system.** `FogOfWar` already builds exactly the texture needed — `fog_texture` in `FogOfWar.gd` is a per-tile `ImageTexture` (`grid_size.x × grid_size.y` pixels, one pixel per tile) already encoding all three states via alpha: opaque black (`UNEXPLORED_COLOR`, unexplored), semi-transparent black (`EXPLORED_COLOR`, explored-not-visible), and fully transparent (`VISIBLE_COLOR`, currently visible). `FogOfWar._draw()` already draws this exact texture over the whole world:

```gdscript
# FogOfWar.gd — for reference, already exists
func _draw() -> void:
	if fog_texture == null:
		return
	draw_texture_rect(fog_texture, Rect2(Vector2.ZERO, Vector2(GameManager.map_width, GameManager.map_height)), false)
```

`Minimap.gd` already holds a `fog_of_war_ref` (wired via `set_fog_of_war()`, called from `BaseMap._initialize_player_cameras()` right after `fog_of_war.initialize(team)` — confirmed both calls are in place and in that order). All that's needed is one more `draw_texture_rect` call in `Minimap._draw()`, drawing that *same* texture object — no new sampling, no new per-tile loop, no separate rebuild/caching logic — stretched into `draw_rectangle` instead of the full world-size rect:

```gdscript
# Minimap.gd — in _draw(), right after the existing terrain_texture draw,
# and before _draw_camera_view_rect() / the unit-blip loop:
if terrain_texture != null:
	draw_texture_rect(terrain_texture, draw_rectangle, false)
if fog_of_war_ref != null and fog_of_war_ref.fog_texture != null:
	draw_texture_rect(fog_of_war_ref.fog_texture, draw_rectangle, false)
_draw_camera_view_rect()
```

**Why this works with zero unit-conversion math:** `draw_texture_rect`'s third argument (`tile`, here always `false`) makes Godot stretch the source texture to fill whatever destination `Rect2` you give it, regardless of the texture's own pixel dimensions — this is exactly the same trick `FogOfWar._draw()` already relies on (stretching a `grid_size`-pixel texture across the full world size) and the same trick `Minimap._draw()` already relies on for `terrain_texture`. Since `fog_texture` and `terrain_texture` both ultimately represent "the whole map," stretching both into the same `draw_rectangle` keeps them pixel-aligned with each other automatically — no separate tile-grid-to-minimap-pixel math to write or get wrong.

**Ordering matters, and camera-view-rect/blips should stay on top of fog, not under it:** draw fog *after* terrain but *before* `_draw_camera_view_rect()` and the unit-blip loop. The camera-view outline is about the local player's own current view, not about hidden information, so it should stay crisp even over dimmed terrain; likewise the (already-filtered) unit blips should render on top of the fog dimming rather than getting dimmed themselves.

**Nothing about `FogOfWar`'s own update cadence needs to change.** `fog_texture` is already rebuilt on `FogOfWar`'s own throttled `UpdateTimer` (~0.2s) independent of the minimap; `Minimap._draw()` just reads whatever the current `fog_of_war_ref.fog_texture` happens to be whenever its own `RedrawTimer` fires `queue_redraw()`. The two timers don't need to be synchronized — worst case is up to one redraw-cycle of staleness between the main view's fog and the minimap's, which won't be visible in practice at either timer's cadence.

**One edge case, already safe by construction:** the minimap should be reading fog data for the *same* team as the main view it sits alongside — this is guaranteed because `set_fog_of_war()` is only ever called once per player with that player's own `fog_of_war` instance (`BaseMap._initialize_player_cameras()` loops per `player_id` and wires each player's own `minimap_panel` to their own `fog_of_war`), so there's no cross-player mixing risk here — just worth eyeballing once in the 2-player local multiplayer test already on the checklist below.

---

## Buildings, later — why this design needs zero changes when they arrive

`explored_cells` only ever grows, never resets — a tile that's been seen once stays "explored, dimmed" forever, exactly the behavior a future static structure needs: draw it whenever its tile is `explored` (regardless of `currently_visible`), at normal brightness when currently visible and dimmed via the same `EXPLORED_COLOR` overlay otherwise — which also happens to match genre convention (StarCraft/AoE show previously-seen buildings grayed-out, not full brightness, when out of current vision; it isn't a units-only rule). No fog-system code needs to change when Phase 10 adds buildings — only the building's own draw/render logic needs an `explored_cells.has(its_cell)` check, whenever that gets built.

---

## Save/load: recommend deferring persistence for v1

`explored_cells`/`currently_visible_cells` live only on `FogOfWar` and rebuild in a couple of ticks from live unit positions, so the simplest option is: **don't serialize fog state at all — a loaded game just starts with everything unexplored again**, same as a fresh map. Given [[known_bugs_and_debt]]'s existing save/load bug is already flagged as unresolved, not entangling a new per-team tile bitmap with that system seems like the right call for a first pass. This is a first-draft recommendation, not a hard requirement — if resetting fog on load feels bad in actual play, it's a small, contained addition later (one more dictionary in the save payload, keyed by team), not a redesign.

---

## Implementation Steps

1. ✅ Add `vision_range` to `UnitData.gd`; set `vision_range = 100.0` on both `lizardkin.tres` and `deathknight.tres` (matches today's baked radius — no behavior change for existing units).
2. ✅ In `Unit.gd`'s `_initialize_stats()`, duplicate `VisionRange`'s `CircleShape2D` and set its `.radius` from `stats.vision_range`.
3. ✅ Add the additive `units_in_vision_range` list to `Unit.gd`'s existing `_on_VisionRange_body_entered`/`_on_VisionRange_body_exited` — don't touch `possible_targets` or any combat logic.
4. ✅ Build `FogOfWar.gd`/scene fragment per above; add as a `Node2D` child of `Player.tscn` (`z_index=20`), with a child `Timer` (`UpdateTimer`, ~0.2s).
5. ✅ Wire `Player.gd`: `@onready var fog_of_war`, gate `set_should_be_visible()` the same way `score_hud`/`command_card_ui` already are.
6. ✅ Wire `BaseMap._initialize_player_cameras()`: call `fog_of_war.initialize(team)` and `minimap_panel.set_fog_of_war(fog_of_war)` after the existing camera/minimap calls.
7. ✅ Update `Minimap.gd`: add `fog_of_war_ref`/`set_fog_of_war()`, filter the `_draw()` unit loop per above. (Leftover dead commented-out duplicate check noted above — harmless, worth a quick cleanup pass.)
8. **Next up:** add the fog-texture overlay draw to `Minimap._draw()` per "Minimap terrain overlay — the last piece" above — one `draw_texture_rect(fog_of_war_ref.fog_texture, draw_rectangle, false)` call, positioned after `terrain_texture` and before `_draw_camera_view_rect()`.
8.5. **Also next up:** apply the dying-aware `_update_enemy_unit_visibility()` fix per "Known bug: enemy death animations get cut off" above — fixes death animations getting cut short by fog while keeping shrouded-and-dying units correctly hidden.
9. Playtest single-player first: confirm unexplored areas are black, previously-seen terrain stays dimmed after units move away, enemy units disappear the instant they leave vision (not fade/linger, *except* while mid-death-animation, which should now play out fully), and your own units are always fully visible regardless of fog. Confirm the minimap's terrain now shows the same three states, in sync with the main view.
10. Playtest on `SingleplayerTestMap`/`MultiplayerTestMap` in a 2-player local multiplayer session: confirm each client's fog (main view and minimap both) reflects only its own team's vision, and that toggling `unit.visible` locally never causes desync symptoms elsewhere (it shouldn't — `visible` isn't replicated).
11. Playtest on `StressTestMap` (8096×8096) with the profiler open — confirm the bounded per-unit tile-stamping approach doesn't show up as a meaningful frame-time cost at that scale, the same gate the minimap's own Definition of Done already required.
12. Confirm the minimap correctly hides enemy blips outside vision, dims/hides terrain outside explored/visible tiles, and still shows all of your own team's units and terrain.
13. *(Deferred, not v1)* Persist explored-tile state across save/load.
14. *(Deferred, not v1, Phase 10)* Building reveal-when-explored — no fog-system change needed when this arrives, only the building's own draw condition.

---

## Common Mistakes to Avoid

**Scanning every tile against every unit instead of bounding the stamp to each unit's local box.** `StressTestMap` is 253×253 tiles — a full cross-product check is real, avoidable cost at that scale.

**Reusing `possible_targets` for fog instead of the separate `units_in_vision_range` list.** `possible_targets` is filtered by individual `unit_owner` identity, not team — conflating the two would make fog's correctness depend on the pre-existing owner-vs-team bug noted above, and would risk regressing working combat-targeting code while building an unrelated feature.

**Calling `fog_of_war.initialize()` from `Player._ready()`.** `GameManager.map_width`/`map_height` aren't set that early — this is the exact same ordering bug `minimap_groundwork.md` already hit once with `Camera.set_camera_parameters()`/`Minimap.recalculate_draw_rect()`. Call it from `BaseMap._initialize_player_cameras()` instead, same as those two.

**Forgetting the minimap.** Fog that only applies to the main viewport while the minimap still shows every enemy position unconditionally defeats the feature — and this cuts both ways: unit-blip filtering alone isn't the whole fix either. Terrain leaks the same information blips would (an unexplored region's shoreline/terrain shape is still map intel), so both the blip filter and the terrain overlay need to land before the minimap is actually fog-safe.

**Mutating a shared `CircleShape2D` resource's `.radius` directly.** Duplicate it per-instance first, or every unit sharing that sub-resource silently gets the same vision radius.

---

## Definition of Done

- [x] `vision_range` added to `UnitData`, set on both existing `.tres` resources matching current baked radius (no behavior change)
- [x] `Unit.gd` sizes `VisionRange`'s (duplicated) `CircleShape2D` from `stats.vision_range`
- [x] `units_in_vision_range` tracked additively, `possible_targets`/combat logic untouched
- [x] `FogOfWar` built as a bounded per-unit tile-stamping system with a cached `Image`/`ImageTexture`, redrawn on a throttled timer — not a full-map-per-tile scan, not per-frame
- [x] Unexplored tiles fully black; explored-not-visible tiles dimmed; currently-visible tiles unobscured (main view)
- [x] Enemy units hidden (`.visible = false`) the instant they leave any of the local team's vision circles, shown instantly when re-entering
- [x] Own team's units always visible regardless of fog
- [x] Confirmed `Unit.tscn`'s replication config only syncs `.:position` — local `.visible` toggling has no multiplayer side effects
- [x] `FogOfWar.initialize()` called from `BaseMap._initialize_player_cameras()`, not `Player._ready()`
- [x] Minimap filters unit blips through the same fog state — enemy blips only shown when currently visible, own team's always shown
- [ ] Minimap terrain dims/hides using `fog_of_war_ref.fog_texture`, same three states as the main view (see "Minimap terrain overlay — the last piece")
- [ ] Dying enemy units finish their death animation if they were visible when they started dying; units that die while shrouded stay hidden (see "Known bug: enemy death animations get cut off")
- [ ] Manually verified in single-player: unexplored/explored/visible states all look correct on *both* the main view and the minimap, terrain memory persists after vision moves on
- [ ] Manually verified in 2-player local multiplayer: each client's fog (main view + minimap) reflects only its own team, no desync symptoms from local `.visible` toggling
- [ ] Manually verified on `StressTestMap`, profiler running, no meaningful added frame cost
- [ ] *(Deferred, tracked but not blocking)* fog persistence across save/load
- [ ] *(Deferred, tracked but not blocking)* building reveal-when-explored (Phase 10, no fog-system change needed)
