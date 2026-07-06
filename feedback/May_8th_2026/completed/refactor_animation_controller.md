# Refactor: Animation Controller

**Status:** Implemented — architecture diverged from the plan below in a few ways; see the status update immediately following. Author's call: current state is good enough for now, revisit the extensibility gap when Black Knight actually gets built.
**Phase:** Do before Phase 5  
**Relates to:** `general_feedback.md` items 1 and 2

---

## Status update (cross-refactor review)

This has been implemented, but not quite as designed. Rechecked against the actual `AnimationController.gd`, `AnimationHandler.gd`, and `Unit.gd`. Most of the plan landed; a few things didn't, and one is a live crash risk worth knowing about even if the rest is fine as-is.

**What matches the plan:**
- `AnimationHandler` is a child of `AnimationController`, not `UnitStateMachine` — done.
- `_update_sprite()` is gone from `UnitStateMachine.gd`, along with the `animation_player`/`sprite`/`$AnimationHandler` references — done.
- `_on_AnimationPlayer_animation_finished`'s `attacking` case now calls `_set_state(states.attacking)` to re-enter the state and let the controller re-trigger the animation, instead of calling `animation_handler.play_directional_animation()` directly — done, matches Step 6 exactly.
- The method-track change landed too: `Unit.gd` has `deal_damage()` (with a comment noting it's called from a method track in the `AnimationPlayer`), and the damage/attacker-team code is gone from `_on_AnimationPlayer_animation_finished`. Minor note: its null-safety is two checks (`if attack_target: if attack_target.get_ref():`) rather than the doc's suggested three including an explicit `is_instance_valid()` — functionally equivalent, since a freed object's `WeakRef.get_ref()` already returns null in Godot, so nothing to fix here.

**What diverged from the plan:**

1. **No base-class/subclass split.** There's no `LizardkinAnimationController.gd` — the Lizardkin-specific match logic (animation names, sprite flip, `determine_direction()` calls) lives directly in `AnimationController.gd` itself, which is a single concrete class rather than a base class meant to be subclassed. Functionally this is fine with one unit type, which is exactly the situation today. But it means the doc's actual stated motivation — "add the Black Knight without touching this file" — isn't achievable yet with the current structure. Adding a second unit type today would mean either duplicating `AnimationController.gd` wholesale (the exact disaster scenario this refactor's "Why This Refactor Exists" section was written to avoid) or introducing the override point at that time. Not urgent since Black Knight isn't built yet — just flagging that the extensibility goal is deferred, not delivered, and Step 7's smoke test (confirming a second unit type works without touching the state machine) hasn't been run because there's nothing to run it against.

2. **Signal signature differs from spec.** The doc's Step 1 specifies `signal state_changed(new_state)` (one argument). The actual signal, still on `UnitStateMachine.gd`, is `signal state_changed(new_state, states)` (two arguments) — it passes the runtime `states` dictionary along so `AnimationController._on_state_changed(new_state, states)` can match against `states.idle`, `states.moving`, etc. by dictionary lookup. This is a direct consequence of `refactor_unit_state_machine.md`'s Issue 4 (replacing that dictionary with `enum State`) not having happened yet — that doc has been updated to flag that its enum change will need to touch this file too when it lands (drop the second signal argument, swap every `states.xxx` case for `State.XXX`). Nothing to do here now; just noting the two docs are already in sync on this pending follow-up.

3. **Connection site differs from spec.** Step 2 and "Common Mistakes to Avoid" #1 both say the `state_changed` connection should happen in `AnimationController._ready()`. It actually happens in `Unit._ready()` (`Unit.gd:63`: `state_machine.state_changed.connect(animation_controller._on_state_changed)`), and `AnimationController.gd` has no `_ready()` of its own at all. Checked whether this causes the null-reference risk the doc warned about: it doesn't, because Godot readies children before parents, so by the time `Unit._ready()` runs, both `state_machine` and `animation_controller` are already ready. It's a minor deviation from the "self-contained controller" intent (Unit.gd has to know to wire this up rather than the controller wiring itself), but not a bug.

