# Step 4 Code Notes, Part B: Match Rules, Lobby Options, HUD, Solo Bounty (2026-12-18)

**Branch:** `expedition_bridge_mvp` (suggested).
**Covers:** `step4_mercenaries_mvp.md` 4.1 (single player on Bounty), 4.1a "Match end changes", 4.2 items 5-7, the Head-to-Head lobby options decided 2026-12-18, and the HUD.
**Other code notes:** `step4_code_spawning.md` (Part A), `step4_code_leaderboard.md` (grades, leaderboard).
**Checked against:** `main` @ `47765f6`.

---

## Part 0: The rules after the 2026-12-18 answers

| | Single player (Bounty) | Co-Op / Archon (Bounty) | Head-to-Head (both maps) |
|---|---|---|---|
| Timer | 7:00, no extensions | 7:00 | 7:00 |
| Lose every unit | Defeat | Defeat (whole team) | Ends the match. Who wins depends on the win condition. |
| 500 neutral kills | Victory | Victory | Highest score wins |
| Time up | "Time's up" + score and grade | Same | Highest score wins |
| Tie on score | — | — | Draw (fine, and unlikely) |
| Win condition | — | — | Lobby option. **Annihilation** (default): last team standing; highest score breaks a tie at time up or if everyone dies at once. **Score**: highest score always wins; the match still ends when a team is wiped out. |
| PvP | — | — | Bounty only, lobby checkbox, on by default. Off: you can't target the other player's units. |
| Reinforcements | Yes | Yes | Bounty yes, base map no |

**Assumption to confirm:** the win condition option applies to Head-to-Head on **both** maps. That replaces 4.1a's "Head-to-Head on Bounty: last team standing wins" with the lobby setting (whose default, Annihilation, is the same thing). One rule set for both maps is less code and less to explain.

**Player count for this release: 2.** Head-to-Head is 1v1 for now (decided). The notes recommend keeping Co-Op and Archon at 2 as well, so `max_players = 2` on both maps, the start locations already in the scene are enough, and the 3-4 player test rows move to the next release with FFA and 2v2. If you want 4-player Co-Op in this release, the only extra code is none: set `max_players = 4`, add `StartLocation2`/`3`, and add entries 2 and 3 to each `EACH_PLAYER` wave's `slot_locations`. The extra cost is the layout work and the test rows.

---

## Part 1: `MapInfo` fields

Add to `resources/MapInfo.gd`:

```gdscript
## Bounty-style rules: solo isn't free play, the end screen shows a grade, scores go on the
## leaderboard, the Head-to-Head lobby offers the PvP checkbox, and the match can't be saved.
@export var score_attack: bool = false
## Neutral kills that end the match. 0 = no target.
@export var neutral_kill_target: int = 0
## Lowest score for C, B, A, S and SS, in that order. SSS is reaching the kill target.
## Empty = no grades. See step4_code_leaderboard.md Part 1.
@export var grade_thresholds: Array[int] = []
```

One flag (`score_attack`) instead of four is on purpose: every one of those behaviours belongs to "this is a score-attack map", and there's one such map. Split it if a map ever needs only some of them.

**`ExpeditionBridgeBounty.tres`:**

| Field | Value |
|---|---|
| `min_players` | 1 (single player) |
| `max_players` | 2 |
| `score_attack` | on |
| `neutral_kill_target` | 500 |
| `grade_thresholds` | `[10000, 25000, 50000, 90000, 150000]` (placeholders: see the leaderboard notes) |
| `time_limit_sec` | 420 (already) |

`ExpeditionBridge.tres` stays as it is.

---

## Part 2: Single player on Bounty

### 2a. Show it in the single player map list

`MapSetup._populate_map_list()` hides every `for_multiplayer` map. Bounty is both, so filter on "can one person play it" instead:

```gdscript
	# Any map one player can play, including ones that are also multiplayer (Bounty).
	current_maps = MapRegistry.get_maps(category).filter(func(map): return map.min_players <= 1)
```

