# Feature: Parameterized Player Color System + Color Picker UI

**Status:** Not started — design/implementation guide. Revised 2026-07-08 (section 4) to match the real in-progress `MapSetup.gd`/`.tscn` node paths and function names once that scene actually existed; nothing from this doc itself (shader, registry, dropdown) is built yet.
**Phase:** Phase 5, per the 2026-07-08 roadmap update ("Make sure color selection works for Multiplayer / Add 6 more colors for shaders... and clean up how we apply color").
**Relates to:** `main_menu_and_single_player_menu.md` (this doc implements the Color control that doc built as a disabled stub), `multiplayer_lobby.md` (planned — will build the rest of the multiplayer lobby around the minimal color wiring this doc adds), `notes/completed/2026-05-08/refactor_unit_identity.md`

---

## The Core Design Decisions, Up Front

1. **One shared parameterized shader, not one shader file per color.** Today `orange_material.gdshader` and `light_blue_material.gdshader` are two nearly-identical files, each with the target color hardcoded as a literal. Replace both with a single `player_color.gdshader` that takes the color as a `uniform`. Adding a new color becomes "add a small `.tres` data file," not "write a new shader."
2. **Colors are data (a `Resource`), looked up through one registry** — `PlayerColorOption` (id, display name, material) + a `PlayerColorRegistry` autoload. This is the single source of truth for both what material a unit gets and what swatch color the UI shows — no duplicated color values between shader and UI.
3. **One reusable color-picker control, used in three places.** Per your explicit ask, the same `ColorPickerDropdown` component gets used in the Skirmish/Custom Scenario `MapSetup.tscn` (built as a disabled stub in `main_menu_and_single_player_menu.md`) and in `MultiplayerSetup.tscn`. Build it once.
4. **The dropdown shows actual color swatches, not color names.** Built on Godot's `OptionButton.add_icon_item()`, using a small solid-color texture generated at runtime per option, with an empty text label — no "Light Blue" string anywhere in the control.
5. **No color chosen = no material override = grey, for free.** The base sprite's placeholder pixels are already a flat grey (`(100,100,100)`, the exact value both existing shaders remap). If a unit's owner has no valid color, this doc's version of `_apply_color_from_owner()` simply doesn't assign a material, and the sprite renders its native grey. This is exactly the "units without a player are just grey" behavior you described for the eventual AI case — no extra code needed for it now, it falls out of the design.
6. **No duplicate-color prevention.** Per your note that it's fine to leave as a quirk — not built in this doc. Two players can pick the same color and both will render as that color; only worth fixing later if it actually bothers you in practice.
7. **Multiplayer gets the color dropdown wired into the *existing* connection flow, minimally.** `MultiplayerSetup.gd` already has a comment anticipating this exact work (`# Could put the name here. And then do the colors.`, line 24) — this doc finally does that. Scope is deliberately small: pick a color before hosting/joining, it's sent once at connection time via the existing RPC. No mid-lobby recoloring, no player list, no team assignment — that's `multiplayer_lobby.md`'s job once it exists. This matches your note that the Multiplayer UI is placeholder-grade for now and will get real design attention later, unlike the Single Player UI.
8. **Existing colors are preserved exactly.** Orange and light_blue keep their current RGB values when migrated to the new format — this reads as a refactor + expansion, not an art change to what's already shipped.

---

## Background: Current State

### The shader pattern: two grey "bands" get remapped

Both existing shaders work identically — read a pixel, and if it matches one of two specific placeholder grey values, replace it with a target color. There's a "base" band and a darker "shadow" band (used for whatever shading/outline pass the sprite art already bakes in):

```glsl
// orange_material.gdshader
void fragment() {
	vec4 current_color = texture(TEXTURE, UV);
	if (current_color == vec4(100.0/255.0, 100.0/255.0, 100.0/255.0, 1)) {
		COLOR = vec4(223.0/255.0, 113.0/255.0, 38.0/255.0, 1);   // base -> orange
	}
	if (current_color == vec4(90.0/255.0, 75.0/255.0, 75.0/255.0, 1)) {
		COLOR = vec4(198.0/255.0, 103.0/255.0, 28.0/255.0, 1);   // shadow -> darker orange
	}
}
```
(`kobolds_rts/materials/orange_material.gdshader:9-15`; `light_blue_material.gdshader` is byte-for-byte the same structure with `(173,216,230)`/`(148,206,220)` as its two target colors.)

The base→shadow relationship isn't a clean formula in either existing file (checked: orange darkens value ~11% and bumps saturation slightly; light_blue darkens only ~4% and bumps saturation more) — these read as hand-picked pairs, not something derived programmatically. The new system keeps that: **each color is an explicit base+shadow pair you set and eyeball**, not a computed shade.

