extends Node

class_name PlayerSelection

# Emitted after any change, with the current list. The selection panel listens to this.
signal changed(units: Array)

const DOUBLE_TAP_WINDOW_MS := 400

var units: Array[Unit] = []
var control_groups: Dictionary = {}  # slot -> Array of WeakRef
var _last_recall_time_by_group: Dictionary = {}
var _movement_group_snapshot = null

@onready var player: Player = get_parent()

func is_empty() -> bool:
	_prune()
	return units.is_empty()

func has(unit) -> bool:
	return units.has(unit)

func add(unit: Unit) -> void:
	_add_without_notify(unit)
	_notify()

func add_many(new_units: Array) -> void:
	for unit in new_units:
		_add_without_notify(unit)
	_notify()

func remove(unit: Unit) -> void:
	if not units.has(unit):
		return
	_release(unit)
	units.erase(unit)
	_notify()

func toggle(unit: Unit) -> void:
	if units.has(unit):
		remove(unit)
	else:
		add(unit)

func clear() -> void:
	for unit in units:
		_release(unit)
	units.clear()
	_notify()

func replace_with(new_units: Array) -> void:
	for unit in units:
		_release(unit)
	units.clear()
	add_many(new_units)

# Built once per selection and shared by every unit given the same order.
# Never mutated after it's built: selection changes swap in a fresh one, so
# units already moving keep the squad they were ordered with.
func get_movement_group() -> Dictionary:
	if _movement_group_snapshot == null:
		_movement_group_snapshot = {}
		for unit in units:
			if is_instance_valid(unit):
				_movement_group_snapshot[unit.get_instance_id()] = true
	return _movement_group_snapshot

func assign_group(slot: int) -> void:
	if is_empty():
		return
	control_groups[slot] = units.map(func(u): return weakref(u))

# Selects the group. Returns true on a double-tap, so the caller can center the camera.
func recall_group(slot: int) -> bool:
	if not control_groups.has(slot):
		return false
	var alive_units: Array = []
	for weak_unit in control_groups[slot]:
		var unit = weak_unit.get_ref()
		if is_instance_valid(unit):
			alive_units.append(unit)
	control_groups[slot] = alive_units.map(func(u): return weakref(u)) # prune while we're here
	if alive_units.is_empty():
		return false

	var now := Time.get_ticks_msec()
	var is_double_tap: bool = _last_recall_time_by_group.has(slot) \
			and (now - _last_recall_time_by_group[slot]) < DOUBLE_TAP_WINDOW_MS
	_last_recall_time_by_group[slot] = now
	replace_with(alive_units)
	return is_double_tap

func _add_without_notify(unit) -> void:
	# Skip units already selected, so a shift+drag over them doesn't add duplicates.
	if unit == null or not is_instance_valid(unit) or units.has(unit):
		return
	units.append(unit)
	if not unit.state_machine.unit_died.is_connected(_on_unit_died):
		unit.state_machine.unit_died.connect(_on_unit_died)
	unit.select()
	unit.active_commander = player

func _release(unit) -> void:
	if not is_instance_valid(unit):
		return
	unit.deselect()
	if unit.state_machine.unit_died.is_connected(_on_unit_died):
		unit.state_machine.unit_died.disconnect(_on_unit_died)

func _on_unit_died(unit) -> void:
	units.erase(unit)
	_notify()

func _prune() -> void:
	units.assign(units.filter(func(u): return is_instance_valid(u)))

func _notify() -> void:
	_movement_group_snapshot = null
	changed.emit(units)
