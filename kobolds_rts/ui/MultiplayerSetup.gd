extends Control

func _on_back_pressed() -> void:
	get_tree().change_scene_to_file("res://ui/TitleScreen.tscn")

func _on_start_game_pressed() -> void:
	get_tree().change_scene_to_file("res://maps/Multiplayer_Test_Map.tscn")
