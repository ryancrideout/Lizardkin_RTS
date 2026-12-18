# Step 4: Expedition Bridge Bounty, the MVP (2026-11-27, renamed 2026-11-29)

**Branch:** `expedition_bridge_mvp` (suggested), from `main` after Step 3 merges.
**Goal:** the itch.io MVP. **Expedition Bridge Bounty**, a Mercenaries-style score attack, in single player and multiplayer. **Expedition Bridge** (the plain base map) gets the same real layout for pure PvP.
**Status:** outline, with the spawning, neutral AI and match end design added 2026-12-17 (4.1a). Remaining questions in 4.1a "Still open" and 4.3.

**Naming (dev, 2026-11-29):** *Expedition Bridge* is the base map: terrain, starting units, base match rules (including the countdown timer). *Expedition Bridge Bounty* inherits it and adds the score-attack layer: neutral spawns, light AI, reinforcements. Anything every map should have goes in the base (`BaseMap`, `MatchController`); anything only the score attack needs goes on Bounty.

---

## 4.1 What's decided so far

| Entry in the map list | Mode | Players | What happens |
|---|---|---|---|
| Expedition Bridge Bounty | Single player | 1 | You have your units. Neutral enemies spawn on the map; kill them for points before the timer runs out. Reinforcements spawn so you don't run out of units. |
| Expedition Bridge Bounty | Co-Op | 2-4 | Same, all players on one team, shared score. |
| Expedition Bridge Bounty | Archon | 2+ | Same, partners share one army. |
| Expedition Bridge Bounty | Head-to-Head | 2-4 | Neutrals still spawn. Players compete for points (and can fight each other). Highest score at time up wins. |
| **Expedition Bridge** | Head-to-Head only | 2-4 | The base map, **no neutrals**. Player vs. player only. |

**Every match has a countdown timer** (dev, 2026-11-29). It's built in Step 3 (3.5) as base behavior: it pushes players to take risks for points, and it stops a match from stalling forever. Step 4 tunes it (see 4.3).