4. **Live crash risk — not a doc-staleness issue, an actual bug.** Step 3 and "Common Mistakes to Avoid" #4 both explicitly call out: *"in `states.engaging` and `states.attacking`, you are accessing `unit.attack_target.get_ref()`. Always null-check this... fall back to playing the idle animation rather than crashing."* This guard was never added. Current code, `AnimationController.gd:28` and `:36`:

   ```gdscript
   states.engaging:
       var direction_degree = animation_handler.determine_direction(parent.position, parent.attack_target.get_ref().position)
   states.attacking:
       var direction_degree = animation_handler.determine_direction(parent.position, parent.attack_target.get_ref().position)
   ```

   No check that `attack_target` is non-null or that `.get_ref()` returned a live object before dereferencing `.position`. If a unit's `attack_target` dies or gets freed on the same frame the state transitions into `engaging`/`attacking` (or between the state transition and the animation update), this crashes. This is the exact same class of bug `refactor_unit_state_machine.md`'s Issue 1 catalogs for `UnitStateMachine.gd` and `Unit.gd` — it just has two more instances here that neither doc's call-site list currently includes (that doc predates this file existing). Cheap fix once `has_valid_attack_target()` exists on `Unit.gd` per that doc: guard both cases and fall back to idle, e.g. `if not parent.has_valid_attack_target(): return` (or play `"Idle"` explicitly) before computing `direction_degree`. Worth doing regardless of what happens with the rest of this refactor — it's a one-line-per-site guard, not an architecture change.

5. **Minor: dead variable.** `var previous_state = null` (`AnimationController.gd:5`) is declared but never read or written anywhere in the file — looks like a leftover from mirroring `UnitStateMachine`'s pattern. Harmless, safe to delete whenever you're next in this file.

---

## Why This Refactor Exists

`UnitStateMachine.gd` currently contains a method called `_update_sprite()` that directly calls `animation_player.play(...)` using Lizardkin-specific animation names like `"Walking_N"` and `"Attacking_SE"`. It also flips the sprite directly via `parent.sprite.flip_h`.

This is fine with one unit type. It becomes a problem the moment a second unit type exists.

The Black Knight (Phase 5) will almost certainly have different animation names, a different sprite, potentially different directional frames, or different attack timing. When that happens there are only two paths forward without this refactor:

1. Add `if unit_type == "lizardkin": ... elif unit_type == "black_knight": ...` branching inside `_update_sprite()`. This gets worse with every new unit added.
2. Duplicate the entire `UnitStateMachine` for each unit type. Maintaining two copies of the state machine in sync is a slow-motion disaster.

The fix is to separate concerns cleanly: the state machine handles *behaviour logic*, and a new `AnimationController` node handles *presentation*. The state machine tells the world "I changed state." Each unit type's `AnimationController` decides what that means visually for its own sprites.

There is a second, related problem: damage currently fires inside `_on_AnimationPlayer_animation_finished`, which means it fires at the end of the attack animation. Phase 5 introduces startup/active/recovery frames, so damage needs to fire at the *active* frame, not at the end. This is covered in its own section at the bottom of this document and should be done in the same sitting as this refactor.

---

## Current Architecture

It helps to have the full picture of what exists before touching anything.

### Relevant files

| File | Role |
|------|------|
| `src/units/UnitStateMachine.gd` | State machine + command processor + animation trigger + damage dealer |
| `src/units/UnitStateMachine.tscn` | Has `AnimationHandler` as a child node |
| `src/units/AnimationHandler.gd` | Converts a direction vector to an angle, maps angle to animation name string |
| `src/units/AnimationHandler.tscn` | Scene for the above |
| `src/units/Unit.gd` | Base unit class; exposes `animation_player`, `sprite`, `state_machine` |
| `src/units/Unit.tscn` | Scene tree for a unit; `UnitStateMachine` is a child |
| `src/units/lizardkin/Lizardkin.gd` | Empty subclass of Unit |
| `src/units/lizardkin/Lizardkin.tscn` | The actual playable unit scene |

