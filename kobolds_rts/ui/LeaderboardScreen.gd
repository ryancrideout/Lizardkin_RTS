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
