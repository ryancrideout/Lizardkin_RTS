extends Node

class_name Grades

# Rank letters, worst to best. SSS is special: only reaching the map's kill target gives it.
const LETTERS := ["D", "C", "B", "A", "S", "SS", "SSS"]

# thresholds: the lowest score for C, B, A, S and SS, low to high (MapInfo.grade_thresholds).
# Score alone sets the rank, even when every unit was lost: an A run that overreached and
# died still earned the A. D just means below the C threshold.
# kill_target_reached: SSS. EndScreen never passes true for Head-to-Head.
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