Bounty's `category` is Custom Scenario (the default), so it shows under **Custom Scenario**. `ExpeditionBridge` and `MultiplayerTestMap` have `min_players = 2`, so they stay hidden.

### 2b. Online still needs two players

`min_players = 1` would let a host start Bounty alone from the lobby. Harmless, but pointless online. In `Lobby.gd`:

```gdscript
# A lobby is for playing together. Single player starts from MapSetup instead.
const MIN_ONLINE_PLAYERS := 2
```

```gdscript
func _refresh_start_button() -> void:
	var count := GameManager.Players.size()
	var needed := maxi(_map.min_players, MIN_ONLINE_PLAYERS)
	start_button.text = "Start Game (%d/%d)" % [count, _map.max_players]
	start_button.disabled = count < needed or count > _map.max_players
```

### 2c. Solo rules turn on by themselves

`MatchController` (Part 3) only uses free play when there's one player **and** the map isn't `score_attack`. Nothing else is needed: losing every unit ends a solo Bounty run, and the test maps stay free play.

---

## Part 3: `MatchController`

Several functions change, so here's the whole file. What's new:

- `neutral_kills`, counted on every peer from each unit's `unit_died` signal, and `neutral_kills_changed` for the HUD and the director.
- `EndReason.KILL_TARGET_REACHED` and `EndReason.TEAM_WIPED_OUT`, added at the end so the existing numbers don't move.
- `WinCondition` for Head-to-Head.
- `NEUTRALS_CLEARED` is off when the map has a kill target. (On Bounty there are no neutrals at the start, so `_had_neutrals` would already be false. This makes it explicit instead of luck.)
- Rescuable units aren't neutrals: they don't count toward `_neutrals_left()` or kills.
- `players_at_start` for the leaderboard (`GameManager.Players` loses anyone who disconnects).

`setup(limit_sec)` keeps its signature, because three tests call it. The new rules come in through `set_rules()`.

`src/globals/MatchController.gd`:

```gdscript
extends Node

class_name MatchController

# Host checks the rules and tells everyone. Same pattern as deaths.
# Rules by team count (step4_code_rules.md Part 0):
#   2+ teams (Head-to-Head), by the lobby's win condition:
#     ANNIHILATION: last team standing wins. At time up, or if everyone dies at once,
#       the highest score wins.
#     SCORE: the highest score wins. The match still ends as soon as one team (or none)
#       has units left, and that team can still win on score.
#   1 team (Co-Op, Archon, and single player on a score-attack map):
#     lose every unit: defeat. Time up: the score is the result.
#     With no kill target, clearing the neutrals is a victory (the test maps).
#   1 player on any other map: free play. Only the timer ends it.
# Any mode: reaching the map's neutral kill target ends the match.
signal match_ended(reason: int, winning_team: int, final_scores: Dictionary)
signal neutral_kills_changed(kills: int)

# New reasons go at the end: the end screen and the tests use the numbers.
enum EndReason { LAST_TEAM_STANDING, NEUTRALS_CLEARED, PLAYERS_ELIMINATED, TIME_UP,
	KILL_TARGET_REACHED, TEAM_WIPED_OUT }
enum WinCondition { ANNIHILATION, SCORE }

const CHECK_INTERVAL := 1.0
const NO_WINNER := -1

var time_limit_sec := 0
var kill_target := 0
var win_condition: int = WinCondition.ANNIHILATION
var score_attack := false
# Every peer counts down for the HUD. Only the host's reaching zero ends the match.
var time_left := 0.0
# Every peer counts, for the HUD. Only the host's count ends the match.
var neutral_kills := 0
# Lobby size at the start. GameManager.Players loses anyone who disconnects.
var players_at_start := 0
var _check_time := 0.0
var _ended := false
var _had_neutrals := false
var _free_play := false

# BaseMap calls this and set_rules() before add_child.
func setup(limit_sec: int) -> void:
	time_limit_sec = limit_sec
	time_left = float(limit_sec)

func set_rules(neutral_kill_target: int, condition: int, is_score_attack: bool) -> void:
	kill_target = neutral_kill_target
	win_condition = condition
	score_attack = is_score_attack

func _ready() -> void:
	# BaseMap adds this after every scene and start-location unit exists.
	_had_neutrals = _neutrals_left() > 0
	players_at_start = GameManager.Players.size()
	# Counted at the start, so a Co-Op partner leaving doesn't turn the match into free play.
	_free_play = is_free_play(players_at_start, score_attack)
	for unit in get_tree().get_nodes_in_group("Unit"):
		_watch_unit(unit)
	# Units spawned later (step4_code_spawning.md Part 2) arrive through this.
	get_parent().units_spawned.connect(_on_units_spawned)

static func is_free_play(player_count: int, is_score_attack: bool) -> bool:
	return player_count == 1 and not is_score_attack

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
	var alive := _teams_alive()
	if is_pvp():
		if alive.size() > 1:
			return
		if win_condition == WinCondition.SCORE:
			_finish_on_score(EndReason.TEAM_WIPED_OUT)
		elif alive.size() == 1:
			_finish(EndReason.LAST_TEAM_STANDING, alive.keys()[0])
		else:
			# Everyone died in the same second. The highest score breaks the tie.
			_finish_on_score(EndReason.PLAYERS_ELIMINATED)
	else:
		# Neutrals first: if the last neutral and the last player unit die in the
		# same second, the players did the job.
		if kill_target == 0 and _had_neutrals and _neutrals_left() == 0:
			_finish(EndReason.NEUTRALS_CLEARED, GameManager.Teams.keys()[0])
		elif alive.is_empty():
			_finish(EndReason.PLAYERS_ELIMINATED, NO_WINNER)

func _end_on_time_up() -> void:
	if _ended:   # _physics_process already stops after the end; this covers direct calls
		return
	if is_pvp():
		_finish_on_score(EndReason.TIME_UP)
	else:
		_send_end(EndReason.TIME_UP, NO_WINNER, _final_scores())

func _end_on_kill_target() -> void:
	if _ended:
		return
	if is_pvp():
		_finish_on_score(EndReason.KILL_TARGET_REACHED)
	else:
		_finish(EndReason.KILL_TARGET_REACHED, GameManager.Teams.keys()[0])

func _finish(reason: int, winning_team: int) -> void:
	_send_end(reason, winning_team, _final_scores())

# Highest score wins; NO_WINNER (a draw) on a tie for first.
func _finish_on_score(reason: int) -> void:
	var scores := _final_scores()
	_send_end(reason, _highest_scoring_team(scores), scores)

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

# --- Kill count ----------------------------------------------------------------

func _on_units_spawned(units: Array) -> void:
	for unit in units:
		_watch_unit(unit)

func _watch_unit(unit) -> void:
	unit.state_machine.unit_died.connect(_on_unit_died)

# Deaths reach every peer (set_dying_state is an RPC), so every peer counts for its HUD.
# Checked at death, not at spawn: a rescued unit has an owner by then and doesn't count.
func _on_unit_died(unit) -> void:
	if unit.unit_owner != null or unit.rescuable:
		return
	neutral_kills += 1
	neutral_kills_changed.emit(neutral_kills)
	if multiplayer.is_server() and kill_target > 0 and neutral_kills >= kill_target:
		_end_on_kill_target()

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
# A rescuable unit is waiting for a player, not fighting one.
func _neutrals_left() -> int:
	var count := 0
	for unit in get_tree().get_nodes_in_group("Unit"):
		if _is_living(unit) and unit.unit_owner == null and not unit.rescuable:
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

**Needs from other parts:** `get_parent().units_spawned` (spawning notes Part 2) and `unit.rescuable` (spawning notes Part 6). Add those first, or comment out the two lines until you do.

**On a kill reaching 500 in the same tick as the last player unit dying:** the kill ends the match first (it's handled as the death happens; `_check_rules()` runs once a second). That's the "the players did the job" choice again.

### 3a. `BaseMap`: pass the rules in

Replace `_time_limit_sec()` with:

```gdscript
func _map_info() -> MapInfo:
	return MapRegistry.get_map_by_scene_path(GameManager.current_map_scene_path)

