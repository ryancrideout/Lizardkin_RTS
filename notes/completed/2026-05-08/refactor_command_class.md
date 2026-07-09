# Refactor: Command Class

**Status:** In progress on the `command_class_refactor` branch. Steps 1–6 landed close to plan (minor deviations noted inline below). Steps 7–8 landed only partially — the old coroutine was never actually removed, which is why shift commands don't currently execute. Step 9 and the Save/Load section haven't been started.
**Phase:** Do before Phase 6  
**Closes:** `general_feedback.md` items 7 (coroutine leak) and 8 (typed commands)

**See `command_refactor_progress_review.md` in this same folder for the full bug writeup and recommended fix order** — that doc is the living source of truth for what's actually broken right now (shift commands, double command registration, a few smaller things) and how to fix it. This doc stays as the original plan, with inline notes below marking where implementation diverged from it, so you can tell at a glance which parts of the plan still hold and which need to be revisited alongside the fixes in that other doc.

---

## Overview

This refactor does two things that are tightly coupled enough to do together:

1. **Replaces loose arrays with a typed `Command` class.** Commands currently travel through the system as `["right_click", position, timestamp]`. There is no structure, no type safety, and no way to add fields without updating every place that reads by index. A `Command` class fixes all of this.

2. **Replaces the shift-command coroutine with a queue.** The current shift command system uses `await Signal(self, "command_completed")` inside a `while` loop in `UnitStateMachine.process_command()`. If a unit dies mid-queue, the coroutine hangs forever. The queue-based replacement is simpler, safer, and a natural fit for the `Command` class.

A third benefit falls out for free: the `CommandModifiers` enum can be **deleted from `UnitStateMachine` entirely**. The state machine never needs to know about two-click command assembly — that is `Player`'s job.

---

## Why `CommandModifiers` Is in the Wrong Place

This is the most important design insight in the whole refactor, so it deserves its own section before the implementation details.

`CommandModifiers` exists because some commands (attack-move, patrol) require two inputs: a keypress (A, P) followed by a click. The current code handles this by storing a modifier on each unit's state machine. When a unit receives an "attack_move" string command, it sets `command_modifier = CommandModifiers.ATTACK_MOVE` and waits for the next "right_click" to complete the picture.

The problem: **a modifier is not unit state — it is player input state.** Consider what happens if the player presses A to set attack-move mode, then box-selects ten new units, then right-clicks. Only units that were already selected when A was pressed have the modifier. The newly selected units don't. This is a bug waiting to happen.

The correct model: `Player` is responsible for assembling complete commands before sending them to units. When the player presses A, `Player` records `pending_command_type = Command.Type.ATTACK_MOVE`. When the player right-clicks, `Player` creates `Command.new(Command.Type.ATTACK_MOVE, click_position)` and sends that complete object to all currently selected units — regardless of when they were selected.

Units receive only complete, self-describing `Command` objects. They never receive half-commands. `CommandModifiers` on the state machine goes away.

---

## Current Architecture

### Files involved

| File | What it does relevant to this refactor |
|------|----------------------------------------|
| `src/player/Player.gd` | Reads input, builds command arrays, calls `issue_units_command.rpc()` |
| `src/units/UnitStateMachine.gd` | Receives command arrays, executes them, runs the shift coroutine |
| `kobolds_rts/SaveLoadManager.gd` | Serializes `command`, `command_modifier`, `current_command`, `command_name_list`, `command_position_list` |
| `src/units/Unit.gd` | Calls `load_data()` which restores those same state machine fields |

### How a single command travels through the system today

1. Player reads input in `_read_and_queue_command(event)`
2. Builds a raw array: `["right_click", event_position, Time.get_ticks_msec()]`
3. Appends it to `command_list`
4. In `_physics_process`, `command_list.pop_front()` is called → `issue_units_command.rpc(command_to_issue, position_modifier)`
5. In `issue_units_command`, position offset is applied, then `unit.state_machine.process_command(command_name, command_position, false)` is called on each unit
6. In `process_command`, a string match on `command_name` determines what to do

### How a shift command travels through the system today

1. While shift is held, `_read_shift_command(event)` appends to two parallel lists: `command_name_list` and `command_position_list`
2. When shift is released, `_queue_shift_command()` bundles them: `[command_name_list.duplicate(), command_position_list.duplicate(), timestamp]` and appends to `command_list`
3. In `issue_units_command`, `type_string(typeof(command_name)) == "Array"` detects it is a shift command
4. `unit.state_machine.command_name_list` and `command_position_list` are **directly manipulated** from Player to clear old shift state — this is a particularly leaky coupling
5. `process_command` runs a `while` loop, calling itself recursively for each element and `await`-ing `command_completed` between each

