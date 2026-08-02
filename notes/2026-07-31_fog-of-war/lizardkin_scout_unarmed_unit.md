# Feature: Lizardkin Scout — Supporting an Unarmed Unit

**Status:** Design only, nothing implemented. Only art exists today — `assets/lizardkin_scout/Lizardkin_Scout_Spritesheet.png` and its `.import` file. There is no `Lizardkin_Scout.tscn`/`.gd`, no `resources/unit_data/lizardkin_scout.tres`, no icon, no animation tracks, no map spawn wiring — everything a complete unit (`Lizardkin`, `Deathknight`) has, the Scout doesn't yet.

**Not itself a Fog of War feature** — these notes live in this folder because the Scout was created specifically to validate Fog of War (see `notes/completed/2026-05-08/general_feedback.md:241`: *"The Lizardkin Scout as a vision unit will only make sense once real FoW exists"*), and the fix below has to preserve exactly the vision-tracking plumbing Fog of War depends on. The unit-building work itself (scene, animations, `.tres`, spawn wiring) is ordinary unit work, not fog work.

**Relates to:** `src/units/Unit.gd`, `src/units/UnitStateMachine.gd`, `resources/UnitData.gd`, `ui/CommandCard.gd`/`CommandCardUI.gd`, `src/units/AnimationController.gd`, and `notes/2026-07-31_fog-of-war/fog_of_war_implementation.md` (the vision-range/`units_in_vision_range` groundwork this reuses).

---

## The problem: nothing in this codebase currently has a concept of "can't attack"

The combat/state-machine architecture was built assuming every unit can fight — there's no flag anywhere (`UnitData`, `Unit.gd`, `UnitStateMachine.gd`, or the Command Card) that says "this unit type has no attack." Confirmed by reading the code:

- **`UnitData.gd`** has `attack_range`/`damage` as plain `@export float` with no default and no validation. A Scout `.tres` that simply never sets them resolves both to `0.0` — no crash, but see below for what that actually does.
- **`UnitStateMachine._get_transition()`**'s `State.IDLE` (`Commands.NONE` branch) and `State.MOVING` (`Commands.ATTACK_MOVE`/`Commands.PATROL` branches) both transition into `State.ENGAGING` off `parent.closest_enemy() != null` alone — a **pure vision-proximity check**, with no read of `attack_range`, `damage`, or any capability flag. Any unit that spots an enemy while idle, patrolling, or attack-moving diverts into `ENGAGING`, full stop.
- **Once in `ENGAGING`**, the only exit into real combat (`State.ATTACKING`) requires `closest_enemy_within_range()` to go true, which checks `distance < attack_range`. With `attack_range == 0.0`, that can never be true.
- **`ENGAGING`'s state logic** (`UnitStateMachine.gd` `_state_logic()`) actively chases the target every tick (`parent.move_to_target(parent.attack_target.get_ref().position)`), and leaving vision range does *not* clear `attack_target` (`Unit._on_VisionRange_body_exited` only prunes `possible_targets`/`units_in_vision_range`, never `attack_target` itself).

**Net effect if the Scout is dropped in exactly as-is today:** it's not a crash, it's a silent behavioral trap. The instant a Scout spots an enemy — idle, mid-Patrol, mid-Attack-Move — it abandons its actual order and enters `ENGAGING`, which chases that enemy indefinitely, since it can mathematically never reach `ATTACKING` (range check always false) and nothing ever clears `attack_target` to let it give up and resume scouting. A unit whose entire purpose is "go look at things and report back" would instead permanently latch onto and pursue the first enemy it sees. This is the actual bug you were anticipating, and it's confirmed, not speculative.

---

## The fix: an explicit `can_attack` flag, gating the two `ENGAGING`-entry checks

Rather than continuing to rely on `attack_range == 0.0` as an accidental, math-shaped proxy for "can't fight" (which is what currently *would* stop the Scout from reaching `ATTACKING`, while doing nothing to stop it from entering and getting stuck in `ENGAGING`), make the capability explicit and check it where the actual decision is made.

**1. `resources/UnitData.gd`** — add one field, defaulting `true` so this is a zero-behavior-change addition for both existing units, same pattern already used when `vision_range` was added:

```gdscript
extends Resource

class_name UnitData

@export var movement_speed: float
@export var attack_range: float
@export var damage: float
@export var max_health: float
@export var score_bounty: float
@export var display_name: String
@export var icon: Texture2D
@export var vision_range: float
@export var can_attack: bool = true
```

`lizardkin.tres`/`deathknight.tres` need **no changes** — Godot uses the script's exported default (`true`) for any property a `.tres` doesn't explicitly set.

**`resources/unit_data/lizardkin_scout.tres`** (new, when the Scout is actually built) — the one place this gets set to `false`:

```
can_attack = false
```

`attack_range`/`damage` can stay unset (`0.0`) on the Scout's `.tres` — once the state machine gates on `can_attack` directly, those two fields become irrelevant for it rather than load-bearing.

### Why a plain bool here, not a bigger capability system — and the actual trigger for revisiting

A flat boolean can feel like a clumsy way to model a unit capability, but it's the right-sized tool for exactly one binary distinction, and the two alternatives are both worse for where this project is right now:

- **Relying on `attack_range <= 0` instead of a named flag** isn't more elegant, it's the same implicit-zero-value convention that caused the original bug (`ENGAGING` was reachable even at `attack_range = 0.0`) — every future combat-adjacent code path would have to remember to check it, with nothing enforcing that. An explicit `can_attack` is self-documenting; a magic-number convention is not.
- **A general capability system now** (tags/roles array, bitmask, or a composed `AttackComponent` replacing the flat `attack_range`/`damage` fields) is the correct answer once several orthogonal capabilities exist and need to compose independently — but building it for a single true/false distinction solves a problem this project doesn't have yet, at a real cost: pulling `attack_range`/`damage` out of `UnitData` and updating every call site that reads them today (`Unit._initialize_stats()`, `closest_enemy_within_range()`, `attack_target_within_range()`, `deal_damage()`).

**The actual trigger for generalizing isn't "another attack-shaped flag shows up."** A future builder/gatherer unit will very likely still have `can_attack = true` — plenty of RTS worker units can fight, at least weakly — so the second orthogonal capability that eventually justifies collapsing into a tags/roles/component system is more likely to be something like `can_build` or `can_gather` sitting *alongside* `can_attack`, not a second version of it. The real trigger is "multiple orthogonal capability booleans exist and are starting to get checked together in the same places," whenever that combination actually shows up — not a specific guess about which flag arrives second.

