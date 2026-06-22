extends Node

const options_save_location = "user://Options.json"

# Default values.
var scroll_rate = 1.0

func save_options():
	var options_to_save: Dictionary = {
		"scroll_rate": scroll_rate,
	}
	# If we make any changes to the options, then we save them.
	var file =  FileAccess.open(options_save_location, FileAccess.WRITE)
	file.store_var(options_to_save.duplicate())
	file.close()
	
func load_options():
	# Need to load up the options on game start up. 
	# If no options are present, use the default values.
	if FileAccess.file_exists(options_save_location):
		var file = FileAccess.open(options_save_location, FileAccess.READ)
		var data = file.get_var()
		file.close()

		scroll_rate = data.scroll_rate