### The coroutine problem in detail

In `UnitStateMachine.process_command()`, line 67–71:

```
while command_name_list.size() != 0:
    var command_name_element = command_name_list.pop_front()
    var command_position_element = command_position_list.pop_front()
    process_command(command_name_element, command_position_element, true)
    await Signal(self, "command_completed")
```

`command_completed` is emitted in two places:
- `_get_transition()` when a `MOVE` command reaches its destination (line 171)
- `_on_MovementCommandTimer_timeout()` when a unit is stuck and there are items in the queue (line 269)

If the unit dies between these emits, the coroutine suspends forever. GDScript coroutines are not garbage-collected while suspended, so the unit's script remains in memory indefinitely.

### Existing enums and variables on `UnitStateMachine`

```
enum Commands        { NONE, MOVE, ATTACK_MOVE, HOLD, PATROL }
var command          → tracks which command the unit is currently executing

enum CommandModifiers { NONE, ATTACK_MOVE, PATROL, AWAITING_COMMAND }
var command_modifier → tracks which two-click command is pending (DELETED after refactor)

@export var current_command = []    → the current command as a raw array
var command_name_list = []          → shift queue: names
var command_position_list = []      → shift queue: positions
signal command_completed            → emitted when a command finishes
```

### The `_deselect_all` coupling

`_deselect_all()` in `Player.gd` (line 110–122) reads `unit.get_ref().state_machine.command_modifier` from each unit to decide whether to skip deselecting it. After this refactor, `command_modifier` no longer exists on the state machine — this logic moves to `Player` and simplifies significantly.

---

## Target Architecture

### The `Command` class

A new file: `src/commands/Command.gd`.

Fields:
- `type: Command.Type` — what action to perform (enum, see below)
- `position: Vector2` — where to perform it; `Vector2.ZERO` for non-positional commands (hold, stop)
- `timestamp: int` — millisecond timestamp from `Time.get_ticks_msec()`; used for multiplayer ordering

The `target` field (a weakref to a specific unit) is intentionally omitted for now. When targeted attacks and abilities are needed in later phases, add it then as a nullable field alongside a `to_dict()` / `from_dict()` extension.

The `Command.Type` enum — include future types as placeholders now. It costs nothing and documents intent:

```
NONE
MOVE            # right-click to a position
ATTACK_MOVE     # move to position, attack enemies along the way
PATROL          # bounce between two positions, attacking enemies
HOLD            # stay put, attack anything in range
STOP            # stop all movement and commands, go idle

# Future — add match cases when these are implemented:
# ATTACK_TARGET    # attack a specific unit by reference
# ABILITY_POSITION # cast ability at a position (Phase 5+)
# ABILITY_TARGET   # cast ability on a specific unit
# BUILD            # construct a building at a position (Phase 10)
# GATHER           # gather resources from a target (Phase 10)
```

Two required methods:
- `to_dict() -> Dictionary` — converts to a primitive dictionary safe for RPC and file I/O
- `static func from_dict(data: Dictionary) -> Command` — reconstructs a Command from such a dictionary

Why these methods matter: Godot's `@rpc` cannot pass custom GDScript objects. `to_dict()` / `from_dict()` is the serialization bridge for both multiplayer and save/load.

### Changes to `Player.gd`

**Remove:**
- `var command_name_list = []` (shift-building list)
- `var command_position_list = []` (shift-building list)
- `var unit_command_modifier` (reads per-unit modifier — no longer exists)
- `var command_issued` (raw array builder)

**Add:**
- `var pending_command_type: Command.Type = Command.Type.NONE` — tracks the first half of a two-click command. Shared between shift and non-shift modes.
- `var shift_command_queue: Array = []` — holds complete `Command` objects being assembled while shift is held. Replaces the parallel name/position lists.

**`command_list`** stays, but its elements change from raw arrays to `Command.to_dict()` dictionaries (RPC-safe). For shift commands, elements become an array of dictionaries plus a flag.

**`_read_and_queue_command(event)`** is rewritten:
- KEY_A → set `pending_command_type = Command.Type.ATTACK_MOVE`, nothing else
- KEY_P → set `pending_command_type = Command.Type.PATROL`, nothing else
- KEY_H → create a complete `Command` of type `HOLD`, append to `command_list`, reset `pending_command_type`
- KEY_S → create a complete `Command` of type `STOP`, append to `command_list`, reset `pending_command_type`
- Right-click → create `Command.new(pending_command_type if not NONE else MOVE, position)`, reset `pending_command_type`, append to `command_list`
- Left-click → if `pending_command_type != NONE`, create the command with this position and reset; otherwise, this is just selection and no command is needed here

