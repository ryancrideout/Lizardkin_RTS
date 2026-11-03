# Automated Save/Load Tests + CI (2026-10-25)

**Status:** Plan, not started. No code written.
**Scope:** save/load only. Other systems can join the same harness later, but they're explicitly out of scope here.
**Relates to:** `src/globals/SaveLoadManager.gd`, `ui/PauseMenu.gd:76-91` (where a save is assembled today), `ui/SinglePlayerMenu.gd:21`, `notes/notes_multiplayer.md` Issue 3 (`randf()` determinism), `notes/2026-09-20_right-click-attack-target/right_click_attack_target.md` (the save/load section for `ATTACK` commands), `notes/2026-09-20_right-click-attack-target/right_click_review_2_and_follow.md` (`FOLLOW` commands, which are remapped the same way via `Command.targets_unit()`).

**Why:** save/load is where bugs keep slipping through. Every new field on `Unit` (or a component) has to be added to `unit_data`, `save_units()`, `load_data()`, and sometimes the cross-reference loop in `load_game()`. Forgetting one fails silently, and you only find out by playing, saving, reloading, and noticing something is off. A test that saves, reloads, and compares catches all of that automatically.

---

## Tool: GUT

**Use GUT (Godot Unit Test), version 9.x** (the Godot 4 line). Check its README for the release that supports **4.6** before installing.
- Install through the AssetLib, or copy into `kobolds_rts/addons/gut/`, then enable it under Project Settings → Plugins.
- **Commit `addons/gut/`**, because CI needs it in the repo.
- Tests go in `kobolds_rts/test/` as scripts that `extend GutTest`, with functions named `test_*`.
- Runs headless from the command line, with a non-zero exit code on failure, which is what CI needs:

```sh
# from kobolds_rts/
godot --headless -s addons/gut/gut_cmdln.gd -gdir=res://test -ginclude_subdirs -gexit
```

The alternative, gdUnit4, is better at simulating mouse and keyboard input. Save/load tests don't need input, so GUT's simpler setup wins here.

---

## Step 0: prep refactors (make save/load testable)

Today, saving and loading are tied to the UI and the disk. Each change below is small and doesn't change behaviour.