### What `_update_sprite()` currently does

It is called every time `_set_state()` is called (i.e., on every state transition). It does three things:

1. **Plays an animation** — calls `parent.animation_player.play("Idle")`, `play("Death_Normal")`, etc.
2. **Determines direction** — for moving/engaging/attacking states, calls `animation_handler.determine_direction()` to get a degree value, then calls `animation_handler.play_directional_animation()` with the right verb ("Walking", "Attacking").
3. **Flips the sprite** — sets `parent.sprite.flip_h = true/false` based on whether the direction degree is greater than 90.

### What `_on_AnimationPlayer_animation_finished` currently does

Connected to the `AnimationPlayer`'s `animation_finished` signal. Fires after every animation completes. Currently handles:

- **When state is `attacking`:**
  - Deals damage to the attack target via RPC
  - Records the last attacker's team on the target
  - Checks if the target is still alive and within range
  - Either plays the next attack animation directly OR transitions to `engaging`/`idle`
- **When state is `dying`:**
  - Calls `parent.queue_free()` to remove the unit from the scene
  - Sets `parent = null`

### The current scene tree (simplified)

```
Lizardkin (CharacterBody2D) — Lizardkin.gd
├── Sprite2D
├── AnimationPlayer
├── CollisionShape2D
├── NavigationAgent2D
├── UnitStateMachine (Node) — UnitStateMachine.gd
│   └── AnimationHandler (Node) — AnimationHandler.gd
├── HealthComponent (ProgressBar) — HealthComponent.gd
├── StopTimer
├── MovementCommandTimer
├── Rays
│   └── RayFront
├── VisionRange
├── MouseDetection
└── Selected
```

---

## Target Architecture

After the refactor, the state machine emits a signal when state changes. The `AnimationController` — a new node that lives on the unit — listens and handles all visual updates. The state machine knows nothing about sprites or animation names.

### The signal

`UnitStateMachine` gains one new signal: `state_changed(new_state: int)`.

It is emitted inside `_set_state()` after the new state is assigned and `_enter_state()` has run.

### The AnimationController

A new node type, `AnimationController`, is created as a base class. It connects to `state_changed` in `_ready()` and calls a virtual method `_update_animation(new_state)`. The base class implementation of `_update_animation` does nothing — it exists only to be overridden.

A Lizardkin-specific subclass, `LizardkinAnimationController`, overrides `_update_animation()` with the logic currently inside `_update_sprite()`. It knows Lizardkin's animation names, handles sprite flipping, and calls `determine_direction()` when needed.

When you add the Black Knight, you create `BlackKnightAnimationController` and override `_update_animation()` for that unit's sprite set. The state machine is never touched.

### Where `AnimationHandler` goes

`AnimationHandler` is currently a child of `UnitStateMachine`. After this refactor, it logically belongs with the animation layer, so it should move to be a child of `AnimationController`. Both `determine_direction()` and `play_directional_animation()` are animation concerns, not state machine concerns.

Note: `determine_direction()` is general enough that it could live in a shared `MathHelper` utility eventually (Fog of War in Phase 6 will want direction calculations too). That can be a separate, smaller refactor. For now, moving it with `AnimationController` is sufficient.

### The target scene tree (simplified)

```
Lizardkin (CharacterBody2D) — Lizardkin.gd
├── Sprite2D
├── AnimationPlayer
├── CollisionShape2D
├── NavigationAgent2D
├── UnitStateMachine (Node) — UnitStateMachine.gd       ← no more AnimationHandler child
├── LizardkinAnimationController (Node)                  ← NEW
│   └── AnimationHandler (Node) — AnimationHandler.gd   ← moved here
├── HealthComponent (ProgressBar) — HealthComponent.gd
├── StopTimer
├── MovementCommandTimer
├── Rays
│   └── RayFront
├── VisionRange
├── MouseDetection
└── Selected
```

### Architecture diagram

