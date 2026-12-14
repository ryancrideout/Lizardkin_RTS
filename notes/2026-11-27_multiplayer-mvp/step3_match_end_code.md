# Step 3 Code Notes: Match Rules, Countdown, End Screen (2026-12-13)

**Branch:** `expedition_bridge_changes`
**Covers:** `step3_expedition_bridge_modes.md` 3.4, 3.5, 3.6, plus fixes for the start location code already on the branch.
**Checked against:** `expedition_bridge_changes` @ `40e941a`.

---

## Part 0: Where Step 3 stands

| Section | Status |
|---|---|
| 3.1 Test layout | **Done** via start locations (`StartLocation0` / `StartLocation1`, `Standard.tres`). Needs the fixes in Part 1. |
| 3.2 Two maps | **Not done yet.** `ExpeditionBridge.tres` still has the defaults (`max_players = 1`, `for_multiplayer = false`), so the map can't be picked in Create Game. `ExpeditionBridgeBounty.tscn` / `.tres` don't exist and aren't in `MapRegistry.tscn`. |
| 3.3 Empty slots | **Done.** It was superseded by start locations: an empty slot spawns nothing, and `test_archon_partners_share_slot_zero` covers it. Leaving neutrals off the base map doesn't affect 3.3. It was always the plan (the base map is plain). |
| 3.4-3.6 | This file. |

**`NEUTRAL_PLAYER_ID`: agreed, wait for Bounty.** This file doesn't need it. `MatchController` treats any **ownerless** unit as a neutral (`unit_owner == null`), which also covers the test maps' ownerless armies. The constant only matters for hand-placed neutrals: a Lizardkin left at the default `player_id = 0` would be handed to slot 0 by `set_unit_owner()`. When you add the Bounty neutrals, give them a `player_id` no slot uses. Add the named constant then, or when Step 4's spawn director needs it in code.

---

## Part 1: Fixes for the start location code

### 1a. Names are off by one (the unit test will fail)

`for n in starting_force.units[scene]` counts `0..count-1`, so the units are `Slot0_Lizardkin_0` ... `_5`. `test_names_are_predictable_and_ordered` expects `_1`. Use `n + 1`.

### 1b. `rows` uses integer division

`var rows = ceil(total / cols)`: `total` and `cols` are ints, so `6 / 4` is `1` before `ceil` sees it, and the grid is centered as one row when it has two. `Standard.tres` (8 at 4 columns) fills the grid evenly, so it doesn't show today. `_draw()` does it right (`ceili(float(total) / cols)`), so the editor dots and the real units would disagree on any force that doesn't fill the last row.

### 1c. `_draw()` crashes on a start location with no force

`StartLocation.tscn` has no `starting_force`, so a fresh instance dropped into a map hits `starting_force.units` on null and errors in the editor on every redraw.

### All three at once: one shared grid function

The grid math is written twice (`build_units` and `_draw`), which is how 1b happened. Put it in one place. Replace everything from `func build_units()` to the end of the file with:

```gdscript
# Offsets from this node for `total` units, centered on it. build_units() and _draw() both
# use this, so the editor dots are exactly where the units will spawn.
func grid_offsets(total: int) -> Array[Vector2]:
	var offsets: Array[Vector2] = []
	if total <= 0:
		return offsets
	var cols: int = mini(columns, total)
	var rows: int = ceili(float(total) / cols)
	var origin := -Vector2(cols - 1, rows - 1) * spacing / 2.0
	for i in total:
		@warning_ignore("integer_division")
		offsets.append(origin + Vector2(i % cols, i / cols) * spacing)
	return offsets

func _total_units() -> int:
	if starting_force == null:
		return 0
	var total := 0
	for scene in starting_force.units:
		total += starting_force.units[scene]
	return total

# Units not yet in the tree. BaseMap adds them (step3_start_locations.md, Part 2).
func build_units() -> Array:
	var offsets := grid_offsets(_total_units())
	var result := []
	if offsets.is_empty():
		return result
	var i := 0
	for scene in starting_force.units:   # insertion order: the same on every peer
		for n in starting_force.units[scene]:
			var unit = scene.instantiate()
			unit.name = "Slot%d_%s_%d" % [slot, unit.name, n + 1]
			unit.player_id = slot
			# Before add_child: Unit._ready() copies position into movement_target.
			unit.position = position + offsets[i]
			result.append(unit)
			i += 1
	return result

func _draw() -> void:
	if not Engine.is_editor_hint():
		return
	draw_arc(Vector2.ZERO, 24.0, 0.0, TAU, 32, Color.WHITE, 2.0)
	var font := ThemeDB.fallback_font
	var font_size := 16
	var label := str(slot)
	var text_size := font.get_string_size(label, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
	draw_string(font, Vector2(-text_size.x / 2.0, text_size.y / 4.0), label,
		HORIZONTAL_ALIGNMENT_CENTER, -1, font_size, Color.WHITE)
	# _draw() is in local space, so the offsets are used as they are.
	for offset in grid_offsets(_total_units()):
		draw_circle(offset, 4.0, Color.YELLOW)
```

