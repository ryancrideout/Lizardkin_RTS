extends OptionButton

class_name ColorPickerDropdown

var _color_ids: Array[String] = []

func _ready() -> void:
	for option in PlayerColorRegistry.options:
		var swatch_color = option.material.get_shader_parameter("base_color")
		add_icon_item(_make_swatch_texture(swatch_color), "")
		_color_ids.append(option.id)
	if item_count > 0:
		select(0)

func get_selected_color_id() -> String:
	return _color_ids[selected]

func _make_swatch_texture(color: Color, box_size: int = 14) -> ImageTexture:
	var image = Image.create(box_size, box_size, false, Image.FORMAT_RGB8)
	image.fill(color)
	return ImageTexture.create_from_image(image)

# Selects the swatch for a color id. An unknown id ("" or a removed color) keeps the current pick.
func select_color_id(id: String) -> void:
	var index := _color_ids.find(id)
	if index != -1:
		select(index)
