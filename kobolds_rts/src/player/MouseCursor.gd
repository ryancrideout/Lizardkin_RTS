extends CanvasLayer
class_name MouseCursor

enum State { IDLE, HOVER, DRAG, TARGET, TARGET_FLASH }

const DEFAULT_COLOR := Color(0.3, 1.0, 0.3)
const ENEMY_COLOR := Color(1.0, 0.3, 0.3)
# White modulate = the sprite's own colors. Used everywhere outside a match.
const MENU_COLOR := Color(1.0, 1.0, 1.0)

const ANIMATION_BY_STATE := {
	State.IDLE: "Idle",
	State.HOVER: "Hover",
	State.DRAG: "Drag",
	State.TARGET: "Target",
	State.TARGET_FLASH: "Target_Flash",
}

@onready var sprite: Sprite2D = $MouseSprite2D
@onready var animation_player: AnimationPlayer = $MouseAnimationPlayer

# -1 so the first show_state() call always starts an animation.
var _state: int = -1

func _ready() -> void:
	# Autoload: lives for the whole session, so the OS cursor is hidden once
	# here and never handed back.
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
	show_menu()
	# Don't leave a frozen sprite at the window edge when the mouse leaves.
	get_window().mouse_exited.connect(func(): sprite.visible = false)
	get_window().mouse_entered.connect(func(): sprite.visible = true)

func _process(_delta: float) -> void:
	# floor() keeps the pixel art on whole canvas pixels; with the viewport stretch
	# mode the mouse position can land on half-pixels.
	sprite.position = get_viewport().get_mouse_position().floor()
	# Player._process() doesn't run while the tree is paused (single-player pause,
	# map loading), so take over here. The multiplayer pause menu doesn't pause
	# the tree; Player._update_mouse_cursor() handles that case.
	if get_tree().paused:
		show_menu()

# In-match states. Player._update_mouse_cursor() is the only caller.
func show_state(new_state: State, is_enemy: bool = false) -> void:
	sprite.modulate = ENEMY_COLOR if is_enemy else DEFAULT_COLOR
	_play(new_state)

# The menu look: white Idle. Used outside a match, while paused, and under the
# pause menu.
func show_menu() -> void:
	sprite.modulate = MENU_COLOR
	_play(State.IDLE)

func _play(new_state: State) -> void:
	if new_state == _state:
		return
	_state = new_state
	animation_player.play(ANIMATION_BY_STATE[new_state])
