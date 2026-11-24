# READMEs: Root README + GIF, "Add a Unit", "Add a Map" (2026-11-21)

**Status:** Plan, not started.
**Roadmap:** Phase 7, first two items.
**Goal:** the repo goes public in December, alongside job applications. The root README is what a hiring manager sees in the ~30 seconds they give it. The two how-to READMEs are mostly for you (and for agents working in the repo) six months from now.
**Do first:** the health bars (`notes/2026-11-21_health-bars/health_bars.md`) and the "+370" combo indicator (`notes/2026-11-21_combo-system/combo_system.md`). Both are visible in every frame of the GIF.

---

## Where the files go

| File | Audience | Why there |
|---|---|---|
| `README.md` (repo root) | Hiring managers, anyone landing on the repo | GitHub renders it on the repo's front page |
| `kobolds_rts/src/units/README.md` | You, agents | GitHub renders a folder's README when you browse into that folder, so it shows up right next to the unit code |
| `kobolds_rts/maps/README.md` | You, agents | Same, next to the maps |
| `docs/media/gameplay.gif` | Root README | Keeps media out of the Godot project folder, so Godot never tries to import it |

Godot ignores `.md` files, so the two READMEs inside `kobolds_rts/` are harmless. When you create export presets, add `*.md` to the exclude filter along with `test/*` (see the save/load test notes).

---

## Part 1: Before the repo goes public (checklist)

Making a repo public publishes **its entire git history**, not just the current files. Deleting a file now doesn't remove it from older commits. Go through this list once, before flipping the switch:

- [ ] **Commit author emails.** Every commit shows its author email publicly, and one of this repo's two author emails belongs to a work GitHub account. Fix it before going public. See "Cleaning the author email" below.
- [ ] **`notes/`** is tracked, and it's ~50 files of design docs. They're actually a strength (they show how you think). Read them once as a stranger would, and decide per file whether to keep or trim. (Checked 2026-11-21: no friends' or family names appear in the repo or its history. The roadmap with those lives only in Google Drive.)
- [ ] **`notes.txt`** (tutorial links) and **`Lizardkin_RTS-exploration.md`** at the root: keep, move into `notes/`, or delete. Two loose files at the root make it look less tidy.
- [ ] **`.DS_Store`**: currently untracked (good). Add `.DS_Store` to the root `.gitignore` so it never sneaks in.
- [ ] **Secrets:** there shouldn't be any (no server, no API keys), but a quick `git log -p | grep -iE "password|secret|token|api[_-]?key"` costs nothing.
- [ ] **License (decide on purpose).** No `LICENSE` file means "all rights reserved": people can read the code but have no right to reuse it. For a game you plan to sell on Steam, that's a reasonable default. Say so in the README ("Source is public for viewing; all rights reserved, including art.") so nobody has to guess. If you want the *code* reusable but not the art, that's a split license (e.g. MIT for `src/`, all rights reserved for `assets/`), which is more work to state clearly. Not needed now.
- [ ] **Branch protection.** Public repos get enforced branch protection for free (see "Enforcing it" in the save/load test notes). Turn on "require the `test` check" for `main` once CI exists.

### Cleaning the author email (rewrite history, publish to a fresh repo)

It's fixable, and a solo repo is the easiest case there is. The plan: rewrite every commit's author/committer email from the work one to your personal one, then publish the rewritten history to a **brand-new** GitHub repo.

**Why a new repo, and not just a force-push to this one:** GitHub keeps every pull request's commits forever (under hidden `refs/pull/N/head` refs). Even after a force-push, PR #1–#83 would still show the old commits, with the old email, on their PR pages. A new repo has no PRs, so nothing old is left. You lose the PR pages and their descriptions; the commits and messages themselves all carry over. Keep the old repo **private** (or archive it) as the record of those PRs.

Things that *won't* work, so you don't waste time on them:
- A `.mailmap` file: GitHub ignores it when displaying commits.
- GitHub's "Keep my email addresses private" setting: only affects future commits.

**Steps** (on a fresh clone, never your working copy):

```sh
brew install git-filter-repo

# 1. Fresh clone, separate from your working folder
git clone https://github.com/ryancrideout/Lizardkin_RTS.git ~/Lizardkin_RTS_rewrite
cd ~/Lizardkin_RTS_rewrite

# 2. See exactly which names/emails exist (authors AND committers)
git log --format='%an <%ae>%n%cn <%ce>' | sort -u

# 3. Write a mailmap: one line per old identity, mapping it to the new one
#    Format:  New Name <new@email>  Old Name <old@email>
#    (put this file OUTSIDE the repo, e.g. ~/mailmap.txt)

# 4. Rewrite (applies to authors and committers)
git filter-repo --mailmap ~/mailmap.txt

# 5. Verify: only your personal identity should be left
git log --format='%an <%ae>%n%cn <%ce>' | sort -u
```

Then:
1. Make sure your local git config uses the personal identity from now on: `git config --global user.email` (and check for a per-repo override in the working copy with `git config user.email`).
2. Make the old repo private-and-renamed (e.g. `Lizardkin_RTS-archive`), or keep its name and give the new one a different name. GitHub won't let two repos share a name.
3. Create the new empty repo on GitHub (no README or license, so there's nothing to merge), then from `~/Lizardkin_RTS_rewrite`: `git remote add origin <new repo url>` and `git push -u origin --all && git push origin --tags`. (filter-repo removes `origin` on purpose, so the rewrite can't be pushed somewhere by accident.)
4. Point your working copy at the new repo: re-clone it, or `git remote set-url origin <new url>` and then `git fetch && git reset --hard origin/main` **on a clean working tree**. All commit IDs changed, so the old local branches no longer line up. Finish or stash any in-progress branches *before* the rewrite, or rebuild them afterwards.
5. Re-do any repo settings on the new repo: branch protection, Actions.

Do this **before** the first public push. After it's public, someone may already have cloned or forked the old history.

Merge commits made by GitHub's "Merge pull request" button are authored by whichever account clicked it. Step 2 shows whether any of those used the work account. The mailmap covers them too.

---

## Part 2: The GIF

### What to capture (aim for 10–20 seconds)

One continuous clip that shows it's a real, working RTS:
1. Box-select a group of your units (selection circles appear, the command card fills in).
2. Order them across the map. Fog of war peels back as they move, and the minimap updates.
3. They run into enemies. Right-click attack, a short fight, health bars dropping, enemies dying.
4. The combo counter climbs with the `+N` bonus. If you can fit it in, let it pay out so the score jumps.

Use a map with your nicest tileset (ExpeditionBridge, or the new Hide & Seek tileset when it's in), not a test map. Set the window to the native 960×540 or an exact 2× multiple, so pixels stay crisp.

### Recording on macOS

1. **Record:** `Cmd + Shift + 5` → "Record Selected Portion" → drag over the game window → Record. Stop it from the menu bar. You get a `.mov`.
2. **Trim:** open it in QuickTime → `Cmd + T` → trim to the best 10–20 seconds → save.
3. **Convert to GIF** with ffmpeg (`brew install ffmpeg` if needed). The two-pass palette version looks much better than a straight conversion:

```sh
ffmpeg -i gameplay.mov \
  -vf "fps=15,scale=960:-1:flags=neighbor,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=none" \
  -loop 0 docs/media/gameplay.gif
```

- `flags=neighbor` and `dither=none` keep pixel art sharp instead of smeared.
- If the file is over ~10 MB, drop to `fps=12`, shorten the clip, or scale to 720 wide. Big GIFs load slowly on the repo page, and the first impression is the whole point.

Alternative: Godot's built-in **Movie Maker** mode (`--write-movie out.avi`, or the clapperboard button in the editor) records perfectly smooth frames regardless of machine load. The trade-off is that the game runs slower than real time while recording, which makes it awkward to play. Try the screen recording first.

---

## Part 3: Root `README.md`, draft skeleton

Write it in your own voice. This skeleton only holds the structure and the facts I checked against the code. Keep it short: a reader should get the point without scrolling past the GIF.

```markdown
# Lizardkin RTS

A real-time strategy game built in Godot 4.6, with an arcade-style score and combo system
(think *Resident Evil: Mercenaries*, but you're commanding an army). Solo project, in active development.

![Gameplay](docs/media/gameplay.gif)

[![Tests](https://github.com/ryancrideout/Lizardkin_RTS/actions/workflows/tests.yml/badge.svg)](https://github.com/ryancrideout/Lizardkin_RTS/actions/workflows/tests.yml)

## What's in it

- Unit commands: move, attack-move, patrol, hold, stop, right-click attack and follow, shift-queued orders
- Selection: box select, shift-append, control groups, double-click to select all units of a type
- Fog of war with team-shared vision and explored/visible states, plus a minimap
- Score and combo system: kills chain into combo bonuses on a timer
- Save/load, including in-flight orders and unit-to-unit targets
- LAN multiplayer (host-authoritative)
- Runtime-baked navigation mesh, built from the tilemap at load

## Engineering notes

<!-- Add these once the write-ups exist. 2–3 links, one line each on why it was interesting. -->
- Host-authoritative multiplayer: why not lockstep, and what it costs
- Save/load identity: saving references between units that don't exist yet at load time
- Fog of war as a render layer, and the trade-offs that come with it

## Running it

1. Install [Godot 4.6](https://godotengine.org/download/).
2. Open `kobolds_rts/project.godot`.
3. Press F5.

Tests (GUT):

    cd kobolds_rts
    godot --headless -s addons/gut/gut_cmdln.gd

## Project layout

    kobolds_rts/
      src/units/        unit scenes and logic (see the README there for adding a unit)
      src/components/   health, vision, targeting components shared by all units
      src/player/       player input, camera, fog of war
      src/globals/      autoloads: game state, save/load, registries
      maps/             map scenes (see the README there for adding a map)
      ui/               menus, HUD, command card, minimap
      test/             automated tests
    notes/              design docs and implementation plans

## Status and roadmap

In development. Next up: a Hide & Seek map playable in single player and multiplayer, published on itch.io.

## License

Source is public for viewing. All rights reserved, including art and assets.
```

Notes on the skeleton:
- **The feature list is the part reviewers actually read.** Keep each line concrete ("shift-queued orders", not "advanced command system").
- **"Engineering notes" is where the job-hunt value is.** Leave it out until the write-ups exist rather than linking to nothing. Two or three good ones beat five thin ones.
- The `Tests` badge only works once `.github/workflows/tests.yml` exists (save/load test notes, CI section). Leave it out until then. A broken badge looks worse than none.
- "Kobolds RTS" vs "Lizardkin RTS": the folder is `kobolds_rts/` from before the rename. One sentence in the layout section ("`kobolds_rts/` is the Godot project; the folder predates the rename") saves a reader wondering.
- Update "Status and roadmap" when the itch.io page exists, and link it. **A playable link is the strongest thing this README can have.**

---

## Part 4: `kobolds_rts/src/units/README.md`, "Adding a unit"

Facts below were checked against the code on 2026-11-21. Draft:

```markdown
# Adding a unit

Unit scenes are **standalone**, not inherited from `Unit.tscn`. To add one, copy an existing unit and change it.

## 1. Stats: `resources/unit_data/<unit_name>.tres`

Create a new `UnitData` resource (or duplicate `lizardkin.tres`) and fill in:
`movement_speed`, `attack_range`, `damage`, `max_health`, `score_bounty`, `display_name`,
`icon` (shown in the selection panel), `vision_range`, `can_attack`.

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
`Sprite2D`, `AnimationPlayer`, `Selected`, `CollisionShape2D`, `MouseDetection` (+ `MouseCollision`),
`StopTimer`, `MovementCommandTimer`, `NavigationAgent2D`, `Rays` (+ `RayFront` and the side rays),
`UnitStateMachine`, `AnimationController` (+ `AnimationHandler`), `HealthComponent`,
`VisionComponent`, `TargetingComponent`, `MultiplayerSynchronizer`.

## 4. Animations (`AnimationPlayer`)

Required animation names (`AnimationController.gd` / `AnimationHandler.gd` build these names in code):

- `Idle`
- `Walking_E`, `Walking_SE`, `Walking_S`, `Walking_NE`, `Walking_N`
- `Attacking_E`, `Attacking_SE`, `Attacking_S`, `Attacking_NE`, `Attacking_N`
- `Death_Normal`

West-facing directions come from flipping the sprite (`flip_h`), so there are no `_W`, `_SW` or `_NW` animations.

**Attack damage is dealt by the animation.** Each `Attacking_*` animation has a method-call track that calls
`deal_damage()` on the frame the hit lands. A new attack animation without that key deals no damage.

## 5. Player colours

Units are recoloured per player by `materials/player_color.gdshader`, which swaps two **exact** pixel colours:

| Sprite pixel colour (RGB) | Becomes |
|---|---|
| `(100, 100, 100)` | the player's `base_color` |
| `(90, 75, 75)` | the player's `shadow_color` |

Paint the parts that should be team-coloured in exactly those colours. Anything else (even off by one) stays as drawn.

## 6. Put it on a map and test it

Instance the new scene on `maps/SingleplayerTestMap/SingleplayerTestMap.tscn` and set `player_id` (and `valid_commanders` for your own units).

- [ ] Select it, move it, attack with it, watch it die (all animations play, damage lands)
- [ ] Team colours show, and the health bar border matches the owner
- [ ] Double-click selects all units of this type (and only this type)
- [ ] Save and load with it alive, mid-move and mid-attack

## Gotchas

- **Select-by-type and save/load both identify a unit type by its scene file** (`scene_file_path`). So every unit type
  needs its own `.tscn`. Don't make a "variant" by overriding stats on a map instance: it would count as the same type
  for double-click, and it would load back as the original. Moving or renaming a unit scene breaks existing saves that reference the old path.
- New variables on `Unit.gd` must be either saved (`SaveLoadManager.unit_data`) or listed as deliberately not saved
  (see `test/unit/test_unit_fields_are_saved.gd`).
```

**Found while checking this (worth fixing, separate from the README):** `src/units/deathknight/Deathknight.tscn`'s root node uses **`Lizardkin.gd`**, not `Deathknight.gd`. It works today because both scripts are empty `extends Unit` classes, and `SingleplayerTestMap.tscn` overrides the script on its Deathknight instance. But a Deathknight placed on any other map would be a `Lizardkin` as far as `is Deathknight` checks go. The fix: open `Deathknight.tscn`, set the root's Script to `Deathknight.gd`, save. This is exactly the copy-paste slip the README's step 3.2 is meant to prevent.

---

## Part 5: `kobolds_rts/maps/README.md`, "Adding a map"

Draft:

```markdown
# Adding a map

A map is two scenes plus a registry entry. Use `maps/ExpeditionBridge/` as the reference.

    maps/<MapName>/
      <MapName>.tscn          the playable map: tilemap + units
      <MapName>.gd            extends BaseMap
      <MapName>TileMap.tscn   the terrain

## 1. Tilemap scene: `<MapName>TileMap.tscn`

- Root: `Node2D`, in the **`TileMap`** group.
- Child `TerrainLayer` (`TileMapLayer`): blocking terrain (boulders etc.). Any cell painted here is unwalkable.
- Child `TileMapLayer` (`TileMapLayer`), with script **`maps/templates/TileMapLayer.gd`**: the ground.
  At load, this script bakes one navigation mesh from the walkable cells. Per-tile navigation is
  deliberately turned off, because it was far too slow on big maps.
- The map's playable size is computed from the used area of these layers, so paint exactly the area you want playable.

## 2. Map scene: `<MapName>.tscn`

- Root: `Node2D` named **`Game`**, in the **`Game`** group, with `y_sort_enabled = true`.
- Script: `<MapName>.gd`, which is just `extends BaseMap`. `BaseMap` creates the players, teams and
  score managers, and assigns units to their owners when the map starts.
- Root property **Player Scene**: `res://src/player/Player.tscn`.
- Instance `<MapName>TileMap.tscn` as a child.
- Instance units as direct children of `Game`. For each one, set:
  - `player_id`: who owns it (0 = the human player in single player)
  - `valid_commanders`: who can command it (e.g. `[0]` for your own units; leave empty for enemies)

## 3. Register it: `resources/map_info/<MapName>.tres` + `MapRegistry`

1. Create a `MapInfo` resource: `display_name`, `scene_path` (`res://maps/<MapName>/<MapName>.tscn`),
   `category` (`SKIRMISH` or `CUSTOM_SCENARIO`), `min_players` / `max_players`, `thumbnail`, and `for_multiplayer`.
2. Open `src/globals/MapRegistry.tscn` and add the resource to the **Maps** array.

The map now appears in the single-player map list (`ui/MapSetup.gd` filters by `category` and hides `for_multiplayer` maps).

## Multiplayer maps

The multiplayer setup screen doesn't use the registry yet. The map path is hard-coded in `ui/MultiplayerSetup.gd`
(`MultiplayerTestMap`). To play a new map in multiplayer, change it there for now.

## Test checklist

- [ ] Shows up in the map list with its thumbnail
- [ ] Units path around terrain, and across every part of the map you expect to be walkable
- [ ] The camera can reach every edge, and no further (map size comes from the tile layers)
- [ ] Fog of war covers the whole map, and the minimap matches it
- [ ] Save, load, and Restart all work on it
```

Notes:
- The "Multiplayer maps" section documents a limitation instead of fixing it. That's the right call for a README. Fixing it belongs to the Hide & Seek MVP, which needs a multiplayer map picker anyway.
- Keep both how-tos updated **in the same PR** that changes the thing they describe. A how-to that's quietly wrong is worse than none, especially for agents, which will follow it literally.
