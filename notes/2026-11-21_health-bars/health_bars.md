# Health Bars: Black Background + Player-Color Border (2026-11-21)

**Status:** Plan, not started.
**Roadmap:** Phase 6, "Update health bars to have a black background and to have borders that match the player color. Actually important, do this."
**Relates to:** `src/components/HealthComponent.gd` / `.tscn`, `src/units/Unit.gd` (`_apply_color_from_owner()`), `src/globals/PlayerColorRegistry.gd`, `materials/player_colors/*.tres`.
**Also:** do this before recording the README GIF (`notes/2026-11-21_readmes/readmes.md`). Health bars show up in every frame of it.

---

## How it works today

`HealthComponent` **is** the health bar. It's a `ProgressBar`, and its `value` is the unit's health. Everything reads health from it: damage (`receive_damage()` RPC), death check (`Unit.gd`), save/load (`health_component.value`), and the selection panel (`value_changed` signal).

`HealthComponent.tscn`:
- 32 × 2 px, at offsets (-16, -18) → (16, -16), so centred just above the unit.
- `background` style: `StyleBoxEmpty` (nothing drawn behind the fill).
- `fill` style: a green `StyleBoxFlat`.
- Each unit scene instances it. Some instances override `z_index` (e.g. `Lizardkin.tscn` sets `z_index = 6`, `z_as_relative = false`).

Player colours live in the shader materials. Each `PlayerColorOption` has a `material`, and the colour itself is the material's `base_color` shader parameter. `ColorPickerDropdown.gd` already reads it this way for its swatches:

```gdscript
option.material.get_shader_parameter("base_color")
```

## The plan

1. **Black background:** change the `background` style from `StyleBoxEmpty` to a black `StyleBoxFlat`. Scene-only change.
2. **Border:** add a child `Panel` named `Border` to `HealthComponent` that draws **only** a 1 px border, just outside the bar.
3. **Colour:** `Unit._apply_color_from_owner()` already runs when a unit gets an owner. It also tells the health bar the owner's colour.

Nothing moves. The `HealthComponent` node keeps its name and path, so the damage RPC, save/load, and `SelectionPanel` are untouched.

### Why a child `Panel`, and not a border on the background style?

`ProgressBar` draws the background first, then draws the fill **on top**, across the full height from the left edge. A border on the background style gets painted over wherever there's fill, so you'd see it only on the empty (damaged) part. A child node draws after its parent, so a border-only `Panel` child sits on top of everything. With `expand_margin` it draws just *outside* the bar, so it never covers the fill.

### Why the style is built in code

Resources in a scene are **shared** between every instance of that scene. If the `Border` panel had a `StyleBoxFlat` set up in the editor and code changed its `border_color`, **every unit's** border would change to the last colour assigned. Creating a fresh `StyleBoxFlat` per unit in code avoids that entirely. (The other fix is ticking "Local to Scene" on the resource, but that's easy to forget, and it's invisible when you read the code.)

---

## Step 1: scene changes (`src/components/HealthComponent.tscn`, in the editor)