```plantuml
@startuml
skinparam componentStyle rectangle

package "UnitStateMachine" {
  [State Logic] as SL
  [Command Processor] as CP
  signal state_changed
}

package "LizardkinAnimationController" {
  [_update_animation()] as UA
  [AnimationHandler] as AH
}

[AnimationPlayer] as AP
[Sprite2D] as S

SL --> state_changed : emits on transition
state_changed --> UA : connected in _ready()
UA --> AH : determine_direction()
UA --> AP : animation_player.play()
UA --> S : sprite.flip_h

note right of SL
  No longer references
  animation_player or sprite
end note
@enduml
```

---

## Implementation Steps

Work through these in order. Each step is self-contained enough that you can verify it before moving to the next.

### Step 1 — Add the `state_changed` signal to `UnitStateMachine`

In `UnitStateMachine.gd`, declare the signal near the top of the file alongside the other signals:

```
signal state_changed(new_state)
```

Then, inside `_set_state()`, emit it after `_enter_state()` is called. The emit should happen *after* the state has been fully set up, not before. The order should be:

1. Assign `previous_state` and `state`
2. Call `_enter_state(new_state)`
3. Emit `state_changed(new_state)`

Do not emit the signal if `new_state` is `null` (the guard that already exists in `_set_state` should cover this, but be deliberate about it).

**Verify:** Add a temporary `print("state changed to: ", new_state)` in `_update_animation()` once the AnimationController exists and confirm it fires on every state transition.

---

### Step 2 — Create `AnimationController.gd` and `AnimationController.tscn`

Create a new file at `src/units/AnimationController.gd`.

This is the base class. It should:

- Extend `Node`
- In `_ready()`, get a reference to the parent unit and connect to `parent.state_machine.state_changed`
- Define a method `_update_animation(new_state: int)` that does nothing — subclasses will override it
- Connect the `state_changed` signal to `_update_animation`

The base class should hold the `@onready` references that all animation controllers will need:
- A reference to the unit (via `get_parent()`)
- A reference to `animation_player` (via the unit)
- A reference to `sprite` (via the unit)
- A reference to `animation_handler` (as a child node `$AnimationHandler`)

Create `AnimationController.tscn` as a scene with an `AnimationController` node at the root. Move the `AnimationHandler` node from `UnitStateMachine.tscn` into this scene as a child.

---

### Step 3 — Create `LizardkinAnimationController.gd`

Create a new file at `src/units/lizardkin/LizardkinAnimationController.gd`.

This class:
- Extends `AnimationController`
- Overrides `_update_animation(new_state: int)`

The body of `_update_animation` is the logic currently inside `_update_sprite()` in `UnitStateMachine.gd`, adapted to use the references held by the base class. You are essentially cutting `_update_sprite()` out of the state machine and pasting it here, updating any `parent.` references to use the ones from the base class.

The match cases to implement:
- `states.idle` → play `"Idle"`
- `states.moving` → determine direction from `unit.position` to `unit.movement_target`, flip sprite, play directional walking animation
- `states.engaging` → determine direction from `unit.position` to `unit.attack_target.get_ref().position`, flip sprite, play directional walking animation
- `states.attacking` → determine direction, flip sprite, play directional attacking animation
- `states.dying` → play `"Death_Normal"`

One thing to be careful of: in `states.engaging` and `states.attacking`, you are accessing `unit.attack_target.get_ref()`. Always null-check this. If `attack_target` is null or the ref is invalid, fall back to playing the idle animation rather than crashing.

---

### Step 4 — Update `Lizardkin.tscn`

In the Godot editor:

1. Open `Lizardkin.tscn`
2. Add a new child node to the root `Lizardkin` node. The type should be `LizardkinAnimationController` (it will appear once the script is saved and Godot re-indexes it)
3. Drag the `AnimationHandler` node out from under `UnitStateMachine` and make it a child of the new `LizardkinAnimationController` node instead
4. The `UnitStateMachine` node should now have no children

