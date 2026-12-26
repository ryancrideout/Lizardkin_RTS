extends Resource

class_name SpawnWave

# One line of Bounty's trigger list: what spawns, when, where, and what it does.
# BountyDirector reads an Array of these. Tweak them in the inspector between playtests.

enum Side { NEUTRAL, EACH_PLAYER }
enum Trigger { TIME, KILLS }
enum Order { IDLE, PATROL, ATTACK_MOVE, SEEK }

## Shown in the director's log line when the wave spawns.
@export var label: String = ""
@export var units: Dictionary[PackedScene, int] = {}
## NEUTRAL: one group, at one of `locations`.
## EACH_PLAYER: one group per filled slot, at that slot's entry in `slot_locations`.
@export var side: SpawnWave.Side = Side.NEUTRAL
## Nobody's enemy until a player unit walks up to it, then it joins that player.
## Stays neutral until then, even on an EACH_PLAYER wave.
@export var rescuable: bool = false

@export_group("When")
@export var trigger: Trigger = Trigger.TIME
## TIME: seconds into the match. KILLS: neutral kills. When the wave first spawns.
@export var first: float = 20.0
## 0 = once. Otherwise again every this many seconds (or kills).
@export var every: float = 0.0
## 0 = no end. Otherwise no spawns after this many seconds (or kills).
@export var last: float = 0.0

@export_group("Where")
## NEUTRAL: SpawnLocation ids. Each spawn takes the next one from a shuffled list.
@export var locations: Array[int] = []
## EACH_PLAYER: the SpawnLocation id for each slot. Index 0 is slot 1 in the lobby.
@export var slot_locations: Array[int] = []
## On: use the location the wave just above this one used (guards around a prisoner).
@export var same_place_as_previous: bool = false
## 0 = a grid. Otherwise the units stand on a circle this far out.
@export var ring_radius: float = 0.0

@export_group("Orders")
## NEUTRAL only. One order is picked for the whole group, by weight. The weights don't
## have to add up to 100: {SEEK: 2, PATROL: 1} makes Seek twice as likely. A weight of 0
## means never. Empty (or all 0) = IDLE. Keep weights at 0 or above.
@export var order_weights: Dictionary[Order, float] = {
	Order.SEEK: 40.0,
	Order.PATROL: 40.0,
	Order.ATTACK_MOVE: 15.0,
	Order.IDLE: 5.0,
}
## Where PATROL and ATTACK_MOVE go: SpawnLocation ids, one picked at random.
@export var order_targets: Array[int] = []

# The next due time (or kill count) after one that just fired. INF = finished.
static func next_due(wave: SpawnWave, fired_at: float) -> float:
	if wave.every <= 0.0:
		return INF
	var next := fired_at + wave.every
	if wave.last > 0.0 and next > wave.last:
		return INF
	return next

# The order for one group, picked by weight. IDLE if there are no weights, or all are 0.
# Takes the director's RNG, so a fixed seed still replays the same run.
static func pick_order(weights: Dictionary, rng: RandomNumberGenerator) -> Order:
	var choices: Array = weights.keys()
	var chances := PackedFloat32Array(weights.values())
	var total := 0.0
	for chance in chances:
		total += chance
	if total <= 0.0:
		return Order.IDLE
	return choices[rng.rand_weighted(chances)]
