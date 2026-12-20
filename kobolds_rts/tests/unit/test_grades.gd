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

func test_grade_ignores_how_the_match_ended():
	# Grades only see the score. An A-rank run that died is still an A.
	assert_eq(Grades.grade_for(350, THRESHOLDS, false), "A")