### How color is applied today (and where it's missing)

```gdscript
// Unit.gd:95-100
func _apply_color_from_owner():
	var player_color = unit_owner.player_color
	if player_color == "light_blue":
		material = load("res://materials/light_blue_material.tres")
	if player_color == "orange":
		material = load("res://materials/orange_material.tres")
```

`Player.gd:8` hardcodes `var player_color = "orange"` as the default, and **nothing ever changes it** — confirmed there's no code path anywhere that sets `player_color = "light_blue"` or anything else on a live `Player` node. `BaseMap._instantiate_players()` sets `player_id`, `team`, and `network_id` per spawned player but never touches `player_color` at all. That's the entire regression: every player, in every mode, renders orange, because nothing downstream of `GameManager.Players[id].color` (which has existed as a dead `null` field since before the unit identity refactor) ever reaches `Player.player_color`.

The good news: `player_color` already round-trips through save/load correctly (`SaveLoadManager.gd:188` saves it, `Player.gd:47` restores it via `load_data()`), so nothing needs to change there.

### The multiplayer connection flow already anticipates this

```gdscript
func _on_host_game_pressed() -> void:
	...
	send_player_information("HostMasterDarius", multiplayer.get_unique_id())

func connected_to_server():
	...
	# Could put the name here. And then do the colors.
	send_player_information.rpc_id(1, "Name_Name", multiplayer.get_unique_id())

@rpc("any_peer", "reliable")
func send_player_information(player_name: String, id: int):
	if !GameManager.Players.has(id):
		GameManager.Players[id] = {
			"name": player_name, "id": id, "player_id": 0, "color": null, "team": 0,
		}
	if multiplayer.is_server():
		for player_id in GameManager.Players:
			send_player_information.rpc(GameManager.Players[player_id].name, player_id)
```
(`MultiplayerSetup.gd:22-45`)

The comment on line 24 is literally the task this doc does. `send_player_information` is the one place a color choice needs to enter the system for multiplayer — extend its signature, not add a whole separate sync mechanism.

---

## What to Build

### 1. The shared shader

`kobolds_rts/materials/player_color.gdshader`:

```glsl
shader_type canvas_item;

uniform vec4 base_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 shadow_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);

void fragment() {
	vec4 current_color = texture(TEXTURE, UV);
	if (current_color == vec4(100.0/255.0, 100.0/255.0, 100.0/255.0, 1.0)) {
		COLOR = base_color;
	}
	if (current_color == vec4(90.0/255.0, 75.0/255.0, 75.0/255.0, 1.0)) {
		COLOR = shadow_color;
	}
}
```

The `: source_color` hint matters — it tells Godot's inspector to treat the uniform as a color (proper picker widget, correct color-space handling) rather than a raw `vec4`.

### 2. A `PlayerColorOption` resource + registry

`kobolds_rts/src/globals/PlayerColorOption.gd`:

```gdscript
extends Resource
class_name PlayerColorOption

@export var id: String
@export var display_name: String
@export var material: ShaderMaterial
```

Create one `ShaderMaterial` `.tres` per color under `kobolds_rts/materials/player_colors/`, each referencing `player_color.gdshader` with its two uniforms baked in via the resource file itself — no code needed to set them:

```
[gd_resource type="ShaderMaterial" load_steps=2 format=3]
[ext_resource type="Shader" path="res://materials/player_color.gdshader" id="1"]
[resource]
shader = ExtResource("1")
shader_parameter/base_color = Color(0.8745098, 0.44313726, 0.14901961, 1)
shader_parameter/shadow_color = Color(0.7764706, 0.4039216, 0.10980392, 1)
```

Migrate the two existing colors with their **exact current values** (orange: base `(223,113,38)` / shadow `(198,103,28)`; light_blue: base `(173,216,230)` / shadow `(148,206,220)`), then add the 6 the roadmap calls for. Starting values below are a first pass — tune them by eye in the editor, the same way the original two clearly were:

| Color | Base RGB | Shadow RGB |
|---|---|---|
| Red | `223, 45, 45` | `188, 35, 35` |
| Blue | `60, 100, 223` | `45, 80, 188` |
| Green | `70, 180, 70` | `55, 150, 55` |
| Yellow | `230, 210, 60` | `200, 180, 45` |
| White | `230, 230, 230` | `195, 195, 200` |
| Pink | `230, 120, 180` | `200, 90, 150` |
| Purple | `150, 80, 200` | `120, 60, 170` |

Add a `PlayerColorRegistry` autoload:

```gdscript
extends Node

@export var options: Array[PlayerColorOption] = []

func get_option(id: String) -> PlayerColorOption:
	for option in options:
		if option.id == id:
			return option
	return null
```

### 3. The reusable `ColorPickerDropdown` control