**Already in place from Step 3:**
- `ExpeditionBridge.tscn` is the base scene; `ExpeditionBridgeBounty.tscn` inherits it (no neutrals in it yet, see 4.1a). The spawn director goes on Bounty only, so the base map needs no "neutrals off" flag. (The original idea was a second `MapInfo` sharing one `scene_path`. That doesn't work, because the lobby, save/load and restart all identify a map by its scene path.)
- Start locations (empty slots spawn nothing, per-slot camera starts), match rules by team count with an end reason, the countdown timer, and a minimal end screen.

**Carried over from Step 3:**
- The neutral units and their checks (4.1a), and a shared `NEUTRAL_PLAYER_ID` constant (planned in Step 3, not added). It must never match a real slot.
- Lay the map out for real: up to 4 starting areas (`StartSlot0`-`StartSlot3`), `max_players = 4`. Do the layout in the base scene so both maps get it.
- The 3-4 player test rows: H2H at 3 and 4, Co-Op at 4, Archon as two pairs.
- Single player on Bounty. `MapSetup.gd` hides `for_multiplayer` maps, so change its filter to "maps that support 1 player" (`min_players <= 1`) and set `min_players = 1` on Bounty (not the base map).

The score/combo system is already the Mercenaries part. Co-Op and Archon share a team score (`GameManager.Teams[team].score_manager`); H2H gives each team its own, which is what "compete for points" needs.

## 4.1a Spawning, neutral AI and match end (design, 2026-12-17)

Where this conflicts with 4.2 or 4.3, this section wins.

### Decided (dev)

- **Neutrals are built here, not in Step 3.** `ExpeditionBridgeBounty.tscn` has no neutral units today.
- **A Bounty match ends when 500 neutrals in total have been slain**, when the timer runs out, or when the players lose every unit.
- **500 is an "SSS rank" number.** You're not supposed to reach it, so the timer is the normal end. The scale should still feel big: groups of around 20 late in the match.
- **Losing every unit is a loss, even with reinforcements on the way, in solo too.** (For Bounty, this replaces the 2026-12-13 "solo is free play" rule. May be revisited.) That's the core risk/reward: splitting your army covers more ground and scores faster, but each part is weaker. Overextend and you die.
- **No lulls.** Neutrals spawn often enough that there's always something to fight. Triggers can be kills, elapsed time, or both.
- **Neutrals vary.** Some hunt the players, some patrol, and so on. Hunters may cheat and know where the player units are.
- **Rescuable units get their own color**, and switch to the player's color when rescued.
- **Two rescuable Lizardkin near each player's start** on Bounty, to teach the idea before anyone meets the rescuable Deathknight.
- **Enemy Deathknights spawn too:** very dangerous, with a huge bounty. Stats may need softening.
- **Randomness is welcome** (spawn spots, rescue spots), so each run feels different. Competitive balance is for much later.
- **Head-to-Head on Bounty: last team standing wins**, whatever the score. Fine for now; revisit after playtesting.
- **Reinforcements don't come from `StartLocation`.** That stays "what you begin with".
- **Co-Op: a wiped-out player comes back with the next reinforcements** if their partner is still alive.
- **Combo timer:** playtest first, and shorten it if a combo is too easy to keep going.
- **Reinforcements shouldn't be "when you're ahead, you win more"**, so not from score or combo.

### The pieces

| Piece | Where | Job |
|---|---|---|
| `SpawnLocation` | Map node, `@tool` like `StartLocation` | A rectangle drawn in the editor, like StarCraft's locations. Only says *where*: size, and who it's for (neutrals or a player slot). |
| Spawn function | `BaseMap` | Creates units on every peer with matching names (4.2 item 1). |
| Neutral director | `ExpeditionBridgeBounty.tscn`, host only | What spawns, when, where, and its orders. |
| Reinforcement director | Same scene, host only | Same spawn function, its own schedule. |
| Patrol points | `Marker2D`s on the map | Destinations for patrols and raids. |

Patrol points are placed by hand. Random points on a map of bridges and water can land somewhere silly, and you want to choose which bridges get guarded. The director picks *which* point at random.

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

Use a **floor** as the main rule: when fewer than N neutrals are alive, spawn the next group. It adapts to how fast the players kill, so there can't be a lull. Kills and elapsed time then raise N, change the roles and bring in tougher units.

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

- **Save/load in single player:** kill count, spawn name counter, director timers and each group's role all need saving.

### Neutral checks (moved from Step 3's 3.7)

- [ ] Bounty, H2H: neutrals are hostile to both corners and don't count toward last team standing.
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

**Match structure**
- ~~How does a match end?~~ **Decided:** a countdown timer, in every mode (Step 3, 3.5). Bounty also ends at 500 neutral kills (4.1a). Still open:
  - How long? Different per mode or player count?
  - Fixed per map (`MapInfo.time_limit_sec`), or a lobby setting?
  - Time extensions for kills or pickups (like Mercenaries' time bonuses)?
  - Sudden death on an H2H tie, or is a draw fine?
- Rank grades (S/A/B) on the end screen? They're already a long-term goal for the campaign.

**Neutrals**
- Which units are neutrals (Deathknights?), how many, how often, where from?
- ~~Do they hunt players, wander, or guard spots?~~ **Decided:** a mix of roles (4.1a). (Ties into the old Hide & Seek ideas: enemy bands, score crystals.)
- Does difficulty scale with player count, or ramp as the timer runs down?

**Reinforcements**
- Trigger: not score or combo (decided). Recommended: a fixed schedule (4.1a).
- Where do they arrive? Recommended: a `SpawnLocation` near your start.
- Is there a cap?

**Head-to-Head on Bounty**
- Up to 4 players, free-for-all. Teams (2v2) too?
- Points for killing other players' units, or only neutrals?
- Kill credit when two players hit the same neutral: last hit (simplest; it's what the bounty path does now, verify).

**Expedition Bridge (base map, PvP)**
- Win condition: last team standing, with the timer's highest score as the tiebreak (what Step 3 does), or something else?
- Reinforcements on or off? If on, they'd be base behavior, not Bounty's.

**Release**
- Web build (SP only) in the MVP or not? (`multiplayer_sync.md` 3.3, and the leftover Step 2.6 item)
- The itch.io "Playing online" section from `multiplayer_sync.md` 3.2.

## 4.4 Done when

To be filled in once the questions above are answered.
