# Step 4: Expedition Bridge Bounty, the MVP (2026-11-27, renamed 2026-11-29)

**Branch:** `expedition_bridge_mvp` (suggested), from `main` after Step 3 merges.
**Goal:** the itch.io MVP. **Expedition Bridge Bounty**, a Mercenaries-style score attack, in single player and multiplayer. **Expedition Bridge** (the plain base map) gets the same real layout for pure PvP.
**Status:** designed. Dev answered the 4.3 questions on 2026-12-18 (4.0). Code notes for every section:
- `step4_code_spawning.md`: spawn locations, the wave list, the director, neutral orders, reinforcements, rescuable units.
- `step4_code_rules.md`: match end, the lobby's PvP and win condition options, solo Bounty, HUD, no saving on Bounty.
- `step4_code_leaderboard.md`: rank grades and the Leaderboard screen.

**Naming (dev, 2026-11-29):** *Expedition Bridge* is the base map: terrain, starting units, base match rules (including the countdown timer). *Expedition Bridge Bounty* inherits it and adds the score-attack layer: neutral spawns, light AI, reinforcements. Anything every map should have goes in the base (`BaseMap`, `MatchController`); anything only the score attack needs goes on Bounty.

---

## 4.0 Decisions, 2026-12-18 (dev)

Where these conflict with anything below, **this section wins**.

**Spawning**
- **Spawn locations are nodes, not rectangles.** Whatever's most practical; StarCraft used rectangles because its triggers asked "is a unit inside this area", and nothing here does. A `SpawnLocation` is a numbered point with a grid, like `StartLocation`.
- **Locations only say where.** Separate triggers decide when they're used and what spawns, so one location serves many purposes. The same points are also the destinations for patrols and attack-moves.
- **Triggers are a hand-tuned list.** Each line: a unit group (e.g. 6 Lizardkin), a time (e.g. 20 s in), a random order from a list (Patrol, Idle, Attack-Move, Seek the player), and a random location from a list (e.g. 2, 4, 5 or 7). This replaces 4.1a's "alive floor" rule.
- **Difficulty:** neutral Deathknights spawn after X kills. Lizardkin spawn on fixed time intervals, more of them toward the end (players will have more units by then).
- **Reinforcements:** a fixed schedule, at a spawn location near each player's start. No cap on player units. **Bounty only**; the base map has none.

**Match**
- **7-minute timer** on every map and mode. No time extensions. Revisit later.
- **Draws are fine** (and very unlikely).
- **Head-to-Head is 1v1 for this release.** 4 players, FFA and 2v2 are the next release.
- **Lobby checkbox "Player vs Player Enabled"** (Head-to-Head on Bounty), checked by default, with a hover tooltip. Checked: players can attack each other and score for those kills. Unchecked: players can't target each other's units and compete on score only.
- **Lobby win condition** (Head-to-Head), set by the host. **Annihilation** (default): last team standing wins, highest score breaks ties. **Score**: highest score wins; the match still ends when a player loses every unit, and that player can still win on score. Co-Op and Archon keep their existing rules. (Assumed: applies to Head-to-Head on both maps. See `step4_code_rules.md` Part 0.)
- **Rank grades on the end screen**, and a **Leaderboard** screen from the main menu showing score and grade.

**Release**
- A web build of single player if it's not far out of the way (useful for the job search). Downloads either way. See 4.5.

---

## 4.1 What's decided so far

| Entry in the map list | Mode | Players | What happens |
|---|---|---|---|
| Expedition Bridge Bounty | Single player | 1 | You have your units. Neutral enemies spawn on the map; kill them for points before the timer runs out. Reinforcements spawn so you don't run out of units. |
| Expedition Bridge Bounty | Co-Op | 2-4 | Same, all players on one team, shared score. |
| Expedition Bridge Bounty | Archon | 2+ | Same, partners share one army. |
| Expedition Bridge Bounty | Head-to-Head | 2 (1v1) | Neutrals still spawn. Players compete for points. PvP and the win condition are lobby options (4.0). |
| **Expedition Bridge** | Head-to-Head only | 2 (1v1) | The base map, **no neutrals**, no reinforcements. Player vs. player only. Win condition is a lobby option. |

