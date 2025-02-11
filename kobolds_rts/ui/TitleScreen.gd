extends Control

func _on_single_player_pressed() -> void:
	get_tree().change_scene_to_file("res://Game.tscn")

func _on_multi_player_pressed() -> void:
	pass # Replace with function body.

func _on_options_pressed() -> void:
	# Fill this out later. I think for now it can just be nothing.
	pass 
	
func _on_exit_pressed() -> void:
	get_tree().quit()