Alternatively, if you set up `AnimationController.tscn` as a proper scene in Step 2, you can instantiate that scene as a child and then set the script override to `LizardkinAnimationController.gd`.

---

### Step 5 — Remove `_update_sprite()` from `UnitStateMachine.gd`

Now that `LizardkinAnimationController` is handling all animation, `_update_sprite()` in `UnitStateMachine.gd` can be deleted entirely.

Also remove:
- The call to `_update_sprite()` inside `_enter_state()`
- The `@onready var animation_handler = $AnimationHandler` line (AnimationHandler is no longer a child of UnitStateMachine)
- Any remaining references to `parent.animation_player` or `parent.sprite` in the state machine (there should not be any left after the above)

**Verify:** Run the game. Units should animate correctly. If you see a unit stuck in a pose or no animation playing, the `state_changed` signal is probably not connected correctly — add that temporary print statement from Step 1 to confirm the signal fires.

---

### Step 6 — Handle the attack loop in `_on_AnimationPlayer_animation_finished`

This is the most delicate step. Currently, when the attacking animation finishes, `_on_AnimationPlayer_animation_finished` directly calls `animation_handler.play_directional_animation(...)` to start the next attack cycle. After this refactor, that line needs to go — the AnimationController plays animations, not the state machine.

The clean replacement: instead of playing the animation directly, call `_set_state(states.attacking)`. Re-entering the same state will emit `state_changed(states.attacking)`, which triggers `LizardkinAnimationController._update_animation()`, which plays the attack animation. The state machine never touches the animation directly.

The full logic in `_on_AnimationPlayer_animation_finished` for the `attacking` case should become:
1. *(After damage is dealt via method track — see the method track section below)*
2. If target is still alive and within range → call `_set_state(states.attacking)` to re-enter the state and trigger AnimationController
3. If target is out of range → `_set_state(states.engaging)`
4. If target is dead/invalid → `_set_state(states.idle)`

For the `dying` case: `parent.queue_free()` and `parent = null` can stay in `_on_AnimationPlayer_animation_finished` for now. This is state-driven cleanup rather than animation-driven logic, so it is acceptable here. It could move to the AnimationController later if desired.

---

### Step 7 — Verify with the Black Knight (smoke test the architecture)

Before calling this done, do a quick smoke test of the architecture's extensibility:

1. Create `src/units/black_knight/BlackKnightAnimationController.gd` as a minimal stub that extends `AnimationController` and overrides `_update_animation()` to just print the state name.
2. Create a temporary `BlackKnight.tscn` using the same base `Unit.tscn` but with `BlackKnightAnimationController` attached.
3. Drop it in a test map and verify the state names print correctly as the unit moves and idles.

You don't need sprites or real animations yet. This just confirms the architecture works for a second unit type without touching `UnitStateMachine`.

---

## Handling Attack Phases: The Method Track Change

This is item 2 in `general_feedback.md` and should be done in the same sitting as this refactor, because both involve `_on_AnimationPlayer_animation_finished`.

### The problem

Damage currently fires at the end of the attack animation (`_on_AnimationPlayer_animation_finished`). Phase 5 introduces startup/active/recovery frames, meaning the animation has three distinct phases. Damage should land during the *active* frames, not at the end of *recovery*.

### The solution: AnimationPlayer method tracks

Godot's `AnimationPlayer` supports **method tracks** — a track type that calls a named method on a target node at a specific keyframe. You can add one to your attack animations that calls `deal_damage()` on the unit at the exact frame you want damage to land.

This means:
- Add a `deal_damage()` method to `Unit.gd` that contains the RPC call currently in `_on_AnimationPlayer_animation_finished`
- In each attack animation in the `AnimationPlayer`, add a method track pointing at the Unit node, set to call `deal_damage()` at the active frame
- Remove the damage-dealing code from `_on_AnimationPlayer_animation_finished` (keep the state transition logic)

### How to add a method track in the Godot editor

