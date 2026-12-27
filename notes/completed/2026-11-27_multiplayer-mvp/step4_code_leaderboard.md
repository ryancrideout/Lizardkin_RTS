# Step 4 Code Notes, Part C: Rank Grades and the Leaderboard (2026-12-18)

**Branch:** `expedition_bridge_mvp`, or its own small branch right after it.
**Covers:** rank grades on the end screen and the Leaderboard screen from the title screen (dev, 2026-12-18). The design is `high_scores.md`; this file is the code.
**Needs first:** `step4_code_rules.md` Parts 1, 3 and 5c (`MapInfo.score_attack`, `grade_thresholds`, `MatchController.players_at_start`, `EndReason.KILL_TARGET_REACHED`, and `Player` handing the controller to the end screen).
**Other code notes:** `step4_code_spawning.md`, `step4_code_rules.md`.

---

## Part 0: What changed from `high_scores.md`

- **Renamed "High Scores" to "Leaderboard"** (dev's word). The title screen button says Leaderboard. The class that stores scores keeps the plain name `HighScores`, because that's what it holds.
- **A Grade column.** Each entry stores the grade it earned, so the table doesn't change if the thresholds are retuned later.
- **Grades are on every Bounty end screen**, Head-to-Head included. Only PvE runs go on the leaderboard, as planned.
- Everything else in `high_scores.md` stands: one table per board (map, kind, player count), top 10, arcade initials, a local JSON file, a rules version.

---

## Part 1: Grades

`src/high_scores/Grades.gd`:

```gdscript
class_name Grades

# Rank letters, worst to best. SSS is special: only reaching the map's kill target gives it.
const LETTERS := ["D", "C", "B", "A", "S", "SS", "SSS"]

# thresholds: the lowest score for C, B, A, S and SS, low to high (MapInfo.grade_thresholds).
# Returns "" when the map has no grades.
static func grade_for(score: int, thresholds: Array[int], kill_target_reached: bool) -> String:
	if thresholds.is_empty():
		return ""
	if kill_target_reached:
		return "SSS"
	var grade: String = LETTERS[0]
	for i in mini(thresholds.size(), LETTERS.size() - 2):
		if score >= thresholds[i]:
			grade = LETTERS[i + 1]
	return grade
```

**Setting the thresholds.** The placeholders in `ExpeditionBridgeBounty.tres` (`[10000, 25000, 50000, 90000, 150000]`) are guesses. After the wave list settles, play three solo runs and:

- B = a solid, ordinary run of yours.
- S = your best run.
- SS = clearly better than your best. You built the game, so a player who beats you has earned it.
- A sits between B and S, C a bit under B.

Grades are by score, so they're comparable only for the same rules. When you bump `HighScores.RULES_VERSION`, revisit the thresholds too.

---

## Part 2: `HighScores`, the stored tables

`src/high_scores/HighScores.gd`. Not an autoload: only the end screen and the leaderboard screen use it, once each.

```gdscript
class_name HighScores
extends RefCounted

# Local top-10 tables, one per board. Saved as JSON in user://, apart from save games.
# Plan: high_scores.md. Bump RULES_VERSION when a scoring change makes old scores unfair:
# old boards are then ignored, and replaced on the next save.
const RULES_VERSION := 1
const MAX_ENTRIES := 10
const DEFAULT_PATH := "user://high_scores.json"

var path: String
var _data: Dictionary

func _init(file_path := DEFAULT_PATH) -> void:
	path = file_path
	_load()

# "ExpeditionBridgeBounty|solo|1". Scores are only comparable on the same map, with the
# same kind of match and the same number of players.
static func board_key(map_info: MapInfo, kind: String, player_count: int) -> String:
	return "%s|%s|%d" % [map_info.scene_path.get_file().get_basename(), kind, player_count]

# "solo", "coop" or "archon". "" for a match that doesn't go on a board (Head-to-Head).
static func match_kind() -> String:
	if GameManager.get_game_type() != GameManager.MULTI_PLAYER:
		return "solo"
	match NetworkManager.match_settings.get("mode", MapInfo.Mode.HEAD_TO_HEAD):
		MapInfo.Mode.CO_OP:
			return "coop"
		MapInfo.Mode.ARCHON:
			return "archon"
	return ""

static func ordinal(rank: int) -> String:
	match rank:
		1:
			return "1ST"
		2:
			return "2ND"
		3:
			return "3RD"
	return "%dTH" % rank

static func default_initials(player_name: String) -> String:
	var initials := player_name.strip_edges().to_upper().substr(0, 3)
	return initials if not initials.is_empty() else "AAA"

func load_board(key: String) -> Array:
	return _data.boards.get(key, [])

# The 0-based rank this score would get, or -1 if it doesn't make the table. Equal scores
# go below the older entry: you have to beat a score, not match it (the arcade rule).
func qualifies(key: String, score: int) -> int:
	if score <= 0:
		return -1
	var board := load_board(key)
	for i in board.size():
		if score > board[i].score:
			return i
	return board.size() if board.size() < MAX_ENTRIES else -1

# Inserts the entry, keeps the top MAX_ENTRIES and saves. Returns its 0-based rank, or -1.
func submit(key: String, entry: Dictionary) -> int:
	var rank := qualifies(key, entry.score)
	if rank == -1:
		return -1
	var board := load_board(key).duplicate()
	board.insert(rank, entry)
	if board.size() > MAX_ENTRIES:
		board.resize(MAX_ENTRIES)
	_data.boards[key] = board
	_save()
	return rank

# A missing, broken or older file means "no scores yet". Never crash a menu over it.
func _load() -> void:
	_data = {"rules_version": RULES_VERSION, "boards": {}}
	if not FileAccess.file_exists(path):
		return
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return
	# JSON.new().parse() reports a broken file through its return value. The static
	# JSON.parse_string() also prints an engine error, which GUT counts as a failure.
	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK:
		return
	var parsed = json.data
	if not parsed is Dictionary or not parsed.get("boards") is Dictionary:
		return
	# JSON numbers come back as floats; 1.0 == 1 is true.
	if parsed.get("rules_version") != RULES_VERSION:
		return
	_data = parsed

func _save() -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_warning("Couldn't write %s: %s" % [path, error_string(FileAccess.get_open_error())])
		return
	file.store_string(JSON.stringify(_data, "\t"))
```

**An entry:**

```json
{ "initials": "RYN", "score": 48210, "grade": "A", "date": "2026-12-20", "players": ["Ryan"] }
```

Scores come back from JSON as floats. Everything that shows one goes through `int()` or `%08d`, so it never prints `48210.0`.

**Web build:** `user://` is stored in the browser (IndexedDB), so the leaderboard survives a page reload on itch.io. It's per browser, like a save file.

---

## Part 3: The end screen

### 3a. `EndScreen.tscn`

In `CenterContainer/VBoxContainer`, between `ScoreLabel` and `BackButton`, add:

| Node | Type | Settings |
|---|---|---|
| `GradeLabel` | Label | Big font, centered. |
| `NewHighScoreLabel` | Label | Centered, gold (`#FFD700`). |
| `InitialsBox` | HBoxContainer | Alignment: center. |
| `InitialsBox/InitialsEdit` | LineEdit | `max_length = 3`, `custom_minimum_size.x = 60`, Alignment: center. Connect `text_changed` to `_on_initials_edit_text_changed`, `text_submitted` to `_on_initials_submitted`. |
| `InitialsBox/SaveButton` | Button | Text `Save`. Connect `pressed` to `_on_initials_submitted`. |

### 3b. `EndScreen.gd`

The whole file, with `REASON_TEXT` from `step4_code_rules.md` Part 3b:

```gdscript
extends Control

const REASON_TEXT := {
	MatchController.EndReason.LAST_TEAM_STANDING: "Last team standing",
	MatchController.EndReason.NEUTRALS_CLEARED: "All neutrals defeated",
	MatchController.EndReason.PLAYERS_ELIMINATED: "All units lost",
	MatchController.EndReason.TIME_UP: "Time's up",
	MatchController.EndReason.KILL_TARGET_REACHED: "Bounty complete",
	MatchController.EndReason.TEAM_WIPED_OUT: "A team lost every unit. Highest score wins",
}

@onready var headline_label: Label = $CenterContainer/VBoxContainer/HeadlineLabel
@onready var reason_label: Label = $CenterContainer/VBoxContainer/ReasonLabel
@onready var score_label: Label = $CenterContainer/VBoxContainer/ScoreLabel
@onready var grade_label: Label = $CenterContainer/VBoxContainer/GradeLabel
@onready var new_high_score_label: Label = $CenterContainer/VBoxContainer/NewHighScoreLabel
@onready var initials_box: HBoxContainer = $CenterContainer/VBoxContainer/InitialsBox
@onready var initials_edit: LineEdit = $CenterContainer/VBoxContainer/InitialsBox/InitialsEdit
@onready var back_button: Button = $CenterContainer/VBoxContainer/BackButton

var _match_controller: MatchController = null
var _high_scores: HighScores = null
var _board_key := ""
var _pending_entry := {}
var _saved_rank := -1

func _ready() -> void:
	visible = false
	grade_label.visible = false
	new_high_score_label.visible = false
	initials_box.visible = false

# Player.connect_match_controller() calls this (step4_code_rules.md Part 5c).
func set_match_controller(match_controller: MatchController) -> void:
	_match_controller = match_controller

func show_result(reason: int, winning_team: int, my_team: int, is_pvp: bool, my_score: int) -> void:
	headline_label.text = headline(reason, winning_team, my_team, is_pvp)
	reason_label.text = REASON_TEXT.get(reason, "")
	score_label.text = "Score %08d" % my_score   # 8 digits, like the score HUD
	var map_info := _map_info()
	var grade := ""
	if map_info != null and map_info.score_attack:
		grade = Grades.grade_for(my_score, map_info.grade_thresholds,
			reason == MatchController.EndReason.KILL_TARGET_REACHED)
	grade_label.text = "Rank %s" % grade
	grade_label.visible = grade != ""
	visible = true
	if grade != "" and not is_pvp:
		_offer_high_score(map_info, my_score, grade)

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

# --- Leaderboard ---------------------------------------------------------------

func _offer_high_score(map_info: MapInfo, score: int, grade: String) -> void:
	var kind := HighScores.match_kind()
	if kind == "":
		return
	# Lobby size at the start, so a partner who dropped out doesn't move the score to the solo board.
	var player_count: int = _match_controller.players_at_start if _match_controller != null \
		else GameManager.Players.size()
	_board_key = HighScores.board_key(map_info, kind, player_count)
	_high_scores = HighScores.new()
	var rank := _high_scores.qualifies(_board_key, score)
	if rank == -1:
		return
	_pending_entry = {
		"score": score,
		"grade": grade,
		"date": Time.get_date_string_from_system(),
		"players": _player_names(),
	}
	new_high_score_label.text = "NEW HIGH SCORE!  %s" % HighScores.ordinal(rank + 1)
	new_high_score_label.visible = true
	initials_edit.text = HighScores.default_initials(OptionsManager.player_name)
	initials_box.visible = true
	# Initials first, like an arcade cabinet. Back comes back once they're saved.
	back_button.disabled = true
	initials_edit.grab_focus()
	initials_edit.select_all()

func _on_initials_edit_text_changed(new_text: String) -> void:
	var upper := new_text.to_upper()
	if upper != new_text:
		var caret := initials_edit.caret_column
		initials_edit.text = upper
		initials_edit.caret_column = caret

# LineEdit's text_submitted passes the text; the Save button passes nothing.
func _on_initials_submitted(_text := "") -> void:
	if _pending_entry.is_empty():
		return
	var initials := initials_edit.text.strip_edges().to_upper()
	_pending_entry.initials = initials if not initials.is_empty() else "???"
	_saved_rank = _high_scores.submit(_board_key, _pending_entry)
	_pending_entry = {}
	initials_box.visible = false
	back_button.disabled = false
	back_button.text = "Leaderboard"
	back_button.grab_focus()

func _player_names() -> Array:
	var names := []
	for info in GameManager.Players.values():
		names.append(info.name)
	return names

func _map_info() -> MapInfo:
	return MapRegistry.get_map_by_scene_path(GameManager.current_map_scene_path)

func _on_back_button_pressed() -> void:
	var was_multiplayer := GameManager.get_game_type() == GameManager.MULTI_PLAYER
	GameManager.is_loaded_game = false
	# Free the ScoreManagers (and their combo timers) with the old game.
	GameManager.reset_teams()
	if was_multiplayer:
		NetworkManager.leave()
	if _saved_rank != -1:
		# The arcade moment: the table, with the new row blinking.
		LeaderboardScreen.highlight(_board_key, _saved_rank)
		get_tree().change_scene_to_file(Screens.LEADERBOARD)
	elif was_multiplayer:
		get_tree().change_scene_to_file(Screens.MULTIPLAYER_MENU)
	else:
		get_tree().change_scene_to_file(Screens.TITLE)
```

**Notes:**

- **Typing initials while the camera listens for keys.** `Player._on_match_ended()` already turns off `PlayerInput`, so commands are safe. If the camera pans on WASD or the arrow keys while you type, that's `Camera.gd` reading `Input` directly; turn it off in `_on_match_ended()` the same way (`camera.set_process(false)` or its `is_paused` flag).
- **Co-Op:** each peer saves the entry in its own file, with the initials typed on that machine. Both machines record the same score, because it comes from the host's `final_scores`. The partner's name is in `players`.
- **Head-to-Head** gets a grade but no leaderboard prompt (`is_pvp`).
- **Defeat still records.** Losing every unit ends the run; the score you had is still your score, as in Mercenaries.

---

## Part 4: The Leaderboard screen

### 4a. `ui/LeaderboardScreen.tscn`

A `Control` root (full rect) called `LeaderboardScreen`, with:

| Node | Type | Settings |
|---|---|---|
| `TitleLabel` | Label | Text `LEADERBOARD`, big, centered at the top. |
| `BoardDropdown` | OptionButton | Unique name. Centered under the title. Connect `item_selected` to `_on_board_dropdown_item_selected`. |
| `Table` | GridContainer | Unique name. `columns = 5`, centered. Theme override `h_separation = 24`. |
| `BackButton` | Button | Text `Back`, bottom-left like the other screens. Connect `pressed` to `_on_back_button_pressed`. |

A monospace font on `Table` makes the score column line up. Any pixel font with even widths works; the default font is fine to start.

### 4b. `ui/LeaderboardScreen.gd`

```gdscript
extends Control

class_name LeaderboardScreen

const HEADERS := ["RANK", "NAME", "SCORE", "GRADE", "DATE"]
const HEADER_COLOR := Color(0.7, 0.7, 0.7)
const RANK_COLORS := {0: Color(1.0, 0.84, 0.0), 1: Color(0.78, 0.78, 0.85), 2: Color(0.8, 0.5, 0.2)}
const KIND_NAMES := {"solo": "Solo", "coop": "Co-Op", "archon": "Archon"}

# Set by the end screen just before it switches here, so the new row blinks.
static var _highlight_key := ""
static var _highlight_rank := -1

@onready var board_dropdown: OptionButton = %BoardDropdown
@onready var table: GridContainer = %Table

var _boards: Array = []   # [{ "key": String, "title": String }]
var _high_scores := HighScores.new()

static func highlight(key: String, rank: int) -> void:
	_highlight_key = key
	_highlight_rank = rank

func _ready() -> void:
	_boards = _all_boards()
	if _boards.is_empty():
		board_dropdown.add_item("No leaderboards yet")
		board_dropdown.disabled = true
		return
	var start := 0
	for i in _boards.size():
		board_dropdown.add_item(_boards[i].title)
		if _boards[i].key == _highlight_key:
			start = i
	board_dropdown.select(start)
	_show_board(start)

# Every board a score-attack map can have, in a fixed order: solo, then Co-Op and Archon
# by player count. Listed even when empty, so players see what there is to fill.
func _all_boards() -> Array:
	var boards := []
	for map in MapRegistry.maps:
		if not map.score_attack:
			continue
		if map.min_players <= 1:
			boards.append(_board(map, "solo", 1))
		for count in range(2, map.max_players + 1):
			if map.supported_modes.has(MapInfo.Mode.CO_OP):
				boards.append(_board(map, "coop", count))
			if map.supported_modes.has(MapInfo.Mode.ARCHON):
				boards.append(_board(map, "archon", count))
	return boards

func _board(map: MapInfo, kind: String, count: int) -> Dictionary:
	var title := "%s - %s" % [map.display_name, KIND_NAMES[kind]]
	if kind != "solo":
		title += " %dP" % count
	return {"key": HighScores.board_key(map, kind, count), "title": title}

func _show_board(index: int) -> void:
	for child in table.get_children():
		table.remove_child(child)
		child.queue_free()
	for header in HEADERS:
		table.add_child(_cell(header, HEADER_COLOR))
	var key: String = _boards[index].key
	var board := _high_scores.load_board(key)
	for rank in HighScores.MAX_ENTRIES:
		var entry: Dictionary = board[rank] if rank < board.size() else {}
		var color: Color = RANK_COLORS.get(rank, Color.WHITE)
		var texts := [
			HighScores.ordinal(rank + 1),
			entry.get("initials", "---"),
			"%08d" % int(entry.get("score", 0)),
			entry.get("grade", "-"),
			_short_date(entry.get("date", "")),
		]
		var blink := key == _highlight_key and rank == _highlight_rank
		for text in texts:
			var label := _cell(text, color)
			table.add_child(label)
			if blink:
				_blink(label)

func _cell(text: String, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_color_override("font_color", color)
	return label

# "2026-12-20" -> "12/20". Empty rows show "--/--".
func _short_date(date: String) -> String:
	if date.length() < 10:
		return "--/--"
	return date.substr(5, 5).replace("-", "/")

func _blink(label: Label) -> void:
	# Bound to the label, so it stops when the label is freed (board switch, leaving).
	var tween := label.create_tween().set_loops()
	tween.tween_property(label, "modulate:a", 0.25, 0.4)
	tween.tween_property(label, "modulate:a", 1.0, 0.4)

func _on_board_dropdown_item_selected(index: int) -> void:
	_show_board(index)

func _on_back_button_pressed() -> void:
	highlight("", -1)   # the blink is for this visit only
	get_tree().change_scene_to_file(Screens.TITLE)
```

**`static var`** needs Godot 4.1+. The project is on 4.6, so fine.

### 4c. Title screen and `Screens`

In `ui/multiplayer/Screens.gd`:

```gdscript
const LEADERBOARD := "res://ui/LeaderboardScreen.tscn"
```

In `TitleScreen.tscn`, add a `LeaderboardButton` (text `Leaderboard`) between Multiplayer and Options, and connect it:

```gdscript
func _on_leaderboard_pressed() -> void:
	get_tree().change_scene_to_file(Screens.LEADERBOARD)
```

---

## Part 5: Tests

### `tests/unit/test_grades.gd`

```gdscript
extends GutTest

const THRESHOLDS: Array[int] = [100, 200, 300, 400, 500]

func test_no_thresholds_no_grade():
	assert_eq(Grades.grade_for(999, [] as Array[int], false), "")

func test_below_c_is_d():
	assert_eq(Grades.grade_for(99, THRESHOLDS, false), "D")

func test_exactly_on_a_threshold_gets_it():
	assert_eq(Grades.grade_for(100, THRESHOLDS, false), "C")
	assert_eq(Grades.grade_for(300, THRESHOLDS, false), "A")

func test_top_threshold_is_ss():
	assert_eq(Grades.grade_for(1000000, THRESHOLDS, false), "SS")

func test_kill_target_is_sss():
	assert_eq(Grades.grade_for(0, THRESHOLDS, true), "SSS")
```

### `tests/unit/test_high_scores.gd`

```gdscript
extends GutTest

const PATH := "user://test_high_scores.json"
const KEY := "TestMap|solo|1"

func before_each():
	_delete()

func after_each():
	_delete()

func _delete() -> void:
	if FileAccess.file_exists(PATH):
		DirAccess.remove_absolute(PATH)

func _entry(score: int, initials := "AAA") -> Dictionary:
	return {"initials": initials, "score": score, "grade": "B", "date": "2026-12-20", "players": ["Test"]}

func test_missing_file_is_empty():
	assert_eq(HighScores.new(PATH).load_board(KEY), [])

func test_only_ten_stay():
	var scores := HighScores.new(PATH)
	for i in 11:
		scores.submit(KEY, _entry(100 + i))
	var board := scores.load_board(KEY)
	assert_eq(board.size(), 10)
	assert_eq(int(board[0].score), 110)
	assert_eq(int(board[9].score), 101)

func test_lower_than_tenth_does_not_qualify():
	var scores := HighScores.new(PATH)
	for i in 10:
		scores.submit(KEY, _entry(100 + i))
	assert_eq(scores.qualifies(KEY, 100), -1)
	assert_eq(scores.qualifies(KEY, 50), -1)

func test_tie_goes_below_the_older_entry():
	var scores := HighScores.new(PATH)
	scores.submit(KEY, _entry(500, "OLD"))
	assert_eq(scores.submit(KEY, _entry(500, "NEW")), 1)
	assert_eq(scores.load_board(KEY)[0].initials, "OLD")

func test_zero_never_qualifies():
	assert_eq(HighScores.new(PATH).qualifies(KEY, 0), -1)

func test_survives_a_reload():
	HighScores.new(PATH).submit(KEY, _entry(321))
	assert_eq(int(HighScores.new(PATH).load_board(KEY)[0].score), 321)

func test_broken_file_is_empty():
	var file := FileAccess.open(PATH, FileAccess.WRITE)
	file.store_string("{ not json")
	file.close()
	assert_eq(HighScores.new(PATH).load_board(KEY), [])

func test_older_rules_version_is_ignored():
	var file := FileAccess.open(PATH, FileAccess.WRITE)
	file.store_string(JSON.stringify({"rules_version": HighScores.RULES_VERSION - 1,
		"boards": {KEY: [_entry(999)]}}))
	file.close()
	assert_eq(HighScores.new(PATH).load_board(KEY), [])

func test_ordinals():
	assert_eq(HighScores.ordinal(1), "1ST")
	assert_eq(HighScores.ordinal(2), "2ND")
	assert_eq(HighScores.ordinal(3), "3RD")
	assert_eq(HighScores.ordinal(10), "10TH")

func test_default_initials():
	assert_eq(HighScores.default_initials("ryan"), "RYA")
	assert_eq(HighScores.default_initials("  "), "AAA")
```

### By hand

- Solo Bounty: finish a run, type initials, Save, Back opens the leaderboard on the Solo board with the row blinking. Back again goes to the title screen.
- A second, lower run that still makes the table lands in the right place.
- Co-Op: both peers get the prompt, each saves on its own machine, the board is "Co-Op 2P".
- Head-to-Head on Bounty: grade shown, no prompt.
- Delete `user://high_scores.json` while the game is closed: the leaderboard shows empty rows, no errors.
