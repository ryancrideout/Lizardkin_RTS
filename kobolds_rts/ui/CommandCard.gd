extends Control

signal command_pressed(command_type: Command.Type)

@onready var move_button = $ButtonGridContainer/MoveButton
@onready var attack_move_button = $ButtonGridContainer/AttackMoveButton
@onready var patrol_button = $ButtonGridContainer/PatrolButton
@onready var hold_button = $ButtonGridContainer/HoldButton
@onready var stop_button = $ButtonGridContainer/StopButton

func _ready() -> void:
	move_button.pressed.connect(func(): command_pressed.emit(Command.Type.MOVE))
	attack_move_button.pressed.connect(func(): command_pressed.emit(Command.Type.ATTACK_MOVE))
	patrol_button.pressed.connect(func(): command_pressed.emit(Command.Type.PATROL))
	hold_button.pressed.connect(func(): command_pressed.emit(Command.Type.HOLD))
	stop_button.pressed.connect(func(): command_pressed.emit(Command.Type.STOP))

# Called by PlayerInput.gd whenever pending_command_type changes.
# Only the three toggle-mode buttons participate; Hold/Stop
# never have an "armed" state, so they're not touched here.
func set_armed_command(command_type: Command.Type) -> void:
	move_button.set_pressed_no_signal(command_type == Command.Type.MOVE)
	attack_move_button.set_pressed_no_signal(command_type == Command.Type.ATTACK_MOVE)
	patrol_button.set_pressed_no_signal(command_type == Command.Type.PATROL)
	hold_button.set_pressed_no_signal(command_type == Command.Type.HOLD)
	stop_button.set_pressed_no_signal(command_type == Command.Type.STOP)
