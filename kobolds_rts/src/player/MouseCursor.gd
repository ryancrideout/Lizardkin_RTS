extends Sprite2D
class_name MouseCursor

enum State { IDLE, HOVER, DRAG, TARGET, TARGET_FLASH }

const DEFAULT_COLOR := Color(0.3, 1.0, 0.3)
const ENEMY_COLOR := Color(1.0, 0.3, 0.3)

const ANIMATION_BY_STATE := {
	State.IDLE: "Idle",
	State.HOVER: "Hover",
	State.DRAG: "Drag",
	State.TARGET: "Target",
	State.TARGET_FLASH: "Target_Flash",
}

@onready var animation_player: AnimationPlayer = $"../MouseAnimationPlayer"

# -1 so the first show_state() call always starts an animation.
var _state: int = -1
var _hid_os_cursor := false

func _process(_delta: float) -> void:
	# floor() keeps the pixel art on whole canvas pixels; with the viewport stretch
	# mode the mouse position can land on half-pixels.
	position = get_viewport().get_mouse_position().floor()
	# Player._process() doesn't run while paused, so fall back to Idle here.
	if get_tree().paused:
		show_state(State.IDLE)

# Mirrors fog_of_war / command_card_ui: only the local player's cursor is ever shown.
func set_should_be_visible(value: bool) -> void:
	visible = value
	set_process(value)
	if value:
		Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
		_hid_os_cursor = true
		show_state(State.IDLE)

func _exit_tree() -> void:
	# Bring the OS cursor back for the main menu (exit to menu, restart, load game).
	if _hid_os_cursor:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func show_state(new_state: State, is_enemy: bool = false) -> void:
	modulate = ENEMY_COLOR if is_enemy else DEFAULT_COLOR
	if new_state == _state:
		return
	_state = new_state
	animation_player.play(ANIMATION_BY_STATE[new_state])