1. Select the `HealthComponent` root → Inspector → Theme Overrides → Styles → **Background**: replace the `StyleBoxEmpty` with a **New StyleBoxFlat**, and set `Bg Color` to black `(0, 0, 0, 1)`. Leave **Fill** as is.
2. Add a child node: **Panel**, named exactly `Border`.
   - Layout → Anchors Preset: **Full Rect** (so it always matches the bar's size).
   - Mouse → Filter: **Ignore**. Otherwise the panel can swallow clicks meant for the unit underneath.
   - Don't set a style on it in the editor. Code does that (see "Why the style is built in code").

Because every unit scene instances `HealthComponent.tscn`, all four unit scenes (`Unit`, `Lizardkin`, `LizardkinScout`, `Deathknight`) pick up the new child automatically.

**Size decision (yours):** the border adds 1 px on every side, so the bar becomes 34 × 4 on screen. If that feels too chunky, shrink the bar to 30 × 2 (offsets -15 → 15) so the whole thing stays 32 px wide, or make the bar 3 px tall for readability. Try it in-game at the actual 960×540 scale before deciding.

## Step 2: `src/components/HealthComponent.gd`

**Before:**

```gdscript
extends ProgressBar

class_name HealthComponent

func initialize_healthbar(health_value):
	value = health_value
	max_value = health_value

@rpc("authority", "call_local", "reliable")
func receive_damage(damage_value):
	value -= damage_value
```

**After:**

```gdscript
extends ProgressBar

class_name HealthComponent

# Border for units with no owning Player (e.g. the enemy units on the single-player
# test maps, which have player_id 1 but no Player node). Swap for something else if
# you want "unowned" to read differently.
const NEUTRAL_BORDER_COLOR := Color(0.35, 0.35, 0.35, 1.0)

@onready var border: Panel = $Border

func _ready() -> void:
	set_border_color(NEUTRAL_BORDER_COLOR)

func initialize_healthbar(health_value):
	value = health_value
	max_value = health_value

# Builds a fresh StyleBoxFlat each time. Never edit a shared one: every unit would change.
func set_border_color(color: Color) -> void:
	var style := StyleBoxFlat.new()
	style.draw_center = false        # border only; the black background comes from the ProgressBar
	style.set_border_width_all(1)
	style.set_expand_margin_all(1)   # draw the border just outside the bar, never over the fill
	style.border_color = color
	border.add_theme_stylebox_override("panel", style)

@rpc("authority", "call_local", "reliable")
func receive_damage(damage_value):
	value -= damage_value
```

Order of `_ready()` calls: children are ready before their parent, so `HealthComponent._ready()` (neutral border) runs before `Unit._ready()`. Then `set_unit_owner()` (called later by `BaseMap`) overrides the border with the real colour. That's the order you want.

## Step 3: `src/units/Unit.gd`, `_apply_color_from_owner()`

**Before:**

```gdscript
func _apply_color_from_owner():
	var color_option = PlayerColorRegistry.get_option(unit_owner.player_color)
	if color_option != null:
		material = color_option.material
```

**After:**

```gdscript
func _apply_color_from_owner():
	var color_option = PlayerColorRegistry.get_option(unit_owner.player_color)
	if color_option != null:
		material = color_option.material
		health_component.set_border_color(color_option.material.get_shader_parameter("base_color"))
```

That's the whole wiring. `set_unit_owner()` is called by `BaseMap` on new games (`_ready()`) **and** on loads (`instantiate_units()`), so loaded games get coloured borders with no save/load changes. It also runs locally on every multiplayer peer, so nothing needs syncing.

(The unit's `material` doesn't affect the health bar. A child `CanvasItem` only uses its parent's material if `use_parent_material` is on, and it's off by default. So the player-colour shader won't recolour the black background.)

---

## Things to check in-game

- [ ] Your units: black bar, green fill, border in your chosen colour. Try two or three colours from the dropdown, including **green**, to see if a green border next to the green fill reads OK.
- [ ] Enemy units on SingleplayerTestMap (no owner): grey border.
- [ ] Damage a unit: the fill shrinks and the black background shows. The border stays intact all the way around.
- [ ] Click directly on a unit's health bar: the unit still gets selected (proves `Mouse Filter = Ignore` on `Border` and that the bar itself doesn't eat the click).
- [ ] Fog of war: hidden enemy units' bars are hidden too (they're children of the unit, so they should be).
- [ ] Save → load: borders are still coloured.
- [ ] Multiplayer (MultiplayerTestMap, two peers with different colours): each side sees the other's border in the right colour.
- [ ] The bar looks crisp, not blurry, while units move. If it smears, check that the offsets are whole pixels (they are today) and look at the project's 2D pixel-snap settings before changing anything else.

## Out of scope (park these)

- Fill colour changing with health (green → yellow → red). Easy later: set the `fill` style per unit the same way the border is set, in a `value_changed` handler.
- Hiding full-health bars until a unit is damaged or selected. A common RTS option, but it's a design call, and hidden bars would make the README GIF less readable anyway.
