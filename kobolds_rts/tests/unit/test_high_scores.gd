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
