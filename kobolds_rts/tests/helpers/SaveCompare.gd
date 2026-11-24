class_name SaveCompare
extends RefCounted

# Loading re-adds nodes and we wait a couple of physics frames, so positions can move a hair.
const POSITION_TOLERANCE := 0.01
const FLOAT_TOLERANCE := 0.05     # e.g. combo_time_left counts down during those frames
# Keys that are expected to differ after a load.
const IGNORED_KEYS := ["timestamp"]   # command input time, meaningless after a load
# explored_cells alone can produce hundreds of lines. Show enough to diagnose, not a wall.
const MAX_REPORTED := 25

static func assert_same(test: GutTest, before: Dictionary, after: Dictionary) -> void:
	var differences: Array[String] = []
	_compare(before, after, "save", differences)
	if differences.is_empty():
		test.pass_test("save data survived the round trip")
	else:
		var shown := differences.slice(0, MAX_REPORTED)
		var more := differences.size() - shown.size()
		var message := "%d difference(s) after save → load → save:\n  %s" % [differences.size(), "\n  ".join(shown)]
		if more > 0:
			message += "\n  ... and %d more" % more
		test.fail_test(message)

static func _compare(a, b, path: String, out: Array[String]) -> void:
	if a == b:
		return

	# Numbers: compare by value, so 0 and 0.0 aren't reported as different.
	if _is_number(a) and _is_number(b):
		if absf(a - b) > FLOAT_TOLERANCE:
			out.append("%s: %s != %s" % [path, a, b])
		return

	if typeof(a) != typeof(b):
		out.append("%s: %s (%s) != %s (%s)" % [path, a, type_string(typeof(a)), b, type_string(typeof(b))])
		return

	match typeof(a):
		TYPE_DICTIONARY:
			for key in a.keys():
				if key in IGNORED_KEYS:
					continue
				if not b.has(key):
					out.append("%s.%s: missing after load" % [path, key])
				else:
					_compare(a[key], b[key], "%s.%s" % [path, key], out)
			for key in b.keys():
				if not a.has(key) and not key in IGNORED_KEYS:
					out.append("%s.%s: only exists after load" % [path, key])
		TYPE_ARRAY:
			if a.size() != b.size():
				out.append("%s: size %d != %d" % [path, a.size(), b.size()])
				return
			for i in a.size():
				_compare(a[i], b[i], "%s[%d]" % [path, i], out)
		TYPE_VECTOR2:
			if a.distance_to(b) > POSITION_TOLERANCE:
				out.append("%s: %s != %s" % [path, a, b])
		_:
			out.append("%s: %s != %s" % [path, a, b])

static func _is_number(value) -> bool:
	return typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT
