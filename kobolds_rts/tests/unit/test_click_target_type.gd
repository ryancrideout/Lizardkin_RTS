extends GutTest

# CommandIssuer.click_target_type(): what a click with a command armed does to the unit under it.
# The cursor uses the same function, so these also pin what the cursor shows.

const LIZARDKIN := "res://src/units/lizardkin/Lizardkin.tscn"
const MY_TEAM := 0

# Stands in for a Player. click_target_type() only reads .team.
class FakeOwner:
	var team := 0
	func _init(t: int) -> void:
		team = t

var own_unit: Unit
var enemy_unit: Unit
var ownerless_unit: Unit

func before_each():
	own_unit = autofree(load(LIZARDKIN).instantiate())
	own_unit.unit_owner = FakeOwner.new(MY_TEAM)
	enemy_unit = autofree(load(LIZARDKIN).instantiate())
	enemy_unit.unit_owner = FakeOwner.new(1)
	ownerless_unit = autofree(load(LIZARDKIN).instantiate())
	ownerless_unit.unit_owner = null

func _type(armed: Command.Type, target: Unit) -> Command.Type:
	return CommandIssuer.click_target_type(armed, target, MY_TEAM)

func test_no_unit_under_click_is_a_ground_click():
	assert_eq(_type(Command.Type.NONE, null), Command.Type.NONE)
	assert_eq(_type(Command.Type.ATTACK_MOVE, null), Command.Type.NONE)

func test_right_click_enemy_attacks():
	assert_eq(_type(Command.Type.NONE, enemy_unit), Command.Type.ATTACK)

func test_right_click_own_unit_follows():
	assert_eq(_type(Command.Type.NONE, own_unit), Command.Type.FOLLOW)

func test_ownerless_unit_counts_as_enemy():
	assert_eq(_type(Command.Type.NONE, ownerless_unit), Command.Type.ATTACK)

func test_attack_move_locks_onto_any_unit():
	assert_eq(_type(Command.Type.ATTACK_MOVE, enemy_unit), Command.Type.ATTACK)
	assert_eq(_type(Command.Type.ATTACK_MOVE, own_unit), Command.Type.ATTACK, "attack-move can target your own units")

func test_move_and_patrol_ignore_units():
	for armed in [Command.Type.MOVE, Command.Type.PATROL]:
		assert_eq(_type(armed, enemy_unit), Command.Type.NONE, "%s over an enemy" % armed)
		assert_eq(_type(armed, own_unit), Command.Type.NONE, "%s over your own unit" % armed)

func test_rescuable_is_never_a_target():
	ownerless_unit.rescuable = true
	assert_eq(CommandIssuer.click_target_type(Command.Type.NONE, ownerless_unit, MY_TEAM), Command.Type.NONE)
	assert_eq(CommandIssuer.click_target_type(Command.Type.ATTACK_MOVE, ownerless_unit, MY_TEAM), Command.Type.NONE)

func test_pvp_off_other_player_is_ground():
	GameManager.pvp_enabled = false
	assert_eq(CommandIssuer.click_target_type(Command.Type.NONE, enemy_unit, MY_TEAM), Command.Type.NONE)
	assert_eq(CommandIssuer.click_target_type(Command.Type.ATTACK_MOVE, enemy_unit, MY_TEAM), Command.Type.NONE)
	GameManager.pvp_enabled = true

func test_pvp_off_neutrals_are_still_enemies():
	GameManager.pvp_enabled = false
	assert_eq(CommandIssuer.click_target_type(Command.Type.NONE, ownerless_unit, MY_TEAM), Command.Type.ATTACK)
	GameManager.pvp_enabled = true