1. **Pull the save sequence out of `PauseMenu.gd:76-91`.** The pause menu walks the tree and calls `save_game_manager_data()`, `save_tilemap_location()`, `save_player_data()`, `save_units()`, `save_game()` in a specific order. Move that into `SaveLoadManager.save_current_game(game_root)`, and have the pause menu call it. Otherwise each test has to copy the sequence, and the tests drift from the real thing.
2. **Split "build the save data" from "write it to disk".** Add `build_save_data(game_root) -> Dictionary`, which does everything `save_current_game()` does except writing, and returns a deep copy of `contents_to_save`. `save_game()` then writes the result. This is the snapshot the tests compare.
3. **Split "read the file" from "load the data".** `load_game()` becomes: read the file, then call `load_from_data(data)`. Tests can then do an in-memory round trip with no disk involved.
4. **Don't let loading free the test runner.** `load_game()` does `present_scene = get_tree().current_scene` … `present_scene.queue_free()`. Under GUT, the current scene is **GUT's own runner**, so a test that calls the loader would free its own test framework. Have `load_from_data()` return the new `base_map` and leave freeing the old scene to the caller (the menus call `queue_free()` themselves; tests use `autofree`).
5. **Make the save path overridable.** `const save_location = "user://SaveFile.json"` becomes a `var`, so file-level tests can write to `user://test_save.dat` and never clobber your real save. (Side note: the file says `.json`, but `store_var()` writes Godot's binary format. Harmless, just misleading.)
6. **A way to reset global state between tests.** `GameManager` and `SaveLoadManager` are autoloads, so state leaks from one test into the next. `GameManager.clear_data()` already exists. Make sure it and `SaveLoadManager._clear_contents_to_save()` are called in `before_each()`. Note that `_clear_contents_to_save()` resets `game_manager_data` **without** `current_map_scene_path`, a key the original dict has, so a second save in the same session could behave differently from the first. Worth a look while you're in there.

---

## Level 1: pure logic tests (an evening)

These need no scenes or maps. File: `test/unit/test_save_logic.gd`.

```gdscript
extends GutTest

# Saves store these enums as raw ints. Inserting a value (instead of appending)
# silently corrupts every older save, so pin the current values.
func test_enums_are_append_only():
	assert_eq(Command.Type.ATTACK, 6)
	assert_eq(Command.Type.FOLLOW, 7)
	assert_eq(UnitStateMachine.Commands.ATTACK, 5)
	assert_eq(UnitStateMachine.Commands.FOLLOW, 6)
	assert_eq(UnitStateMachine.State.DYING, 4)

# Only unit-targeting commands get their target_path remapped on save/load.
func test_targets_unit():
	assert_true(Command.targets_unit(Command.Type.ATTACK))
	assert_true(Command.targets_unit(Command.Type.FOLLOW))
	assert_false(Command.targets_unit(Command.Type.MOVE))
	assert_false(Command.targets_unit(Command.Type.ATTACK_MOVE))
	assert_false(Command.targets_unit(Command.Type.PATROL))

func test_command_dict_round_trip():
	var original := Command.new(Command.Type.ATTACK, Vector2(10, 20), 1234, NodePath("/root/Game/Kobold"))
	var copy := Command.from_dict(original.to_dict())
	assert_eq(copy.type, original.type)
	assert_eq(copy.position, original.position)
	assert_eq(copy.timestamp, original.timestamp)
	assert_eq(copy.target_path, original.target_path)

func test_old_command_dict_without_target_path_still_loads():
	var copy := Command.from_dict({"type": Command.Type.MOVE, "position": Vector2.ZERO, "timestamp": 0})
	assert_eq(copy.target_path, NodePath())

func test_attack_target_survives_index_round_trip():
	# Plain nodes are enough: these helpers only use get_node_or_null()/get_path().
	var attacker = add_child_autofree(Node2D.new())
	var target = add_child_autofree(Node2D.new())
	var index_by_instance_id := {attacker.get_instance_id(): 0, target.get_instance_id(): 1}
	var command := Command.new(Command.Type.ATTACK, Vector2.ZERO, 0, target.get_path()).to_dict()

	var saved := SaveLoadManager._prepare_command_dict_for_save(command, attacker, index_by_instance_id)
	assert_false(saved.has("target_path"))
	assert_eq(saved.target_index, 1)

	var unit_parameters := {0: {"unit_object": attacker}, 1: {"unit_object": target}}
	SaveLoadManager._resolve_command_target(saved, unit_parameters)
	assert_eq(saved.target_path, target.get_path())

func test_follow_target_survives_index_round_trip():
	var follower = add_child_autofree(Node2D.new())
	var leader = add_child_autofree(Node2D.new())
	var index_by_instance_id := {follower.get_instance_id(): 0, leader.get_instance_id(): 1}
	var command := Command.new(Command.Type.FOLLOW, Vector2.ZERO, 0, leader.get_path()).to_dict()

	var saved := SaveLoadManager._prepare_command_dict_for_save(command, follower, index_by_instance_id)
	assert_false(saved.has("target_path"))
	assert_eq(saved.target_index, 1)

	var unit_parameters := {0: {"unit_object": follower}, 1: {"unit_object": leader}}
	SaveLoadManager._resolve_command_target(saved, unit_parameters)
	assert_eq(saved.target_path, leader.get_path())

func test_dead_attack_target_saves_as_minus_one():
	var attacker = add_child_autofree(Node2D.new())
	var command := Command.new(Command.Type.ATTACK, Vector2.ZERO, 0, NodePath("/root/Gone")).to_dict()
	var saved := SaveLoadManager._prepare_command_dict_for_save(command, attacker, {})
	assert_eq(saved.target_index, -1)
```

These run with no prep refactors at all, so they're the quickest way to get the CI pipeline green.

---

## Level 2: save → load → save, compare (a weekend)

This is the main event. File: `test/integration/test_save_load_round_trip.gd`.

**Idea:** set up a small game, let it run, take snapshot A, load from A, take snapshot B, and assert A == B. If any field doesn't survive the trip, the diff shows exactly which unit and which key.

**Fixture:** a small test map, e.g. `test/fixtures/SaveLoadTestMap.tscn`, with two teams and 3-4 units each, including one of each unit type (Kobold, Lizardkin, Scout, Deathknight). Keep it tiny so tests run in seconds. **Open question:** how a non-loaded game is started today (map scene + `BaseMap` setup + players). Check this when writing `_start_test_game()`, and reuse the real start path rather than hand-building the tree.

**Scenarios worth scripting** (each one a test):
- Idle units only (the baseline).
- Units mid-move, with `movement_target`/`previous_movement_target` set.
- A patrol (`previous_movement_target` matters here).
- Units mid-fight: `attack_target_index`, damaged health, `last_attacker_team`. `TargetingComponent.attackers_count` isn't saved (it's rebuilt by `targeting.set_target()` during load), so a save-dict comparison can't see it. Check it with a separate assertion on the live nodes after loading.
- A shift-queued `ATTACK` on a unit with a **higher save index** than the attacker (the case `_resolve_command_target()` exists for).
- An active or shift-queued `FOLLOW` on a unit with a higher save index (same remapping path as `ATTACK`).
- A unit mid-death-animation (`state = DYING`).
- Fog: `explored_cells` survive.
- Score/combo values survive.