**Worth distinguishing this from decisions that *should* be built ahead of need.** `can_attack` is a small, local, cheaply-reversible decision — redoing it later as part of a bigger refactor costs little. That's different from something explicitly committed on [[roadmap]], like Fog of War's own team-shared-vision model (`fog_of_war_implementation.md`'s architecture decision #2), which was deliberately built ahead of Co-Op actually existing *because* Co-Op is already committed future work, not a maybe — retrofitting that kind of foundational assumption later would be far more expensive than adding one bool now and refactoring it away later. The judgment call is which kind of decision this is, not a blanket rule to always defer or always build ahead.

**2. `UnitStateMachine.gd`'s `_get_transition()`** — gate both `ENGAGING`-entry checks on `parent.stats.can_attack`:

```gdscript
# UnitStateMachine.gd — _get_transition(), State.IDLE branch
State.IDLE:
	if active_command_type == Commands.HOLD:
		if parent.closest_enemy_within_range() != null:
			parent.attack_target = weakref(parent.closest_enemy_within_range())
			_set_state(State.ENGAGING)
	elif active_command_type == Commands.NONE and parent.stats.can_attack and parent.closest_enemy() != null:
		parent.attack_target = weakref(parent.closest_enemy())
		_set_state(State.ENGAGING)
```

```gdscript
# UnitStateMachine.gd — _get_transition(), State.MOVING branch
State.MOVING:
	if parent.stats.can_attack and (active_command_type == Commands.ATTACK_MOVE or active_command_type == Commands.PATROL) and parent.closest_enemy() != null:
		parent.attack_target = weakref(parent.closest_enemy())
		_set_state(State.ENGAGING)
	elif parent.position.distance_to(parent.movement_target) < parent.target_max:
		if active_command_type == Commands.PATROL:
			var temp_movement_target = parent.movement_target
			parent.set_movement_target(parent.previous_movement_target)
			parent.set_previous_movement_target(temp_movement_target)
			_set_state(State.MOVING)
		else:
			parent.movement_target = parent.position
			_set_state(State.IDLE)
			active_command_type = Commands.NONE
			command_completed.emit()
```

(The `State.IDLE` + `Commands.HOLD` branch is left unguarded deliberately — see "Why `Hold` doesn't need gating" below.)

With this in place, a `can_attack = false` unit never enters `ENGAGING` at all: `ATTACKING` becomes unreachable (its only entry point *was* `ENGAGING`), so the animation gap noted below and the infinite-chase trap both disappear at the source, rather than being suppressed by the `attack_range` math accident.

---

## Why `possible_targets`/`units_in_vision_range` population must stay untouched

The fix above is deliberately placed at the *read* side (`_get_transition()`), not the *write* side (`Unit._on_VisionRange_body_entered`/`_on_VisionRange_body_exited`). Those two functions populate both `possible_targets` (combat targeting) and `units_in_vision_range` (Fog of War's data source, per `fog_of_war_implementation.md`) from the same `body_entered`/`body_exited` events — and they must keep doing so **unconditionally**, for every unit including the Scout. Gating population itself (e.g. skipping the append when `can_attack` is false) would silently break Fog of War for the one unit that exists specifically to exercise it. `possible_targets` ends up vestigial for a `can_attack = false` unit — still populated, just never read, since `closest_enemy()`'s only two callers are now gated — and that's a fine, cheap trade-off: paying for a harmless unused list is much lower risk than touching the vision-tracking functions Fog of War is built on.

**Why `Hold` doesn't need gating:** `Commands.HOLD`'s branch already checks `closest_enemy_within_range()`, which is range-gated (`distance < attack_range`). With `attack_range == 0.0` (a Scout's likely value, now that combat capability is gated elsewhere and this field no longer needs to be load-bearing), that branch is already permanently false — Hold naturally degrades to "stand still, do nothing," which is exactly the right behavior for a Scout on Hold. No `can_attack` check needed there; it's correct by construction, not by luck, once `can_attack` gating is the actual mechanism everywhere else.

---

## Command Card UI: recommend leaving as-is for v1, not building per-unit filtering

`CommandCard.gd` wires a fixed five buttons (`Move`, `AttackMove`, `Patrol`, `Hold`, `Stop`) unconditionally for every selection — there's no existing concept of a per-unit-type command palette anywhere (`CommandCardUI.gd` shows/hides the whole panel, never customizes its contents). Two options:

1. **Do nothing.** With `can_attack` gating in place, `Attack-Move` on a Scout behaves exactly like plain `Move` (it can never divert into `ENGAGING`), and `Hold` behaves like "stand still." The buttons stay visible but become functionally redundant with `Move`/`Stop` for this one unit — mildly confusing, not broken.
2. **Hide/disable `AttackMoveButton` (and arguably relabel `Hold`) when the selection's `can_attack` is false.** More correct UX, but requires building the first piece of per-unit-type Command Card logic that doesn't exist yet — a general capability this project doesn't need anywhere else today.

Recommend (1) for v1, matching this project's existing pattern of deferring generalized infrastructure until more than one thing actually needs it (see `fog_of_war_implementation.md`'s "Buildings, later" section for the same reasoning) — revisit only once Phase 10 adds a second unit type that also needs differentiated commands (e.g. a worker with build commands), at which point building real per-unit-type Command Card filtering serves two units instead of speculatively serving one.

---

## Animations: what the Scout needs regardless of `can_attack`, and what it doesn't

- **Still required:** `Idle`, `Walking_{E,N,NE,S,SE}` (and mirrored west-facing directions per `AnimationHandler.gd`'s existing convention), and `Death_Normal` (at minimum — `Death_Sliced` if the existing units' death-animation-variety convention should extend to the Scout). A Scout can't fight, but it can still be killed by enemies, so the death animation gap this session's other fix addressed applies to it exactly the same way as any other unit.
- **Not required:** `Attacking_{E,N,NE,S,SE}`. With `can_attack` gating `ENGAGING` entry, `State.ATTACKING` is unreachable for the Scout, so `AnimationController`'s `play_directional_animation(..., "Attacking")` call is simply never invoked for it. No defensive "does this animation exist" check needs to be added to `AnimationHandler.gd` for this — the state that would trigger it can't be entered.

---

## One tangential hygiene note, not blocking this work

Two separate, redundant command-type enums already exist — `UnitStateMachine.Commands` (`NONE, MOVE, ATTACK_MOVE, HOLD, PATROL`) and `Command.Type` (`NONE, MOVE, ATTACK_MOVE, PATROL, HOLD, STOP`) — noticed while reading this code, unrelated to the Scout. Not fixing here since it's existing structure this feature doesn't need to touch, but worth collapsing to one enum next time either file is touched for an unrelated reason.

---

## Common Mistakes to Avoid

**Gating population of `possible_targets`/`units_in_vision_range` instead of the read side.** Would break Fog of War for the one unit built to validate it. Gate `_get_transition()`'s checks, not `Unit._on_VisionRange_body_entered`/`_on_VisionRange_body_exited`.

**Relying on `attack_range == 0.0` as the actual gating mechanism instead of an explicit flag.** It happens to block `ENGAGING → ATTACKING` today, but does nothing to stop the unit from entering and getting permanently stuck in `ENGAGING` in the first place — that's the actual bug. Gate on `can_attack` explicitly; don't leave the fix implicit in a numeric side-effect.

**Forgetting the Death animation because "it can't fight, so it won't die in a way that needs animating."** It can still be killed by everything else on the map — Death animation coverage is independent of `can_attack`.

**Building generalized per-unit-type Command Card filtering for this one unit.** Not needed yet — see "Command Card UI" above. Revisit when a second differentiated unit type exists.

---

## Implementation Steps

1. Add `can_attack: bool = true` to `UnitData.gd`. No changes needed to `lizardkin.tres`/`deathknight.tres` (default `true` preserves current behavior).
2. Build the Scout scene/script (`src/units/lizardkin_scout/Lizardkin_Scout.tscn`/`.gd`, mirroring `Lizardkin`'s structure) with `Idle`/`Walking_*`/`Death_Normal` (and `Death_Sliced`, if wanted) animations from the existing spritesheet. No `Attacking_*` animations needed.
3. Create `resources/unit_data/lizardkin_scout.tres` with `can_attack = false`, a larger `vision_range` (per `fog_of_war_implementation.md`'s existing `220.0`–`250.0` starting-point recommendation), and a Scout icon texture.
4. Gate `UnitStateMachine._get_transition()`'s `State.IDLE`/`Commands.NONE` branch and `State.MOVING`/`Commands.ATTACK_MOVE`-or-`PATROL` branch on `parent.stats.can_attack`, per the snippets above.
5. Wire Scout spawn/instantiation into whichever map templates should offer it (`maps/templates/BaseMap.gd` and friends — same pattern as `Lizardkin`/`Deathknight`).
6. Playtest: confirm a Scout given Move/Patrol/Attack-Move orders never diverts into chasing a spotted enemy, confirm it can still be killed (and its death animation plays fully, including interaction with the Fog of War dying-aware fix from this session), and confirm `units_in_vision_range`/Fog of War still correctly reveals enemies through the Scout's vision exactly like any other unit.
7. *(Deferred, not v1)* Per-unit-type Command Card filtering — see "Command Card UI" above.

---

## Definition of Done

- [ ] `can_attack` added to `UnitData`, defaults to `true`, no behavior change for `Lizardkin`/`Deathknight`
- [ ] `UnitStateMachine._get_transition()`'s two `ENGAGING`-entry checks gated on `parent.stats.can_attack`
- [ ] Scout scene/script/`.tres`/icon built; `Idle`/`Walking_*`/`Death_*` animations present, no `Attacking_*` needed
- [ ] Manually verified: idle/patrolling/attack-moving Scout never diverts into `ENGAGING` when it spots an enemy
- [ ] Manually verified: Scout can still be killed, death animation plays fully
- [ ] Manually verified: Scout's vision still correctly drives Fog of War (`units_in_vision_range` unaffected by this change)
- [ ] *(Deferred, tracked but not blocking)* per-unit-type Command Card filtering
