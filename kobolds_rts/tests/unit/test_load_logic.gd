extends GutTest

const UNIT_SCENES := [
	"res://src/units/lizardkin/Lizardkin.tscn",
	"res://src/units/deathknight/Deathknight.tscn",
	"res://src/units/lizardkin_scout/LizardkinScout.tscn",
]

func test_unit_scenes_have_stats_assigned() -> void:
	for path in UNIT_SCENES:
		var unit = load(path).instantiate()
		assert_not_null(unit.stats, "%s has no UnitData assigned to 'stats'" % path)
		unit.free()