func _win_condition() -> int:
	if GameManager.get_game_type() != GameManager.MULTI_PLAYER:
		return MatchController.WinCondition.ANNIHILATION
	return NetworkManager.match_settings.get("win_condition", MatchController.WinCondition.ANNIHILATION)
```

And where the controller is made:

```gdscript
	var map_info := _map_info()
	var match_controller = preload("res://src/globals/MatchController.gd").new()
	match_controller.name = "MatchController"
	match_controller.setup(map_info.time_limit_sec if map_info != null else 0)
	if map_info != null:
		match_controller.set_rules(map_info.neutral_kill_target, _win_condition(), map_info.score_attack)
	add_child(match_controller)
	# Keep these two lines from before. Without them there's no timer, no team scores and no end screen.
	for player in players:
		player.connect_match_controller(match_controller)
```

(Fixed 2026-12-19: the first version of this block left out the `connect_match_controller` loop, so following it removed the loop.)

### 3b. `EndScreen`: text for the new reasons

```gdscript
const REASON_TEXT := {
	MatchController.EndReason.LAST_TEAM_STANDING: "Last team standing",
	MatchController.EndReason.NEUTRALS_CLEARED: "All neutrals defeated",
	MatchController.EndReason.PLAYERS_ELIMINATED: "All units lost",
	MatchController.EndReason.TIME_UP: "Time's up",
	MatchController.EndReason.KILL_TARGET_REACHED: "Bounty complete",
	MatchController.EndReason.TEAM_WIPED_OUT: "A team lost every unit. Highest score wins",
}
```

`headline()` needs no change: PvE kill target has winner = team 0, so it says Victory; Head-to-Head by score says Victory, Defeat or Draw from the winner.

### 3c. Tests

Add to `tests/integration/test_match_controller.gd`:

```gdscript
# --- Step 4 ------------------------------------------------------------------

func _any_ownerless_unit() -> Unit:
	for unit in get_tree().get_nodes_in_group("Unit"):
		if unit.unit_owner == null:
			return unit
	return null

# One neutral Lizardkin. PvP tests need this: with two slots filled, every unit on the
# test map has an owner, so _any_ownerless_unit() finds nothing.
func _spawn_neutral() -> Unit:
	var lizardkin := preload("res://src/units/lizardkin/Lizardkin.tscn")
	var names: Array[String] = _game.get_node("MapSpawner").spawn_group(
		{lizardkin: 1}, [Vector2(600, 600)] as Array[Vector2], GameManager.NEUTRAL_PLAYER_ID)
	return _game.get_node(names[0])

func test_score_condition_wiped_out_team_can_still_win():
	await _start_pvp()
	var controller := _controller()
	controller.win_condition = MatchController.WinCondition.SCORE
	watch_signals(controller)
	_set_score(_player_node(1).team, 5000)
	_set_score(_player_node(2).team, 100)
	await _free_units_of(0)    # peer 1's army: wiped out, but ahead on score
	controller._check_rules()
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.TEAM_WIPED_OUT)
	assert_eq(params[1], _player_node(1).team)

func test_annihilation_everyone_dead_highest_score_wins():
	await _start_pvp()
	var controller := _controller()
	watch_signals(controller)
	_set_score(_player_node(2).team, 300)
	await _free_units_of(0)
	await _free_units_of(1)
	controller._check_rules()
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.PLAYERS_ELIMINATED)
	assert_eq(params[1], _player_node(2).team)

func test_kill_target_ends_pve_with_a_win():
	await _start_pve()
	var controller := _controller()
	controller.kill_target = 2
	watch_signals(controller)
	var neutral := _any_ownerless_unit()
	assert_not_null(neutral, "the test map needs an ownerless unit")
	controller._on_unit_died(neutral)
	assert_signal_not_emitted(controller, "match_ended")
	controller._on_unit_died(neutral)
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.KILL_TARGET_REACHED)
	assert_eq(params[1], GameManager.Teams.keys()[0])

