# Refactor: Host-Authoritative Death & Combat Resolution

**Status:** Not started
**Scope:** `src/units/Unit.gd`, `src/units/UnitStateMachine.gd`, `src/globals/GameManager.gd`, `src/player/Player.gd` (defensive guard only)
**Supersedes:** `multiplayer_score_combo_qol.md` — that doc's scoped combo-only fix is folded into this broader one. Keep the old doc for its analysis of the redundant `ScoreHUD` combo timer (still relevant, still unfixed, referenced below), but the score-sync design here replaces its RPC approach.

Written 2026-07-05, after three separate multiplayer bugs turned out to share one root cause. This is deliberately scoped to fix that one root cause well, not a full multiplayer overhaul — it keeps the game LAN peer-to-peer with no dedicated server, using the host's existing role (ENet peer 1) as the single source of truth for the one category of thing that actually needs one: **when a unit dies.**

---

## The three symptoms, and why they're one bug

**Symptom 1 — combo undercounts in multiplayer** (`diagnosis_flocking_and_combo.md`, issue 2). Killing ~24 enemies should combo as one chain; testing showed splits like 11+13.

**Symptom 2 — formation command crash on the joining client:**
```
Player.issue_units_command: Invalid access of index '13' on a base object of type: 'Array'.
Player.gd:308 @ issue_units_command()
```

**Symptom 3 — stale networked node errors, joining client only:**
```
get_cached_object: Failed to get cached node from peer 1 with cache ID 34.
get_node: Node not found: "Game/Lizardkin41/MultiplayerSynchronizer" (relative to "/root")
```

All three come from the same place: **a unit's death is detected and acted on independently by every peer, on its own local timing, with nothing that makes it happen once and tells everyone.** `Unit._process() → is_alive()` runs on every peer every frame, checking that peer's own local `health_component.value`. Every peer decides for itself, on its own schedule, "this unit just died" — and everything downstream of that moment (the combo timer restart, `Player.selected` pruning, eventually `queue_free()`) inherits whatever timing skew exists between peers. Symptom 1 is that skew hitting the score/combo timer. Symptoms 2 and 3 are that same skew hitting unit selection and the unit's own networked node lifecycle, discovered while investigating this round.

---

## Discovery made while investigating: units already have a `MultiplayerSynchronizer`, unconfigured

`Lizardkin.tscn:444-445` (and `Unit.tscn:92-93`) both have a `MultiplayerSynchronizer` child replicating `position` continuously (`replication_mode = 1`, i.e. ALWAYS — every sync tick, not just on change). This directly contradicts `notes_multiplayer.md`'s Issue 3, which said units have no synchronizer at all — that was accurate when written; something added this since. `git log -S "MultiplayerSynchronizer"` traces it to a commit titled "Reorganized the file structure" — almost certainly incidental, not a deliberate networking change.

Nothing ever calls `set_multiplayer_authority()` on it, unlike `Player.gd:39`'s explicit `$MultiplayerSynchronizer.set_multiplayer_authority(network_id)`. There's also no `MultiplayerSpawner` anywhere in the project (checked) — units are still instantiated independently per-peer by `BaseMap.gd`, not through a networked spawn path. `Unit.gd:5` even has a leftover comment from early development: `# We may need to add a multiplayer synchronizer to unit, and add a bunch of variables.` — confirming this was noticed and never finished.

**The practical effect today:** Godot's default authority for any unconfigured node is peer 1 (the host) — this is already true for both the synchronizer and the `Unit`/`UnitStateMachine` nodes themselves, since nothing overrides it anywhere. So the host has already been silently broadcasting its own local position for every unit, host-owned or client-owned, continuously, this whole time. That's a second latent bug independent of the crash — this doc turns it into an intentional design decision instead of an accident (per your call to properly wire it up rather than remove it), which also happens to close the crash.

---

## Design: host-authoritative death, host-authoritative position