`kobolds_rts/ui/components/ColorPickerDropdown.gd`, extending `OptionButton`:

```gdscript
extends OptionButton
class_name ColorPickerDropdown

var _color_ids: Array[String] = []

func _ready() -> void:
	for option in PlayerColorRegistry.options:
		var swatch_color = option.material.get_shader_parameter("base_color")
		add_icon_item(_make_swatch_texture(swatch_color), "")
		_color_ids.append(option.id)
	if item_count > 0:
		select(0)

func get_selected_color_id() -> String:
	return _color_ids[selected]

func _make_swatch_texture(color: Color, size: int = 14) -> ImageTexture:
	var image = Image.create(size, size, false, Image.FORMAT_RGB8)
	image.fill(color)
	return ImageTexture.create_from_image(image)
```

Reading the swatch color back from `option.material.get_shader_parameter("base_color")` rather than storing a duplicate `Color` field on `PlayerColorOption` keeps the material `.tres` as the single source of truth — if you retune a color's RGB values in the editor later, the swatch picks it up automatically with no separate value to remember to update.

Note `select(0)` in `_ready()` — the dropdown always has a valid selection by construction, so callers never need to null-check `get_selected_color_id()`.

### 4. Wire it into `MapSetup.tscn` (Skirmish / Custom Scenario)

**Updated 2026-07-08 to match the real in-progress implementation** — `main_menu_and_single_player_menu.md` now specs the player-settings row as one static row added directly into `PlayerPanelContainer/HeaderVBoxContainer/PlayerVBoxContainer/PlayerGridContainer` (a 4-column grid: Player / Race / Color / Team), with the Color column left as a temporary disabled placeholder (a `Button`/`Label` reading "Coming soon") until this doc's work lands. Once building this doc's work, replace that placeholder with a real, enabled `ColorPickerDropdown` instance in that same grid position:

```gdscript
@onready var color_dropdown = $PlayerPanelContainer/HeaderVBoxContainer/PlayerVBoxContainer/PlayerGridContainer/ColorPickerDropdown
```

The actual Start Game handler is `MapSetup.gd`'s `_on_start_button_pressed()` (not `_on_start_game_pressed()`, which was this doc's original guess before the real scene existed). Replace the hardcoded `"color": null` there with the dropdown's selection — this sits right alongside the `team_option_button.selected` read that `main_menu_and_single_player_menu.md` already wires in for Team:

```gdscript
GameManager.Players[0] = {
	"name": "Default Player",
	"id": 1,
	"player_id": 0,
	"color": color_dropdown.get_selected_color_id(),
	"team": team_option_button.selected,
}
```

### 5. Wire it into `MultiplayerSetup.tscn`

Add a `ColorPickerDropdown` instance to the screen, visible before Host/Join (this is the only color-selection moment for now — no re-picking after connecting, see decision 7 above). Extend the RPC to carry it:

```gdscript
@rpc("any_peer", "reliable")
func send_player_information(player_name: String, id: int, color: String):
	if !GameManager.Players.has(id):
		GameManager.Players[id] = {
			"name": player_name,
			"id": id,
			"player_id": 0,
			"color": color,
			"team": 0,
		}
	if multiplayer.is_server():
		for player_id in GameManager.Players:
			send_player_information.rpc(GameManager.Players[player_id].name, player_id, GameManager.Players[player_id].color)
```

Update both call sites to pass the dropdown's selection:

```gdscript
func _on_host_game_pressed() -> void:
	...
	send_player_information("HostMasterDarius", multiplayer.get_unique_id(), color_dropdown.get_selected_color_id())

func connected_to_server():
	...
	send_player_information.rpc_id(1, "Name_Name", multiplayer.get_unique_id(), color_dropdown.get_selected_color_id())
```

This is genuinely the whole multiplayer fix — the RPC already carried a `color` slot in the dict, it just never had a real value flowing into it.

### 6. Fix `BaseMap._instantiate_players()` — the actual missing wiring

This is the root cause, and it's a one-line addition alongside the `team`/`player_id` copies that already exist:

```gdscript
func _instantiate_players():
	var index = 0
	...
	for player_id in GameManager.Players:
		var current_player = PlayerScene.instantiate()
		current_player.player_id = index
		current_player.team = index
		current_player.player_color = GameManager.Players[player_id].color   # <-- new
		# TODO: Setup proper team management.
		GameManager.Players[player_id].team = index
		GameManager.Players[player_id].player_id = index
		...
```
(`kobolds_rts/maps/templates/BaseMap.gd:37-51`)

Without this line, everything above works but still has no visible effect — this is the step that actually makes a chosen color show up in-game.

### 7. Rewrite `Unit._apply_color_from_owner()`

