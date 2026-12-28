# Step 4: Dry run review, and the 2026-12-19 decisions

**Branch:** `expedition_bridge_bounty` @ `f46bca5`.
**What this is:** the review of your first dry run of Step 4 (rules, leaderboard, spawning foundations), plus code for the decisions you made on 2026-12-19.
**Companion notes:** `step4_unit_spawner_refactor.md` (move spawning off `BaseMap`) and `step4_spawn_locations_guide.md` (placing locations and writing waves on the map).

## Suggested order

1. Part 1: timer fix. Do it first: until it's in, no match can end on screen, so nothing else can really be tested.
2. Re-run the dry run, with an eye on the end screen, grades and leaderboard (Part 2).
3. `step4_unit_spawner_refactor.md`.
4. Part 3 (weighted orders) and Part 4 (grades). These don't depend on each other.
5. `step4_spawn_locations_guide.md`: place locations, add the director, write the waves.

---

## Part 1: The timer bug

### Cause

Commit `d52dec3` deleted these two lines from the end of `BaseMap._ready()`:

```gdscript
	for player in players:
		player.connect_match_controller(match_controller)
```

The cause was my notes. `step4_code_rules.md` section 3a showed the new "where the controller is made" block without the loop, so typing it in as written removed the loop. Your guess was right: `Player`, `MatchController` and `MatchTimerLabel` are all fine. Nothing was calling `connect_match_controller()` any more. (The 3a snippet has since been fixed.)

### Fix

The end of `BaseMap._ready()` should read:

```gdscript
	var map_info := _map_info()
	var match_controller = preload("res://src/globals/MatchController.gd").new()
	match_controller.name = "MatchController"
	match_controller.setup(map_info.time_limit_sec if map_info != null else 0)
	if map_info != null:
		match_controller.set_rules(map_info.neutral_kill_target, _win_condition(), map_info.score_attack)
	add_child(match_controller)
	for player in players:
		player.connect_match_controller(match_controller)
	GameManager.pvp_enabled = _pvp_enabled()
```

(After the refactor, a `MapSpawner` is made just above this. The full `_ready()` is in `step4_unit_spawner_refactor.md` 2b.)

### More was broken than the timer

`Player.connect_match_controller()` does four things, and all four were off:

| Line | Without it |
|---|---|
| `match_timer_label.set_match_controller(...)` | No timer. The label hides itself until it's told there's a time limit. |
| `team_scores.set_match_controller(...)` | No Head-to-Head score list. It stays hidden. |
| `end_screen.set_match_controller(...)` | `players_at_start` falls back to the current lobby size. That only matters if someone has left. |
| `match_controller.match_ended.connect(_on_match_ended)` | **No end screen, and input never stops.** The match ends on the host and every peer (the RPC still runs), but nobody shows it. |

So if your dry run never reached the end of a match, you haven't yet seen the end screen, grades, high-score entry or leaderboard working. Re-test those after the fix (Part 2).

---

## Part 2: What else the dry run turned up

Apart from Part 1, what you typed in matches the notes. I read through `MatchController`, `Grades`, `HighScores`, `EndScreen`, `LeaderboardScreen`, `TeamScores`, the PvP and rescuable changes in `Unit.gd` and `CommandIssuer.gd`, `PauseMenu`, `SpawnWave`, `SpawnLocation`, `BountyDirector`, and `BaseMap`'s spawn code, and found no other correctness problems.

`BountyDirector` isn't in any map scene yet, so nothing spawns. That's expected. It's the "add spawn locations" step.

### Re-test after the fix

Single player, Expedition Bridge Bounty:

- [ ] The timer shows and counts down from 7:00, then turns the warning color near the end.
- [ ] **Time runs out:** the end screen shows "Time's up", your score and a rank letter. If the score is high enough, you get the initials prompt, and Back stays disabled until you submit.
- [ ] Submit initials. The button turns into "Leaderboard" and opens the table with your row blinking.
- [ ] Title screen → Leaderboard shows the same row.
- [ ] **Lose every unit:** the end screen shows "Defeat" with "All units lost", and the rank your score earned (D only if below the C threshold). Failed runs still get the initials prompt.
- [ ] The pause menu has no Save button on Bounty, and still has it on the test maps.

Two instances, Head-to-Head on Bounty:

- [ ] The team score list shows at the top, in each player's color.
- [ ] With the PvP box unchecked, you can't target or damage the other player's units. Clicking one does a ground move.
- [ ] There's no initials prompt (Head-to-Head doesn't go on a board).

---

## Part 3: Weighted neutral orders

**Your call:** 40% Seek, 40% Patrol, 15% Attack-Move, 5% Idle, adjustable for gameplay.

Today `orders: Array[Order]` only supports weights by listing an order more than once. Replace it with a weight per order, and put the pick in a static function so a test can check the odds.

> This supersedes the `_pick_order` snippet I gave in chat on 2026-12-19. The logic is the same, but it's moved into `SpawnWave.pick_order()` so it can be tested.

