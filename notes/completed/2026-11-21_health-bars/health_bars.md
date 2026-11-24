# Health Bars: Black Background + Player-Color Border + Bottom Shade (2026-11-21, shade added 2026-11-23)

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

**Size decision (updated 2026-11-23): make the bar 3 px tall.** The bottom shade strip (Step 1b) needs it. On a 2 px bar, a 1 px strip turns half the bar dark, so it reads as a two-tone stripe instead of depth. At 3 px you get 2 rows of bright fill over 1 row of shade. With the border, the bar is 34 × 5 on screen.

Keep the **bottom** edge where it is and grow the bar upward by 1 px, so it doesn't creep down onto the sprite. **Three scenes set their own offsets**, so changing `HealthComponent.tscn` alone won't resize every bar. `Scout` and `Deathknight` override `offset_top`/`offset_bottom` on their instance, and those win over the base scene:

| Scene | Node | `offset_top` | `offset_bottom` |
|---|---|---|---|
| `src/components/HealthComponent.tscn` | root | -18 → **-19** | -16 (unchanged) |
| `src/units/lizardkin_scout/LizardkinScout.tscn` | `HealthComponent` instance | -60 → **-61** | -58 (unchanged) |
| `src/units/deathknight/Deathknight.tscn` | `HealthComponent` instance | -40 → **-41** | -38 (unchanged) |

`Lizardkin.tscn` and `Unit.tscn` don't override the offsets, so they pick up the base change automatically.

## Step 1b: bottom shade strip (`HealthComponent.tscn`, in the editor)

The goal is the StarCraft II look: a darker row along the bottom edge **inside** the bar. It isn't a drop shadow below the bar. It makes the bar read as a slightly rounded tube instead of a flat line.

**Approach: a semi-transparent black `ColorRect` over the bottom row.** Children draw after their parent, so it sits on top of both the fill and the black background:

- Over the fill, it darkens the bottom row: green becomes darker green.
- Over the black background (the damaged part), black on black changes nothing. The strip effectively stops where the fill stops, which is what you want.
- It's colour-agnostic. If the fill later changes with health (green → yellow → red, parked below), the shade still matches with no extra code. That's the reason to prefer this over a `border_width_bottom` on the fill `StyleBoxFlat`. That option works too, but you'd have to pick a matching darker colour by hand for every fill colour.

Steps:

1. Add a child node to the `HealthComponent` root: **ColorRect**, named `Shade`. **Put it above `Border` in the scene tree**, so it's drawn first. The border sits outside the bar anyway, but this order keeps the layering obvious.
2. Layout → Anchors Preset: **Bottom Wide**. That gives anchors left 0, right 1, top 1, bottom 1, so the strip follows the bar's width and sticks to its bottom edge.
3. Layout → Transform/offsets: set `offset_top = -1`, `offset_bottom = 0`, `offset_left = 0`, `offset_right = 0`. That's exactly 1 px tall, full width.
4. `Color`: black at about 40% alpha, `(0, 0, 0, 0.4)`. Tune it in-game: around 0.3 is subtle, and around 0.5 looks like a hard dark line.
5. Mouse → Filter: **Ignore**, for the same reason as `Border`.

The relevant part of `HealthComponent.tscn` should look roughly like this afterward:

```
[node name="Shade" type="ColorRect" parent="."]
anchors_preset = 12
anchor_top = 1.0
anchor_right = 1.0
anchor_bottom = 1.0
offset_top = -1.0
grow_horizontal = 2
grow_vertical = 0
mouse_filter = 2
color = Color(0, 0, 0, 0.4)
```

No script changes. `Shade` is part of the base scene, so all four unit scenes get it, and because it's anchored, it follows the per-scene offsets in the table above.

A pure scene change has one more advantage: the `ColorRect` colour can live in the scene. Unlike the `Border` style, it's never changed per unit, so sharing it between instances is fine.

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
- [ ] Every unit type's bar is 3 px tall: Lizardkin, Scout, **and** Deathknight. If one is still 2 px, its scene's offset override was missed (Step 1 table).
- [ ] Bottom shade: the bottom row of the fill is visibly darker and doesn't look like a separate line. Tune `Shade`'s alpha if it does. On a damaged unit, the shade stops where the green stops.
- [ ] Damage a unit: the fill shrinks and the black background shows. The border stays intact all the way around.
- [ ] Click directly on a unit's health bar: the unit still gets selected (proves `Mouse Filter = Ignore` on `Border` and that the bar itself doesn't eat the click).
- [ ] Fog of war: hidden enemy units' bars are hidden too (they're children of the unit, so they should be).
- [ ] Save → load: borders are still coloured.
- [ ] Multiplayer (MultiplayerTestMap, two peers with different colours): each side sees the other's border in the right colour.
- [ ] The bar looks crisp, not blurry, while units move. If it smears, check that the offsets are whole pixels (they are today) and look at the project's 2D pixel-snap settings before changing anything else.

## Out of scope (park these)

- Fill colour changing with health (green → yellow → red). Easy later: set the `fill` style per unit the same way the border is set, in a `value_changed` handler.
- A 1 px highlight along the **top** row (white at about 15% alpha, same `ColorRect` trick anchored Top Wide). It's the other half of the "tube" look. At 3 px tall, it would leave only 1 row of plain fill, so try it only if the bar ever grows to 4 px.
- Hiding full-health bars until a unit is damaged or selected. A common RTS option, but it's a design call, and hidden bars would make the README GIF less readable anyway.