func test_kill_target_ends_pvp_on_score():
	await _start_pvp()
	var controller := _controller()
	controller.kill_target = 1
	watch_signals(controller)
	_set_score(_player_node(2).team, 900)
	# Fixed 2026-12-26: in PvP every test-map unit has an owner, so spawn the neutral.
	controller._on_unit_died(_spawn_neutral())
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.KILL_TARGET_REACHED)
	assert_eq(params[1], _player_node(2).team)

func test_kill_target_turns_off_neutrals_cleared():
	await _start_pve()
	var controller := _controller()
	controller.kill_target = 500
	watch_signals(controller)
	await _free_units_of(1)    # the ownerless army
	controller._check_rules()
	assert_signal_not_emitted(controller, "match_ended")

func test_rescuable_death_is_not_a_kill():
	await _start_pve()
	var controller := _controller()
	var neutral := _any_ownerless_unit()
	neutral.rescuable = true
	controller._on_unit_died(neutral)
	assert_eq(controller.neutral_kills, 0)

func test_owned_unit_death_is_not_a_kill():
	await _start_pve()
	var controller := _controller()
	for unit in get_tree().get_nodes_in_group("Unit"):
		if unit.unit_owner != null:
			controller._on_unit_died(unit)
			break
	assert_eq(controller.neutral_kills, 0)

func test_free_play_only_without_score_attack():
	assert_true(MatchController.is_free_play(1, false))
	assert_false(MatchController.is_free_play(1, true))
	assert_false(MatchController.is_free_play(2, false))
```

Add to `tests/unit/test_end_screen.gd`:

```gdscript
func test_pve_kill_target_is_a_win():
	assert_eq(EndScreen.headline(R.KILL_TARGET_REACHED, 0, 0, false), "Victory")

func test_pvp_wiped_out_but_ahead_on_score_wins():
	assert_eq(EndScreen.headline(R.TEAM_WIPED_OUT, 0, 0, true), "Victory")

func test_pvp_wiped_out_tie_is_a_draw():
	assert_eq(EndScreen.headline(R.TEAM_WIPED_OUT, NONE, 0, true), "Draw")
```

The existing PvP "everyone died" test still expects `NO_WINNER`. It still gets it, because both scores are 0 there, which is a tie.

---

## Part 4: Lobby options: "Player vs Player Enabled" and the win condition

### 4a. `NetworkManager`

Add both settings to the defaults:

```gdscript
const DEFAULT_MATCH_SETTINGS := {
	"game_name": "",
	"map_path": "",
	"mode": MapInfo.Mode.HEAD_TO_HEAD,
	"pvp_enabled": true,
	"win_condition": MatchController.WinCondition.ANNIHILATION,
}
```

`host()` copies the dictionary `CreateGame` builds, which doesn't have the new keys. Start from the defaults instead, so a setting added later can't be missing:

```gdscript
	match_settings = DEFAULT_MATCH_SETTINGS.duplicate()
	match_settings.merge(settings, true)
```

Two host-only setters, next to `set_mode()`:

```gdscript
func set_pvp_enabled(enabled: bool) -> void:
	if multiplayer.is_server():
		match_settings.pvp_enabled = enabled
		_broadcast_lobby()

func set_win_condition(condition: int) -> void:
	if multiplayer.is_server():
		match_settings.win_condition = condition
		_broadcast_lobby()
```

Clients get both through `sync_lobby`, as they get the mode. Nothing else to send.

### 4b. `GameManager.pvp_enabled`, set once per match

`Unit.is_enemy_of()` runs in every vision scan, so it reads a plain variable, not the lobby dictionary. In `GameManager.gd`:

```gdscript
# False only in a Bounty Head-to-Head match with the lobby's PvP box unchecked.
# BaseMap sets it at the start of every match. Read by Unit.is_enemy_of() and
# CommandIssuer.click_target_type().
var pvp_enabled := true
```

In `BaseMap._ready()`, as the first line after `get_tree().paused = true`:

```gdscript
	GameManager.pvp_enabled = _pvp_enabled()