Player counts are for this release. Co-Op and Archon are recommended at 2 as well, so the map ships at `max_players = 2`; 4 players come with FFA and 2v2 next release.

**Every match has a countdown timer** (dev, 2026-11-29). It's built in Step 3 (3.5) as base behavior: it pushes players to take risks for points, and it stops a match from stalling forever. Step 4 tunes it (see 4.3).

**Already in place from Step 3:**
- `ExpeditionBridge.tscn` is the base scene; `ExpeditionBridgeBounty.tscn` inherits it (no neutrals in it yet, see 4.1a). The spawn director goes on Bounty only, so the base map needs no "neutrals off" flag. (The original idea was a second `MapInfo` sharing one `scene_path`. That doesn't work, because the lobby, save/load and restart all identify a map by its scene path.)
- Start locations (empty slots spawn nothing, per-slot camera starts), match rules by team count with an end reason, the countdown timer, and a minimal end screen.

**Carried over from Step 3:**
- The neutral units and their checks (4.1a), and a shared `NEUTRAL_PLAYER_ID` constant (planned in Step 3, not added). It must never match a real slot.
- Lay the map out for real, in the base scene so both maps get it. **2 starting areas for this release** (4.0); 4 next release.
- ~~The 3-4 player test rows~~ Next release, with FFA and 2v2.
- Single player on Bounty. `MapSetup.gd` hides `for_multiplayer` maps, so change its filter to "maps that support 1 player" (`min_players <= 1`) and set `min_players = 1` on Bounty (not the base map).

The score/combo system is already the Mercenaries part. Co-Op and Archon share a team score (`GameManager.Teams[team].score_manager`); H2H gives each team its own, which is what "compete for points" needs.

## 4.1a Spawning, neutral AI and match end (design, 2026-12-17)

Where this conflicts with 4.2 or 4.3, this section wins. **4.0 (2026-12-18) wins over this section.** Superseded lines are marked.

### Decided (dev)

- **Neutrals are built here, not in Step 3.** `ExpeditionBridgeBounty.tscn` has no neutral units today.
- **A Bounty match ends when 500 neutrals in total have been slain**, when the timer runs out, or when the players lose every unit.
- **500 is an "SSS rank" number.** You're not supposed to reach it, so the timer is the normal end. The scale should still feel big: groups of around 20 late in the match.
- **Losing every unit is a loss, even with reinforcements on the way, in solo too.** (For Bounty, this replaces the 2026-12-13 "solo is free play" rule. May be revisited.) That's the core risk/reward: splitting your army covers more ground and scores faster, but each part is weaker. Overextend and you die.
- **No lulls.** Neutrals spawn often enough that there's always something to fight. Triggers can be kills, elapsed time, or both. (2026-12-18: done by tuning the wave list, not by an alive floor.)
- **Neutrals vary.** Some hunt the players, some patrol, and so on. Hunters may cheat and know where the player units are.
- **Rescuable units get their own color**, and switch to the player's color when rescued.
- **Two rescuable Lizardkin near each player's start** on Bounty, to teach the idea before anyone meets the rescuable Deathknight.
- **Enemy Deathknights spawn too:** very dangerous, with a huge bounty. Stats may need softening.
- **Randomness is welcome** (spawn spots, rescue spots), so each run feels different. Competitive balance is for much later.
- ~~**Head-to-Head on Bounty: last team standing wins**, whatever the score.~~ Superseded 2026-12-18: the lobby's win condition decides (4.0).
- **Reinforcements don't come from `StartLocation`.** That stays "what you begin with".
- **Co-Op: a wiped-out player comes back with the next reinforcements** if their partner is still alive.
- **Combo timer:** playtest first, and shorten it if a combo is too easy to keep going.
- **Reinforcements shouldn't be "when you're ahead, you win more"**, so not from score or combo.

### The pieces

| Piece | Where | Job |
|---|---|---|
| `SpawnLocation` | Map node, `@tool` like `StartLocation` | ~~A rectangle~~ A numbered point with a grid (2026-12-18). Only says *where*; the waves say who it's for. |
| Spawn function | `BaseMap` | Creates units on every peer with matching names (4.2 item 1). |
| Neutral director | `ExpeditionBridgeBounty.tscn`, host only | What spawns, when, where, and its orders. |
| Reinforcement director | Same scene, host only | Same spawn function, its own schedule. |
| ~~Patrol points~~ | ~~`Marker2D`s on the map~~ | 2026-12-18: the spawn locations double as destinations. |

Patrol points (now spawn locations) are placed by hand. Random points on a map of bridges and water can land somewhere silly, and you want to choose which bridges get guarded. The director picks *which* point at random.

### Neutral orders

Spawn neutrals in small groups. Each group gets one role when it spawns:

| Role | Order | Re-issued? |
|---|---|---|
| Hunter | Attack-move to the nearest player unit | Every ~5 s |
| Patroller | Patrol to a patrol point | No, patrol loops by itself |
| Raider | Attack-move to a random patrol point | When it arrives: a new point, or it becomes a hunter |
| Guard (optional) | Hold at a patrol point | No |

- **Variance:** each role has a weight, and the host rolls for each group. Start with mostly patrollers and raiders, then shift toward hunters as kills go up or time runs down.
- **Hunting "nearest" feeds the risk/reward loop.** A small detachment sent out alone draws the hunters near it.
- **Don't re-order units that are ENGAGING or ATTACKING.** `_execute_command()` clears their target, so they'd drop the fight.
- **Neutrals can't use `CommandIssuer`.** It needs a Player, and `apply_command()` checks `valid_commanders`. The director sends its own `authority, call_local, reliable` RPC that calls `state_machine.process_command()` on each unit. Give each unit a position offset (`Utility.flock_movement()`), as player orders do.
- **The host makes every random choice and sends the result.** If each peer rolls its own, they desync.
- **The friendly wall problem may show up here**, with groups funnelling over narrow bridges. See the watch list in `cleanup_and_extras.md`.

### Keeping the action going

**Superseded 2026-12-18:** spawns are a fixed, hand-tuned schedule (4.0), not a floor. Kept for the reasoning; "don't spawn on top of a player" and "keep spawning until the 500th kill" still apply and are in the director.

~~Use a **floor** as the main rule:~~ when fewer than N neutrals are alive, spawn the next group. It adapts to how fast the players kill, so there can't be a lull. Kills and elapsed time then raise N, change the roles and bring in tougher units.

- **Set a cap too**, so slow players aren't buried and performance stays predictable.
- **Don't spawn on top of a player.** Skip spawn locations with player units within a set distance.
- **Keep spawning until the 500th kill**, not the 500th spawn. Otherwise the match ends with a hunt for the last few stragglers.

### Match end changes

- `MapInfo.neutral_kill_target` (`0` = none), next to `time_limit_sec`. 500 on Bounty.
- New `EndReason.KILL_TARGET_REACHED`. Co-Op, Archon and single player: Victory. Head-to-Head: highest score wins, as at time up.
- **`NEUTRALS_CLEARED` must be off when there's a kill target.** Today it ends a Co-Op or Archon match as soon as no neutrals are left, if there were any at the start.
- Count every neutral death, whoever caused it. Deaths already reach every peer (`set_dying_state`, `unit_died`), so each can show "127 / 500". Only the host's count ends the match.
- Single player is free play today (`_free_play`). Solo Bounty needs these rules turned on.

### Check these numbers first

From the current unit data (Lizardkin: 65 health, 12 damage, one hit per 0.6 s attack; 6 Lizardkin per start; 420 s limit).

**1. 500 kills isn't reachable with equal units, and even a good run needs weaker neutrals.** It needs about 1.2 kills per second for the whole 7 minutes. One Lizardkin takes 6 hits (3.6 s) to kill another, so that's 4 to 5 of them attacking with no pause and no walking. And the neutral hits back just as hard, so an even fight is roughly one for one: 6 Lizardkin don't beat 500.
- **Recommended:** give neutrals their own weaker `UnitData`. At 24 health they die in 2 hits (1.2 s). Lower their damage too. Mix in a few Deathknights as "big" kills.
- Keep 500 as an export. How close a strong run should get to it is a playtest question.

**2. With no lulls, the combo may never break.** A combo lasts 10 s after each kill. One unbroken 500-kill combo pays about 694,000, against 100,000 for 500 Lizardkin at 200 each, so the combo would decide nearly every score.
- **Recommended:** playtest first, then shorten the timer (3-4 s) or flatten the bonuses above ~50. A shorter timer fits the design: keeping the combo alive pushes you to move fast and split up.

### Reinforcements: what game design says

Rewarding score or combo with units is a **positive feedback loop** ("snowballing", or a "slippery slope" when you're on the losing side). Strong players get stronger, weak ones fall behind, and the result is settled long before the end. It's worst in Head-to-Head. The opposite, a **negative feedback loop** (rubber banding), helps whoever is behind. It keeps matches close, but can make playing well feel pointless.

Score itself is a safe reward, because it doesn't make you stronger. So the high score hook already gives players a reason to push.

| Option | Feedback | Verdict |
|---|---|---|
| By score or combo | Positive | Avoid |
| Top up to a minimum army size | Negative | Avoid: it pays you back for wasting units and softens "overextend and you die" |
| **Fixed schedule, same for everyone** | Neutral | **Recommended base** |
| **Rescuable units at guarded spots** | Mild, but you pay with risk | **Good second layer** |

- **Fixed schedule:** e.g. 3 Lizardkin every 60 s, at a spawn location near each player's start, shown on the HUD. Surviving units still add up, so careful play is rewarded without a bonus on top. Add an army cap to limit how far that goes.
- **Rescuable units** (dev, 2026-12-17) are the second layer, next section. Same idea as the time bonuses Resident Evil 4's Mercenaries puts out on the map: the reward is there for anyone, whatever their score, but you have to go and get it.

### Rescuable units (dev idea, 2026-12-17)

As in StarCraft: a Deathknight waits somewhere on the map inside a ring of Lizardkin. Reach it with any unit and it joins you. It replaces the generic "pickup" idea, because the reward is a unit and needs no new art or item system.

**Why it fits:**
- It's the risk/reward loop in one object: split off a squad, or keep farming?
- It gives the Scout a job. It can't attack, but it sees 425 px (Lizardkin: 100) and moves at 160 (Lizardkin: 100). It finds the prisoner, and it can dive in for a hail-mary rescue.
- In Head-to-Head, both players can race for the same one.

**What it needs:**

| Piece | Change |
|---|---|
| `Unit.rescuable` flag | Nobody's enemy while it's on. First line of `is_enemy_of()`: `if rescuable or other.rescuable: return false`. Guards, hunters and player units then all leave it alone. |
| Contact check (host only) | Reuse the unit's own vision scan (every 0.2 s): is a living, owned unit in `units_in_vision_range` within the rescue radius? The closest one wins. |
| `rescue_unit` RPC in `BaseMap` | `authority, call_local, reliable`. Flag off, set `player_id`, call the existing `set_unit_owner()` (owner, color, command rights), set `visible = true`, flash it green. Ignore it if the unit is already rescued or dying. |
| Clicking on it | `CommandIssuer.click_target_type()` treats every ownerless unit as an enemy, so check the flag there. Right-click should be a plain move (walk to it), never an attack, even with attack-move armed. The cursor uses the same function. |
| Match rules | Leave it out of the kill count and `_neutrals_left()`. The director must never give it orders. |
| Look | Pulsing magenta, in the world and on the minimap (see "Color" below). |
| Save/load | Save `rescuable`. `test_unit_fields_are_saved.gd` should go red until you do. |

**Details that decide how it feels:**
- **Rescue radius vs. ring.** Units block each other, so a tight ring is a wall and no Scout gets through. Leave gaps, or make the rescue radius reach the gap. Start with a ring at ~80 px and a radius of ~40 px.
- **Guards: leave them idle, not on Hold.** Held units only hit what's within 20 px, so a Scout would stroll past. Idle ones chase anything they see (100 px). They also don't walk back afterwards, so you can bait them away with one Scout and rescue with another. That's a fun trick, so leave it in at first.
- **A dive is a gamble, not a free win.** A freed Deathknight (425 health, 75 damage) kills a Lizardkin in one hit, but six full-strength guards deal about 120 damage per second, enough to kill it in under 4 s. Weaker neutral stats tip this toward the player. Tune the number of guards.
- **Keep rescuable Deathknights rare.** One or two per match, not counting the starter Lizardkin. A Deathknight is worth far more than 3 scheduled Lizardkin, so too many brings the snowball back.
- **Placement:** by hand at a few spots, with the host picking which ones are used each match, so scouting always matters.
- **Head-to-Head:** a rescued Deathknight is worth 5,000 points to whoever kills it. Good counterplay, but check the number.

**Do it after the main loop works.** It needs the `is_enemy_of()` fix from `step3_playtest_fixes.md`. It also uses the spawn function, so the host can pick spots at random and skip empty player slots.

#### Color

**Bright magenta, pulsing toward white.** Rendered on the real sprites as a still image, next to plain grey (ownerless units), purple, pink, lavender and white: magenta stands out from all of them and from the grass. Purple and pink are the nearest of the 16 player colors. The pulse speed still needs judging in motion.

- **Why pulse as well:** only a small part of each sprite is recolored, and a still color could be read as just another player. No player color moves. It also helps colorblind players. If it's still easy to miss, add a small icon above the unit.
- **It matters most for Deathknights:** grey means "run", magenta means "go get it", on the same silhouette.
- **Don't add it to `PlayerColorRegistry.options`**, or players can pick it in the lobby.
- **The switch on rescue is free.** `set_unit_owner()` already sets the player's material and health bar border. Before the rescue, give the unit the rescuable material and call `health_component.set_border_color()` with magenta.
- **Minimap:** ownerless blips are grey (`Minimap._draw()`), so check `rescuable` first. Fog hides them until seen, as with any neutral.

Make `materials/rescuable.gdshader` and a `ShaderMaterial` (`rescuable.tres`) that uses it. It's the player color shader plus the pulse:

```glsl
shader_type canvas_item;

uniform vec4 base_color : source_color = vec4(1.0, 0.0, 1.0, 1.0);
uniform vec4 shadow_color : source_color = vec4(0.7, 0.0, 0.7, 1.0);
uniform vec4 pulse_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float pulses_per_second = 0.75;

void fragment() {
	// 0 -> 1 -> 0. Never fully white, so it can't be mistaken for the white player.
	float pulse = 0.6 * (0.5 - 0.5 * cos(TIME * TAU * pulses_per_second));
	vec4 current_color = texture(TEXTURE, UV);
	if (current_color == vec4(100.0/255.0, 100.0/255.0, 100.0/255.0, 1.0)) {
		COLOR = mix(base_color, pulse_color, pulse);
	}
	if (current_color == vec4(90.0/255.0, 75.0/255.0, 75.0/255.0, 1.0)) {
		COLOR = mix(shadow_color, pulse_color, pulse);
	}
}
```

#### The two starter Lizardkin

The lesson: you right-click a strange unit, your army walks over, and it joins you. Later, a magenta Deathknight explains itself.

- **Two per filled slot.** An empty slot gets none, the same rule as `StartLocation`. Archon partners share one pair.
- **Where:** about 150-200 px from the start, unguarded, ~24 px apart so one visit frees both. That's inside the Scouts' vision from the first second, but far enough that you have to walk over.
- **On Bounty only**, spawned by the director, not by `StartLocation`.
- **Right-click must not attack.** With the click change above it becomes a move, which rescues them. A green hover cursor hints that they're friendly.
- **Make the moment loud:** color change, green flash, and later a sound.
- **Head-to-Head:** an opponent can steal them. Leave that in.

### Enemy Deathknights

At today's stats (425 health, 75 damage, 1 s attack, 5,000 bounty):
- It kills a full-health Lizardkin (65 health) in **one hit**, about one per second.
- Six Lizardkin around it need about 3.5 s to kill it, so expect to lose around three of them, more if they arrive one by one.
- The bounty equals 25 Lizardkin. High risk, high reward, as intended.

**The first thing to try if it's too harsh: damage below 65**, e.g. 60. A full-health Lizardkin then survives the first hit, so it kills about half as fast. Small changes above 65 do nothing to a full-health Lizardkin. Lower its health only if fights drag.

Give enemy Deathknights their own `UnitData`, like the other neutrals. Then softening the enemy doesn't weaken the one you rescue.

### Randomness

- **Random setup is the good kind.** If the dice roll before you decide (where enemies come from, where the prisoner is), you can scout and adapt. Avoid dice that roll after you decide, like hits that randomly miss.
- **Vary where and what, keep the total steady.** Same number of units per wave, random spots. Scores then stay roughly comparable between runs, which matters for the high score table.
- **Use a shuffled list, not a fresh roll every time.** Put every spawn spot in a list, shuffle it, use it up, then reshuffle. Pure random can pick the same corner four times in a row, which feels broken.
- **One seeded `RandomNumberGenerator` on the host, and log the seed.** A strange run is then much easier to reproduce. It also leaves the door open for a "daily seed" later.

### Build order

1. `SpawnLocation` and the spawn function. One test wave, two instances.
2. Neutral `UnitData` (weaker Lizardkin, enemy Deathknight), hunters, and the alive floor.
3. Kill target, match end and the kill counter.
4. Patrol points, patrollers and raiders, role weights.
5. Reinforcement schedule.
6. Ramp and tuning: floor, cap, roles, combo, 500.
7. Rescuable units: the two starter Lizardkin first (the simplest case), then the guarded Deathknight.
8. A last tuning pass with everything in.

### Still open

- ~~**Save/load in single player**~~ Resolved: no saving on Bounty (`step4_code_rules.md` Part 6). Load rebuilds the map without the director, and saving a score-attack run lets you replay it from the middle.

### Neutral checks (moved from Step 3's 3.7)

- [ ] Bounty, H2H: neutrals are hostile to both corners and don't count toward last team standing.
- [ ] Bounty, H2H, PvP unchecked: neither side's units attack the other's, right-click on an enemy player's unit walks there, neutrals still attack both. Same on both peers.
- [ ] Bounty, H2H, PvP checked: killing the other player's units pays their bounty.
- [ ] H2H, Score win condition: the player who's wiped out but ahead on score gets Victory on both screens.
- [ ] Waves: a `KILLS` wave fires at the right kill on the host, and clients see it.
- [ ] Reinforcements spawn at each filled slot's location, belong to that slot, and none spawn on the base map.
- [ ] Bounty, Co-Op: allied units ignore each other, both players' units attack neutrals, and neutrals attack both.
- [ ] Bounty, Co-Op: losing every unit is Defeat for both, even with reinforcements due.
- [ ] Bounty, Archon: both partners' shared army fights neutrals, same result on both peers.
- [ ] No neutrals alive between groups doesn't end the match.
- [ ] The 500th kill ends the match on both peers, with the right end screen in each mode (use a small target to test).
- [ ] Spawned units have the same names and positions on both peers. Desync monitor quiet after a wave.
- [ ] Neutral kills credit the right team's score.
- [ ] Solo: losing every unit ends the run.
- [ ] Co-Op: a wiped-out player gets the next reinforcements and can command them.
- [ ] Rescue: nobody attacks the prisoner before the rescue. Afterwards it has the same owner and color on both peers, its new owner can command it, and the guards attack it.
- [ ] Starter Lizardkin: two per filled slot, none for empty slots. Right-click and attack-move both rescue them, and neither attacks them.
- [ ] Rescuable units are magenta in the world and on the minimap, then the player's color, on both peers.
- [ ] Rescue, H2H: both players reach it at nearly the same time, and both peers agree on who got it.

## 4.2 Technical pieces this needs

**1. Spawning units mid-match (the big one).** Neutrals and reinforcements are the first units that don't come from the scene file. In multiplayer every peer must create the same unit with the **same node name**, because commands, attack targets and synchronizers all find units by path.

- The host decides what spawns, where, and the name (e.g. `"Spawn_%d" % _next_spawn_id`), then sends one `authority, call_local, reliable` RPC that every peer runs to instantiate it. Same pattern as deaths and bounty.
- Pull `BaseMap`'s per-unit setup (owner, valid commanders, selection, movement group, fog) into one `_register_unit(unit)` so scene units and spawned units go through the same code.
- Godot's `MultiplayerSpawner` is the built-in alternative. It handles naming and replication, but owner/team setup would need a custom spawn function anyway. The RPC approach matches the rest of the codebase. Decide when you start.
- Single player uses the same path (the "host" is just local).
- Expect a few "node not found" lines if the host's synchronizer sends before a client has spawned the unit. Watch whether they stop right after.
- Spawning is base-map code (any map might spawn units later); *deciding* what to spawn is Bounty's (item 2).

**2. A spawn director (host only, Bounty only).** Waves or a trickle, spawn points (`Marker2D`s on the map), difficulty ramping over time or by player count. One node in `ExpeditionBridgeBounty.tscn`, host-only, like `MatchController`. It can read the time left from `MatchController` to ramp up toward the end.

**3. Light AI for neutrals (Bounty only).** What neutrals do between fights: hunt, wander or guard (4.3). Host-decided like everything else; clients just see the resulting commands.

**4. Reinforcements.** Rules to decide (4.3). Technically the same spawn RPC with a player's `player_id`.

**5. Match rules.** Step 3 has per-mode rules plus "time up". Step 4 decides the Bounty versions: probably time up as the normal end, highest score wins (H2H), and a score or rank grade as the result (SP, Co-Op). This is where `MatchController`'s rules probably get split per mode.

**High score screen** (dev, 2026-12-13): arcade-style top-10 tables for Bounty. Plan in `high_scores.md`. Build it once the rules in item 5 settle.

**Save the match timer.** `MatchController.time_left` isn't saved in Step 3. Add it when single player on Bounty is built.

**6. HUD.** Step 3's countdown is already there. Add every team's score in H2H (today the HUD shows your own team only).

**7. Neutral bounty.** Neutrals give score through the existing bounty path. Check that kills credited to a team work when the victim has no owner. In H2H, decide whether killing another player's units gives points too.

## 4.3 Questions to answer before starting

**Answered 2026-12-18.** See 4.0. The list stays for the record, with each answer.

**Match structure**
- ~~How does a match end?~~ **Decided:** a countdown timer, in every mode (Step 3, 3.5). Bounty also ends at 500 neutral kills (4.1a). Still open:
  - How long? **7 minutes, every map and mode.**
  - Fixed per map, or a lobby setting? **Per map (`time_limit_sec = 420`).** Revisit later.
  - Time extensions? **No.**
  - Sudden death on an H2H tie, or is a draw fine? **A draw is fine.**
- Rank grades on the end screen? **Yes, plus a Leaderboard screen** (`step4_code_leaderboard.md`).

**Neutrals**
- Which units are neutrals, how many, how often, where from? **A hand-tuned wave list** (`step4_code_spawning.md` Part 7 has a starting one).
- ~~Do they hunt players, wander, or guard spots?~~ **Decided:** a mix of roles (4.1a). (Ties into the old Hide & Seek ideas: enemy bands, score crystals.)
- Does difficulty scale with player count, or ramp as the timer runs down? **Ramps:** Lizardkin by time (more near the end), Deathknights by kills.

**Reinforcements**
- Trigger: not score or combo (decided). Recommended: a fixed schedule (4.1a).
- Where do they arrive? **A `SpawnLocation` near your start.**
- Is there a cap? **No.**

**Head-to-Head on Bounty**
- Up to 4 players, free-for-all. Teams (2v2) too? **1v1 now; 4-player FFA and 2v2 next release.**
- Points for killing other players' units, or only neutrals? **Lobby checkbox "Player vs Player Enabled"**, on by default.
- Kill credit when two players hit the same neutral: last hit (simplest; it's what the bounty path does now, verify).

**Expedition Bridge (base map, PvP)**
- Win condition? **Lobby option: Annihilation (default) or Score.**
- Reinforcements on or off? **Off.** Bounty only.

**Release**
- Web build (SP only) in the MVP or not? **If it's cheap. Recommended yes; see 4.5.**
- The itch.io "Playing online" section from `multiplayer_sync.md` 3.2.

## 4.4 Done when

- [ ] Solo Bounty is in the single player map list and plays a full 7 minutes: waves arrive on schedule, neutrals Idle/Patrol/Attack-Move/Seek, Deathknights after kills, reinforcements every minute.
- [ ] Losing every unit ends a solo run. The 500th kill ends it with Victory (test with a small target).
- [ ] The end screen shows the grade, and a top-10 score asks for initials and lands on the Leaderboard.
- [ ] The Leaderboard opens from the title screen and survives a restart of the game.
- [ ] Co-Op and Archon on Bounty, 2 players: shared score, same waves on both peers, the desync monitor quiet.
- [ ] Head-to-Head on both maps: both win conditions work; on Bounty the PvP checkbox works and shows its tooltip.
- [ ] Rescuable units: starter Lizardkin and one guarded Deathknight, magenta, rescued on both peers alike.
- [ ] The base map has no neutrals and no reinforcements.
- [ ] No Save button on Bounty.
- [ ] All GUT tests pass, including the new ones in the three code-note files.
- [ ] Release builds: Windows, macOS, Linux downloads; web build of single player if 4.5 goes smoothly. Test maps hidden (`cleanup_and_extras.md`, "Before release").

## 4.5 Release: downloads and a web build

**Recommendation: do the web build.** For a job search, a "play in browser" link is the version people actually try: a recruiter or hiring manager will click Play, but few will download, unzip and get past an unsigned-app warning. Keep the downloads too: they're the only way to play multiplayer, and the web build can't do multiplayer at all.

**How far out of the way it is:** probably an evening if nothing surprises you. The risks are the renderer and the color shader (below), and you'll know within the first test export.

### The plan

**Dev decided (2026-12-18): do it.** The full plan, with code, is in `release_web_build.md`: a one-hour test export first as the decision point, then the fixes (keeping ENet/UPnP out of `NetworkManager` if the web templates lack them, display settings, hidden menu items, edge scrolling, saving options), then the itch.io page.

### Desktop downloads

- **Windows / Linux:** export and zip. No extra steps.
- **macOS:** an unsigned app gets a Gatekeeper warning. Say on the itch.io page: "right-click the app, choose Open, then Open". Signing and notarizing needs a paid Apple developer account; not worth it for the MVP.
- The itch.io "Playing online" section from `multiplayer_sync.md` 3.2 (port forwarding, Tailscale) goes on the same page.