1. Open the `AnimationPlayer` in the scene, select the attack animation
2. In the Animation panel, click the "Add Track" button
3. Choose "Call Method Track"
4. Select the Unit node as the target
5. Add a keyframe at the frame where the hit lands
6. In the keyframe properties, set the method name to `deal_damage`

For multi-hit attacks later, add additional keyframes on the same track. For ranged units, the method can be `spawn_projectile()` instead of `deal_damage()`.

### What `deal_damage()` should contain

Extract this from the current `_on_AnimationPlayer_animation_finished` attacking block:
- The `receive_damage.rpc()` call on the attack target
- The `set_last_attacker_team()` call on the target

Leave the state transition logic (checking if target is alive, checking range, calling `_set_state`) in `_on_AnimationPlayer_animation_finished`.

### Null safety

`deal_damage()` must null-check `attack_target` before doing anything. It's possible the method track fires at a frame where the target has already died (e.g., another unit killed it first). Guard against this explicitly:

```
if attack_target == null: return
if not attack_target.get_ref(): return
if not is_instance_valid(attack_target.get_ref()): return
```

---

## Common Mistakes to Avoid

**Connecting the signal in the wrong place.** The `state_changed` signal connection should happen in `AnimationController._ready()`, not in `Unit._ready()` or `UnitStateMachine._ready()`. If it's connected before the state machine is ready, you may get a null reference.

**Forgetting to remove `_update_sprite()` call from `_enter_state()`.** The method will be deleted but the call site in `_enter_state()` also needs to go. If you delete the method but leave the call, Godot will throw an error at runtime rather than compile time.

**The AnimationHandler node path breaking.** After moving `AnimationHandler` from `UnitStateMachine` to `AnimationController`, any remaining `$AnimationHandler` reference in `UnitStateMachine.gd` will fail. Double-check that Step 5 removes all such references.

**Re-entering `states.attacking` causing visual stutter.** When `_set_state(states.attacking)` is called to continue the attack loop, the `_enter_state()` logic runs again (collision layer changes, timer stops). Verify this doesn't cause a one-frame hitch between attack cycles. If it does, you may need a guard in `_enter_state()` that skips setup when transitioning from `attacking` to `attacking`.

**`attack_target` null crash in AnimationController.** In `states.engaging` and `states.attacking`, `_update_animation()` accesses `unit.attack_target.get_ref()`. If this is called during a state transition where the target just died, it can crash. Always null-check before accessing the ref.

---

## Definition of Done

- [x] `state_changed` signal exists on `UnitStateMachine` and fires on every state transition — shipped as `state_changed(new_state, states)`, two args instead of the spec'd one (see status update #2)
- [x] `_update_sprite()` is deleted from `UnitStateMachine.gd`
- [x] `UnitStateMachine` has no references to `animation_player`, `sprite`, or animation name strings
- [x] `AnimationController.gd` exists — but as a single concrete class, not a base class meant for subclassing (see status update #1)
- [ ] `LizardkinAnimationController.gd` exists and handles all five states correctly — doesn't exist; its logic lives directly in `AnimationController.gd` instead
- [x] `AnimationHandler` is a child of `AnimationController`, not `UnitStateMachine`
- [x] Lizardkin animates correctly in all states: idle, moving (all directions), engaging, attacking, dying
- [x] `deal_damage()` method exists on `Unit.gd`
- [x] Attack animations have a method track calling `deal_damage()` at the active frame
- [x] Damage-dealing code is removed from `_on_AnimationPlayer_animation_finished`
- [ ] Black Knight stub (`BlackKnightAnimationController`) works without modifying `UnitStateMachine` — not attempted; per status update #1, the current single-class structure would need the base/subclass split introduced first
- [ ] Save/load still works (units restore their correct animation state after loading) — not verified in this pass; save/load is separately known-broken right now from the Command Class refactor (see `command_refactor_progress_review.md`), so this can't be meaningfully tested until that's fixed
- [ ] **(new)** `AnimationController.gd`'s `states.engaging`/`states.attacking` cases guard `attack_target.get_ref()` before dereferencing — currently unguarded, live crash risk (status update #4)
