# Combo System: Past 200, the Missing-Bonus Bug, and the "+370" Indicator (2026-11-21)

**Status:** Plan, not started.
**Roadmap:** Phase 6, "Think about updating the Combo System, we probably need to have it support more than 200 in the combo… maybe" and "Have some sort of indicator that tells you the bonus you get from the combo. Like this would say '+370 points'".
**Relates to:** `src/score_manager/ScoreManager.gd`, `ui/ScoreHUD.gd` / `.tscn`, `src/globals/GameManager.gd` (`sync_score_bounty()`, `add_score_bounty_for_players()`), `src/globals/SaveLoadManager.gd` (`score_data`).

**Short version:**
1. **Past 200 already works.** Nothing in the code caps the combo. There's a design question about how big the bonus gets, but no bug.
2. **A real bug:** the combo bonus is added to the on-screen score but **not** to `ScoreManager.score`, so saves lose every combo bonus. One-line fix.
3. **The "+370" indicator** is the actual new work. Small, and it reuses the bonus calculation.

Suggested order: 2 → refactor the calculation (part of 3) → 3. Decide on 1 whenever.

---

## How it works today

Two separate objects track score, one per team and one per player:

| | `ScoreManager` (one per team, child of root) | `ScoreHUD` (one per player, on screen) |
|---|---|---|
| Score | `score` | `actual_score` (and `display_score`, which counts up toward it) |
| Combo | `combo` | `combo_value` |
| Timer | `ComboTimer` (10 s) | `ComboHUDTimer` (10 s, drives the bar) |
| Saved? | **yes**: `SaveLoadManager` reads `score_manager.score` / `.combo` | no. On load it's set **from** the saved `ScoreManager` values |

When a unit dies, `GameManager.sync_score_bounty()` (an RPC, so all peers run it) calls `ScoreManager.add_bounty()` (score += bounty, combo += 1, restart timer) and, for each player on the team, `score_hud.add_bounty_to_actual_score()` + `increment_combo()`.

When the combo timer runs out, `ScoreManager._on_ComboTimer_timeout()` works out the bonus with `_calculate_combo_bonus()` and calls `GameManager.add_score_bounty_for_players(team, combo_bonus)`, which adds it to each **HUD**.

The bonus table (bonus for *reaching* each combo count):

| Combo count reached | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10–19 | 20–29 | 30–39 | 40–49 | 50+ |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Added | 20 | 50 | 100 | 200 | 250 | 300 | 350 | 400 | 500 each | 600 each | 700 each | 850 each | 1000 each |

So a 5-combo pays 20 + 50 + 100 + 200 = **370**. That's where the roadmap's "+370 points" example comes from.

---

## 1. "Support more than 200 in the combo": already true

I couldn't find any 200 limit:
- `combo` / `combo_value` are plain ints.
- `_calculate_combo_bonus()` keeps paying 1000 per kill past 50, with no cap.
- `ComboLabel` pads to 4 digits ("0200 Combo"), so it displays up to 9999.
- `ScoreLabel` pads to 8 digits, up to 99,999,999.

**If you remember seeing something break around 200, tell me what it looked like.** It may predate the current code, or it may be something visual I can't see from the code.

**What is worth deciding** is the curve at large combos, because the stress-test map makes big combos easy:

| Combo | Bonus | For comparison: Lizardkin bounties for that many kills (200 each) |
|---|---|---|
| 5 | 370 | 1,000 |
| 10 | 2,170 | 2,000 |
| 50 | 29,170 | 10,000 |
| 100 | 79,170 | 20,000 |
| 200 | 179,170 | 40,000 |

Past 50, the bonus grows by 1000 per kill forever, so in long combos it outweighs the kills themselves by about 5×. That might be exactly the Mercenaries feel you want (the combo is the point). Or you might want it to flatten out. Your call. If you change it, it's one line in the table function below.

---

## 2. Bug: combo bonuses never reach `ScoreManager.score`

`_on_ComboTimer_timeout()` adds the bonus to the HUDs only. `ScoreManager.score` never gets it, and that's the value that gets saved.

**What goes wrong:**
- Kill 5 units (1,000), let the combo time out (+370). The HUD shows 1,370, but `ScoreManager.score` is 1,000.
- Save, then load. `ScoreHUD.load_data()` sets `actual_score` from the saved 1,000. **The 370 is gone.**
- Anything that later reads `ScoreManager.score` (the planned Victory Screen, par times / rank grades) would be missing every combo bonus.

