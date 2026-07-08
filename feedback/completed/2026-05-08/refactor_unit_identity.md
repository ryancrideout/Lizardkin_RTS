# Refactor: Unify Unit Identity

Covers item 10 in `general_feedback.md`.

---

## Status check against the Command Class refactor

Good instinct to ask, but this one barely moves. Every file this doc touches — `Unit.gd`, `SaveLoadManager.gd`, `BaseMap.gd` — is untouched by `command_class_refactor` (that branch only changed `Command.gd`, `Player.gd`, and `UnitStateMachine.gd`). All of this doc's citations in those three files still point at the exact right lines.

The one thing that did drift: `Player.gd` grew substantially from the command work (new command-related fields and rewritten input methods), which pushed `_execute_box_selection()` — and the `valid_commanders.has(player_id)` check this doc rewrites in Step 3 — down from line 243 to **line 182**. Fixed both citations below. Nothing else in this doc needed to change; it's fully independent of the command refactor otherwise.

---

## The Problem

A unit currently carries **four parallel systems** that all answer the same question: "who owns this unit?"

| Field | Type | Where it comes from | What it's used for |
|---|---|---|---|
| `unit_owner` | live node ref | Set at spawn by `BaseMap._set_unit_owner()` | Everything at runtime — color material, `last_attacker_team`, vision filtering |
| `unit_owner_id` | int | `@export` on the scene, loaded from UnitData | Only exists to re-resolve `unit_owner` after load |
| `unit_color` | string | `@export` on the scene, loaded from UnitData | Fallback when `unit_owner` is null at `_ready()` |
| `valid_commanders` | array of ints | `@export` on the scene, loaded from UnitData | Controls which players can select the unit (`Player.gd:243`) |

The comment at `Unit.gd:7–8` is the author's own acknowledgement that this needs fixing.

---

## Why It Got This Way

The sequence was probably:

1. Early on, units were exported with `unit_owner_id`, `unit_color`, and `valid_commanders` baked directly into each unit scene.
2. Later, Player nodes were added, so `unit_owner` (the live node ref) was bolted on for runtime convenience.
3. `_set_color()` became a fallback for the editor/pre-load path when `unit_owner` doesn't exist yet.
4. Save/load can't serialize node refs, so `unit_owner_id` was kept as the serialization anchor.

The result: color is stored in two places (on Player as `player_color`, on Unit as `unit_color`), ownership is stored in two places (`unit_owner` + `unit_owner_id`), and "who can select this unit" is a stored array instead of a derived check.

---

## The Core Insight

A unit's identity is `player_id` (an int). That's it. Everything else is derived from it.

---

## Step-by-Step Fix

### Step 1: Rename `unit_owner_id` to `player_id` on Unit

`unit_owner_id` is already doing the right job — it's the int that survives serialization and resolves the live node ref at load time. It just has the wrong name. Rename it to `player_id`.

`BaseMap._set_unit_owner()` (line 95) already uses this pattern correctly — it reads the int, looks up the Player node in `player_map`, and calls `set_unit_owner()`. Keep that pattern exactly as-is; just update the field name it reads.

Update `SaveLoadManager` to serialize `player_id` instead of `unit_owner_id` (lines 205 and 15 of SaveLoadManager.gd).

---

### Step 2: Remove `unit_color` from Unit

`unit_color` only exists because `_ready()` runs before `set_unit_owner()` is called, leaving `unit_owner` null and forcing a string fallback at `Unit.gd:52–53`. Once the spawn/load order ensures `unit_owner` is set before or immediately after the unit enters the scene tree, this fallback is unnecessary.

The color is fully derived: `player_id` → look up Player → read `player.player_color` → load and apply material. The unit does not need to store it.

Replace `_set_color(unit_color_string)` with a method like `_apply_color_from_owner()` that reads `unit_owner.player_color` directly. Call it from `set_unit_owner()` so the material is applied the moment ownership is established, not at `_ready()`.

Remove `unit_color` from `Unit.load_data()` and from `SaveLoadManager` serialization (lines 16 and 206).

---

### Step 3: Replace `valid_commanders` with a derived check

Currently `Player.gd:182`:
```
if area.collider.get_parent().valid_commanders.has(player_id)
```

Replace with:
```
if area.collider.get_parent().player_id == player_id
```

A unit belongs to one player. If `unit.player_id == this_player.player_id`, this player can select it. The array is redundant and should be deleted.

Remove `valid_commanders` from `Unit.load_data()` and from `SaveLoadManager` serialization (lines 17 and 207).

---

### Step 4: Keep `unit_owner` as a runtime convenience — but make it the single source of truth

`unit_owner` is not a problem; it's the right approach. The problem is that `unit_owner_id`, `unit_color`, and `valid_commanders` duplicate information that `unit_owner` (combined with `player_id`) already provides.

After this refactor:
- `player_id` is the serialization anchor (permanent, survives save/load)
- `unit_owner` is the runtime convenience (resolved at load via `BaseMap._set_unit_owner()`)
- Color and selection eligibility are derived from these two — never stored separately

---

## Impact on `Unit.load_data()`

Before, `load_data()` restores `unit_owner_id`, `unit_color`, and `valid_commanders`. After:

- Restore `player_id` (one int)
- Call `set_unit_owner()` with the resolved Player node — this triggers `_apply_color_from_owner()` automatically

Three fields in `load_data()` collapse to one.

---

## Impact on `SaveLoadManager`

The serialization template (around line 15) currently includes:
```
"unit_owner_id": 0,
"unit_color": "",
"valid_commanders": [],
```

After this refactor it becomes:
```
"player_id": 0,
```

Lines 205–207 in SaveLoadManager (the save path) simplify to a single assignment.

---

## Watch Out: `@export` Fields in Placed Scenes

`unit_owner_id`, `unit_color`, and `valid_commanders` are all `@export` fields, which means their values are currently baked into individual unit instances in your map `.tscn` files via the Godot editor.

When you remove these exports, those per-instance overrides disappear from the scene files. Before doing that:

1. Open each map scene that has placed units.
2. Confirm that every placed unit has the correct `player_id` (formerly `unit_owner_id`) set.
3. Verify that `valid_commanders` values match the single `player_id` you're replacing them with — if any unit has `valid_commanders = [0, 1]` (owned by multiple players), that's a design question to resolve before deleting the field.

This is easy to miss if you only edit the scripts. The scene files need a pass too.

---

## Definition of Done

- [ ] `unit_owner_id` renamed to `player_id` on `Unit.gd` and all references updated
- [ ] `unit_color` field removed from `Unit.gd`; `_set_color()` replaced by `_apply_color_from_owner()` called from `set_unit_owner()`
- [ ] `valid_commanders` field removed from `Unit.gd`; `Player.gd:182` updated to `unit.player_id == player_id`
- [ ] `Unit.load_data()` updated — three identity fields collapse to one
- [ ] `SaveLoadManager` serialization updated — `unit_owner_id`, `unit_color`, `valid_commanders` keys removed, `player_id` key added
- [ ] All placed unit scenes in map `.tscn` files audited and updated
- [ ] Game boots, units render with correct colors, selection works, save/load round-trips correctly
