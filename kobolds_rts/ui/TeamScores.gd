extends RichTextLabel

# Head-to-Head: every team's score, so you know who's ahead. Scores change through RPCs
# that don't tell this node, so it polls a few times a second.
const REFRESH_INTERVAL := 0.25

var _time := 0.0

func _ready() -> void:
	visible = false

func set_match_controller(match_controller: MatchController) -> void:
	visible = match_controller.is_pvp()

func _process(delta: float) -> void:
	if not visible:
		return
	_time += delta
	if _time < REFRESH_INTERVAL:
		return
	_time = 0.0
	var lines: PackedStringArray = []
	for team_id in GameManager.Teams:
		var team: Dictionary = GameManager.Teams[team_id]
		if not is_instance_valid(team.score_manager):
			continue
		lines.append("[color=#%s]%s[/color]  %08d" % [
			_team_color(team).to_html(false), _team_name(team), team.score_manager.score])
	text = "\n".join(lines)

func _team_name(team: Dictionary) -> String:
	var names: PackedStringArray = []
	for player in team.players:
		if not is_instance_valid(player):
			continue
		var info: Dictionary = GameManager.Players.get(player.network_id, {})
		names.append(info.get("name", "Player %d" % (player.player_id + 1)))
	return " + ".join(names)

func _team_color(team: Dictionary) -> Color:
	for player in team.players:
		if is_instance_valid(player):
			var option
			option = PlayerColorRegistry.get_option(player.player_color)
			if option != null:
				return option.material.get_shader_parameter("base_color")
	return Color.WHITE
