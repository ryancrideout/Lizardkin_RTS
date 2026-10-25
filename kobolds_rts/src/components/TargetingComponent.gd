extends Node

class_name TargetingComponent

# --- Melee crowd behaviour ---
# How many melee attackers fit around one target before it counts as "full".
# NOTE: Ranged units (future) should probably skip the slot penalty.
const MELEE_SLOTS := 4
# A full target scores this many pixels "farther away" per extra attacker, so
# back ranks pick open enemies along the line and on the flanks instead.
const FULL_TARGET_PENALTY := 48.0
# Only switch targets when the new one scores at least this much better.
const RETARGET_MARGIN := 16.0

# How many units currently have this unit as their target.
var attackers_count := 0

# Every assignment goes through this setter so the target's attackers_count
# stays correct, no matter which code path sets or clears it.
var _target_ref: WeakRef = null:
	set(value):
		var old_target = _target_ref.get_ref() if _target_ref != null else null
		if old_target != null:
			old_target.targeting.attackers_count -= 1
		_target_ref = value
		var new_target = _target_ref.get_ref() if _target_ref != null else null
		if new_target != null:
			new_target.targeting.attackers_count += 1

@onready var unit: Unit = get_parent()

func set_target(target) -> void:
	_target_ref = weakref(target)

func clear_target() -> void:
	_target_ref = null

# Returns the current target, or null if there isn't one or it has been freed.
func get_target():
	if _target_ref == null:
		return null
	var target = _target_ref.get_ref()
	if not is_instance_valid(target):
		return null
	return target

func target_within_range() -> bool:
	var target = get_target()
	return target != null and target.position.distance_to(unit.position) < unit.attack_range

func closest_enemy():
	var closest = null
	var closest_distance := INF
	for target in unit.vision.possible_targets:
		if not is_instance_valid(target) or target.is_dying():
			continue
		var distance := unit.position.distance_squared_to(target.position)
		if distance < closest_distance:
			closest_distance = distance
			closest = target
	return closest

func closest_enemy_within_range():
	var enemy = closest_enemy()
	if enemy != null and enemy.position.distance_to(unit.position) < unit.attack_range:
		return enemy
	return null

# Like closest_enemy(), but avoids enemies that already have a full ring of
# melee attackers, so units spread along the front instead of queueing.
func best_enemy_target():
	var best = null
	var best_score := INF
	for target in unit.vision.possible_targets:
		if not is_instance_valid(target) or target.is_dying():
			continue
		var score := _score(target)
		if score < best_score:
			best_score = score
			best = target
	return best

func _score(target) -> float:
	var score := unit.position.distance_to(target.position)
	var attackers: int = target.targeting.attackers_count
	# Don't count ourselves as crowding our own target.
	if get_target() == target:
		attackers -= 1
	if attackers >= MELEE_SLOTS:
		score += FULL_TARGET_PENALTY * (attackers - MELEE_SLOTS + 1)
	return score

# Called every tick while ENGAGING: switch to a better (less crowded / closer)
# enemy if there is one, with a margin so units don't flip-flop.
func reconsider_target() -> void:
	var current = get_target()
	var best = best_enemy_target()
	if best == null or best == current:
		return
	if current == null or _score(best) < _score(current) - RETARGET_MARGIN:
		set_target(best)

func _exit_tree() -> void:
	# Give back our slot on the target so its attackers_count doesn't leak.
	clear_target()