**Scope decision, stated explicitly so it's a choice and not an oversight:** authority for both position and death is being set to the **host** for every unit, not to whichever player owns that unit. A per-owner authority model (a client being authoritative over its own units' movement, host only adjudicating combat) would give snappier local movement feedback, but it requires knowing "which player owns this unit" as a clean, queryable fact — that's the not-yet-done unit identity refactor (roadmap item 10, `unit_owner_id`/`valid_commanders` consolidation). Building per-owner authority on top of today's identity model would mean redoing this work again once that refactor lands. Host-for-everything is also what the engine already defaults to unconfigured, so this is the lower-scope-creep choice for now — revisit per-owner authority after item 10, if movement responsiveness turns out to matter enough to justify it.

### Step 1 — Make the default authority explicit in `Unit._ready()`

Currently a no-op given today's defaults, but self-documenting and future-proof — if a later refactor changes how any node's authority gets set, this line stops it from silently drifting away from "host owns unit death and position."

```gdscript
# Unit.gd, top of _ready()
func _ready() -> void:
	$MultiplayerSynchronizer.set_multiplayer_authority(1)
	...
```

**Verify:** No behavior change expected — `is_multiplayer_authority()` on any unit-scoped node should already report `true` on host / `false` on clients before and after this line, since it matches the existing default.

---

### Step 2 — Change `set_dying_state` from `any_peer` to `authority`, and make it the single point where death "happens"

Today (`UnitStateMachine.gd:180-182`):
```gdscript
@rpc("any_peer", "call_local", "reliable")
func set_dying_state():
	_set_state(State.DYING)
```

Change to:
```gdscript
@rpc("authority", "call_local", "reliable")
func set_dying_state():
	_set_state(State.DYING)
	parent.deselect()
	parent.unit_died.emit(parent)
	parent.collision_shape.disabled = true
```