**`_read_shift_command(event)`** is rewritten with the same logic, but complete Commands go into `shift_command_queue` instead of `command_list`. The `pending_command_type` variable is used identically — pressing A sets it, the next click consumes it and creates a complete `Command`.

**`_queue_shift_command()`** (called on shift release) packages `shift_command_queue` into a single entry in `command_list` and clears `shift_command_queue` and `pending_command_type`.

**`_deselect_all()`** is simplified: remove all per-unit `command_modifier` checks. The gating happens at the call site instead. In `_unhandled_input`, before calling `_deselect_all.rpc()` on left-click press, check: if `pending_command_type != Command.Type.NONE`, the player is completing a two-click command — skip the deselect and handle the click as a command completion instead.

**`issue_units_command()`** is updated to accept Command dictionaries, deserialize them via `Command.from_dict()`, apply position offsets to `cmd.position`, then call `unit.state_machine.process_command(cmd, is_shift)` with a typed object. It no longer directly manipulates `unit.state_machine.command_name_list` or `command_position_list` — those are gone.

### Changes to `UnitStateMachine.gd`

**Remove:**
- `enum CommandModifiers` and `var command_modifier` — deleted entirely
- `var command_name_list = []` and `var command_position_list = []` — replaced by queue
- `@export var current_command = []` — replaced by `active_command`
- The entire coroutine inside `process_command` (the `await` loop)
- All string matching on command names (`"attack_move"`, `"right_click"`, etc.)

**Rename:**
- `var command = Commands.NONE` → `var active_command_type: Commands = Commands.NONE`

  The `Commands` enum (NONE, MOVE, ATTACK_MOVE, HOLD, PATROL) still serves a real purpose: `_get_transition()` needs to know what the unit is currently executing in order to make decisions (patrol reversal, attack-move engagement). Rename the *variable* to `active_command_type` to avoid confusion with the new `Command` class. The enum name `Commands` can stay or be renamed to `ActiveCommandType` — either works.

**Add:**
- `var active_command: Command = null` — the Command currently being executed
- `var command_queue: Array = []` — pending Commands (replaces the parallel lists)
- `func _execute_command(command: Command)` — private method, extracts the match logic from `process_command`
- `func _on_command_completed()` — private method, pops and executes the next item from the queue

**`process_command(command: Command, is_shift: bool)`** becomes very simple:
- If unit is dying: return immediately
- If not a shift command: clear `command_queue`, call `_execute_command(command)`
- If a shift command: append `command` to `command_queue`. If the unit is currently idle and `active_command` is null, immediately pop and execute.

**`_execute_command(command: Command)`** holds the logic currently spread across `process_command`'s match statement:
- Set `active_command = command`
- Match on `command.type` (not a string — a `Command.Type` enum value)
- Set `active_command_type` accordingly
- Call `parent.set_movement_target()`, `_set_state()`, etc.

**`_on_command_completed()`** is the replacement for the coroutine. It is called wherever `command_completed` was previously emitted AND wherever the coroutine logic would have resumed:
- If state is dying: clear `command_queue`, return
- If `command_queue` is not empty: call `_execute_command(command_queue.pop_front())`
- If empty: `active_command = null`, `active_command_type = Commands.NONE`

In `_ready()`, connect `command_completed` to `_on_command_completed` so it is called automatically every time the signal fires. The signal continues to be emitted from the same places (`_get_transition()` on destination reached, `_on_MovementCommandTimer_timeout()` when stuck) — those don't change.

**`_on_StopTimer_timeout()`** needs to clear both `active_command` and `command_queue` in addition to the existing `active_command_type = Commands.NONE`.

**`_on_MovementCommandTimer_timeout()`** currently checks `command_name_list.size() != 0` to detect shift queue items. After the refactor, this becomes `command_queue.size() != 0`.

### Architecture diagram

```plantuml
@startuml
skinparam componentStyle rectangle

package "Player.gd" {
  [Input Handler] as IH
  [pending_command_type] as PCT
  [shift_command_queue] as SCQ
  [command_list] as CL
}

package "Command.gd" {
  [Command.Type enum] as CTE
  [to_dict() / from_dict()] as SER
}

package "UnitStateMachine.gd" {
  [process_command(cmd, is_shift)] as PC
  [_execute_command(cmd)] as EC
  [command_queue: Array] as CQ
  [_on_command_completed()] as OCC
  [_get_transition()] as GT
}

IH --> PCT : "A/P key sets pending type"
IH --> SCQ : "shift clicks build queue"
IH --> CL : "complete Commands (as dicts)"
CL --> PC : "issue_units_command.rpc()"
PCT --> CL : "consumed by next click"

PC --> CQ : "shift=true: append"
PC --> EC : "shift=false: clear queue + execute"
CQ --> EC : "_on_command_completed pops next"
GT --> OCC : "emits command_completed signal"
OCC --> EC : "if queue not empty"

note right of PCT
  Replaces CommandModifiers
  on UnitStateMachine
end note

note right of CQ
  Replaces command_name_list
  + command_position_list
  + the await coroutine
end note
@enduml
```