Add one test to `test_start_location.gd` for 1b. With 6 units at 4 columns (two rows), the middle of the grid's box is the start location:

```gdscript
func test_partial_last_row_grid_is_centered():
	var location := _start_location(0, {LIZARDKIN: 6}, 4)
	location.position = Vector2(500, 300)
	var units := _build(location)
	var min_pos: Vector2 = units[0].position
	var max_pos: Vector2 = units[0].position
	for unit in units:
		min_pos = min_pos.min(unit.position)
		max_pos = max_pos.max(unit.position)
	assert_almost_eq((min_pos + max_pos) / 2.0, location.position, Vector2(0.01, 0.01))
```

### 1d. Optional: the two warnings from the notes

`_spawn_start_locations()` is fine as written (`get_children()` returns a new array in Godot 4, so adding units while walking it is safe). The duplicate-slot warning from `step3_start_locations.md` 3b isn't in yet. If you want it:

```gdscript
func _spawn_start_locations():
	var seen_slots := {}
	for child in get_children():           # scene order: same on every peer
		if child is not StartLocation:
			continue
		if seen_slots.has(child.slot):
			push_warning("Two start locations use slot %d: %s" % [child.slot, child.name])
		seen_slots[child.slot] = true
		if not player_map.has(child.slot):
			continue     # empty slot: spawn nothing (StarCraft melee behavior)
		for unit in child.build_units():
			add_child(unit)
		for player in players:
			if player.player_id == child.slot:
				player.starting_camera_position = child.position   # Archon: both partners get it
	# A player with no start location gets no army and a midpoint camera. Easy to miss.
	if not seen_slots.is_empty():
		for player_id in player_map:
			if not seen_slots.has(player_id):
				push_warning("No start location for slot %d" % player_id)
```

The `is_empty()` check keeps the test maps (no start locations) quiet.

---

## Part 2: One change to the 3.4 plan: rules by team count, not mode name

3.4 planned a `match` on the mode. I'd pick the rules by **how many teams are in the match** instead:

| Teams in the match | Rules | Covers |
|---|---|---|
| 2 or more | **PvP:** last team standing; at time up, highest score | Head-to-Head. Step 4's "Archon as two pairs" (2 teams) |
| 1, with 2+ players | **PvE:** neutrals cleared = win, own units gone = loss; at time up, the score is the result | Co-Op, Archon |
| 1, with 1 player | **Free play** (dev, 2026-12-13): nothing ends it early. Only the timer, or leaving. With no time limit it never ends. | Single player |

Why:
- **Single player is a real bug today.** SP has one team, and `_winning_team()` sees one team alive on its first check and ends the match after a second. Nothing shows yet because `end_match` is a TODO, but the 3.6 end screen would pop up "Victory" a second into every SP game. The mode is no help: SP has the default `HEAD_TO_HEAD` in `match_settings`.
- **Step 4's Archon as two pairs** has 2 teams. Mode-based rules would give it Co-Op rules, but it's really PvP.
- The mode only sets lobby defaults (team and slot). Once the match starts, the teams are what actually decides who fights whom.

