# Step 4: Playtest round 2: end screen, Restart, flickering units (2026-12-25)

**Branch:** `expedition_bridge_bounty` @ `166eb51` (spawns finished).
**Covers:** dev's playtest notes 2-6, plus one bug found while reading the code for note 4.

| # | Note | Verdict |
|---|---|---|
| 2 | Headline and Reason labels say the same thing | Drop the Reason text. Reuse its label for note 4. |
| 3 | The game keeps running behind the end screen; disable the pause menu | Pause the tree at match end. The end screen runs while paused. Unpause on Back. |
| 4 | Show units killed on the end screen | Count kills per team in `ScoreManager`, where kill credit already reaches every peer. |
| — | Found while doing 4: the last kill's bounty arrives after the match ends | Send the bounty before the death. Two lines swap. |
| 5 | Restart brings back spawned units | Restart can't copy units from the old map. Either these are your 0:00 waves, or both maps overlap for one frame. Switch Restart to `change_scene_to_file`, and no flag is needed. |
| 6 | Enemy units flicker in and out when there are lots of them | Caused by the 4250 debug vision hitting the vision query's 256-result cap. Not rendering. Set Scout vision back and re-test. |

## Suggested order

1. Note 6 first (set vision back to 425). It's one number, and it changes what you're testing everything else against.
2. Notes 2, 3 and 4, plus the bounty-order fix. They all touch the end screen, so do them together.
3. Note 5.

---

## Note 2 and Note 4: the end screen

### Your calls

- **2:** drop the Reason label. The headline already says it ("Time's up" appears twice on a solo time-up, for example).
- **4:** when the match ends, show how many units you killed. Nothing during the match: the kill count stays hidden while you play, as decided on 12/19.

### What you lose by dropping the reason (for the record)

Two reasons said something the headline doesn't:

- **"Bounty complete"** (kill target reached). The headline just says "Victory".
- **"A team lost every unit. Highest score wins"** (Head-to-Head, Score win condition). The headline says "Victory" or "Defeat" for a player who might still have units or might not.

Both are fine to drop for an early alpha. If Head-to-Head players get confused about why they won with no units left, that second line is the one to bring back.

### 4a. What counts as a kill, and where to count it

**Count it in `ScoreManager.add_bounty()`.** Every kill already goes through it, on every peer:

1. The host's `Unit.is_alive()` sends `GameManager.sync_score_bounty.rpc(last_attacker_team, ...)`.
2. That runs on every peer and calls `Teams[team].score_manager.add_bounty(...)`.

So one kill means one `add_bounty` call, on every peer, credited to the right team.

**Why not `MatchController`:** it only counts *neutral* kills, and it can't tell who made the kill. `last_attacker_team` is only set on the host (`deal_damage()` returns early on clients). A client's `MatchController` would know a neutral died, but not which team gets the kill. The bounty RPC already carries that.

**What the count includes:**

- Neutrals and, in Head-to-Head with PvP on, the other player's units.
- **Not** your own units killed by attack-move friendly fire. `deal_damage()` doesn't set `last_attacker_team` for same-team hits, so no bounty means no kill.
- **Co-Op and Archon:** one count per *team*, shared, the same as the score. A per-player count would mean sending the attacker's `player_id` through `set_last_attacker_team` and the bounty RPC. Doable later if you want "who carried", but it's not needed for the MVP.

### 4b. `src/score_manager/ScoreManager.gd`

Add the variable with the others:

```gdscript
var score = 0
var combo = 0
var kills = 0
var team = 0
```

`add_bounty()`:

```gdscript
# Whenever a unit dies, we add the bounty. One call per kill, on every peer
# (GameManager.sync_score_bounty), so this is also the kill count.
func add_bounty(bounty):
	score += bounty
	combo += 1
	kills += 1
	_restart_combo_timer()
```

`load_data()`. Saves only happen on the test maps (not Bounty), but keep the save complete anyway:

```gdscript
func load_data(save_data: Dictionary):
	"""
	"score_data: {
	"combo_time_left": 0.0,
	"score": 0,
	"combo": 0,
	"kills": 0,
	"team": 0,
	}
	"""
	score = save_data.score
	combo = save_data.combo
	# Saves from before 2026-12-25 have no kill count.
	kills = save_data.get("kills", 0)
	team = save_data.team
	_set_timer_from_load(save_data.combo_time_left)
```