```

```gdscript
func _pvp_enabled() -> bool:
	var map_info := _map_info()
	# The checkbox is only offered on score-attack maps. Everywhere else players can always fight.
	if map_info == null or not map_info.score_attack:
		return true
	if GameManager.get_game_type() != GameManager.MULTI_PLAYER:
		return true
	return NetworkManager.match_settings.get("pvp_enabled", true)
```

**What PvP off changes, all through those two functions:**

- `is_enemy_of()` (spawning notes 6a): players' units don't see each other as targets, so they never auto-attack, and attack-move walks past.
- `click_target_type()` (spawning notes 6c): right-click and attack-move on the other player's unit act on the ground, and the cursor stays plain.
- Neutrals still attack everyone, and everyone still attacks neutrals.
- Units still block each other physically. Fine.
- The match still ends if a player is wiped out by neutrals. Under Annihilation the survivor wins; under Score, the higher score does.

**Belt and braces in `Unit.deal_damage()`:** nothing should ever order an attack on the other player's units with PvP off, but a stale ATTACK command shouldn't be able to slip through either. After `if target != null:`:

```gdscript
		if not GameManager.pvp_enabled and target.unit_owner != null and unit_owner != null \
				and target.unit_owner.team != unit_owner.team:
			return
```

### 4c. `Lobby.tscn`

In `InfoGrid` (a 2-column grid), after `ModeBox`, add four nodes. Turn on **Access as Unique Name** for each.

| Node | Type | Settings |
|---|---|---|
| `PvpHeader` | Label | Text `PvP` |
| `PvpCheckBox` | CheckBox | Text `Player vs Player Enabled`. Connect `toggled` to `_on_pvp_check_box_toggled`. |
| `WinConditionHeader` | Label | Text `Victory` |
| `WinConditionDropdown` | OptionButton | Connect `item_selected` to `_on_win_condition_dropdown_item_selected`. |

Hiding a header together with its control keeps the grid's two columns lined up.

### 4d. `Lobby.gd`

```gdscript
const PVP_TOOLTIP := "Checked: players can attack each other's units, and score points for those kills.\n" \
	+ "Unchecked: you can't target the other player's units. You compete on score only."

const WIN_CONDITIONS := {
	MatchController.WinCondition.ANNIHILATION: {
		"name": "Annihilation",
		"tooltip": "The last team with units left wins. If time runs out, the highest score wins.",
	},
	MatchController.WinCondition.SCORE: {
		"name": "Score",
		"tooltip": "The highest score wins. The match still ends early if a team loses every unit,\nbut that team can still win on score.",
	},
}

@onready var pvp_header: Label = %PvpHeader
@onready var pvp_check_box: CheckBox = %PvpCheckBox
@onready var win_condition_header: Label = %WinConditionHeader
@onready var win_condition_dropdown: OptionButton = %WinConditionDropdown
```

In `_ready()`, after `mode_label.visible = not is_host`:

```gdscript
	# Clients see the host's choices but can't change them.
	pvp_check_box.disabled = not is_host
	win_condition_dropdown.disabled = not is_host
	pvp_check_box.tooltip_text = PVP_TOOLTIP
	pvp_header.tooltip_text = PVP_TOOLTIP
	pvp_header.mouse_filter = Control.MOUSE_FILTER_STOP   # Labels ignore the mouse, so no tooltip otherwise
```

In `_refresh()`, after `_refresh_mode_dropdown(settings.mode)`:

```gdscript
	_refresh_match_options(settings)
```

```gdscript
# --- Head-to-Head options (host only) -----------------------------------------

