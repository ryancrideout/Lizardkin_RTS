extends Node

class_name VisionComponent

# Vision is polled on a timer rather than monitored by an Area2D: in dense
# armies, always-on vision areas created tens of thousands of physics pairs.
const SCAN_INTERVAL := 0.2
# Large enough for a Scout (425 vision) looking into a 400-unit blob.
const MAX_RESULTS := 256

var possible_targets: Array = []
var units_in_vision_range: Array = []
var _query: PhysicsShapeQueryParameters2D
var _scan_cooldown := 0.0

@onready var unit: Unit = get_parent()

func initialize(vision_range: float) -> void:
	var shape := CircleShape2D.new()
	shape.radius = vision_range
	_query = PhysicsShapeQueryParameters2D.new()
	_query.shape = shape
	_query.collide_with_bodies = true
	_query.collide_with_areas = false
	# Unit bodies live on layer 1.
	_query.collision_mask = 1
	_query.exclude = [unit.get_rid()]
	# Stagger units so they don't all scan on the same physics tick. Derived from the
	# unit's name instead of randf(), so every peer, and every run, gets the same phase.
	_scan_cooldown = float(hash(String(unit.name)) % 1000) / 1000.0 * SCAN_INTERVAL

func _physics_process(delta: float) -> void:
	_scan_cooldown -= delta
	if _scan_cooldown <= 0.0:
		_scan_cooldown += SCAN_INTERVAL
		_scan()

func _scan() -> void:
	_query.transform = Transform2D(0.0, unit.global_position)
	var results := unit.get_world_2d().direct_space_state.intersect_shape(_query, MAX_RESULTS)
	possible_targets.clear()
	units_in_vision_range.clear()
	for result in results:
		var body = result.collider
		if body == null or not body.is_in_group("Unit"):
			continue
		# NOTE: This is checking for the Player node's identity, not
		# team identity. This will have to change for Co-Op mode.
		if body.unit_owner != unit.unit_owner:
			possible_targets.append(body)
		units_in_vision_range.append(body)