```gdscript
extends GutTest

var _game

func before_each():
	GameManager.clear_data()
	SaveLoadManager._clear_contents_to_save()

func test_round_trip_mid_fight():
	_game = await _start_test_game()          # loads the fixture map
	_issue_attack(_game, "Kobold1", "Lizardkin1")
	await wait_physics_frames(60)              # check your GUT version's wait helper name

	var before := SaveLoadManager.build_save_data(_game)
	var loaded = SaveLoadManager.load_from_data(before.duplicate(true))
	_game.queue_free()
	_game = loaded
	await wait_physics_frames(2)               # load_state is applied via call_deferred
	var after := SaveLoadManager.build_save_data(_game)

	SaveCompare.assert_same(self, before, after)
```

**`test/helpers/SaveCompare.gd`:** compares two save dictionaries recursively and reports the **path** of the first difference (e.g. `Units[3].command_queue[1].target_index: 2 != -1`). Plain `assert_eq_deep` only says "not equal", which is useless on a 2,000-key dictionary. Rules:
- Round `Vector2` to about 0.01 (loading re-adds nodes, and one physics step can nudge positions).
- Skip `timestamp` in commands (input time, meaningless after a load).
- Compare `Units` **in order**, because cross-references are save-order indices. If the order after loading doesn't match, that's either a real bug or a sign the test should match units by some stable key. Look into it the first time it fails.

**What this catches:** any field added to a unit but not saved, saved but not loaded, or loaded but overwritten during setup (for example `BaseMap.instantiate_units()` re-running ownership/selection setup after `load_data()`).

---

## Level 3 (later): play forward after loading, compare outcomes

Run the original world N more frames, and run the loaded world N frames from the same point. Compare **outcomes**, not exact positions: who died, which commands completed, who's targeting whom, and score.

**Blocked on determinism:** `VisionComponent.initialize()` re-rolls `_scan_cooldown = randf() * SCAN_INTERVAL` when a unit is created, so a loaded world scans on different ticks than the original and drifts. Fixing `notes_multiplayer.md` Issue 3 (deterministic stagger) helps multiplayer **and** makes this test possible, so do that first. Until then, Level 3 would be a flaky test, and a flaky test is worse than none because you learn to ignore it.

---

## Bonus: old save files as fixtures

Whenever save data changes shape (a new field, a new enum value), copy a save from before the change into `test/fixtures/saves/<date>_<what changed>.dat`. One test loads each fixture and asserts it doesn't crash and has the expected unit count. This directly protects against the "inserted an enum value and broke old saves" class of bug. Decide up front whether old saves are supported at all. If not, skip this.

---

## CI: run on every pull request

Yes, this works with GitHub Actions. Godot runs headless on GitHub's Linux machines, with no GPU or display needed. Physics and navigation work headless, and rendering uses a dummy driver.

**File:** `.github/workflows/tests.yml` at the **repo root** (not inside `kobolds_rts/`):