Why nothing caught it: playtests mostly look at the HUD, and the HUD is right until a load. The Level 2 round-trip test won't catch it either, because snapshot A and B both read the same wrong `ScoreManager.score`. The Level 1 test below does.

**Fix** (`src/score_manager/ScoreManager.gd`):

**Before:**

```gdscript
func _on_ComboTimer_timeout() -> void:
	var combo_bonus = _calculate_combo_bonus()
	GameManager.add_score_bounty_for_players(team, combo_bonus)
	combo = 0
	GameManager.reset_combo_timer_for_players(team)
```

**After** (uses the static function from section 3; if you do this fix first, use `_calculate_combo_bonus()` for now):

```gdscript
func _on_ComboTimer_timeout() -> void:
	var combo_bonus = ScoreManager.calculate_combo_bonus(combo)
	score += combo_bonus
	GameManager.add_score_bounty_for_players(team, combo_bonus)
	combo = 0
	GameManager.reset_combo_timer_for_players(team)
```

**Check:** kill 5, let the combo expire, save, load. The score should still include the 370.

---

## 3. The "+370" indicator

**Design:** while a combo is active, show the bonus you'd get **if it ended now**, next to the combo counter: `0005 Combo  +370`. It updates with every kill, so you can watch the stakes climb, and it disappears when the combo ends. Optionally, also flash the payout next to the score when it's paid out (3c).

### 3a. Make the bonus calculation reusable

The HUD needs the same numbers as `ScoreManager`, so make the calculation a static function that both can call. This also replaces the long `if/elif` chain with something easier to read and tweak.

At the top of `src/score_manager/ScoreManager.gd`, add a class name (nothing else in the project uses the name `ScoreManager` as an identifier; `GameManager` and `BaseMap` only use `ScoreManagerScene`):

```gdscript
extends Node

class_name ScoreManager
```

**Replace `_calculate_combo_bonus()`** (the whole function, docstring included) with:

```gdscript
# Bonus for REACHING each combo count, for counts 2..9. Nothing for a combo of 1.
const EARLY_COMBO_BONUSES := [20, 50, 100, 200, 250, 300, 350, 400]

# The bonus added for reaching combo count `step`.
static func bonus_for_combo_step(step: int) -> int:
	if step < 2:
		return 0
	if step <= 9:
		return EARLY_COMBO_BONUSES[step - 2]
	if step < 20:
		return 500
	if step < 30:
		return 600
	if step < 40:
		return 700
	if step < 50:
		return 850
	return 1000

# Total bonus paid out for a combo of `combo_count` kills. A 5-combo pays 370.
static func calculate_combo_bonus(combo_count: int) -> int:
	var total := 0
	for step in range(2, combo_count + 1):
		total += bonus_for_combo_step(step)
	return total
```

Same numbers as before, so nothing changes in-game. The tests in "Tests" below pin that.

### 3b. Show the pending bonus next to the combo counter

**Scene** (`ui/ScoreHUD.tscn`, in the editor): add a **Label** as a child of **`ComboLabel`** (not of the HUD root), named `ComboBonusLabel`.
- Position: x = 100, y = 0 (just right of "0000 Combo"; nudge to taste).
- Label Settings: use the same `LabelSettings` resource as the other labels, so it matches the font.
- Text: `+0` (placeholder).

Making it a child of `ComboLabel` is the trick that keeps this small. `ComboLabel` already slides in from the left and gets shown/hidden with the combo. A child moves and hides with its parent, so no extra slide or visibility code is needed.

**Script** (`ui/ScoreHUD.gd`): add the reference with the others:

```gdscript
@onready var combo_bonus_label = $ComboLabel/ComboBonusLabel
```

**Replace `_update_display_combo()`:**

**Before:**

```gdscript
func _update_display_combo():
	var string_combo = str(int(combo_value))
	while string_combo.length() < 4:
		string_combo = "0" + string_combo
	combo_label.text = string_combo + " Combo"
	_slide_combo_display()
```

**After:**

```gdscript
func _update_display_combo():
	var string_combo = str(int(combo_value))
	while string_combo.length() < 4:
		string_combo = "0" + string_combo
	combo_label.text = string_combo + " Combo"
	combo_bonus_label.text = "+%d" % ScoreManager.calculate_combo_bonus(combo_value)
	_slide_combo_display()
```