**Why free play for one player:**
- The single player test maps stay sandboxes. Clearing their enemy army doesn't end anything, same as today.
- It fits Step 4's single player Bounty: a solo score attack where the timer is the end and the score is the result. Losing every unit doesn't end it either, which suits Step 4's reinforcements. If dying out should end a solo run, that's a Step 4 decision.
- "One player" is counted from the lobby at the start (`GameManager.Players.size() == 1`), not the team count. Archon has 1 team and 2 players, so it stays PvE.

`GameManager.Teams.size()` is the team count (`_instantiate_players()` packs them into `0..n-1`).

Two guards:
- **"Neutrals cleared" only if there were neutrals at the start.** Otherwise a 1-team match on a map with no neutrals would "win" on its first check. Bounty before you add its neutrals is the case that would hit this: Co-Op then ends by elimination or time only.
- **Disconnects (from 3.4):** in PvP, a team is out once every player on it has disconnected. Their units stay in place, so "has living units" alone would never end it. Offline (SP and the GUT tests) everyone counts as connected.

---

## Part 3: `MatchController.gd` (3.4 + 3.5)

Full replacement for `src/globals/MatchController.gd`.

**Final scores travel in `end_match`.** The host works out every team's score once and sends it. Every peer shows the same result, even if a stray bounty or combo RPC lands after the match ends (units keep fighting on screen, since the tree isn't paused). **Pending combos are paid out** into the final score, so a combo running at time up isn't lost. The high score screen (`high_scores.md`) will use these same numbers.