### 3a. `resources/SpawnWave.gd`

Replace the `orders` export (and its two `##` lines) under `@export_group("Orders")` with:

```gdscript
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
```

Add this next to `next_due()` at the bottom:

```gdscript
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
```

`RandomNumberGenerator.rand_weighted()` has been built in since Godot 4.3, and this project is on 4.6. The `total` check is there because the docs only promise behavior for an empty array, not for one that's all zeros.

### 3b. `src/bounty/BountyDirector.gd`: `_pick_order()`, the whole function

```gdscript
# { "command": a Command dictionary, or {} to stand still; "seek": true for SEEK groups }
func _pick_order(wave: SpawnWave, from: SpawnLocation) -> Dictionary:
	var idle := {"command": {}, "seek": false}
	var order := SpawnWave.pick_order(wave.order_weights, _rng)
	match order:
		SpawnWave.Order.PATROL, SpawnWave.Order.ATTACK_MOVE:
			var target := _pick_target(wave, from)
			if target == null:
				return idle
			var type := Command.Type.PATROL if order == SpawnWave.Order.PATROL else Command.Type.ATTACK_MOVE
			return {"command": _command(type, target.global_position), "seek": false}
		SpawnWave.Order.SEEK:
			var victim = _nearest_player_unit(from.global_position)
			var command: Dictionary = {} if victim == null else _command(Command.Type.ATTACK_MOVE, victim.position)
			return {"command": command, "seek": true}
	return idle
```

What changed: the `if wave.orders.is_empty()` check and the `wave.orders[_rng.randi_range(...)]` line are gone. `pick_order()` covers both.

### 3c. Things to know when you tune

- **Weights are per wave.** Every new wave starts at 40/40/15/5. Change any wave in the inspector. For example, a "last minute" wave could be `{SEEK: 1}`.
- **Rescuable waves (the prisoner, starter rescues) and their guards need `order_weights` emptied or set to `{IDLE: 1}`.** With the new default, a prisoner would otherwise wander off, and the guards would leave it. The guide's wave table lists this per row.
- `EACH_PLAYER` waves ignore orders entirely, so their weights don't matter.
- **Fallbacks:** a PATROL or ATTACK_MOVE pick with no usable `order_targets` falls back to IDLE. A SEEK pick with no player units alive spawns standing still, then gets aimed on the next seek pass (every 5 s).

### 3d. Tests: add to `tests/unit/test_spawn_wave.gd`

```gdscript
const ORDER := SpawnWave.Order

func _rng(seed_value: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	return rng

func test_pick_order_follows_the_weights():
	var weights := {ORDER.SEEK: 40.0, ORDER.PATROL: 40.0, ORDER.ATTACK_MOVE: 15.0, ORDER.IDLE: 5.0}
	var rng := _rng(12345)
	var counts := {}
	for i in 10000:
		var order := SpawnWave.pick_order(weights, rng)
		counts[order] = counts.get(order, 0) + 1
	assert_almost_eq(counts.get(ORDER.SEEK, 0) / 10000.0, 0.40, 0.03)
	assert_almost_eq(counts.get(ORDER.PATROL, 0) / 10000.0, 0.40, 0.03)
	assert_almost_eq(counts.get(ORDER.ATTACK_MOVE, 0) / 10000.0, 0.15, 0.03)
	assert_almost_eq(counts.get(ORDER.IDLE, 0) / 10000.0, 0.05, 0.03)

func test_zero_weight_is_never_picked():
	var weights := {ORDER.SEEK: 1.0, ORDER.PATROL: 0.0}
	var rng := _rng(1)
	for i in 1000:
		assert_eq(SpawnWave.pick_order(weights, rng), ORDER.SEEK)

func test_no_weights_is_idle():
	assert_eq(SpawnWave.pick_order({}, _rng(1)), ORDER.IDLE)

func test_all_zero_weights_is_idle():
	assert_eq(SpawnWave.pick_order({ORDER.SEEK: 0.0, ORDER.PATROL: 0.0}, _rng(1)), ORDER.IDLE)

func test_same_seed_same_picks():
	var weights := {ORDER.SEEK: 40.0, ORDER.PATROL: 40.0, ORDER.ATTACK_MOVE: 15.0, ORDER.IDLE: 5.0}
	var a := _rng(99)
	var b := _rng(99)
	for i in 50:
		assert_eq(SpawnWave.pick_order(weights, a), SpawnWave.pick_order(weights, b))
```

`test_zero_weight_is_never_picked` makes 1000 asserts. That's fine for GUT, but if it clutters the output, count the misses in the loop and assert once at the end.

---

## Part 4: Grades: no SSS in Head-to-Head (dying doesn't cap the rank)

