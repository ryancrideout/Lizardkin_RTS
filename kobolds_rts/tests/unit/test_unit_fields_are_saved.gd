extends GutTest

# Unit.gd vars that ARE saved, under the same name, as keys in SaveLoadManager.unit_data.
# (unit_data also has keys like current_health and state that live on components,
# not on Unit itself. Those aren't listed here.)

# Unit.gd vars that are deliberately NOT saved, with the reason. Adding a new var to
# Unit.gd makes this test fail until it's either saved or added here.
const NOT_SAVED := {
	"unit_owner": "rebuilt from player_id by BaseMap.set_unit_owner()",
	"stats": "comes from the unit's scene",
	"target_max": "constant-like tuning value",
	"previous_distance_to_target": "transient steering state",
	"movement_group": "rebuilt for selected units by BaseMap._set_movement_groups()",
	"attack_range": "derived from stats",
	"damage": "derived from stats",
	"movement_speed": "derived from stats",
	"score_bounty": "derived from stats",
	"load_state": "only used during a load",
	"_chase_repath_cooldown": "transient steering state",
	"_chase_repath_phase": "transient steering state",
	"_chase_path_target": "transient steering state",
	"_blocked_time": "transient steering state",
	"_sidestep_time_left": "transient steering state",
	"_sidestep_side": "transient steering state",
	"_target_flash_tween": "visual only",
	"net_position": "multiplayer only (host -> client position sync); MP has no save/load",
	"_has_net_position": "multiplayer only (host -> client position sync); MP has no save/load",
	# @onready node references: part of the unit's scene, never saved.
	"stop_timer": "node ref", "movement_command_timer": "node ref", "sprite": "node ref",
	"animation_player": "node ref", "state_machine": "node ref", "animation_controller": "node ref",
	"health_component": "node ref", "collision_shape": "node ref", "navigation_agent": "node ref",
	"rays": "node ref", "ray_front": "node ref", "multiplayer_synchronizer": "node ref",
	"vision": "node ref", "targeting": "node ref",
	"rescuable": "only spawned on score-attack maps, which can't be saved (step4_code_rules.md Part 6)",
}

func test_every_unit_var_is_saved_or_explicitly_skipped():
	var script: Script = load("res://src/units/Unit.gd")
	var unaccounted: Array[String] = []
	for property in script.get_script_property_list():
		if not (property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		var property_name: String = property.name
		if SaveLoadManager.unit_data.has(property_name) or NOT_SAVED.has(property_name):
			continue
		unaccounted.append(property_name)
	assert_true(unaccounted.is_empty(),
		"Unit vars that are neither in SaveLoadManager.unit_data nor in NOT_SAVED: %s" % [unaccounted])
