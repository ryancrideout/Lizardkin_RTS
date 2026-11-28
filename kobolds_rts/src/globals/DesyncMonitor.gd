extends Node

# Host sends a snapshot every INTERVAL. Clients compare and print what differs.
# Debug builds only. Answers "network hiccup or real bug?"
# Health and existence mismatches always print. State/command mismatches only print
# when the same unit still differs on the next tick (one-tick differences are timing).

const INTERVAL := 2.0
const POSITION_TOLERANCE := 32.0

var _time := 0.0
var _tick := 0
var _differed_last_tick: Dictionary = {}  # unit name -> true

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
		# Dying units free at the end of their death animation, which can land on
		# different frames per peer. Leaving them out avoids false "exists on" reports.
		if is_instance_valid(unit) and not unit.is_dying():
			snapshot[String(unit.name)] = [
				unit.health_component.value,
				unit.state_machine.state,
				unit.position,
				unit.state_machine.active_command_type,
			]
	return snapshot

@rpc("authority", "reliable")
func compare(tick: int, host_msec: int, host_snapshot: Dictionary) -> void:
	var problems := _diff(host_snapshot, _snapshot())
	if not problems.is_empty():
		print("[Desync] tick %d (host sent at %d ms, received at %d ms local): %d issue(s)" \
				% [tick, host_msec, Time.get_ticks_msec(), problems.size()])
		for problem in problems:
			print("  ", problem)

# Split out of compare() so tests can call it directly (see step2_multiplayer_tests.md T7).
# Only side effect: remembers which units differed, for the two-ticks-in-a-row rule.
func _diff(host_snapshot: Dictionary, mine: Dictionary) -> Array[String]:
	var problems: Array[String] = []
	var differed_now: Dictionary = {}
	for unit_name in host_snapshot:
		if not mine.has(unit_name):
			problems.append("%s: exists on host only" % unit_name)
			continue
		var h = host_snapshot[unit_name]
		var m = mine[unit_name]
		if h[0] != m[0]:
			problems.append("%s: health host=%s me=%s" % [unit_name, h[0], m[0]])
		if h[2].distance_to(m[2]) > POSITION_TOLERANCE:
			problems.append("%s: position off by %.0f px" % [unit_name, h[2].distance_to(m[2])])
		if h[1] != m[1] or h[3] != m[3]:
			differed_now[unit_name] = true
			if _differed_last_tick.has(unit_name):
				problems.append("%s: STILL differs: state host=%s me=%s, command host=%s me=%s" % [
					unit_name,
					UnitStateMachine.State.keys()[h[1]], UnitStateMachine.State.keys()[m[1]],
					UnitStateMachine.Commands.keys()[h[3]], UnitStateMachine.Commands.keys()[m[3]],
				])
	for unit_name in mine:
		if not host_snapshot.has(unit_name):
			problems.append("%s: exists on client only" % unit_name)
	_differed_last_tick = differed_now
	return problems
