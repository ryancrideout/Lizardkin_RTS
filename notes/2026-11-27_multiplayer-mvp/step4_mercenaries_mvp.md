# Step 4: Expedition Bridge Bounty, the MVP (2026-11-27, renamed 2026-11-29)

**Branch:** `expedition_bridge_mvp` (suggested), from `main` after Step 3 merges.
**Goal:** the itch.io MVP. **Expedition Bridge Bounty**, a Mercenaries-style score attack, in single player and multiplayer. **Expedition Bridge** (the plain base map) gets the same real layout for pure PvP.
**Status:** early outline. You said you'll have much more to say when you get here. This captures what's decided so far, the technical pieces it needs, and the questions to answer first.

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
- `ExpeditionBridge.tscn` is the base scene; `ExpeditionBridgeBounty.tscn` inherits it and adds the neutrals. The spawn director goes on Bounty only, so the base map needs no "neutrals off" flag. (The original idea was a second `MapInfo` sharing one `scene_path`. That doesn't work, because the lobby, save/load and restart all identify a map by its scene path.)
- `NEUTRAL_PLAYER_ID`, empty-slot removal, per-slot camera starts, per-mode match rules with an end reason, the countdown timer, and a minimal end screen.

**Carried over from Step 3:**
- Lay the map out for real: up to 4 starting areas (`StartSlot0`-`StartSlot3`), `max_players = 4`. Do the layout in the base scene so both maps get it.
- The 3-4 player test rows: H2H at 3 and 4, Co-Op at 4, Archon as two pairs.
- Single player on Bounty. `MapSetup.gd` hides `for_multiplayer` maps, so change its filter to "maps that support 1 player" (`min_players <= 1`) and set `min_players = 1` on Bounty (not the base map).

The score/combo system is already the Mercenaries part. Co-Op and Archon share a team score (`GameManager.Teams[team].score_manager`); H2H gives each team its own, which is what "compete for points" needs.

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
- ~~How does a match end?~~ **Decided:** a countdown timer, in every mode (Step 3, 3.5). Still open:
  - How long? Different per mode or player count?
  - Fixed per map (`MapInfo.time_limit_sec`), or a lobby setting?
  - Time extensions for kills or pickups (like Mercenaries' time bonuses)?
  - Sudden death on an H2H tie, or is a draw fine?
- Rank grades (S/A/B) on the end screen? They're already a long-term goal for the campaign.

**Neutrals**
- Which units are neutrals (Deathknights?), how many, how often, where from?
- Do they hunt players, wander, or guard spots? (Ties into the old Hide & Seek ideas: enemy bands, score crystals.)
- Does difficulty scale with player count, or ramp as the timer runs down?

**Reinforcements**
- Trigger: a timer, falling below N units, or something you earn (score/combo)?
- Where do they arrive: your start area, or near your units?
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