```gdscript
extends Node

class_name MatchController

# Host checks the rules and tells everyone. Same pattern as deaths.
# Rules by team count (step3_match_end_code.md Part 2):
#   2+ teams: last team standing; at time up, highest score wins.
#   1 team, 2+ players (Co-Op, Archon): clear the neutrals or lose every unit;
#   at time up, the score is the result.
#   1 player (single player): free play. Only the timer ends it.
signal match_ended(reason: int, winning_team: int, final_scores: Dictionary)

enum EndReason { LAST_TEAM_STANDING, NEUTRALS_CLEARED, PLAYERS_ELIMINATED, TIME_UP }

const CHECK_INTERVAL := 1.0
const NO_WINNER := -1

var time_limit_sec := 0
# Every peer counts down for the HUD. Only the host's reaching zero ends the match.
var time_left := 0.0
var _check_time := 0.0
var _ended := false
var _had_neutrals := false
var _free_play := false

# BaseMap calls this before add_child.
func setup(limit_sec: int) -> void:
	time_limit_sec = limit_sec
	time_left = float(limit_sec)

func _ready() -> void:
	# BaseMap adds this after every scene and start-location unit exists.
	_had_neutrals = _neutrals_left() > 0
	# Counted at the start, so a Co-Op partner leaving doesn't turn the match into free play.
	_free_play = GameManager.Players.size() == 1

func has_time_limit() -> bool:
	return time_limit_sec > 0

func is_pvp() -> bool:
	return GameManager.Teams.size() >= 2

# BaseMap keeps the tree paused until every peer has loaded (begin_match), and this node
# pauses with it. So the countdown starts at begin_match on every peer without any extra
# code, and stops when the single player pause menu pauses the tree.
func _physics_process(delta: float) -> void:
	if _ended:
		return
	if has_time_limit():
		time_left = maxf(time_left - delta, 0.0)
	if not multiplayer.is_server():
		return
	if has_time_limit() and time_left <= 0.0:
		_end_on_time_up()
		return
	_check_time += delta
	if _check_time < CHECK_INTERVAL:
		return
	_check_time = 0.0
	_check_rules()

func _check_rules() -> void:
	if _ended or _free_play:
		return
	if is_pvp():
		var alive := _teams_alive()
		if alive.size() == 1:
			_finish(EndReason.LAST_TEAM_STANDING, alive.keys()[0])
		elif alive.is_empty():
			# Everyone died in the same second. The end screen shows a draw.
			_finish(EndReason.PLAYERS_ELIMINATED, NO_WINNER)
	else:
		# Neutrals first: if the last neutral and the last player unit die in the
		# same second, the players did the job.
		if _had_neutrals and _neutrals_left() == 0:
			_finish(EndReason.NEUTRALS_CLEARED, GameManager.Teams.keys()[0])
		elif _teams_alive().is_empty():
			_finish(EndReason.PLAYERS_ELIMINATED, NO_WINNER)

func _end_on_time_up() -> void:
	if _ended:   # _physics_process already stops after the end; this covers direct calls
		return
	var scores := _final_scores()
	var winner := NO_WINNER
	if is_pvp():
		winner = _highest_scoring_team(scores)
	_send_end(EndReason.TIME_UP, winner, scores)

func _finish(reason: int, winning_team: int) -> void:
	_send_end(reason, winning_team, _final_scores())

func _send_end(reason: int, winning_team: int, scores: Dictionary) -> void:
	# Stop the host checking again before its own end_match arrives.
	_ended = true
	end_match.rpc(reason, winning_team, scores)

@rpc("authority", "call_local", "reliable")
func end_match(reason: int, winning_team: int, final_scores: Dictionary) -> void:
	_ended = true
	# Pay out every running combo and stop the combo timers, so nothing changes the
	# score after this. sync_combo_payout is an RPC, but here it's called as a plain
	# function: end_match already runs on every peer.
	for team_id in final_scores:
		if not GameManager.Teams.has(team_id):
			continue
		var score_manager = GameManager.Teams[team_id].score_manager
		var bonus: int = final_scores[team_id] - score_manager.score
		GameManager.sync_combo_payout(team_id, bonus, final_scores[team_id])
	match_ended.emit(reason, winning_team, final_scores)

# --- Rules helpers -------------------------------------------------------------

# Team id -> true, for teams with a living owned unit and a connected player.
func _teams_alive() -> Dictionary:
	var alive := {}
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not _is_living(unit) or unit.unit_owner == null:
			continue
		var team = unit.unit_owner.team
		if not alive.has(team) and _team_has_connected_player(team):
			alive[team] = true
	return alive

# Ownerless units are neutrals: Bounty's neutrals and the test maps' enemy armies.
func _neutrals_left() -> int:
	var count := 0
	for unit in get_tree().get_nodes_in_group("Unit"):
		if _is_living(unit) and unit.unit_owner == null:
			count += 1
	return count

func _is_living(unit) -> bool:
	return is_instance_valid(unit) and not unit.is_dying()

# A disconnected player's units stay on the map (multiplayer_sync.md 1.4), so living
# units alone don't keep a team in the match. Offline, everyone counts as connected.
func _team_has_connected_player(team: int) -> bool:
	if not NetworkManager.is_online():
		return true
	var connected := multiplayer.get_peers()
	connected.append(multiplayer.get_unique_id())
	for player in GameManager.Teams[team].players:
		if is_instance_valid(player) and connected.has(player.network_id):
			return true
	return false

# Score includes any combo still running: the match is over, so it pays out now.
func _final_scores() -> Dictionary:
	var scores := {}
	for team_id in GameManager.Teams:
		var score_manager = GameManager.Teams[team_id].score_manager
		scores[team_id] = score_manager.score + ScoreManager.calculate_combo_bonus(score_manager.combo)
	return scores

# NO_WINNER on a tie for first.
func _highest_scoring_team(scores: Dictionary) -> int:
	var best_team := NO_WINNER
	var best_score := -1
	var tied := false
	for team_id in scores:
		if scores[team_id] > best_score:
			best_score = scores[team_id]
			best_team = team_id
			tied = false
		elif scores[team_id] == best_score:
			tied = true
	return NO_WINNER if tied else best_team
```

Notes:
- **`class_name MatchController`** is new. It lets the end screen read `MatchController.EndReason`. Nothing else uses that name today (checked).
- **`_winning_team()` is gone.** Its job is now `_teams_alive()`, and the tests change with it (Part 6).
- **Offline RPCs:** `end_match.rpc(...)` with `call_local` runs locally on the offline peer, the same way `sync_score_bounty.rpc` already works in SP.
- **Int keys in `final_scores`** survive the RPC (Godot sends Variants as they are), so `final_scores[player.team]` works on clients.
- **Clients' clocks** start at their own `begin_match`, so they're behind the host by the latency. Nobody can see that. The match ends when the host's `end_match` arrives.
- **Save/load:** `time_left` isn't saved. That's fine for now: the test maps have no limit, and SP on Bounty is Step 4. Add it to the save when SP on Bounty is built. Put it on the Step 4 list.

