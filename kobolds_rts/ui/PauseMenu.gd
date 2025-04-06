extends Control


func _on_resume_pressed() -> void:
	resume()

func _on_options_pressed() -> void:
	pass # Replace with function body.

func _on_restart_pressed() -> void:
	resume()
	# This I think is broken, as technically the "current scene" is still
	# the UI/Title Screen Menu as we just end up hiding it.
	# Hmmm...
	get_tree().reload_current_scene()

func _on_exit_to_main_menu_pressed() -> void:
	resume()
	get_tree().change_scene_to_file("res://ui/TitleScreen.tscn")

func _on_exit_game_pressed() -> void:
	get_tree().quit()

func resume():
	get_tree().paused = false
	visible = false
	
func pause():
	get_tree().paused = true
	visible = true
	
func _unhandled_input(_event: InputEvent) -> void:
	# I just really broke this, so I'm commenting it out for now so I can revisit it later
	# and then do it properly.
	#if Input.is_action_just_pressed("escape") and get_tree().paused == false:
		#pause()
	#elif Input.is_action_just_pressed("escape") and get_tree().paused == true:
		#resume()
	pass
	