---

## Implementation Steps

Work through these in order. Each step is independently testable.

### Step 1 — Create `src/commands/Command.gd`

Create the directory `src/commands/` and the file `Command.gd` inside it.

Define `class_name Command` so it is globally available without imports.

The `Type` enum should be defined as a nested enum on the class (e.g., `enum Type { NONE, MOVE, ... }`). This way it is accessed as `Command.Type.MOVE`, which is readable and namespaced.

The `_init()` constructor should accept `type` as required, and `position` and `timestamp` as optional with sensible defaults (`Vector2.ZERO` and `0` respectively). GDScript constructors use `func _init(...)`.

`to_dict()` returns a `Dictionary`. All values must be Godot primitives: `type` as an int (enums are ints), `position` as `Vector2`, `timestamp` as int. `Vector2` is RPC-safe in Godot 4.

`from_dict(data: Dictionary)` is a `static func` that calls `Command.new(data.type, data.position, data.timestamp)` and returns the result. Static functions on GDScript classes are called as `Command.from_dict(...)`.

**Verify:** In a temporary test script or the Godot REPL, create a `Command`, call `to_dict()`, pass the result to `from_dict()`, and confirm the round-trip produces an equal object.

**As implemented:** two small deviations. The file landed at `src/globals/Command.gd` instead of `src/commands/` — harmless, since `class_name` is globally resolvable regardless of path, just a folder-organization drift. More importantly, `from_dict()` is missing the `static` keyword this step calls for — it's currently an instance method, which will throw ("cannot call non-static function without instance") the moment anything actually calls `Command.from_dict(...)` as a class-level function. It's not causing problems yet only because nothing calls it yet (see the Step 6 note below). Cheap to add now.

---

### Step 2 — Update `Player.gd` variables

This is a bookkeeping-only step — change the declarations, don't touch any logic yet.

- Add `var pending_command_type: Command.Type = Command.Type.NONE`
- Add `var shift_command_queue: Array = []`
- Remove `var command_name_list = []`
- Remove `var command_position_list = []`
- Remove `var unit_command_modifier`
- Remove `var command_issued`

The `command_list` variable stays. Its type will shift from arrays of raw values to a mix of `Command.to_dict()` results, but that happens in later steps.

**Verify:** The game still runs (nothing uses the removed variables in any method yet — confirm by doing a project search for each removed name before deleting).

---

### Step 3 — Rewrite `_read_and_queue_command()` in `Player.gd`

This method reads non-shift input and builds commands for `command_list`.

**Key behavior changes:**

For A and P keypresses: instead of creating `["attack_move", null, timestamp]` and appending to `command_list`, simply set `pending_command_type`. Do not touch `command_list`. No command is issued yet.

For H and S keypresses: create a `Command` of the appropriate type (HOLD or STOP) with `Vector2.ZERO` as position, call `to_dict()` on it, and append the dict to `command_list`. Also reset `pending_command_type = Command.Type.NONE` in case the player pressed A before pressing H.

For right-click: the position comes from the mouse event (same calculation as today). The command type is `pending_command_type` if it is not NONE, otherwise `Command.Type.MOVE`. Create the `Command`, call `to_dict()`, append to `command_list`, reset `pending_command_type = Command.Type.NONE`.

For left-click: in the current code, left-click is forwarded to the state machine to handle "completing a patrol command". After this refactor, left-click in non-shift mode only matters if `pending_command_type != NONE`. If so, create the appropriate command and reset pending. If not, left-click in non-shift mode is purely selection and no command entry should be created. Note: you will also need to update `_unhandled_input` to check `pending_command_type` before calling `_deselect_all.rpc()` on left press — see Step 5.

**Verify:** Test attack-move, patrol, move, hold, and stop in single-player. Commands should behave identically to before.

---

### Step 4 — Rewrite `_read_shift_command()` and `_queue_shift_command()` in `Player.gd`

**`_read_shift_command(event)`** works the same way as `_read_and_queue_command`, with one difference: complete `Command` objects go into `shift_command_queue` (not `command_list`), and the pending type is consumed the same way.

