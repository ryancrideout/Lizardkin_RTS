extends Resource

class_name MapInfo

enum Category { SKIRMISH, CUSTOM_SCENARIO }
enum Mode { HEAD_TO_HEAD, CO_OP, ARCHON }

const MODE_NAMES := {
	Mode.HEAD_TO_HEAD: "Head-to-Head",
	Mode.CO_OP: "Co-Op",
	Mode.ARCHON: "Archon",
}

@export var display_name: String
@export var scene_path: String
@export var category: Category = Category.CUSTOM_SCENARIO
@export var min_players: int = 1
@export var max_players: int = 1
@export var thumbnail: Texture2D = null
@export var for_multiplayer: bool = false
@export var supported_modes: Array[Mode] = [Mode.HEAD_TO_HEAD]
@export var time_limit_sec: int = 0
@export var score_attack: bool = false
@export var neutral_kill_target: int = 0
@export var grade_thresholds: Array[int] = []
## Test and debug maps. Shown in the editor and in debug exports, hidden in release exports.
@export var dev_only: bool = false
