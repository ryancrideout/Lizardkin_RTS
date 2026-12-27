# Step 4: Spawn locations and waves on Expedition Bridge Bounty (2026-12-19)

**What this is:** how to put spawning onto the real map. Where the nodes go, what each field does, and where you "direct the flow" of a match.
**Do first:** `step4_unit_spawner_refactor.md` and `step4_dry_run_review.md` Part 3 (weighted orders). This guide assumes both are in: `MapSpawner` exists, and waves have `order_weights` instead of `orders`.
**Replaces:** `step4_code_spawning.md` Part 6f and Part 7. Same plan, but updated for weights, normal-stat units and the refactor.

---

## Part 0: The mental model: three pieces, one place to direct

If you've used StarCraft's map editor, this maps almost one-to-one:

| Here | StarCraft editor | What it is | Where it lives |
|---|---|---|---|
| `SpawnLocation` | Location | **Where.** A numbered point on the map. Nothing else. | Nodes in `ExpeditionBridgeBounty.tscn`, placed in the 2D view |
| `SpawnWave` | One trigger | **What, when, from where, doing what.** "At 3:00, every 15 s, spawn 6 Lizardkin at one of locations 1-8, and send them to one of locations 1-8." | Resources in the director's `Waves` list (inspector) |
| `BountyDirector` | The trigger list | **Runs the waves.** Host only. Keeps the clock, picks locations and orders, frees prisoners. | One node in `ExpeditionBridgeBounty.tscn` |

**Where you direct the flow: the `BountyDirector` node's `Waves` list in the inspector.** That's the whole "script" of a Bounty match. Every wave says:

- **when** it fires (`trigger`, `first`, `every`, `last`)
- **what** comes out (`units`)
- **where it comes from** (`locations`)
- **what it does** (`order_weights`)
- **where it goes** (`order_targets`)

Nothing about the flow is in code, and nothing is on the location nodes. A location is just a numbered pin. All the flow lives in the waves, which refer to locations by number.

So the flow of a match is drawn by which location ids you put in `locations` (sources) and which you put in `order_targets` (destinations). For example, spawn on the north side and target the south side, and groups cross the bridge. Put both lists on the same side, and that side gets busy while the bridge stays quiet.

---

## Part 1: Add the director to the Bounty map

1. Open `maps/ExpeditionBridge/ExpeditionBridgeBounty.tscn`. **Not** `ExpeditionBridge.tscn`: that's the Head-to-Head base map, and anything added there shows up in both. Bounty inherits the base, so its root `Game` already has the tilemap and the two `StartLocation`s (greyed out as inherited).
2. Drag `src/bounty/BountyDirector.tscn` from the FileSystem dock onto the root `Game` node. It must be a **direct child** of `Game`: it uses `get_parent()` as the map.
3. Save. Nothing spawns yet, because `Waves` is empty. If you run single player on Bounty now, the Output shows `BountyDirector seed: <number>`, which confirms it's alive.

Director settings (select the node, inspector):

| Field | Default | What it does |
|---|---|---|
| `Waves` | empty | The trigger list. Part 3. |
| `Fixed Seed` | 0 | 0 = a different run every match. To replay a run exactly in single player, copy the seed from the Output's `BountyDirector seed: N` line into here. Set it back to 0 when you're done. |
| `Keep Clear Radius` | 200 | A NEUTRAL wave skips any location with one of your units within this many pixels, so nothing pops into existence on top of you. If every location is blocked, it spawns anyway rather than drop the wave. 0 = never skip. |
| `Seek Interval` | 5 | How often (seconds) Seek groups re-aim at your nearest unit. Lower = more relentless. |
| `Rescue Radius` | 40 | How close one of your units must get to free a rescuable unit. |

---

## Part 2: Place the spawn locations

### 2a. Placing one

1. In `ExpeditionBridgeBounty.tscn`, drag `tools/SpawnLocation.tscn` onto the root `Game`. Like the director, it must be a direct child, so the map finds it.
2. Move it in the 2D view. It draws as a **cyan square labelled `S<id>`** (StartLocations are circles, so you can tell them apart), with dots previewing where units will stand.
3. Set its fields in the inspector:

| Field | What it does |
|---|---|
| `Id` | **The only thing waves care about.** Waves say "location 3", not a node name. It must be unique on the map. A duplicate prints `Two spawn locations use id ...` in the Output when the match starts. Gaps are fine (1-8, then 20). |
| `Columns` | Width of the spawn grid. 6 units with `columns = 3` gives 2 rows of 3. |
| `Spacing` | Pixels between grid spots. The default (24, 24) matches start locations. |
| `Preview Count` | **Editor only.** How many dots to draw. Set it to the biggest wave you'll spawn here to see if the group fits on open ground. It doesn't limit anything in the game. |

4. Rename the node so the scene tree is readable, e.g. `S1_NorthBridgeEnd`, `S11_Starter_P1`. The name doesn't matter to the game, only the `Id` does.

The grid is **centered** on the point. A ring (`ring_radius` on the wave, used for guards around a prisoner) is a circle around the point. That's set on the wave, not the location, because the same location could be used for a grid one time and a ring another.

### 2b. Rules for where they go

- **On walkable ground, the whole preview grid included.** A unit spawned on a wall or in water gets stuck. Check with `Preview Count` set to the wave size.
- **Destinations need to be walkable too.** Patrol and attack-move targets are also locations, and units pathfind to them. A target in a dead-end pocket makes a group that never arrives anywhere interesting.
- **Neutral spawns away from the starts.** The starts are at roughly `(420, 319)` (slot 1, top-left) and `(3551, 3744)` (slot 2, bottom-right), on a map about 4000 px square. `Keep Clear Radius` only helps at the moment of spawning. A location 300 px from a start means that player gets swarmed in the first second.
- **Fair for two players.** Head-to-Head and Co-Op both start players in opposite corners. Mirror your neutral locations, roughly, so neither start is closer to the action. A quick check: for each neutral location, note how far it is from each start, and the totals should come out about even.
- **Spread them out.** The director takes locations from a **shuffled bag**: each location gets used once before any repeats. With 8 locations spread around the map, waves come from all over. With 8 clustered in one area, they all come from there.

### 2c. Suggested ids and spots

Same numbering as before:

| Ids | Purpose | Where | Notes |
|---|---|---|---|
| **1-8** | Neutral spawns, also the patrol and attack-move targets | Around the map edges, both ends of each bridge, the middle | Two per quadrant is a good start. Put at least two at bridge ends, so patrols cross bridges. |
| **9, 10** | Reinforcements for slot 1 and slot 2 | Near each start, about 250 px out, toward the middle | Your units appear here. `columns = 3`. |
| **11, 12** | Starter rescues for slot 1 and slot 2 | 150-200 px from each start, on open ground | `columns = 2`. Add 13, 14 later for 4 players. |
| **20-22** | Prisoner spots (the Deathknight) | Somewhere worth a detour: an island, a far corner | **Leave 80 px of open ground all round** for the guard ring. |

You can place them all in one sitting. Placing a location doesn't make anything happen until a wave refers to its id, so add a few, write a wave, test, and add more.

---

## Part 3: Write the waves (directing the flow)

### 3a. Adding a wave in the inspector

1. Select `BountyDirector`. In the inspector, expand `Waves` and click **Add Element**.
2. On the new `<empty>` slot, open the dropdown, choose **New SpawnWave**, then click the resource to expand it.
3. Fill it in (fields below). The waves are saved inside `ExpeditionBridgeBounty.tscn`. You don't need separate `.tres` files, though you can right-click a wave and **Save As** if you ever want to reuse one on another map.
4. To reorder waves, drag them in the list. **Order matters in one case** (prisoner and guards, 3e).

**Filling in `units`** (a `Dictionary[PackedScene, int]`): click **Add Key/Value Pair**. Drag `src/units/lizardkin/Lizardkin.tscn` from the FileSystem into the key, and type the count as the value. More than one unit type per wave is fine, e.g. 4 Lizardkin + 1 Deathknight. Use the normal unit scenes: there are no neutral versions (`step4_dry_run_review.md` Part 6). A unit is neutral because the wave is NEUTRAL, not because of its scene.

