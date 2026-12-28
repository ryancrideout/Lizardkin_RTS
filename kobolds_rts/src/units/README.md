# Adding a unit

Unit scenes are **standalone**, not inherited from `Unit.tscn`. To add one, copy an existing unit and change it.

## 1. Stats: `resources/unit_data/<unit_name>.tres`

Create a new `UnitData` resource (or duplicate `lizardkin.tres`) and fill in:
`movement_speed`, `attack_range`, `damage`, `max_health`, `score_bounty`, `display_name`, `icon` (shown in the selection panel), `vision_range`, `can_attack`.

## 2. Script: `src/units/<unit_name>/<UnitName>.gd`

    extends Unit

    class_name <UnitName>

Shared behaviour lives in `Unit.gd`. Only put unit-specific behaviour here.

## 3. Scene: `src/units/<unit_name>/<UnitName>.tscn`

1. Duplicate `src/units/lizardkin/Lizardkin.tscn` into the new folder, and rename the root node.
2. Root node: set **Script** to the new `.gd` file, and set **Stats** to the new `.tres`.
3. Keep the root in the **`Unit`** group (it's copied over; just don't remove it).
4. Replace the sprite sheet on `Sprite2D`, and adjust `CollisionShape2D` and `MouseDetection/MouseCollision` to the new sprite's size.

**Don't rename these child nodes.** Code finds them by name:
`Sprite2D`, `AnimationPlayer`, `Selected`, `CollisionShape2D`, `MouseDetection` (+ `MouseCollision`), `StopTimer`, `MovementCommandTimer`, `NavigationAgent2D`, `Rays` (+ `RayFront` and the side rays), `UnitStateMachine`, `AnimationController` (+ `AnimationHandler`), `HealthComponent`, `VisionComponent`, `TargetingComponent`, `MultiplayerSynchronizer`.

## 4. Animations (`AnimationPlayer`)

Required animation names (`AnimationController.gd` / `AnimationHandler.gd` build these names in code):

- `Idle`
- `Walking_E`, `Walking_SE`, `Walking_S`, `Walking_NE`, `Walking_N`
- `Attacking_E`, `Attacking_SE`, `Attacking_S`, `Attacking_NE`, `Attacking_N`
- `Death_Normal`

West-facing directions come from flipping the sprite (`flip_h`), so there are no `_W`, `_SW` or `_NW` animations.

**Attack damage is dealt by the animation.** Each `Attacking_*` animation has a method-call track that calls `deal_damage()` on the frame the hit lands. A new attack animation without that key deals no damage.

## 5. Player colours

Units are recoloured per player by `materials/player_color.gdshader`, which swaps two **exact** pixel colours:

| Sprite pixel colour (RGB) | Becomes |
|---|---|
| `(100, 100, 100)` | the player's `base_color` |
| `(90, 75, 75)` | the player's `shadow_color` |

Paint the parts that should be team-coloured in exactly those colours. Anything else (even off by one) stays as drawn.