func _refresh_match_options(settings: Dictionary) -> void:
	var head_to_head: bool = settings.mode == MapInfo.Mode.HEAD_TO_HEAD
	var show_pvp := head_to_head and _map.score_attack   # the base map is always PvP
	pvp_header.visible = show_pvp
	pvp_check_box.visible = show_pvp
	# no_signal: a refresh must not echo back into set_pvp_enabled().
	pvp_check_box.set_pressed_no_signal(settings.get("pvp_enabled", true))

	win_condition_header.visible = head_to_head
	win_condition_dropdown.visible = head_to_head
	if win_condition_dropdown.item_count == 0:
		for condition in WIN_CONDITIONS:
			win_condition_dropdown.add_item(WIN_CONDITIONS[condition].name, condition)
			var index := win_condition_dropdown.get_item_index(condition)
			win_condition_dropdown.set_item_tooltip(index, WIN_CONDITIONS[condition].tooltip)
	var selected: int = settings.get("win_condition", MatchController.WinCondition.ANNIHILATION)
	win_condition_dropdown.select(win_condition_dropdown.get_item_index(selected))
	win_condition_dropdown.tooltip_text = WIN_CONDITIONS[selected].tooltip

func _on_pvp_check_box_toggled(pressed: bool) -> void:
	NetworkManager.set_pvp_enabled(pressed)

func _on_win_condition_dropdown_item_selected(index: int) -> void:
	NetworkManager.set_win_condition(win_condition_dropdown.get_item_id(index))
```

`select()` doesn't emit `item_selected`, so the refresh can't loop back into the setter, the same as the mode dropdown.

**Tooltips on a disabled control** still show in Godot 4, so the client can read what the host picked.

### 4e. Test

Add to `tests/unit/test_lobby.gd` (whatever helper it uses to host offline; this assumes the defaults are reachable without hosting):

```gdscript
func test_new_settings_default_to_pvp_on_and_annihilation():
	assert_true(NetworkManager.DEFAULT_MATCH_SETTINGS.pvp_enabled)
	assert_eq(NetworkManager.DEFAULT_MATCH_SETTINGS.win_condition, MatchController.WinCondition.ANNIHILATION)
```

The behaviour itself is covered by the `click_target_type` tests in the spawning notes. Check the checkbox on two instances: unchecked, right-clicking the other player's unit walks there, and neither side's units start a fight.

---

## Part 5: HUD

### 5a. Kill counter: `ui/KillCounterLabel.gd` + `.tscn`

A `Label` scene like `MatchTimerLabel.tscn` (same font settings), placed in `Player.tscn`'s `CanvasLayer` just under the timer.

```gdscript
extends Label

# "Kills 127 / 500", under the match timer. Hidden on maps with no kill target.
var _kill_target := 0

func _ready() -> void:
	visible = false

func set_match_controller(match_controller: MatchController) -> void:
	_kill_target = match_controller.kill_target
	visible = _kill_target > 0
	match_controller.neutral_kills_changed.connect(_show)
	_show(match_controller.neutral_kills)

func _show(kills: int) -> void:
	text = "Kills %d / %d" % [kills, _kill_target]
```

### 5b. Head-to-Head scores: `ui/TeamScores.gd` + `.tscn`

A `RichTextLabel` (so each team's name can be in its color), top-right under the score HUD. In the inspector: **BBCode Enabled** on, **Fit Content** on, **Scroll Active** off, **Mouse Filter** Ignore.

```gdscript
extends RichTextLabel

# Head-to-Head: every team's score, so you know who's ahead. Scores change through RPCs
# that don't tell this node, so it polls a few times a second.
const REFRESH_INTERVAL := 0.25

var _time := 0.0

func _ready() -> void:
	visible = false

func set_match_controller(match_controller: MatchController) -> void:
	visible = match_controller.is_pvp()

func _process(delta: float) -> void:
	if not visible:
		return
	_time += delta
	if _time < REFRESH_INTERVAL:
		return
	_time = 0.0
	var lines: PackedStringArray = []
	for team_id in GameManager.Teams:
		var team: Dictionary = GameManager.Teams[team_id]
		if not is_instance_valid(team.score_manager):
			continue
		lines.append("[color=#%s]%s[/color]  %08d" % [
			_team_color(team).to_html(false), _team_name(team), team.score_manager.score])
	text = "\n".join(lines)

