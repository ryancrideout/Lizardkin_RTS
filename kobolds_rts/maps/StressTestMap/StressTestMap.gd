extends BaseMap

# ---- DEBUG (profiling 2026-10-03) — delete after the profiling session ----
var _debug_accum := 0.0
var _debug_last_physics_frames := 0
var _debug_last_process_frames := 0

func _process(delta: float) -> void:
	_debug_accum += delta
	if _debug_accum < 1.0:
		return
	_debug_accum = 0.0
	var physics_frames := Engine.get_physics_frames()
	var process_frames := Engine.get_process_frames()
	var physics_ticks := physics_frames - _debug_last_physics_frames
	var rendered_frames := process_frames - _debug_last_process_frames
	_debug_last_physics_frames = physics_frames
	_debug_last_process_frames = process_frames
	print("[perf] fps=%d  physics_ticks/s=%d  ticks/frame=%.2f  path_queries/s=%d  units=%d" % [
		Engine.get_frames_per_second(),
		physics_ticks,
		float(physics_ticks) / max(rendered_frames, 1),
		Unit.debug_path_changes,
		get_tree().get_nodes_in_group("Unit").size(),
	])
	Unit.debug_path_changes = 0

func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var nav_map = get_viewport().world_2d.navigation_map
	match event.keycode:
		KEY_F9:
			# Single queries: short (spawner to spawner) and long (corner to corner).
			_debug_time_path(nav_map, Vector2(400, 400), Vector2(2000, 2000), "short")
			_debug_time_path(nav_map, Vector2(100, 100), Vector2(7900, 7900), "long")
		KEY_F10:
			# Simulates the cost of a 200-unit move order landing in one tick.
			var t := Time.get_ticks_usec()
			for i in 200:
				NavigationServer2D.map_get_path(nav_map, Vector2(400, 400), Vector2(2000, 2000) + Vector2(i % 15, i / 15) * 15.0, true, 256)
			print("[nav] 200 queries: %.1f ms" % ((Time.get_ticks_usec() - t) / 1000.0))

func _debug_time_path(nav_map: RID, from: Vector2, to: Vector2, label: String) -> void:
	var t := Time.get_ticks_usec()
	var path := NavigationServer2D.map_get_path(nav_map, from, to, true, 256)
	print("[nav] %s query: %d us, %d points" % [label, Time.get_ticks_usec() - t, path.size()])
# ---- END DEBUG ----