### 3b. Every field

**Top:**

| Field | What it does |
|---|---|
| `Label` | A name for the Output log: `[180s] wave 'Middle'`. Name every wave, because that log line is how you'll see the flow when testing. |
| `Units` | What spawns (3a). |
| `Side` | **NEUTRAL:** one group, at one location picked from `locations`. Enemies of every player. **EACH_PLAYER:** one group per filled slot, at that slot's entry in `slot_locations`, owned by that player. Used for reinforcements and starter rescues. |
| `Rescuable` | The units are nobody's enemy and stand still until a player unit comes within `Rescue Radius`, then they join that player. They show the magenta "rescuable" look. On an EACH_PLAYER wave they still start neutral, and whoever reaches them first gets them, so the opponent can steal your starters. |

**When:**

| Field | What it does |
|---|---|
| `Trigger` | **TIME:** counts seconds since the match started (when the timer starts). **KILLS:** counts neutral kills by all players. |
| `First` | When it first fires: seconds, or kill count. `0` = the very first frame of the match. |
| `Every` | `0` = fire once. Otherwise fire again every this many seconds (or kills). |
| `Last` | `0` = keep going until the match ends. Otherwise no spawns after this time (or kill count). |

Examples:

- `TIME, first 10, every 20, last 170` fires at 10, 30, 50 … 170 s (9 groups).
- `KILLS, first 40, every 60, last 0` fires at 40, 100, 160, 220 … kills.
- `TIME, first 360, every 0` fires once, at 6:00.

**Where:**

| Field | What it does |
|---|---|
| `Locations` | NEUTRAL: the location ids **this wave** may spawn at. Any subset of the map's locations (3c). One is taken from this wave's own shuffled bag each time. |
| `Slot Locations` | EACH_PLAYER: one location id per slot, **index 0 = lobby slot 1**. `[9, 10]` = slot 1 at location 9, slot 2 at location 10. If a filled slot has no entry, the Output warns `no slot_locations entry for slot N` and that player gets nothing. |
| `Same Place As Previous` | Spawn exactly where the previous wave that fired just spawned. Used only for guards around a prisoner (3e). |
| `Ring Radius` | `0` = a grid. Otherwise the units stand on a circle this many pixels out (guards). |

**Orders** (NEUTRAL waves only. EACH_PLAYER waves ignore these):

| Field | What it does |
|---|---|
| `Order Weights` | One order is picked **for the whole group**, by weight. The default is Seek 40 / Patrol 40 / Attack-Move 15 / Idle 5. Weights don't need to add up to 100. 0 = never. Empty = Idle. |
| `Order Targets` | Where PATROL and ATTACK_MOVE go: one id picked at random, **never the one the group spawned at**. |

What each order looks like in play:

| Order | Behavior | Feels like |
|---|---|---|
| **Seek** | Attack-move toward **your nearest unit**, re-aimed every `Seek Interval`. It cheats: it always knows where you are, fog or not. Units already fighting are left alone. | Pressure. Keeps you moving. |
| **Patrol** | Walks from its spawn point to the target and back, forever, fighting anything it meets (the same as a player's patrol order). | Traffic. Makes routes dangerous. |
| **Attack-Move** | Walks to the target, fighting on the way, then stands there. | A group that relocates. Fills up areas over time. |
| **Idle** | Stands where it spawned, and fights only what comes close. | Loot sitting there. Easy points if you find it. |

**Directing the flow, in practice:**

- **Sources and sinks.** `Locations` are where groups appear, and `Order Targets` are where Patrol and Attack-Move groups go. With `locations = [1, 2, 3, 4]` (north) and `order_targets = [5, 6, 7, 8]` (south), every Patrol and Attack-Move group crosses the map. Using the same list for both (`1-8` / `1-8`) spreads traffic everywhere.
- **The mix sets the tempo.** Early waves heavy on Idle and Patrol give you time to find and farm. Late waves heavy on Seek come to you. Weights are per wave, so the tempo can change over the 7 minutes without touching any code.
- **Density is `units` × how often.** A gap in the action means shortening that wave's `every`. If you're buried, lengthen it.

### 3c. Each wave uses its own subset of locations

**There's no map-wide pool.** Placing a `SpawnLocation` makes it *available*, not *used*. A wave only ever spawns at the ids in its own `locations` list, and only sends groups to the ids in its own `order_targets` list. So with 12 locations on the map, wave 4 can use just 6 of them:

```
Map has:        S1 S2 S3 S4 S5 S6 S7 S8 S9 S10 S11 S12
Wave 2 (Early)  locations     = [1, 2, 3, 4]          (spawns only up north)
                order_targets = [1, 2, 3, 4]          (and stays up north)
Wave 4 (Late)   locations     = [1, 3, 5, 6, 7, 8]    (6 of the 12)
                order_targets = [5, 6]                (everything converges on the bridge)
```

How the picking works, per wave:

- **Each wave has its own shuffled bag**, filled from *that wave's* `locations` only. Wave 4 cycles through its 6 ids, using each once before any repeats, and never touches S2, S4 or the others. Two waves that share an id don't interfere with each other's bags.
- **`Keep Clear Radius` skips within the wave's list only.** If 5 of wave 4's 6 locations have a player unit nearby, it uses the 6th. If all 6 do, it spawns at one of them anyway. It never borrows an id from outside the list.
- **`order_targets` is separate from `locations`.** It can overlap, match, or have nothing in common. The one automatic rule: a group is never sent to the id it spawned at. If that leaves nothing (e.g. `order_targets = [5]` and the group spawned at 5), the group goes Idle.
- **A location can belong to any number of waves**, as a spawn point for some and a destination for others. A location in no wave's lists does nothing. That's harmless, so you can place spares in advance.
- **Lists can be any size.** One id means "always here". Repeating an id (`[1, 1, 2]`) puts it in the bag twice, so 1 comes up twice as often as 2. This is the same idea as the order weights, if you ever want it.

This is the main lever for shaping a match over time. Early waves can spawn on the outskirts with targets nearby, so the map fills gradually. Later waves can spawn close to the middle with targets at the bridges or near the starts, so the action closes in.

### 3d. Waves that fire on the same tick

Every frame, the director goes down the list top to bottom and fires whatever is due. So two waves due at the same moment fire in list order. That matters for exactly one thing: `Same Place As Previous`.

### 3e. Prisoner and guards

1. **Prisoner wave:** `units = {Deathknight: 1}`, NEUTRAL, **Rescuable on**, `locations = [20, 21, 22]`, **`order_weights` emptied** (the new default would make it walk off).
2. **Guards wave, directly below it in the list:** `units = {Lizardkin: 6}`, NEUTRAL, rescuable off, **`same_place_as_previous` on**, `ring_radius = 80`, **`order_weights = {IDLE: 1}`** (guards that patrol away aren't guards). Use the **same `trigger`, `first` and `every` as the prisoner**, so the two always fire on the same tick.

If anything fires between them, for example a third wave due at the same moment and placed between them in the list, the guards go wherever *that* wave spawned.

---

## Part 4: A starting wave list

These are first guesses, so there's something to play. Changes from `step4_code_spawning.md` Part 7:

- normal unit scenes
- weights instead of order lists
- explicit Idle for the rescue and guard waves

| # | Label | Units | Side | Rescuable | Trigger | First | Every | Last | Where | Order weights | Order targets |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 | Starter rescues | 2 Lizardkin | EACH_PLAYER | on | TIME | 0 | 0 | 0 | slot_locations [11, 12] | (ignored) | |
| 2 | Early | 4 Lizardkin | NEUTRAL | | TIME | 10 | 20 | 170 | locations 1-8 | default (40/40/15/5) | 1-8 |
| 3 | Middle | 6 Lizardkin | NEUTRAL | | TIME | 180 | 15 | 290 | locations 1-8 | default | 1-8 |
| 4 | Late | 8 Lizardkin | NEUTRAL | | TIME | 300 | 10 | 0 | locations 1-8 | default | 1-8 |
| 5 | Last minute | 20 Lizardkin | NEUTRAL | | TIME | 360 | 0 | 0 | locations 1-8 | default | 1-8 |
| 6 | Deathknight | 1 Deathknight | NEUTRAL | | KILLS | 40 | 60 | 0 | locations 1-8 | default | 1-8 |
| 7 | Prisoner | 1 Deathknight | NEUTRAL | on | TIME | 0 | 0 | 0 | locations [20, 21, 22] | **empty** | |
| 8 | Guards | 6 Lizardkin | NEUTRAL | | TIME | 0 | 0 | 0 | same_place_as_previous, ring_radius 80 | **{IDLE: 1}** | |
| 9 | Reinforcements | 3 Lizardkin | EACH_PLAYER | | TIME | 60 | 60 | 0 | slot_locations [9, 10] | (ignored) | |

Rows 7 and 8 must stay next to each other, in that order (3e).

**Ideas once the defaults are playing:**

- Shift the tempo across the match:
  - Early: `{PATROL: 50, IDLE: 35, ATTACK_MOVE: 15}`, so there's time to find your feet.
  - Middle: the default.
  - Late: `{SEEK: 60, ATTACK_MOVE: 30, PATROL: 10}`.
  - Last minute: `{SEEK: 1}`.
- The Deathknight could be `{PATROL: 50, SEEK: 50}`, so you sometimes see it coming and sometimes it comes for you.

**Roughly what this adds up to:** about 36 neutrals by 3:00, 84 by 5:00, and around 160 by the end, plus a Deathknight every 60 kills. That's well short of 500. With normal stats, a playtest will tell you whether 500 is reachable at all. If it isn't, either raise the density (sizes or `every`) or lower `neutral_kill_target` in `ExpeditionBridgeBounty.tres`.

---

## Part 5: Testing the flow

### Build it up in small steps

1. **One location, one wave.** Location 1 placed and wave 2 ("Early") with `locations = [1]` and `order_weights = {IDLE: 1}`. Run single player on Bounty: a group of 4 appears at 0:10, 0:30, and so on, standing still.
2. **Add movement.** Place location 2 and set wave 2's `order_targets = [1, 2]` and `order_weights = {PATROL: 1}`. Groups walk between 1 and 2.
3. **Add Seek.** Set `{SEEK: 1}`. Groups come straight at you.
4. **Fill in the rest:** locations 1-8, the default weights, then rows 3-6.
5. **Starter rescues (row 1),** then **reinforcements (row 9),** then **prisoner and guards (rows 7-8).**
6. **Two instances, Co-Op,** for the multiplayer check (refactor notes, "By hand").

### What the Output tells you

| Line | Meaning |
|---|---|
| `BountyDirector seed: 123456` | The director is running on this peer (the host). Copy the number into `Fixed Seed` to replay this exact run. |
| `[30s] wave 'Early'` | A wave fired. This log is your timeline. Compare it against what you expected. |
| `Wave 'X': no spawn location to use` | Its `locations` list is empty, or none of the ids exist. |
| `Wave 'X': no SpawnLocation 11` | An EACH_PLAYER wave names an id that isn't on the map. |
| `Wave 'X': no slot_locations entry for slot 1` | `slot_locations` is too short for the number of players. |
| `Two spawn locations use id 3: ...` | A duplicate id. One of them is ignored. |

### Things that look like bugs but aren't

- **Spawned units are invisible.** Fog. Neutrals only show once your units can see them, like any enemy.
- **A Patrol or Attack-Move group just stands there.** Its `order_targets` is empty, or holds only the id it spawned at, so it falls back to Idle.
- **A Seek group spawns standing still.** None of your units were alive at that moment. It gets aimed on the next seek pass.
- **Waves keep coming after the end screen.** They shouldn't: the director stops on `match_ended`. If they do, that's a real bug.
- **Nothing spawns on a client in multiplayer, but it does on the host.** Check that the client is on the same build. Spawns reach clients through the `MapSpawner` RPCs, so a client missing `Game/MapSpawner` (an old build) gets nothing.