func _team_name(team: Dictionary) -> String:
	var names: PackedStringArray = []
	for player in team.players:
		if not is_instance_valid(player):
			continue
		var info: Dictionary = GameManager.Players.get(player.network_id, {})
		names.append(info.get("name", "Player %d" % (player.player_id + 1)))
	return " + ".join(names)

func _team_color(team: Dictionary) -> Color:
	for player in team.players:
		if is_instance_valid(player):
			var option := PlayerColorRegistry.get_option(player.player_color)
			if option != null:
				return option.material.get_shader_parameter("base_color")
	return Color.WHITE
```

The score shown is the banked score, without a combo still running. The end screen's number includes the combo payout, so they can differ by the open combo at the end. That's expected.

### 5c. `Player.gd`

```gdscript
@onready var kill_counter_label = $CanvasLayer/KillCounterLabel
@onready var team_scores = $CanvasLayer/TeamScores
```

```gdscript
func connect_match_controller(match_controller: MatchController) -> void:
	if not is_local():
		return
	match_timer_label.set_match_controller(match_controller)
	kill_counter_label.set_match_controller(match_controller)
	team_scores.set_match_controller(match_controller)
	end_screen.set_match_controller(match_controller)   # step4_code_leaderboard.md Part 3
	match_controller.match_ended.connect(_on_match_ended)
```

Leave the `end_screen` line out until the leaderboard notes' Part 3 is in.

### 5d. Reinforcement countdown (optional)

4.1a suggested showing the next reinforcement time on the HUD. With a fixed schedule players learn it quickly, so it's optional for the MVP. If you want it: the director knows `_next_due` for each `EACH_PLAYER` wave on the host only, so it would need an RPC. Simpler: a wave's schedule is fixed, so a client can work it out from the same `SpawnWave` resources and the match timer. Leave it until a playtester asks.

---

## Part 6: No saving on score-attack maps

Two reasons, either one enough:

1. **Load rebuilds the map from `BaseMap.tscn`** plus the tilemap (`SaveLoadManager.load_from_data()`), not from `ExpeditionBridgeBounty.tscn`. The director, its waves and the spawn locations wouldn't exist after a load. Fixing that means saving the scene path and the director's state (kill count, spawn counter, every wave's next time, the shuffle bags, the seekers and rescuables).
2. **A saved run can be replayed from the middle** until it scores well, which makes the leaderboard meaningless. Arcade score attacks don't save.

So hide Save on those maps. In `PauseMenu._ready()`, after the multiplayer block:

```gdscript
	# Score attack: a save would let you retry a run from the middle, and a load
	# rebuilds the map without Bounty's director (step4_code_rules.md Part 6).
	var map_info = MapRegistry.get_map_by_scene_path(GameManager.current_map_scene_path)
	if map_info != null and map_info.score_attack:
		save_game_button.visible = false
```

Load and Restart stay. Load leaves the run for a different save; Restart starts the run again from 0:00, which is fair.

This also settles 4.1a's "Still open: save/load in single player" and 4.2's "Save the match timer": the timer only matters on a map with a time limit, and the only one you can save on is none of them. Revisit both if a campaign mission gets a timer.

---

## Part 7: Neutral bounty (4.2 item 7): checked, no change

- `Unit.deal_damage()` sets `last_attacker_team` on the target when the target is ownerless or on another team, and `Unit.is_alive()` pays the bounty to that team. Neutrals have no owner, so `attacker_team` is null when a neutral hits someone and no one gets points for a neutral's kill.
- Two players hitting the same neutral: the last hit gets the bounty. Confirmed.
- Killing the other player's units with PvP on pays their `score_bounty`, through the same path. A rescued Deathknight is worth 5,000 to whoever kills it.