```gdscript
func _apply_color_from_owner():
	var color_option = PlayerColorRegistry.get_option(unit_owner.player_color)
	if color_option != null:
		material = color_option.material
```

No `else` branch needed — if `unit_owner.player_color` is `null` or unrecognized, `material` is simply never assigned, and the sprite renders its native grey (see decision 5).

### 8. Retire the old files, after visual confirmation

Once `player_color.gdshader` + the new `.tres` resources are confirmed to render identically for orange and light_blue (side-by-side check — see Implementation Steps), delete `orange_material.gdshader`, `light_blue_material.gdshader`, and their two old `.tres` files. Don't delete before confirming; there's no cost to leaving them momentarily unused.

---

## Common Mistakes to Avoid

**Forgetting the `: source_color` hint on the shader uniforms.** Without it, Godot treats `base_color`/`shadow_color` as generic vectors in the inspector, not colors — you lose the color picker widget and can get subtly wrong color-space behavior.

**Storing color values in two places.** The swatch texture must read from `option.material.get_shader_parameter("base_color")`, not a separately-maintained `Color` field on `PlayerColorOption` — otherwise retuning a color in the editor silently desyncs the dropdown's swatch from what actually renders in-game.

**Building duplicate-color prevention or mid-lobby recoloring in this pass.** Both are explicitly deferred per your note — don't scope-creep into `multiplayer_lobby.md`'s territory.

**Deleting the old shader/material files before visually confirming the new shared shader is pixel-identical.** Do the side-by-side check first.

**Leaving `Player.gd:8`'s default as something that could silently look "chosen."** It's fine as a fallback since every real flow (Skirmish/Custom Scenario Start Game, multiplayer connection) now always supplies a real, non-null color before a `Player` node is ever spawned — but if you ever add a code path that creates a `Player` without going through `MapSetup` or `MultiplayerSetup`, remember it'll default to whatever `Player.gd:8` says, not grey.

---

## Implementation Steps

1. Create `player_color.gdshader`.
2. Create `PlayerColorOption.gd`.
3. Create the 9 `.tres` `ShaderMaterial` resources under `materials/player_colors/` — orange and light_blue with their exact existing values, the 6 new ones from the starting table above.
4. Create the `PlayerColorRegistry` autoload, register it in `project.godot`, populate `options` with the 9 resources.
5. Build `ColorPickerDropdown.gd`/`.tscn`.
6. Replace the disabled Color placeholder in `MapSetup.tscn`'s player-settings row (from `main_menu_and_single_player_menu.md`) with a live `ColorPickerDropdown`; update `_on_start_button_pressed()` to read its selection.
7. Add a `ColorPickerDropdown` to `MultiplayerSetup.tscn`; extend `send_player_information`'s signature and both call sites as shown above.
8. Add the one-line `player_color` copy to `BaseMap._instantiate_players()`.
9. Rewrite `Unit._apply_color_from_owner()` to use `PlayerColorRegistry`.
10. Manually test: Skirmish/Custom Scenario with orange and light_blue selected — confirm units render identically to before this change (regression check on the migration).
11. Manually test: Skirmish/Custom Scenario with each of the 6 new colors — confirm they render and look reasonable; adjust the starting RGB table by eye as needed.
12. Manually test: 2-client LAN session, host picks Red, joining client picks Blue — confirm both peers see both players' units in the correct, distinct colors.
13. Manually test: a unit with no owner (if any exist on a map, or temporarily null out `unit_owner.player_color` to check) renders grey, not orange or a shader error.
14. Once everything above checks out, delete the old `orange_material`/`light_blue_material` shader and material files.

---

## Definition of Done

- [ ] `player_color.gdshader` exists with `source_color`-hinted `base_color`/`shadow_color` uniforms
- [ ] `PlayerColorOption.gd` + `PlayerColorRegistry` autoload exist, populated with 9 colors (orange, light_blue preserved exactly; red, blue, green, yellow, white, pink, purple added)
- [ ] `ColorPickerDropdown` control built, shows swatches (not text), used identically in `MapSetup.tscn` and `MultiplayerSetup.tscn`
- [ ] `MapSetup.gd`'s Start Game handler reads a real color selection instead of `null`
- [ ] `MultiplayerSetup.gd`'s `send_player_information` RPC carries and propagates a real color choice to all peers
- [ ] `BaseMap._instantiate_players()` copies `color` onto the spawned `Player` node
- [ ] `Unit._apply_color_from_owner()` uses the registry; no-color case renders grey with no error
- [ ] Manually verified: orange/light_blue visually unchanged after migration
- [ ] Manually verified: all 6 new colors render correctly in Skirmish/Custom Scenario
- [ ] Manually verified: 2-client LAN session with two different chosen colors, both peers see both colors correctly
- [ ] Old `orange_material`/`light_blue_material` files deleted only after the above checks pass