For key events (A, P, H, S): same rules as Step 3 — A and P set `pending_command_type`, H and S create complete Commands and append to `shift_command_queue`.

For mouse button events: same click handling as Step 3, but append to `shift_command_queue`. The shift line drawing logic (calls to `select_draw.queue_shift_line()` and `select_draw.draw_shift_lines()`) and `previous_mouse_location` tracking are unchanged — those are visual feedback, not command logic.

**`_queue_shift_command()`** (called on shift release):
- Clear shift line canvas and reset `previous_mouse_location` (same as today)
- Package `shift_command_queue` into a single entry in `command_list`. A clean structure is a dictionary: `{ "commands": shift_command_queue_as_list_of_dicts, "is_shift": true, "timestamp": Time.get_ticks_msec() }`. The exact shape is up to you, but it needs to survive RPC and be distinguishable from a single command.
- Clear `shift_command_queue` and reset `pending_command_type = Command.Type.NONE`

**Verify:** Shift-queued move commands work. Then test shift-queue with attack-move (A then right-click while holding shift).

**As implemented:** `_queue_shift_command()` appends `shift_command_queue` to `command_list` by reference but never clears or resets it afterward — this line's own instruction ("Clear `shift_command_queue` and reset `pending_command_type`") got dropped. Since GDScript arrays are reference types, this means separate shift sessions end up aliased into the same array object, corrupting already-queued entries. Full detail and fix in `command_refactor_progress_review.md` §2a.

---

### Step 5 — Update `_deselect_all()` and `_unhandled_input()` in `Player.gd`

**`_deselect_all()`** can be simplified. Remove the entire per-unit `command_modifier` check. The method should just iterate `weakref_selected` and deselect everything unconditionally. The decision about whether to deselect is now made at the call site.

**`_unhandled_input()`**, in the left-click pressed branch (currently line 76–77):

```
_deselect_all.rpc()
_start_box_selection(event)
```

Needs a gate before `_deselect_all.rpc()`:

- If `pending_command_type != Command.Type.NONE`: the left-click is completing a two-click command (e.g., patrol's second click). Create the appropriate command, append to `command_list`, reset `pending_command_type`, and return — do NOT deselect and do NOT start box selection.
- If `pending_command_type == Command.Type.NONE`: proceed as normal — call `_deselect_all.rpc()` and start box selection.

**Verify:** Pressing A, then left-clicking in empty space should issue an attack-move command to selected units without deselecting them. Pressing A and then left-clicking without any pending command type should deselect and start selection as normal.

**As implemented — this is the root of the "double registration" bug.** The `_unhandled_input()` gate was added, but the "and return" instruction above was not: there's no early return after handling the two-click completion, so execution falls through to the later call to `_read_and_queue_command(event)` in the same function, which has its *own* copy of this same `pending_command_type != NONE` check (from Step 3) and creates a second, duplicate command for the same click. On top of that, `pending_command_type` is never actually reset after a left-click completion in any of the three places that consume it — every reset line is commented out. Full detail and fix (consolidate to one site, add the return, uncomment the resets) in `command_refactor_progress_review.md` §7.1–§7.4.

---

### Step 6 — Update `issue_units_command()` in `Player.gd`

This is the RPC method that receives command data and dispatches to each unit's state machine.

The method signature may need a new parameter. Currently: `issue_units_command(command_to_issue_array, position_modifier)`. After the refactor, consider: `issue_units_command(command_data, position_modifier, is_shift)` where `command_data` is either a single command dict or an array of command dicts depending on `is_shift`.

Inside the method:
- Remove the `type_string(typeof(command_name)) == "Array"` check — this is exactly the kind of implicit type detection the refactor eliminates
- Remove the direct manipulation of `unit.state_machine.command_name_list` and `command_position_list` — those variables no longer exist
- For single commands: call `Command.from_dict(command_data)` to get a typed object, apply `position_modifier[unit_index]` to `cmd.position`, then call `unit.state_machine.process_command(cmd, false)`
- For shift commands: loop through `command_data` (an array of dicts), call `Command.from_dict()` on each, apply position offsets, then call `unit.state_machine.process_command(cmd, true)` for each

**Important:** Position offset should only be applied when `cmd.position != Vector2.ZERO`. Commands like HOLD and STOP have `Vector2.ZERO` positions and should not have formation offsets added. The same null check that currently exists (`if command_position != null`) should become an explicit zero-position check.

Also update `_physics_process` to structure `command_list` entries into whatever format `issue_units_command` now expects.

**Verify:** In multiplayer, commands issued by one peer appear correctly on the other.

**As implemented:** three deviations. `Command.from_dict()` is never actually called — `issue_units_command` reads plain `Dictionary` values via GDScript's dot-access sugar instead of reconstructing typed `Command` objects, so the "deserialize via `from_dict()`" part of this step didn't happen (harmless today, since dict dot-access works, but means the `Command` class's type safety isn't actually realized on the receiving end). The position-offset guard still checks `!= null` instead of `!= Vector2.ZERO` as this step's "Important" callout specifies — since dict positions are always a real `Vector2` now, that check is permanently true, so HOLD/STOP commands get formation offsets applied to a position that's never used. And for shift commands, the same array/dict objects get shared across every unit in the `for unit in selected:` loop instead of duplicated per-unit, so position offsets compound cumulatively across selected units. Detail and fixes in `command_refactor_progress_review.md` §2b and §7.5.

---

### Step 7 — Rewrite `UnitStateMachine.process_command()` and add `_execute_command()`

This is the heart of the state machine refactor.

**New `process_command(command: Command, is_shift: bool)`:**
- Guard: if `state == states.dying`, return immediately
- If not a shift command: clear `command_queue`, call `_execute_command(command)`
- If a shift command: append `command` to `command_queue`. Then check: if `active_command == null` (nothing currently executing), pop from queue and call `_execute_command`. This handles the case where shift commands arrive while the unit is idle.

**New `_execute_command(command: Command)`:**
- Set `active_command = command`
- Match on `command.type` using enum values (`Command.Type.MOVE`, `Command.Type.ATTACK_MOVE`, etc.)
- Each case sets `active_command_type` and calls the appropriate unit methods and state transitions

  The mapping from old string commands to new enum types:
  | Old string | New `Command.Type` |
  |------------|--------------------|
  | `"right_click"` with no modifier | `MOVE` |
  | `"right_click"` with ATTACK_MOVE modifier | `ATTACK_MOVE` |
  | `"right_click"` with PATROL modifier | `PATROL` |
  | `"left_click"` completing ATTACK_MOVE | `ATTACK_MOVE` |
  | `"left_click"` completing PATROL | `PATROL` |
  | `"hold"` | `HOLD` |
  | `"stop"` | `STOP` |
  | `"attack_move"` (the modifier-setter) | *eliminated — never reaches state machine* |
  | `"patrol"` (the modifier-setter) | *eliminated — never reaches state machine* |

  Notice that the old `"attack_move"` and `"patrol"` string commands that only set `command_modifier` disappear entirely — they were the first half of two-click assembly, which now happens in `Player`.

**Verify:** Each command type works in isolation in single-player.

**As implemented — this is the actual reason shift commands don't work.** `_execute_command()` was added as described and correctly matches on `Command.Type`. But `process_command()` was *not* rewritten per this step's spec — it still contains the pre-refactor recursive `while ... await Signal(...)` coroutine, and it still expects to receive the *entire* shift batch in one call rather than one `Command` at a time. Because the recursive calls always pass `is_shift_command = true` back into the same branch, the individual popped commands are never actually routed to `_execute_command()` — the recursion just cascades into itself and stalls on a signal that nothing ever triggers. Non-shift commands are unaffected (they skip straight to `_execute_command()`), which is why regular right-click moves still work and only shift breaks. Full trace and the rewrite needed in `command_refactor_progress_review.md` §1.

---

### Step 8 — Add the command queue and replace the coroutine

**Add to `_ready()`:** connect `command_completed` signal to `_on_command_completed`. This replaces the `await` pattern with a proper signal handler.

**New `_on_command_completed()`:**
- If `state == states.dying`: clear `command_queue`, return. This is the death guard that closes the coroutine leak.
- If `command_queue.size() > 0`: call `_execute_command(command_queue.pop_front())`
- Otherwise: set `active_command = null`, set `active_command_type = Commands.NONE`

**`_on_MovementCommandTimer_timeout()`** — the check `if command_name_list.size() != 0` becomes `if command_queue.size() != 0`. The `command_completed.emit()` call stays in the same place and the signal handler takes it from there.

**`_on_StopTimer_timeout()`** — add `command_queue.clear()` and `active_command = null` alongside the existing `command = Commands.NONE` (which will be renamed to `active_command_type = Commands.NONE`).

**Verify:** Shift-queued commands execute in order. Kill a unit mid-queue and confirm no errors — the death guard in `_on_command_completed` should fire and clear cleanly.

**As implemented:** `_on_command_completed()` was added and connected to the signal in `_ready()` as described. But since the old coroutine in `process_command()` was never removed (Step 7 note above), the two now coexist and fight over `command_queue` — when a command completes, both the suspended coroutine and this signal handler try to pop and advance the queue, so this step's verification ("shift-queued commands execute in order") can't actually pass yet; nothing reaches this handler correctly until Step 7 is fixed. Separately, `_on_MovementCommandTimer_timeout()` still checks `command_type_list.size() != 0` (a vestigial field that nothing populates, always empty) rather than `command_queue.size() != 0` as this step calls for — that rename didn't happen. Detail in `command_refactor_progress_review.md` §1 and §3.2.

---

### Step 9 — Clean up `UnitStateMachine.gd` declarations

Not started yet. Now that the logic is rewritten:

- Delete `enum CommandModifiers` and `var command_modifier`
- Delete `var command_name_list` and `var command_position_list`
- Delete `@export var current_command`
- Rename `var command = Commands.NONE` to `var active_command_type: Commands = Commands.NONE`
- Add `var active_command: Command = null`
- Add `var command_queue: Array = []`

Also update every remaining reference to the old `command` variable name throughout `_get_transition()`, `_execute_command()`, `_on_StopTimer_timeout()`, and `_on_MovementCommandTimer_timeout()` to use the new `active_command_type` name. (`_execute_command()` was missing from this list — it's the method Step 7 adds, and it sets `command = Commands.MOVE` etc. in every match arm, so it needs the same rename as the others.)

Also worth doing in this same pass, since you'll already be touching every line in this list: fix the `_on_MovementCommandTimer_timeout()` check flagged in the Step 8 note above (`command_type_list.size()` → `command_queue.size()`), and add the missing `NONE`/default case to `_execute_command()`'s match statement per the "Edge Cases and Gotchas" section below.

---

## Save/Load Impact

`SaveLoadManager` and `Unit.load_data()` both reference the old state machine fields. These need updating.

**In `SaveLoadManager.save_unit_data(unit)`**, replace:
- `unit_data_copy.command` → `unit_data_copy.active_command_type` (int, same as before)
- `unit_data_copy.command_modifier` → **delete this line** (field no longer exists)
- `unit_data_copy.current_command` → `unit_data_copy.active_command` = `unit.state_machine.active_command.to_dict()` if `active_command != null`, else `null`
- `unit_data_copy.command_name_list` and `command_position_list` → replace with `unit_data_copy.command_queue` = an array built by calling `.to_dict()` on each `Command` in `unit.state_machine.command_queue`

**In `Unit.load_data(unit_data)`**, replace:
- `state_machine.command` → `state_machine.active_command_type`
- `state_machine.command_modifier` → **delete this line**
- `state_machine.current_command` → `state_machine.active_command` = `Command.from_dict(unit_data.active_command)` if not null, else `null`
- `state_machine.command_name_list` and `command_position_list` → `state_machine.command_queue` = an array built by calling `Command.from_dict()` on each dict in `unit_data.command_queue`

Also update `SaveLoadManager.unit_data` (the template dictionary at the top of the file) to reflect the new field names so the keys match.

**Note on backward compatibility:** Existing save files will have the old key names and will fail to load after this refactor. This is acceptable during development. If you want to protect old saves, add a migration step that checks for the old key names and converts them. For now, deleting `user://SaveFile.json` before testing load is the simplest path.

---

## Edge Cases and Gotchas

**`pending_command_type` persists if the player deselects.** If the player presses A (setting `pending_command_type`), then deselects all units, `pending_command_type` is still set. The next right-click will create an attack-move command even though no units are selected. `issue_units_command` handles this gracefully (it loops over an empty `selected` array), but the leftover state is untidy. Reset `pending_command_type = Command.Type.NONE` anywhere that clears the selection entirely.

**Shift commands arriving while a unit is executing.** In `process_command`, when `is_shift == true` and the unit is busy, the command goes into `command_queue`. When the current command completes, `_on_command_completed` pops and executes the next one. Make sure the shift queue does not interfere with units that are in `engaging` or `attacking` states mid-combat. A unit should be able to have a shift-queued move order that waits until combat is resolved. The current `_get_transition()` logic already handles returning to idle after combat — `_on_command_completed` fires when a movement command finishes, not when combat ends. Patrol and attack-move that get interrupted by combat are separate concerns that already work via state transitions.

**Issuing a non-shift command clears the queue.** This is intentional — if the player right-clicks without shift, previous queued orders are abandoned. Make sure `command_queue.clear()` happens before `_execute_command()` so the unit doesn't continue with old orders after the new one finishes.

**The `Command.Type.NONE` case in `_execute_command`.** Add a default or `NONE` case to the match statement that does nothing (or logs a warning). A `Command.new(Command.Type.NONE)` should never be executed, but if one somehow gets into the queue, it should fail gracefully.

**`from_dict()` with unexpected keys.** If a save file is partially migrated or corrupted, `from_dict()` may receive missing keys. Add null checks: verify that `data.has("type")`, `data.has("position")`, and `data.has("timestamp")` before accessing them, and fall back to defaults rather than crashing.

**The `AWAITING_COMMAND` modifier state disappears.** `CommandModifiers.AWAITING_COMMAND` was set after a patrol's second click to indicate "I've issued the command but haven't received confirmation." After the refactor, this state is unnecessary — the command is complete by the time it reaches the state machine. The `_deselect_all` check for `AWAITING_COMMAND` (Player.gd line 119) goes away with the rest of the modifier logic.

---

## Definition of Done

Checked against the current branch state. `[x]` = confirmed done, `[~]` = partially done or done-with-a-bug (note explains), `[ ]` = not started.

- [~] `Command.gd` exists with `class_name Command`, `Type` enum, `_init()`, `to_dict()`, `from_dict()` — lives at `src/globals/Command.gd` not `src/commands/` (harmless), and `from_dict()` is missing `static`
- [x] `Command.Type` enum includes NONE, MOVE, ATTACK_MOVE, PATROL, HOLD, STOP plus commented future types
- [x] `pending_command_type: Command.Type` exists on `Player`, initialised to `NONE`
- [x] `Player.command_list` holds command dictionaries (via `to_dict()`), not raw arrays
- [ ] `Player.command_name_list`, `command_position_list`, `unit_command_modifier`, `command_issued` are deleted — all four still declared, unused/dead
- [~] `_read_and_queue_command()` uses `pending_command_type` and builds `Command` objects — structurally done, but the left-click case never resets `pending_command_type` (see Step 5 note)
- [~] `_read_shift_command()` and `_queue_shift_command()` use `shift_command_queue` of `Command` objects — done, but the queue is never cleared after use (see Step 4 note)
- [~] `_deselect_all()` is unconditional; gating lives in `_unhandled_input()` — both true, but the gate is missing the early return the plan calls for (see Step 5 note)
- [~] `issue_units_command()` uses `Command.from_dict()` and no longer does `type_string(typeof(...))` check — the `type_string` check is gone, but `Command.from_dict()` is never actually called; plain dicts are used directly (see Step 6 note)
- [x] `issue_units_command()` no longer directly touches `unit.state_machine.command_name_list` or `command_position_list`
- [~] `UnitStateMachine.process_command()` accepts `(command: Command, is_shift: bool)`, no string matching — no string matching, correct — but it still takes a whole shift batch in one call via an extra `processing_shift_command` param rather than one `Command` at a time (see Step 7 note)
- [~] `_execute_command()` exists and handles all `Command.Type` cases via enum match — true, but has no `NONE`/default case
- [ ] `CommandModifiers` enum is deleted from `UnitStateMachine` — Step 9 not started
- [ ] `command_modifier` variable is deleted from `UnitStateMachine`
- [ ] `command_name_list` and `command_position_list` are deleted from `UnitStateMachine`
- [ ] `current_command` is replaced by `active_command: Command` — `active_command` doesn't exist yet at all
- [ ] `command` variable is renamed to `active_command_type`
- [x] `command_queue: Array` exists on `UnitStateMachine`
- [~] `_on_command_completed()` exists, handles death guard, and drives the queue — exists and connected, but can't function correctly yet since the old coroutine (next item) still fights it for the same queue
- [x] `command_completed` signal is connected to `_on_command_completed` in `_ready()`
- [ ] The `await Signal` coroutine is deleted — **not done, this is the main bug.** Still present in `process_command()`, coexisting with `_on_command_completed()`
- [ ] Killing a unit mid-shift-queue produces no errors — can't verify yet; shift commands don't execute at all currently
- [ ] `SaveLoadManager` field names updated; save and load round-trips work — not started; confirmed save currently throws (`SaveLoadManager` still references `state_machine.command_name_list`, which doesn't exist)
- [x] Non-shift move/attack-move/patrol/hold/stop work correctly in single-player (left-click completions double-fire per the Step 5 note, but the underlying command types all execute)
- [ ] Shift-queued commands execute in order — not done, root-caused in `command_refactor_progress_review.md` §1
- [ ] Multiplayer: commands issued by host appear correctly on client — not verified this pass; RPC mechanics are unaffected by this refactor (see `notes_multiplayer.md`), but the same shift/double-fire bugs apply identically on every peer