**Your calls (2026-12-19, revised the same day):**
- **The rank comes from the score alone, even if you lost every unit.** If a run had enough points for an A and then overreached and died, it gets the A. That's a better performance than a safe B, and it's the risk/reward Bounty is built around. A D only means the score was below the C threshold.
- **Failed runs still go on the leaderboard**, on the same rule: the score is what counts.
- SSS (reaching the kill target) doesn't apply in Head-to-Head. 260 + 240 kills between two players shouldn't give both an SSS. Head-to-Head may get its own scoring later. For now it just gets normal threshold grades, capped at SS.

> This replaces the first version of this part, which forced a D on any failed run and added a `failed` parameter. **Don't add the `failed` parameter or the `EndScreen.failed()` function.**

### 4a. `src/scores/Grades.gd`: no change

`grade_for()` already grades by score alone, which is exactly the rule. A run that dies is graded the same as one that times out. Only the comment needs a line, so the rule is written down where the next person will look:

```gdscript
# thresholds: the lowest score for C, B, A, S and SS, low to high (MapInfo.grade_thresholds).
# Score alone sets the rank, even when every unit was lost: an A run that overreached and
# died still earned the A. D just means below the C threshold.
# kill_target_reached: SSS. EndScreen never passes true for Head-to-Head.
# Returns "" when the map has no grades.
static func grade_for(score: int, thresholds: Array[int], kill_target_reached: bool) -> String:
```

(The body stays as it is.)

### 4b. `ui/EndScreen.gd`: one line

In `show_result()`, replace the grade block:

```gdscript
	var map_info := _map_info()
	var grade := ""
	if map_info != null and map_info.score_attack:
		var kill_target_reached := reason == MatchController.EndReason.KILL_TARGET_REACHED and not is_pvp
		grade = Grades.grade_for(my_score, map_info.grade_thresholds, kill_target_reached)
```

How each end reason grades:

| Reason | PvE (solo, Co-Op, Archon) | Head-to-Head |
|---|---|---|
| `KILL_TARGET_REACHED` | SSS | By score (up to SS) |
| `TIME_UP` | By score | By score |
| `PLAYERS_ELIMINATED` (all units lost) | By score | By score |
| `LAST_TEAM_STANDING` | (not used in PvE) | By score, winner and loser alike |
| `TEAM_WIPED_OUT` | (not used in PvE) | By score |
| `NEUTRALS_CLEARED` | Test maps only, no grades there | (not used) |

The headline still says "Defeat" on a failed run. The headline is about the result, the rank is about how well you played, and the two can disagree ("Defeat / Rank A"). That's the point.

A failed run can't get SSS: reaching the kill target ends the match as a win before anything else, so `KILL_TARGET_REACHED` and "all units lost" never both apply.

### 4c. Leaderboard: no change

`show_result()` already offers the initials prompt for any graded PvE run that makes the table, failed or not. Leave the last line as it is.

### 4d. Tests

Add to `tests/unit/test_grades.gd`. These are a regression guard: if someone adds a death penalty later, they'll have to change this test on purpose.

```gdscript
func test_grade_ignores_how_the_match_ended():
	# Grades only see the score. An A-rank run that died is still an A.
	assert_eq(Grades.grade_for(350, THRESHOLDS, false), "A")
```

Add to the "Re-test after the fix" checklist in Part 2: lose every unit **after** passing the C threshold. The end screen should show "Defeat" with the rank your score earned, not D.

---

## Part 5: No kill counter

**Your call:** no on-screen kill count, like Resident Evil Mercenaries. Keeping it hidden is better.

- `KillCounterLabel` was never built, so there's nothing to remove. Skip `step4_code_rules.md` 5a.
- **Keep** `MatchController.neutral_kills` and the `neutral_kills_changed` signal. `BountyDirector` uses the signal for `KILLS`-triggered waves (the Deathknights), and the host's count is what ends the match at 500.
- To check kills while testing, add a temporary `print` in `MatchController._on_unit_died()`, or watch the director's `[..s] wave 'Deathknight'` log lines, which fire at known kill counts.

---

## Part 6: Neutral units use normal stats

**Your call:** no separate neutral versions. A Lizardkin has the same stats whether it's neutral or not.

- Skip `step4_code_spawning.md` Part 3 (the inherited `NeutralLizardkin` and `EnemyDeathknight` scenes). Waves use `src/units/lizardkin/Lizardkin.tscn` and `src/units/deathknight/Deathknight.tscn` directly. The guide's wave table is updated to match.
- Part 3 was there because 500 kills seemed out of reach at even trades. That concern moves to tuning, and the knobs are all data:
  - wave sizes and `every` (more targets, faster)
  - order weights (Idle and Patrol groups are easier kills than Seek groups)
  - reinforcements and starter rescues (more of your units)
  - `neutral_kill_target` in `resources/map_info/ExpeditionBridgeBounty.tres` (500 now). If playtests show 500 isn't reachable, lower it. SSS is meant to be rare, not impossible.
- `grade_thresholds` in the same `.tres` (10k/25k/50k/90k/150k) were guesses. Expect to re-set them after a few full runs, too.