### 4c. `src/globals/SaveLoadManager.gd`: two places

The template near the top:

```gdscript
var team_data: Dictionary = {
	"team_id": 0,
	"score_data": {
		"combo_time_left": 0.0,
		"score": 0,
		"combo": 0,
		"kills": 0,
		"team": 0,
	},
	"explored_cells": {},
}
```

Where the score manager is copied into the save (after the `combo` line):

```gdscript
		team_data_copy.score_data.score = score_manager_object.score
		team_data_copy.score_data.combo = score_manager_object.combo
		team_data_copy.score_data.kills = score_manager_object.kills
		team_data_copy.score_data.team = score_manager_object.team
```

`GameManager` line ~111 passes `score_data` through as a whole dictionary, so it needs no change.

### 4d. `ui/EndScreen.tscn`

- Rename the node `ReasonLabel` to **`KillsLabel`** (right-click → Rename). It's already in the right spot, between the headline and the score.
- Change its placeholder `text` to `Units killed 0`, so the editor preview makes sense.

### 4e. `ui/EndScreen.gd`

Delete the whole `REASON_TEXT` constant at the top (lines 3-10).

Replace the `reason_label` line with:

```gdscript
@onready var kills_label: Label = $CenterContainer/VBoxContainer/KillsLabel
```

`show_result()`: new last parameter, and the kills line where the reason line was:

```gdscript
func show_result(reason: int, winning_team: int, my_team: int, is_pvp: bool, my_score: int, my_kills: int) -> void:
	headline_label.text = headline(reason, winning_team, my_team, is_pvp)
	kills_label.text = "Units killed %d" % my_kills
	score_label.text = "Score %08d" % my_score   # 8 digits, like the score HUD
	var map_info := _map_info()
	var grade := ""
	if map_info != null and map_info.score_attack:
		var kill_target_reached := reason == MatchController.EndReason.KILL_TARGET_REACHED and not is_pvp
		grade = Grades.grade_for(my_score, map_info.grade_thresholds, kill_target_reached)
	grade_label.text = "Rank %s" % grade
	grade_label.visible = grade != ""
	visible = true
	if grade != "" and not is_pvp:
		_offer_high_score(map_info, my_score, grade)
```

`reason` is still used by the headline and the SSS check, so it stays a parameter. `test_end_screen.gd` only tests `headline()`, so no test changes there.