### `MapInfo.gd`: the time limit (3.5)

Add under `supported_modes`:

```gdscript
# Seconds. 0 = no limit (test maps). Step 4 picks the real numbers.
@export var time_limit_sec: int = 0
```

Set `time_limit_sec = 180` on both Expedition Bridge `.tres` files while testing (3.5's "short enough to test time up"). The test maps stay at 0.

### `BaseMap.gd`: wiring

Replace the last three lines of `_ready()` (the `match_controller` block) with:

```gdscript
	var match_controller = preload("res://src/globals/MatchController.gd").new()
	match_controller.name = "MatchController"
	match_controller.setup(_time_limit_sec())
	add_child(match_controller)
	for player in players:
		player.connect_match_controller(match_controller)
```

And add:

```gdscript
func _time_limit_sec() -> int:
	var map_info := MapRegistry.get_map_by_scene_path(GameManager.current_map_scene_path)
	return map_info.time_limit_sec if map_info != null else 0
```

Loaded games restore `current_map_scene_path` from the save (`GameManager.load_data`), so this finds the right map after a load too. Old saves without it get `0`.

---

## Part 4: Countdown label (3.5 HUD)

**New file:** `ui/MatchTimerLabel.gd`, on a `Label` saved as `ui/MatchTimerLabel.tscn`.

```gdscript
extends Label

# Top-center countdown, M:SS. Hidden when the map has no time limit.
const WARNING_SECONDS := 30.0
const NORMAL_COLOR := Color.WHITE
const WARNING_COLOR := Color(1.0, 0.35, 0.3)

var _match_controller: MatchController = null

func _ready() -> void:
	visible = false

func set_match_controller(match_controller: MatchController) -> void:
	_match_controller = match_controller
	visible = match_controller.has_time_limit()

func _process(_delta: float) -> void:
	if _match_controller == null or not visible:
		return
	var seconds := ceili(_match_controller.time_left)
	@warning_ignore("integer_division")
	text = "%d:%02d" % [seconds / 60, seconds % 60]
	modulate = WARNING_COLOR if _match_controller.time_left <= WARNING_SECONDS else NORMAL_COLOR
```

**In the editor:**
- Layout preset **Center Top**, `horizontal_alignment = Center`, a few pixels of top margin. Check it against the 960x540 canvas so it clears the score HUD (top left).
- Use the same `label_settings` as the `ScoreLabel` in `ScoreHUD.tscn` so it matches.
- Instance it in `Player.tscn` under `CanvasLayer`, named `MatchTimerLabel`.

`ceili` means the label reads `3:00` for the whole first second and `0:00` only at the end, which is how arcade timers read.

---

## Part 5: End screen (3.6)

### `ui/EndScreen.tscn` / `ui/EndScreen.gd`

Node layout (all built in the editor):

```
EndScreen (Control, full rect, mouse_filter = Stop, visible = false)
├─ Dim (ColorRect, full rect, black at ~60% alpha)
└─ CenterContainer (full rect)
   └─ VBoxContainer
      ├─ HeadlineLabel   ("Victory", big)
      ├─ ReasonLabel     ("Last team standing")
      ├─ ScoreLabel      ("Score 00001234")
      └─ BackButton      ("Back to menu", pressed -> _on_back_button_pressed)
```

`mouse_filter = Stop` on the root keeps clicks from reaching the map underneath.

```gdscript
extends Control

const REASON_TEXT := {
	MatchController.EndReason.LAST_TEAM_STANDING: "Last team standing",
	MatchController.EndReason.NEUTRALS_CLEARED: "All neutrals defeated",
	MatchController.EndReason.PLAYERS_ELIMINATED: "All units lost",
	MatchController.EndReason.TIME_UP: "Time's up",
}

@onready var headline_label: Label = $CenterContainer/VBoxContainer/HeadlineLabel
@onready var reason_label: Label = $CenterContainer/VBoxContainer/ReasonLabel
@onready var score_label: Label = $CenterContainer/VBoxContainer/ScoreLabel

func _ready() -> void:
	visible = false

func show_result(reason: int, winning_team: int, my_team: int, is_pvp: bool, my_score: int) -> void:
	headline_label.text = headline(reason, winning_team, my_team, is_pvp)
	reason_label.text = REASON_TEXT.get(reason, "")
	score_label.text = "Score %08d" % my_score   # 8 digits, like the score HUD
	visible = true

# Pure, so the GUT test can check every row of the 3.6 table.
static func headline(reason: int, winning_team: int, my_team: int, is_pvp: bool) -> String:
	if winning_team == my_team:
		return "Victory"
	if winning_team != MatchController.NO_WINNER:
		return "Defeat"
	if is_pvp:
		return "Draw"   # time up on equal scores, or everyone died at once
	if reason == MatchController.EndReason.TIME_UP:
		return "Time's up"
	return "Defeat"     # PvE, all units lost

func _on_back_button_pressed() -> void:
	var was_multiplayer := GameManager.get_game_type() == GameManager.MULTI_PLAYER
	GameManager.is_loaded_game = false
	# Free the ScoreManagers (and their combo timers) with the old game.
	GameManager.reset_teams()
	if was_multiplayer:
		NetworkManager.leave()
		get_tree().change_scene_to_file(Screens.MULTIPLAYER_MENU)
	else:
		get_tree().change_scene_to_file(Screens.TITLE)
```

`change_scene_to_file` frees the current scene, which is the map in both cases (`load_match` uses `change_scene_to_file`, and SP sets the map as current scene).

### `Player.gd`

Instance `EndScreen.tscn` under `CanvasLayer` in `Player.tscn`, **last** (so it draws on top of the HUD and the pause menu), named `EndScreen`. Then add:

```gdscript
@onready var match_timer_label = $CanvasLayer/MatchTimerLabel
@onready var end_screen = $CanvasLayer/EndScreen
```

```gdscript
# BaseMap calls this for every Player. Only the local one shows a timer and an end screen.
# Remote Players have their own CanvasLayer on this peer too, hidden the same way as
# their score HUD.
func connect_match_controller(match_controller: MatchController) -> void:
	if not is_local():
		return
	match_timer_label.set_match_controller(match_controller)
	match_controller.match_ended.connect(_on_match_ended)

func _on_match_ended(reason: int, winning_team: int, final_scores: Dictionary) -> void:
	# Stop input but don't pause the tree: the other peers keep getting updates
	# until they leave. The camera still moves, so you can look at the map.
	player_input.set_process(false)
	player_input.set_process_unhandled_input(false)
	pause_menu.visible = false
	end_screen.show_result(reason, winning_team, team,
		GameManager.Teams.size() >= 2, final_scores.get(team, 0))
```

`is_pvp` is passed in rather than read off `MatchController`, so `EndScreen` stays a plain UI node.

**Known MVP wrinkle:** when the host clicks Back to menu, `leave()` closes the peer, and every client gets `server_disconnected` and is sent to the Multiplayer Menu with "The host closed the game.", even if they're still reading their end screen. Fine for Step 3. If it bothers you, the fix is a `Phase.ENDED` that `_on_server_disconnected` checks to show "Match over" instead. Leave it for `cleanup_and_extras.md`.

---

## Part 6: Tests

### `tests/integration/test_match_controller.gd` (replaces the file)

The tests drive the rules by hand, so each one turns off the controller's own `_physics_process` first. Otherwise its once-a-second check could end the match before the test does.

`SingleplayerTestMap` has units for `player_id` 0 and 1. Three lobby shapes:
- **PvP:** two players on slots 0 and 1, different teams. Both armies are owned.
- **PvE:** two players sharing slot 0 on one team (the Archon shape). The `player_id` 1 army is ownerless, so it counts as neutrals.
- **Free play:** one player on slot 0. The `player_id` 1 army is ownerless too.

```gdscript
extends "res://tests/helpers/TestGame.gd"

# MatchController: PvP rules (2+ teams), PvE rules (1 team), the countdown, final scores.

const EndReason = MatchController.EndReason

func _controller() -> MatchController:
	var controller: MatchController = _game.get_node("MatchController")
	controller.set_physics_process(false)   # the tests drive it
	return controller

func _start_pvp() -> void:
	_game = await _start_test_game_with_players({1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)})

func _start_pve() -> void:
	_game = await _start_test_game_with_players({1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 0, 0)})

func _start_free_play() -> void:
	_game = await _start_test_game_with_players({1: _lobby_entry(1, 0, 0)})

func _free_units_of(player_id: int) -> void:
	for unit in get_tree().get_nodes_in_group("Unit"):
		if unit.player_id == player_id:
			unit.queue_free()
	await wait_process_frames(2)

func _set_score(team: int, score: int, combo := 0) -> void:
	GameManager.Teams[team].score_manager.score = score
	GameManager.Teams[team].score_manager.combo = combo

func _end_params(controller) -> Array:
	return get_signal_parameters(controller, "match_ended")

# --- PvP ---------------------------------------------------------------------

func test_pvp_two_teams_alive_keeps_playing():
	await _start_pvp()
	var controller := _controller()
	watch_signals(controller)
	controller._check_rules()
	assert_signal_not_emitted(controller, "match_ended")

func test_pvp_last_team_standing_wins():
	await _start_pvp()
	var controller := _controller()
	watch_signals(controller)
	await _free_units_of(1)
	controller._check_rules()
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.LAST_TEAM_STANDING)
	assert_eq(params[1], _player_node(1).team)

# --- PvE (Co-Op, Archon) -----------------------------------------------------

func test_pve_keeps_playing_while_both_sides_are_alive():
	await _start_pve()
	var controller := _controller()
	watch_signals(controller)
	controller._check_rules()
	assert_signal_not_emitted(controller, "match_ended")

func test_pve_neutrals_cleared_wins():
	await _start_pve()
	var controller := _controller()
	watch_signals(controller)
	await _free_units_of(1)    # the ownerless army
	controller._check_rules()
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.NEUTRALS_CLEARED)
	assert_eq(params[1], _player_node(1).team)

func test_pve_players_eliminated_loses():
	await _start_pve()
	var controller := _controller()
	watch_signals(controller)
	await _free_units_of(0)
	controller._check_rules()
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.PLAYERS_ELIMINATED)
	assert_eq(params[1], MatchController.NO_WINNER)

# --- Free play (single player) ----------------------------------------------

func test_free_play_does_not_end_on_its_first_check():
	# The old rule ended every single player match after one second.
	await _start_free_play()
	var controller := _controller()
	watch_signals(controller)
	controller._check_rules()
	assert_signal_not_emitted(controller, "match_ended")

func test_free_play_clearing_the_enemy_does_not_end_it():
	await _start_free_play()
	var controller := _controller()
	watch_signals(controller)
	await _free_units_of(1)
	controller._check_rules()
	assert_signal_not_emitted(controller, "match_ended")

func test_free_play_losing_every_unit_does_not_end_it():
	await _start_free_play()
	var controller := _controller()
	watch_signals(controller)
	await _free_units_of(0)
	controller._check_rules()
	assert_signal_not_emitted(controller, "match_ended")

func test_free_play_ends_at_time_up():
	await _start_free_play()
	var controller := _controller()
	watch_signals(controller)
	controller.setup(5)
	controller._physics_process(5.0)
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.TIME_UP)
	assert_eq(params[1], MatchController.NO_WINNER)

# --- Time up -----------------------------------------------------------------

func test_pvp_time_up_highest_score_wins():
	await _start_pvp()
	var controller := _controller()
	watch_signals(controller)
	_set_score(0, 100)
	_set_score(1, 500)
	controller._end_on_time_up()
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.TIME_UP)
	assert_eq(params[1], _player_node(2).team)

func test_pvp_time_up_equal_scores_is_a_draw():
	await _start_pvp()
	var controller := _controller()
	watch_signals(controller)
	_set_score(0, 300)
	_set_score(1, 300)
	controller._end_on_time_up()
	assert_eq(_end_params(controller)[1], MatchController.NO_WINNER)

func test_pve_time_up_has_no_winner():
	await _start_pve()
	var controller := _controller()
	watch_signals(controller)
	controller._end_on_time_up()
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.TIME_UP)
	assert_eq(params[1], MatchController.NO_WINNER)

func test_final_score_includes_a_running_combo():
	await _start_pve()
	var controller := _controller()
	watch_signals(controller)
	_set_score(0, 100, 3)      # a 3-combo pays 20 + 50
	controller._end_on_time_up()
	assert_eq(_end_params(controller)[2][0], 170)
	assert_eq(GameManager.Teams[0].score_manager.score, 170)   # applied on this peer too

func test_countdown_ends_the_match_at_zero():
	await _start_pvp()
	var controller := _controller()
	watch_signals(controller)
	controller.setup(5)
	controller._physics_process(4.0)
	assert_signal_not_emitted(controller, "match_ended")
	controller._physics_process(1.0)
	assert_eq(_end_params(controller)[0], EndReason.TIME_UP)

func test_no_time_limit_never_times_out():
	await _start_pvp()
	var controller := _controller()
	watch_signals(controller)
	controller.setup(0)
	controller._physics_process(9999.0)
	assert_signal_not_emitted(controller, "match_ended")

func test_match_only_ends_once():
	await _start_pvp()
	var controller := _controller()
	watch_signals(controller)
	controller._end_on_time_up()
	controller._end_on_time_up()
	controller._check_rules()
	assert_signal_emit_count(controller, "match_ended", 1)
```

**`_set_score` and the combo timer:** setting `combo` directly doesn't start the `ComboTimer`, which is what you want here. A real timer could pay out mid-test.

**Disconnect rule** (`_team_has_connected_player`) isn't covered here. The tests are offline, where it always returns true. Check it by hand in the 3.7 disconnect rows.

### `tests/unit/test_end_screen.gd` (new)

The 3.6 table, row by row:

```gdscript
extends GutTest

const EndScreen = preload("res://ui/EndScreen.gd")
const R = MatchController.EndReason
const NONE = MatchController.NO_WINNER

func test_my_team_won():
	assert_eq(EndScreen.headline(R.LAST_TEAM_STANDING, 0, 0, true), "Victory")

func test_other_team_won():
	assert_eq(EndScreen.headline(R.LAST_TEAM_STANDING, 1, 0, true), "Defeat")

func test_pvp_time_up_other_team_had_more():
	assert_eq(EndScreen.headline(R.TIME_UP, 1, 0, true), "Defeat")

func test_pvp_time_up_tie_is_a_draw():
	assert_eq(EndScreen.headline(R.TIME_UP, NONE, 0, true), "Draw")

func test_pvp_everyone_died_is_a_draw():
	assert_eq(EndScreen.headline(R.PLAYERS_ELIMINATED, NONE, 0, true), "Draw")

func test_pve_neutrals_cleared():
	assert_eq(EndScreen.headline(R.NEUTRALS_CLEARED, 0, 0, false), "Victory")

func test_pve_eliminated():
	assert_eq(EndScreen.headline(R.PLAYERS_ELIMINATED, NONE, 0, false), "Defeat")

func test_pve_time_up():
	assert_eq(EndScreen.headline(R.TIME_UP, NONE, 0, false), "Time's up")
```

---

## Part 7: Order of work

1. Part 1 (start location fixes). Run GUT: `test_start_location.gd` should go green, including the new partial-row test.
2. Finish 3.2: edit `ExpeditionBridge.tres` (`for_multiplayer = true`, `min_players = 2`, `max_players = 2`, Head-to-Head only, `category = SKIRMISH` if that's where you want it). Make `ExpeditionBridgeBounty.tscn` (inherited) and `.tres` (Head-to-Head, Co-Op, Archon), and add it to `MapRegistry.tscn`. Neutrals can come later; Part 2's guard keeps Co-Op from ending instantly without them.
3. `MapInfo.time_limit_sec`, then `MatchController` + the `BaseMap` wiring. Run the new `test_match_controller.gd`.
4. `MatchTimerLabel`, then `EndScreen` + `Player.gd`. Run `test_end_screen.gd`.
5. The 3.7 manual checklist on two instances. Also play one single player game on `SingleplayerTestMap`: it's free play, so nothing ends it. Killing the whole enemy army or losing every unit changes nothing, and there's no timer.

**Single player is free play** (dev, 2026-12-13), so the SP test maps behave as they do today. Step 4 decides whether a solo Bounty run should also end when you lose every unit.