`deselect()`, `unit_died.emit()`, and `collision_shape.disabled = true` move here from `Unit.is_alive()` (see Step 3) — this is the important part, not just the RPC annotation change. Right now those three things happen inside `is_alive()`, which every peer runs independently on its own timing. Moving them into `set_dying_state()` means they now happen exactly once, network-triggered, delivered to every peer at essentially the same moment (bounded by ordinary RPC latency, not by each peer's own independent simulation timing). This is what actually closes symptom 2 and 3 — `Player._on_unit_died()` (the fix from two sessions ago) now prunes `selected`/`weakref_selected` on every peer within milliseconds of each other instead of whenever each peer's own polling happens to notice.

**Verify:** A client attempting to call `set_dying_state.rpc()` directly (it shouldn't ever do this after Step 3, but worth confirming) should be silently rejected — only calls from peer 1 succeed.

---

### Step 3 — Gate the death *decision* in `Unit.is_alive()` to the host only

Today (`Unit.gd:243-261`):
```gdscript
func is_alive() -> bool:
	if health_component.value <= 0:
		if not is_dying():
			state_machine.set_dying_state.rpc()
			print("I'm dying! Blargh!")
			deselect()
			unit_died.emit(self)
			if last_attacker_team != null and bounty_claimed != true:
				GameManager.receive_score_bounty(last_attacker_team, score_bounty)
				bounty_claimed = true
			collision_shape.disabled = true
		return false
	else:
		return true
```

Change to:
```gdscript
func is_alive() -> bool:
	if health_component.value <= 0:
		if not is_dying() and is_multiplayer_authority():
			state_machine.set_dying_state.rpc()
			if last_attacker_team != null and bounty_claimed != true:
				GameManager.sync_score_bounty.rpc(last_attacker_team, score_bounty)
				bounty_claimed = true
		return false
	else:
		return true
```

Every peer still runs `is_alive()` every frame and still correctly reports alive/dead (reading `health_component.value`, which is already kept eventually-consistent via the existing damage RPC) — that part is unchanged and doesn't need to change, since it's just a read. What changes is that only the host ever *acts* on a death it detects. Non-host peers now just wait for the `set_dying_state` RPC to arrive and do the acting for them, uniformly, via Step 2.

Drop the leftover `print("I'm dying! Blargh!")` debug line while touching this.

**Verify:** Kill a unit in a 2-client session. Confirm both clients see the unit start its death animation and disappear at essentially the same time (within normal network latency), not staggered by a visibly different amount.

---

### Step 4 — Make score/combo ride the same authoritative broadcast

This replaces `multiplayer_score_combo_qol.md`'s standalone proposal with the same mechanism now — `GameManager` has no `MultiplayerSynchronizer`, so like any unconfigured node it already defaults to host authority, meaning `@rpc("authority", ...)` here requires no additional wiring:

```gdscript
# GameManager.gd — new method, replaces receive_score_bounty()
@rpc("authority", "call_local", "reliable")
func sync_score_bounty(team_id, score_bounty):
	Teams[team_id].score_manager.add_bounty(score_bounty)
	var players = Teams[team_id].players
	for player in players:
		player.score_hud.add_bounty_to_actual_score(score_bounty)
		player.score_hud.increment_combo()
```

Delete `receive_score_bounty()` once nothing calls it. Since this now only ever gets called once (by the host, from Step 3's gated branch) and delivered identically to all peers, every peer's `ScoreManager.combo_timer` restarts off the same event stream instead of each peer's own independent detection — this is what closes symptom 1.

**Bonus fix already documented, still worth doing in the same pass:** `multiplayer_score_combo_qol.md` also found a second, redundant combo-expiry timer on `ScoreHUD.gd:87-91` (`_on_ComboHUDTimer_timeout() -> reset_combo()`) that can independently clear the combo display out of step with the authoritative one. That fix is unchanged by this doc — still worth doing, still described in detail there.

**Verify:** Mass-kill a wave of units on both host-as-attacker and client-as-attacker; combo count should now match on both screens and match the actual kill count.

---

### Step 5 — Defensive bounds-check in `issue_units_command` (cheap, do regardless)

Steps 2-4 shrink the window where `Player.selected` can differ in size between peers down to ordinary network latency (milliseconds) instead of unbounded simulation-timing skew — but a bounds check costs nothing and removes even that last-mile race:

`Player.gd:296-312`, inside the `for unit in selected:` loop, guard the index access:

```gdscript
var unit_index = 0
for unit in selected:
	if unit_index >= position_modifier.size():
		break
	...
```

**Verify:** No behavior change in the common case — this only ever trips in the rare window a command RPC and a death broadcast are in flight in the same frame, and now it fails safe (skips the extra unit) instead of crashing.

---

## Addendum (2026-07-05): the "formation clumping still looks a little off" report is likely this same bug, plus a related gap found while confirming it

**The connection:** separately from the crash, the author noted that multi-unit formations still looked lopsided after the formation-line fix landed — but *only in multiplayer*, not singleplayer. That asymmetry is a meaningful clue. `Utility.flock_movement()`'s ring-fill algorithm (see `diagnosis_flocking_and_combo.md`'s addendum) is a pure client-side computation with no networking involved — it should produce the identical partial-ring lopsidedness in singleplayer and multiplayer alike. Something *additional* is happening specifically in multiplayer, and it's the same root cause as Symptom 2 above, just showing up in a non-crashing form.

`position_modifier` is sized to whichever peer's `selected.size()` computed it, then applied by every other peer walking *its own* local `selected` array. When the two sizes merely differ (rather than differing enough to run past the array's bounds and crash), the peer with the smaller `selected` just runs out of units before the ring pattern's offsets are exhausted — some slots in the intended shape go unfilled. That reads as "gaps" or extra unevenness layered on top of the ring-fill algorithm's own inherent asymmetry, and it only appears in multiplayer because it depends on `selected.size()` diverging between peers, which requires more than one peer's independent death-detection timing to exist in the first place. Steps 1-5 above, once implemented, should noticeably improve this too — worth specifically re-testing formation clumping in multiplayer afterward, not just the crash and the combo count.

**A related, previously-unconfirmed gap found while explaining the above, now with a fix:** `_execute_box_selection()` (`Player.gd:154-179`) doesn't transmit *which units* were selected over the network — it transmits only the selection rectangle's two corner coordinates, and **every peer independently re-runs `space.intersect_shape(query, 255)` against its own local physics world** to figure out who's inside it. Godot does not guarantee that a physics query returns results in the same order across two separately-simulated physics worlds. Since `position_modifier[unit_index]` assigns formation offsets purely by array position, if two peers' `selected` arrays end up holding the same units in a different *order*, the same unit could land in a different slot of the ring on different screens for the identical command — a real design gap (unit selection is independently re-derived per peer, not actually synced), though unconfirmed whether it's ever visibly triggered in practice.

### Step 6 — Make box selection deterministic by transmitting the resolved unit list, not the rectangle

Instead of every peer re-deriving "who's in the box" from its own physics query, only the authority (input-owning peer — already the only peer that ever reaches this code path, since it's only called from the authority-gated `_unhandled_input()`) runs the query, and sends the *resolved list* over the network. Every peer then just applies that exact list, in that exact order — no reliance on physics query determinism anywhere.

```gdscript
func _finalize_box_selection(event):
	is_selecting = false
	var selection_end = (((event.position - camera.midpoint) / camera.zoom) + camera.position)
	select_draw.update_selecting_status(selection_start, selection_end, is_selecting)

	# Resolve locally on the authority only - the rectangle itself never needs to
	# be re-queried by other peers, since physics query order isn't guaranteed to
	# match across independently-simulated physics worlds.
	var unit_paths: Array[NodePath] = _query_units_in_rectangle(selection_end, selection_start)
	_execute_box_selection.rpc(unit_paths)

func _query_units_in_rectangle(rectangle_end, rectangle_start) -> Array[NodePath]:
	selection_rectangle.extents = abs(rectangle_end - rectangle_start) / 2
	var space = get_world_2d().direct_space_state
	var query = PhysicsShapeQueryParameters2D.new()
	query.set_shape(selection_rectangle)
	query.transform = Transform2D(0, (rectangle_end + rectangle_start) / 2)
	query.collide_with_bodies = false
	query.collide_with_areas = true
	var selected_areas := space.intersect_shape(query, 255)
	var paths: Array[NodePath] = []
	for area in selected_areas:
		if area.collider.name == "MouseDetection":
			if area.collider.get_parent().valid_commanders.has(player_id):
				paths.append(area.collider.get_parent().get_path())
	return paths

@rpc("any_peer", "call_local", "reliable")
func _execute_box_selection(unit_paths: Array[NodePath]):
	for path in unit_paths:
		var unit = get_node_or_null(path)
		if unit != null:
			selected.append(unit)
			weakref_selected.append(weakref(unit))
			if not unit.unit_died.is_connected(_on_unit_died):
				unit.unit_died.connect(_on_unit_died)
	for unit in selected:
		if unit != null:
			unit.select()
			unit.active_commander = self
```

`get_node_or_null(path)` on an absolute `NodePath` (which `get_path()` returns) works correctly regardless of which node it's called from — Godot resolves absolute paths from the scene root. Using `_or_null` matters here specifically: if a unit dies in the brief window between the authority resolving the selection and this RPC arriving at another peer, that peer's `get_node_or_null()` returns `null` for it and the loop just skips it (via the existing `if unit != null:` guard), instead of erroring.

**This relies on unit node paths matching exactly across peers** (same name, same position in the scene tree) — worth being explicit that this isn't a new assumption being introduced. The existing per-unit `MultiplayerSynchronizer` position replication (see the Discovery section above) already silently depends on matching paths to correlate which local node corresponds to which remote node's data, and the Symptom 3 error message itself (`"Game/Lizardkin41/MultiplayerSynchronizer"`) shows unit paths are already expected to line up by name across peers today. This fix makes explicit use of an assumption the codebase already relies on elsewhere, rather than introducing a new one. If unit spawn order or naming ever becomes inconsistent between peers, that would need its own fix regardless of this change — flagging it here rather than treating it as a new risk this step creates. Once the unit identity refactor (roadmap item 10) lands, this could be upgraded to transmit a proper stable unit ID instead of a `NodePath`, but that's not required for this fix to be correct now.

**Verify:** In a 2-client session, box-select a mixed group of units and issue a move command immediately. Confirm both clients' screens show the same units in the same formation slots, not just the same *count* of units in a valid-looking shape.

---

## Debugging notes from the first implementation pass (2026-07-05)

**`unit_died.emit(self)` inside `UnitStateMachine.gd` emits the wrong object — a one-word bug with an outsized, confusing symptom.** The `unit_died` signal was moved from `Unit.gd` to `UnitStateMachine.gd` during implementation (a reasonable call — `set_dying_state()` is a natural place to emit it from). But inside `UnitStateMachine.gd`, `self` refers to the `UnitStateMachine` node, not the `Unit`:

```gdscript
# Wrong - self is the UnitStateMachine, not the Unit
unit_died.emit(self)
```

`Player._on_unit_died(unit_instance)` does `selected.erase(unit_instance)`, but `selected` holds `Unit` references, never `UnitStateMachine` references — so the erase silently never matches anything. This reintroduces the exact "dead units never removed from `selected`" bug from two rounds of fixes ago, just via a different code path, with no error message pointing at the cause.

**Why this is worth calling out specifically:** the symptom it produces looks nothing like "selection isn't being cleaned up." Because `selected` just keeps accumulating stale dead-unit references indefinitely across battles, `position_modifier` (sized to `selected.size()`) balloons, and *live* units end up landing in whatever array slot they happen to occupy relative to a growing pile of invisible corpses — not based on how many units are actually selected right now. This is what produced formations like "two lines of 5" or a lone survivor consistently landing in a fixed off-center slot regardless of being selected alone: he wasn't slot 0 of a fresh 1-unit selection, he was slot N of a `selected` array still full of everyone who'd ever died that session. If a fix to death/selection handling ever produces a formation symptom that doesn't match the ring-fill math or the `selected.size()`-divergence explanation elsewhere in this doc, check whether a signal argument is quietly passing the wrong node first — it fails silently, with no crash or error to point at it.

**Fix:** `unit_died.emit(self)` → `unit_died.emit(parent)` (`parent` is already `@onready var parent = get_parent()` at `UnitStateMachine.gd:9`, the actual `Unit`).

---

### Step 7 — Suppress a dying unit's position replication (closes the residual stale-packet crash, not just shrinks it)

**This is a small, self-contained fix, not a bigger refactor** — worth being explicit about that, since it could easily be mistaken for needing a full spawner/despawn system. `queue_free()` still happens per-peer, driven by each peer's own local `AnimationPlayer.animation_finished` after playing the death animation. Steps 2/3 already shrink the window where a stale position-sync packet can arrive at an already-freed node — from "however desynced independent death detection happened to be" down to "ordinary network jitter within one ~0.6s death animation" — but they don't reduce it to exactly zero, which is consistent with seeing the `get_cached_object`/`get_node: Node not found` errors a few times per battle rather than the dozens you'd see before Steps 2/3.

To close it outright rather than just shrink it: stop the dying unit's `MultiplayerSynchronizer` from sending anything further, the instant death is declared. Godot's `MultiplayerSynchronizer.public_visibility` property does exactly this — set to `false`, that synchronizer stops replicating to any peer. Expose it on `Unit.gd` the same way `collision_shape` already is, then toggle it from `set_dying_state()` alongside the other cleanup that already lives there:

```gdscript
# Unit.gd, alongside the existing @onready declarations
@onready var multiplayer_synchronizer = $MultiplayerSynchronizer
```

```gdscript
# UnitStateMachine.gd
@rpc("authority", "call_local", "reliable")
func set_dying_state():
	_set_state(State.DYING)
	parent.deselect()
	unit_died.emit(parent)
	parent.collision_shape.disabled = true
	parent.multiplayer_synchronizer.public_visibility = false
```

No spawner, no per-peer visibility bookkeeping, no architectural change — one property exposed, one line added to a function that already does this unit's death cleanup. Calling this on every peer (via `call_local` + broadcast, same as the rest of `set_dying_state()`) is harmless on non-authoritative peers — `public_visibility` only has an effect on whichever peer actually holds authority and would otherwise be sending, so setting it everywhere doesn't require an extra authority check here.

**Verify:** Repeat the 2-client mass-death test that originally produced the `get_cached_object`/`get_node: Node not found` errors. They should no longer appear at all, not just less often.

**Bandwidth, not correctness, separate from the above:** while touching `SceneReplicationConfig` for either scene, `replication_mode = 1` (ALWAYS) sends every unit's position every sync tick regardless of whether it moved. Switching to `ON_CHANGE` (mode 2) is a free improvement once you're in the `.tscn` file for something else — not urgent on its own, and doesn't substitute for Step 7 above (a unit could still be mid-move, generating on-change packets, right up to the death frame).

---

## Still explicitly out of scope

`HealthComponent.receive_damage` remains `any_peer` (tracked as item 11 in `general_feedback.md` / issue 1 in `notes_multiplayer.md`) — damage application itself is still not authoritative, only the *death decision* built on top of it now is. Closing item 11 fully is a separate, larger piece of work; this doc doesn't require it, since gating the death-declaration on the host is sufficient to fix all three reported symptoms regardless of whether damage itself is later hardened.

---

## Definition of Done

- [ ] `Unit._ready()` explicitly sets `$MultiplayerSynchronizer.set_multiplayer_authority(1)`
- [ ] `UnitStateMachine.set_dying_state()` is `@rpc("authority", "call_local", "reliable")`, and performs `_set_state(State.DYING)`, `parent.deselect()`, `unit_died.emit(parent)` (**not `emit(self)`** — see Debugging notes above), `parent.collision_shape.disabled = true`, and `parent.multiplayer_synchronizer.public_visibility = false`
- [ ] `Unit.gd` exposes `@onready var multiplayer_synchronizer = $MultiplayerSynchronizer`
- [ ] `Unit.is_alive()` only calls `set_dying_state.rpc()` and `GameManager.sync_score_bounty.rpc()` when `is_multiplayer_authority()` is true; no longer directly calls `deselect()`, `unit_died.emit()`, or sets `collision_shape.disabled` itself
- [ ] Leftover `print("I'm dying! Blargh!")` removed from `Unit.gd`
- [ ] `GameManager.sync_score_bounty()` exists as `@rpc("authority", "call_local", "reliable")`; `receive_score_bounty()` removed once unused
- [ ] `Player.issue_units_command()` has a bounds guard on `position_modifier[unit_index]`
- [ ] `_finalize_box_selection()`/`_query_units_in_rectangle()`/`_execute_box_selection()` resolve the selection once on the authority and transmit the resolved `Array[NodePath]`, rather than every peer independently re-running the physics query
- [ ] 2-client LAN test: killing a wave of units shows the death animation starting at effectively the same time on both screens, no `get_cached_object`/`get_node: Node not found` console errors on either peer (should be fully gone with Step 7, not just less frequent)
- [ ] 2-client LAN test: combo count matches on both screens and matches actual kill count, including for near-simultaneous kills
- [ ] 2-client LAN test: issuing move commands to a selection that has recently taken casualties produces no `issue_units_command` index errors on either peer
- [ ] 2-client LAN test: box-selecting a mixed group and immediately issuing a move command produces the same formation (same units in the same slots) on both screens
- [ ] `ScoreHUD.gd`'s redundant `_on_ComboHUDTimer_timeout()` reset addressed per `multiplayer_score_combo_qol.md` (optional but recommended in the same pass)