(`Player._on_match_ended()` passes the kills. It's in Note 3, because that function changes for both.)

**Optional, for the leaderboard:** the leaderboard entry (`_pending_entry` in `_offer_high_score`) could store `"kills": my_kills` too, and `LeaderboardScreen` could show a column. Not needed now. Old entries without it would just show blank.

### 4f. Test: add to `tests/unit/test_combo.gd`

```gdscript
func test_every_bounty_is_a_kill():
	var score_manager = add_child_autofree(load("res://src/score_manager/ScoreManager.tscn").instantiate())
	score_manager.set_team(0)
	GameManager.Teams = {0: {"players": [], "score_manager": score_manager}}

	for i in 3:
		score_manager.add_bounty(100)
	assert_eq(score_manager.kills, 3)

	# A combo payout adds score, not kills.
	score_manager._on_ComboTimer_timeout()
	assert_eq(score_manager.kills, 3)
```

---

## Found while doing 4: the last kill's bounty arrives after the match ends

`Unit.is_alive()` on the host does this today:

1. `state_machine.set_dying_state.rpc()`. With `call_local`, this runs **right away** on the host: it emits `unit_died`, `MatchController._on_unit_died` sees the 500th kill, works out `_final_scores()` and sends `end_match`, and the end screen shows.
2. **Then** `GameManager.sync_score_bounty.rpc(...)`. The kill's bounty (and now its kill count) lands after the match is already over.

So on a kill-target ending, the end screen's score is missing the final unit's bounty, and with note 4 the kill count would show 499. Clients get the RPCs in the same order, so they're off the same way. It's small, but it's exactly the run you'd want right: the SSS one.

**Fix: send the bounty first.** `src/units/Unit.gd`, the whole `is_alive()`:

```gdscript
func is_alive() -> bool:
	# Checks if the unit is alive, and if not, kills them.
	if health_component.value <= 0:
		if not is_dying() and is_multiplayer_authority():
			# Bounty before the death: the death can end the match (the kill target), and
			# the end screen's score and kill count must already include this kill.
			# Reliable RPCs arrive in the order they're sent, so clients get the same order.
			if last_attacker_team != null and bounty_claimed != true:
				GameManager.sync_score_bounty.rpc(last_attacker_team, score_bounty)
				bounty_claimed = true
			state_machine.set_dying_state.rpc()
		return false
	else:
		return true
```

Nothing else depends on the old order. The bounty adds score and a combo step; the death then deselects the unit and stops its collision.

**Check by hand:** set `neutral_kill_target` to something small, like 5, in the Bounty `.tres`. The end screen's kill count should say 5, not 4.

---

## Note 3: pause at match end, and no pause menu

### Your call

When the end screen appears, the game pauses, and the pause menu can't be opened.

### How it fits together

- **`Player._on_match_ended()` pauses the tree.** Only the local Player is connected to `match_ended` (`connect_match_controller` returns early for remote Players), so each peer pauses exactly once.
- **The end screen has to keep running while paused.** A `Control` that inherits the pause doesn't get clicks or typing when the tree is paused. That would break the Back button and the initials box. Set its process mode to **Always**, the same as `PauseMenu`.
- **Unpause on Back.** A paused tree stays paused across `change_scene_to_file`, so the Leaderboard or title screen would be frozen.
- **The pause menu:** Esc already can't reach it. `PlayerInput` inherits the pause, and `_on_match_ended` also turns off its input. But `handle_pause_call()` *toggles*: if anything ever called it while paused, it would **unpause** the game behind the end screen. That's the "weird interaction". A `disabled` flag makes the rule explicit, and keeps it true even if input handling moves later.
- **Multiplayer:** each peer pauses its own tree. That's fine: the match is over, so nothing needs syncing. `NetworkManager` is `PROCESS_MODE_ALWAYS`, so leaving and "host left" still work, and `_on_server_disconnected` already unpauses before changing scene. RPCs still run on paused nodes, so a late one won't get stuck.
- **The camera stops too,** since it inherits the pause. You said paused, so that's expected. (Before, you could pan around behind the end screen.)

### 3a. `ui/EndScreen.tscn`

Select the root `EndScreen` node → Inspector → **Process → Mode → Always**. In the `.tscn` that's `process_mode = 3`, the same value `PauseMenu.tscn` has.

### 3b. `src/player/Player.gd`: `_on_match_ended()`, the whole function

```gdscript
func _on_match_ended(reason: int, winning_team: int, final_scores: Dictionary) -> void:
	# Freeze the match: units, timers and the camera stop. The end screen keeps running
	# (process mode Always). In multiplayer each peer pauses its own tree; the match is
	# over, so nothing needs syncing, and NetworkManager (Always) still handles leaving.
	get_tree().paused = true
	player_input.set_process(false)
	player_input.set_process_unhandled_input(false)
	pause_menu.visible = false
	pause_menu.disabled = true
	var my_kills: int = GameManager.Teams[team].score_manager.kills
	end_screen.show_result(reason, winning_team, team,
		GameManager.Teams.size() >= 2, final_scores.get(team, 0), my_kills)
```

### 3c. `ui/PauseMenu.gd`

Add with the other variables at the top:

```gdscript
var camera_position
var zoom_level
# True once the match has ended (Player._on_match_ended). The end screen owns the screen
# then, and toggling pause would unpause the game behind it.
var disabled := false
```

And the guard at the top of `handle_pause_call()`:

```gdscript
func handle_pause_call():
	if disabled:
		return
	# Halt camera movement regardless if we're in single player or multiplayer.
	get_parent().get_parent().camera.is_paused = true
	...the rest unchanged...
```

### 3d. `ui/EndScreen.gd`: `_on_back_button_pressed()`, first line

```gdscript
func _on_back_button_pressed() -> void:
	# _on_match_ended paused the tree; a paused tree stays paused across a scene change.
	get_tree().paused = false
	var was_multiplayer := GameManager.get_game_type() == GameManager.MULTI_PLAYER
	...the rest unchanged...
```

### 3e. Check by hand

- [ ] Solo, time runs out: units freeze mid-swing, the timer stops, combo timers stop (score doesn't change behind the end screen).
- [ ] Esc on the end screen does nothing.
- [ ] You can type initials, submit, and press Leaderboard. The leaderboard row blinks (so it isn't paused).
- [ ] No high score: Back goes to the title screen, and the title screen works.
- [ ] Two instances: both freeze at the end. The client presses Back first, then the host: both land on the multiplayer menu. Then again with the host leaving first: the client gets "The host closed the game" and the menu works.

---

## Note 5: Restart brings back spawned units

### What Restart actually does

`PauseMenu._on_restart_pressed()`:

```gdscript
var map_scene = load(GameManager.current_map_scene_path).instantiate()
get_tree().root.add_child(map_scene)
...
present_scene.queue_free()
```

`load()` reads the `.tscn` **from disk** (Godot caches it, but the cache is the file's contents). `instantiate()` builds a fresh copy from that. **Nodes added at runtime are never written back into a `PackedScene`.** Nothing in the project calls `PackedScene.pack()`, and running the game never changes the `.tscn`. I also checked `ExpeditionBridgeBounty.tscn`: no unit nodes saved in it. So "the map takes inventory of what's on it now" can't happen. Restart always builds the map as it is in the file.

So, two real possibilities, in order of likelihood:

**A. Your own 0:00 waves (most likely).** Your wave list fires a lot on the first frame of every match: `S4`-`S9`, `S12`-`S17`, the `S10`/`S11`/`S18`/`S19` prisoners and guards, and the tutorial rescue. That's about 20 waves at `first = 0`. A restarted map spawns all of those immediately, exactly as a first start from the menu does. If you looked closely after a restart but not after the first start, that looks like spawns "coming back". **Check:** start Bounty fresh from the menu, pause at once, and look at S4-S9. If the same groups are there, nothing is wrong.

**B. A real overlap: for one frame, both maps exist.** The new map is added *before* the old one is freed (at the end of the frame). The new map's `_ready()` code that searches the whole tree by group sees the old map's nodes:

- `BountyDirector._collect_spawn_locations()` finds **both** maps' `SpawnLocation`s. Look for `Two spawn locations use id ...` warnings in the Output right after a Restart. If you see them, this is happening.
- `MatchController._ready()` hooks up the old map's units, and `FogOfWar`'s first update counts them.

None of those *create* units, so B alone shouldn't duplicate anything. But it's a real bug class, and the fix is easy, so close it either way.

### 5a. The fix: `ui/PauseMenu.gd`, `_on_restart_pressed()`, the whole function

```gdscript
func _on_restart_pressed() -> void:
	if GameManager.get_game_type() == GameManager.SINGLE_PLAYER:
		_resume()
		_hide_menu()
		GameManager.is_loaded_game = false
		# change_scene_to_file frees the old map before the new one enters the tree, so
		# the two never exist at the same time. Adding the new map first (the old way)
		# let its group lookups (spawn locations, units) see the old map for a frame.
		get_tree().change_scene_to_file(GameManager.current_map_scene_path)
```

Godot 4's `change_scene_to_file` removes the current scene at the end of the frame, then adds the new one, "so both scenes aren't running at the same time". It's what the rest of your menus already use. `current_scene` is the map here (`MapSetup` and the old Restart both set it), so the right scene gets replaced. The ScoreManagers under `root` are freed by the new map's `_instantiate_players()` → `GameManager.reset_teams()`, the same as now.

### 5b. If spawned units still show up twice after 5a

Then something is keeping the old map alive. Restart, pause straight away, and in the editor open **Debugger → Remote** scene tree. Under `root` there should be exactly one `Game`. If there are two, tell me which nodes are under the second one. If there's one, look under it for `Spawn_` names whose numbers are higher than a fresh start produces at 0:00. Send me the Output from the Restart either way.

### Your design question: a "spawned unit" flag, or "only spawners make units"?

**Neither is needed.** Restart reads the file, so hand-placed units (the test maps) and spawned units never mix. Keep placing units by hand wherever it's useful.

If you ever do need to tell them apart (a future "reset this map in place" feature, say), Godot already has the flag. **A node saved in the scene file has `owner` set to the scene's root. A node added with `add_child()` at runtime has `owner == null`.** So "was this unit in the file?" is `unit.owner == map`. No custom variable, no bloat. Your instinct that a flag isn't as bad as it feels is right, and here the engine already keeps one for you.

---

## Note 6: units flicker with lots of them on screen

### The cause: debug vision plus a result cap, not rendering

`VisionComponent._scan()`:

```gdscript
const MAX_RESULTS := 256   # "Large enough for a Scout (425 vision) looking into a 400-unit blob."
...
var results := ...intersect_shape(_query, MAX_RESULTS)
```

A physics shape query returns **at most `MAX_RESULTS` bodies**, and *which* 256 it returns isn't fixed. With your Scout at **4250 vision** (the whole map) and 300+ units out there, each scan sees an arbitrary 256 of them, and every scan can return a different 256.

`FogOfWar._update_enemy_unit_visibility()` then sets `unit.visible = false` for any enemy not in a friendly unit's `units_in_vision_range` that update. So enemies drop in and out of the "seen" set from scan to scan, and they **blink**. It's the game's own fog logic hiding them, not the renderer struggling. The game "still runs fine speed-wise" because it is running fine.

At the normal 425 vision, 256 bodies inside one circle is very unlikely, which is what that comment was sizing for. Even in a big late fight, the per-scout circle doesn't hold that many.

**The same cap limits targeting.** `possible_targets` comes from the same results. At 4250 vision, units can also lose and regain targets oddly. That's another reason not to judge combat with the debug vision on.

### What to do

1. **Set the Scout's vision back to 425 and play the same passive run.** I expect the flicker to be gone.
2. **For seeing the whole map while testing, use a reveal switch instead of huge vision.** Huge vision also makes every scan a whole-map physics query, five times a second per Scout. In `src/player/FogOfWar.gd`:

```gdscript
## Debug only: show every unit and no fog, without touching unit vision. Ignored in release.
@export var reveal_all := false
```

In `_update_enemy_unit_visibility()`, change the `should_show` line:

```gdscript
		var should_show := currently_seen.has(unit) or (reveal_all and OS.is_debug_build())
```

and at the top of `_update_fog_texture()`, so the map itself is clear:

```gdscript
func _update_fog_texture(previously_visible_cells: Dictionary) -> void:
	if reveal_all and OS.is_debug_build():
		fog_image.fill(VISIBLE_COLOR)
		fog_texture.update(fog_image)
		queue_redraw()
		return
	...the rest unchanged...
```

`FogOfWar` is inside `Player.tscn`, so tick `reveal_all` on the `FogOfWar` node in `Player.tscn` while testing, and untick it when you're done. The `update` + `queue_redraw` pair is the same one the function already uses when cells change.

3. **Only if it still flickers at 425 vision:** then it's worth profiling (Debugger → Profiler and Monitors: frame time, and Rendering → draw calls / objects drawn). I'd want those numbers before changing anything.

### Your question: hide sprites and animations for units in the fog?

**Hiding is already done, and it already saves the drawing cost.** The fog sets `unit.visible = false` for enemies nobody on your team sees. Godot skips drawing invisible `CanvasItem`s and their children entirely, so units in the fog cost nothing to render.

**Stopping their animations isn't safe.** Damage is dealt by a **method track in the `AnimationPlayer`** (the note on `Unit.deal_damage()`). A unit in the fog with its animation stopped would stop dealing damage. Neutrals fighting your forgotten reinforcements off-screen would deal no damage, and in multiplayer the host's fog (which is one player's view) would change the fight for everyone. So animations have to keep running, seen or not.

If profiling ever shows animation itself is expensive with hundreds of units, the options are about *cost*, not *visibility*: fewer animation keys, a cheaper process callback, or moving damage off the animation onto a timer. That's not a problem you have yet, so don't start there.