`_update_display_combo()` already runs on every kill (`increment_combo()`), on reset (`reset_combo()`), and on load (`load_data()`), so the label is always current. Multiplayer needs nothing extra: `combo_value` is driven by the `sync_score_bounty` RPC, so every peer computes the same number.

Text choice: `+370` is compact. `+370 pts` is clearer for a new player. Check that the longest realistic value (`+179170` at a 200-combo) still fits on screen.

### 3c. Optional: flash the payout next to the score

When the combo times out, a `+370` pops up beside the score, drifts up, and fades out. It's not required, but it makes the payout feel like an event.

**`ui/ScoreHUD.gd`**, new function:

```gdscript
# A "+370" that floats up from the score and fades out when a combo pays out.
func show_combo_payout(bonus: int) -> void:
	if bonus <= 0 or not should_be_visible:
		return
	var popup := Label.new()
	popup.label_settings = score_label.label_settings
	popup.text = "+%d" % bonus
	popup.position = score_label.position + Vector2(score_label.size.x + 4.0, 0.0)
	add_child(popup)

	var tween := create_tween()
	tween.tween_property(popup, "position:y", popup.position.y - 8.0, 1.0)
	tween.parallel().tween_property(popup, "modulate:a", 0.0, 1.0)
	tween.tween_callback(popup.queue_free)
```

**`src/globals/GameManager.gd`**: `add_score_bounty_for_players()` is only ever called with combo payouts, so call it there:

**Before:**

```gdscript
func add_score_bounty_for_players(team_id, score_bounty):
	for player in Teams[team_id].players:
		if is_instance_valid(player):
			player.score_hud.add_bounty_to_actual_score(score_bounty)
```

**After:**

```gdscript
func add_score_bounty_for_players(team_id, score_bounty):
	for player in Teams[team_id].players:
		if is_instance_valid(player):
			player.score_hud.add_bounty_to_actual_score(score_bounty)
			player.score_hud.show_combo_payout(score_bounty)
```

(If the name now bothers you, rename it to `award_combo_bonus_for_players()`. It has one caller, in `ScoreManager`.)

---

## Tests (Level 1, add to `test/unit/test_save_logic.gd` or a new `test/unit/test_combo.gd`)

```gdscript
extends GutTest

# Pins the current table. If you change the curve on purpose, update these numbers in the same commit.
func test_combo_bonus_table():
	assert_eq(ScoreManager.calculate_combo_bonus(0), 0)
	assert_eq(ScoreManager.calculate_combo_bonus(1), 0)
	assert_eq(ScoreManager.calculate_combo_bonus(2), 20)
	assert_eq(ScoreManager.calculate_combo_bonus(5), 370)
	assert_eq(ScoreManager.calculate_combo_bonus(10), 2170)
	assert_eq(ScoreManager.calculate_combo_bonus(50), 29170)
	assert_eq(ScoreManager.calculate_combo_bonus(200), 179170)

# The section 2 bug: the payout must land in ScoreManager.score, which is what gets saved.
func test_combo_payout_is_added_to_saved_score():
	var score_manager = add_child_autofree(load("res://src/score_manager/ScoreManager.tscn").instantiate())
	score_manager.set_team(0)
	# _on_ComboTimer_timeout() looks up the team's players in GameManager.
	GameManager.Teams = {0: {"players": [], "score_manager": score_manager}}

	for i in 5:
		score_manager.add_bounty(200)
	score_manager._on_ComboTimer_timeout()

	assert_eq(score_manager.score, 5 * 200 + 370)
	assert_eq(score_manager.combo, 0)

func after_each():
	GameManager.Teams = {}
```

`after_each` resets `Teams` by hand instead of calling `GameManager.clear_data()`, because `clear_data()` would `queue_free()` the score manager that `autofree` is already freeing.

## Things to check in-game

- [ ] Kill 2 units: the combo appears with `+20`. Kill 3 more: `+370`.
- [ ] Let it time out: the combo and its `+N` disappear together, the score counts up by the bonus, and (if you did 3c) the `+370` floats off the score.
- [ ] Save mid-combo, load: the combo counter and `+N` come back matching.
- [ ] Save after a payout, load: the score still includes the payout (section 2).
- [ ] Multiplayer: both peers show the same `+N` for their own team, and nothing for the other team (`should_be_visible`).
