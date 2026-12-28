# Adding a map

A map is two scenes plus a registry entry. Use `maps/ExpeditionBridge/` as the reference.

    maps/<MapName>/
      <MapName>.tscn          the playable map: tilemap + units
      <MapName>.gd            extends BaseMap
      <MapName>TileMap.tscn   the terrain

## 1. Tilemap scene: `<MapName>TileMap.tscn`

- Root: `Node2D`, in the **`TileMap`** group.
- Child `TerrainLayer` (`TileMapLayer`): blocking terrain (boulders etc.). Any cell painted here is unwalkable.
- Child `TileMapLayer` (`TileMapLayer`), with script **`maps/templates/TileMapLayer.gd`**: the ground. At load, this script bakes one navigation mesh from the walkable cells. Per-tile navigation is deliberately turned off, because it was far too slow on big maps.
- The map's playable size is computed from the used area of these layers, so paint exactly the area you want playable.

## 2. Map scene: `<MapName>.tscn`

- Root: `Node2D` named **`Game`**, in the **`Game`** group, with `y_sort_enabled = true`.
- Script: `<MapName>.gd`, which is just `extends BaseMap`. `BaseMap` creates the players, teams and score managers, and assigns units to their owners when the map starts.
- Root property **Player Scene**: `res://src/player/Player.tscn`.
- Instance `<MapName>TileMap.tscn` as a child.
- Instance units as direct children of `Game`. For each one, set:
  - `player_id`: who owns it (0 = the human player in single player)
  - `valid_commanders`: who can command it (e.g. `[0]` for your own units; leave empty for enemies)

## 3. Register it: `resources/map_info/<MapName>.tres` + `MapRegistry`

1. Create a `MapInfo` resource: `display_name`, `scene_path` (`res://maps/<MapName>/<MapName>.tscn`), `category` (`SKIRMISH` or `CUSTOM_SCENARIO`), `min_players` / `max_players`, `thumbnail`, and `for_multiplayer`.
2. Open `src/globals/MapRegistry.tscn` and add the resource to the **Maps** array.

The map now appears in the single-player map list (`ui/MapSetup.gd` filters by `category` and hides `for_multiplayer` maps).

