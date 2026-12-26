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
	return "%s | %s | %d" % [map_info.scene_path.get_file().get_basename(), kind, player_count]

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
