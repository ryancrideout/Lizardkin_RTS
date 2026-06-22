extends Node

enum Type {
	NONE,
	MOVE,
	ATTACK_MOVE,
	PATROL,
	HOLD,
	STOP
}

var type: String
var position: Vector2
var timestamp: int

func _init(p_type: String = "", p_position: Vector2 = Vector2.ZERO, p_timestamp: int = 0) -> void:
	type = p_type
	position = p_position
	timestamp = p_timestamp

func to_dict() -> Dictionary:
	return {"type": type, "position": position, "timestamp": timestamp}

func from_dict(data: Dictionary) -> Command:
	return Command.new(data.type, data.position, data.timestamp)