```yaml
name: Tests

on:
  pull_request:
  push:
    branches: [main]

jobs:
  test:
    runs-on: ubuntu-latest
    env:
      # Must match your editor exactly (Help → About). e.g. 4.6.1-stable
      GODOT_VERSION: 4.6-stable
    steps:
      - uses: actions/checkout@v4

      - name: Cache Godot
        id: cache-godot
        uses: actions/cache@v4
        with:
          path: ~/godot
          key: godot-${{ env.GODOT_VERSION }}

      - name: Download Godot
        if: steps.cache-godot.outputs.cache-hit != 'true'
        run: |
          mkdir -p ~/godot
          wget -q https://github.com/godotengine/godot-builds/releases/download/${GODOT_VERSION}/Godot_v${GODOT_VERSION}_linux.x86_64.zip
          unzip -q Godot_v${GODOT_VERSION}_linux.x86_64.zip -d ~/godot
          mv ~/godot/Godot_v${GODOT_VERSION}_linux.x86_64 ~/godot/godot

      # .godot/ is gitignored, so a fresh checkout has no imported assets and
      # no class_name cache. Import first or every class_name lookup fails.
      - name: Import project
        working-directory: kobolds_rts
        run: ~/godot/godot --headless --import

      - name: Run tests
        working-directory: kobolds_rts
        run: ~/godot/godot --headless -s addons/gut/gut_cmdln.gd -gdir=res://test -ginclude_subdirs -gexit
```

Notes:
- Downloading Godot directly from the official builds repo avoids depending on a third-party Docker image, and the cache means it only downloads once per version.
- **Keep `GODOT_VERSION` in sync with your editor.** When you upgrade Godot locally, bump it in the same PR.
- **Cost:** private repos on GitHub Free get 2,000 Actions minutes/month. A run like this should take 1-3 minutes, so that's hundreds of PRs per month.
- **First-run gotcha:** if the import step prints errors about missing assets or scripts, run the same two commands locally in a fresh clone to reproduce. Remember that `.godot/` won't exist there either.

---

## Enforcing it (the part that matters)

Running tests on a PR only **shows** a ✅/❌ next to it. Blocking the merge button on ❌ takes a **branch protection rule** (or "ruleset") on `main` that requires the `test` check to pass.

**Caveat: this repo is private.** On a personal account with **GitHub Free**, branch protection and rulesets are not enforced on private repos. You can configure them, but GitHub won't block anything. (Double-check this in repo Settings → Branches; GitHub shows a banner when a rule won't be enforced.) Options:

1. **GitHub Pro (about $4/month):** enables enforced branch protection on private repos. Then: Settings → Branches (or Rules → Rulesets) → target `main` → "Require status checks to pass" → add `test`. Optionally also "Require a pull request before merging", so nothing (including you) pushes straight to `main`.
2. **Make the repo public:** enforcement is free. It's also relevant to the resume question, but it's a bigger decision (code and art become visible), so it's yours to make.
3. **Soft enforcement (free, works today):** the ❌ still appears on the PR, and GitHub can email you when a check fails. You *could* merge anyway, but it's in your face. Add a habit rule to the notes workflow: "PRs merge green."
4. **Local backstop (free):** a git `pre-push` hook that runs the GUT command and refuses to push if it fails. It needs Godot on your PATH and only protects your machine, but it catches failures before CI does.

Recommended: start with 3 + 4 now, then switch to 1 or 2 when you want it to be strict.

---

## Order of work

1. Install GUT, write the Level 1 tests, and run them locally.
2. Add the CI workflow and get it green on a PR (prove the pipeline works on the easy tests).
3. Turn on whichever enforcement option you pick.
4. Do the Step 0 prep refactors, one PR each, with Level 1 staying green throughout.
5. Build the test fixture map and `SaveCompare`, then the Level 2 scenarios, one at a time. Expect the first runs to find real bugs. That's the point.
6. Later: fix the `randf()` determinism, then Level 3.

## Done when

- `godot --headless … gut_cmdln.gd` runs all save/load tests locally in under ~30 s.
- Every PR to `main` runs them automatically, and a failing test is visible on the PR (and blocks the merge, if enforcement is on).
- Adding a field to `Unit` without saving it makes a Level 2 test fail with a message naming that field.
