extends RefCounted

class_name Command

enum Type {
	NONE,
	MOVE,
	ATTACK_MOVE,
	PATROL,
	HOLD,
	STOP,
	ATTACK
}

var type: Command.Type
var position: Vector2
var timestamp: int
var target_path: NodePath

func _init(p_type: Command.Type = Command.Type.NONE, p_position: Vector2 = Vector2.ZERO, p_timestamp: int = 0, p_target_path: NodePath = NodePath()) -> void:
	type = p_type
	position = p_position
	timestamp = p_timestamp
	target_path = p_target_path

func to_dict() -> Dictionary:
	return {"type": type, "position": position, "timestamp": timestamp, "target_path": target_path}

static func from_dict(data: Dictionary) -> Command:
	return Command.new(data.type, data.position, data.timestamp, data.get("target_path", NodePath()))
