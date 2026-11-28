extends Node

# Host sends a snapshot every INTERVAL. Clients compare and print what differs.
# Debug builds only. Answers "network hiccup or real bug?"

const INTERVAL := 2.0
const POSITION_TOLERANCE := 32.0

var _time := 0.0
var _tick := 0

func _physics_process(delta: float) -> void:
	if not multiplayer.is_server() or multiplayer.get_peers().is_empty():
		return
	_time += delta
	if _time < INTERVAL:
		return
	_time = 0.0
	_tick += 1
	compare.rpc(_tick, Time.get_ticks_msec(), _snapshot())

func _snapshot() -> Dictionary:
	var snapshot := {}
	for unit in get_tree().get_nodes_in_group("Unit"):
		if is_instance_valid(unit):
			snapshot[String(unit.name)] = [
				unit.health_component.value,
				unit.state_machine.state,
				unit.position,
				unit.state_machine.active_command_type,
			]
	return snapshot

@rpc("authority", "reliable")
func compare(tick: int, host_msec: int, host_snapshot: Dictionary) -> void:
	var mine := _snapshot()
	var problems: Array[String] = []
	for unit_name in host_snapshot:
		if not mine.has(unit_name):
			problems.append("%s: exists on host only" % unit_name)
			continue
		var h = host_snapshot[unit_name]
		var m = mine[unit_name]
		if h[0] != m[0]:
			problems.append("%s: health host=%s me=%s" % [unit_name, h[0], m[0]])
		if h[1] != m[1]:
			problems.append("%s: state host=%s me=%s" % [unit_name, h[1], m[1]])
		if h[2].distance_to(m[2]) > POSITION_TOLERANCE:
			problems.append("%s: position off by %.0f px" % [unit_name, h[2].distance_to(m[2])])
		if h[3] != m[3]:
			problems.append("%s: command host=%s me=%s" % [unit_name, h[3], m[3]])
	for unit_name in mine:
		if not host_snapshot.has(unit_name):
			problems.append("%s: exists on client only" % unit_name)
	if not problems.is_empty():
		print("[Desync] tick %d (host sent at %d ms, received at %d ms local): %d issue(s)" \
				% [tick, host_msec, Time.get_ticks_msec(), problems.size()])
		for problem in problems:
			print("  ", problem)
