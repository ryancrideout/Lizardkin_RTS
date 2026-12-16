extends Label

# Top-center countdown, M:SS. Hidden when the map has no time limit.
const WARNING_SECONDS := 30.0
const NORMAL_COLOR := Color.WHITE
const WARNING_COLOR := Color(1.0, 0.35, 0.3)

var _match_controller: MatchController = null

func _ready() -> void:
	visible = false

func set_match_controller(match_controller: MatchController) -> void:
	_match_controller = match_controller
	visible = match_controller.has_time_limit()

func _process(_delta: float) -> void:
	if _match_controller == null or not visible:
		return
	var seconds := ceili(_match_controller.time_left)
	@warning_ignore("integer_division")
	text = "%d:%02d" % [seconds / 60, seconds % 60]
	modulate = WARNING_COLOR if _match_controller.time_left <= WARNING_SECONDS else NORMAL_COLOR
