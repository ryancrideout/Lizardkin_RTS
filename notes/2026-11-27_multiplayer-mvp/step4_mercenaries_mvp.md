# Step 4: The Expedition Bridge MVP (2026-11-27)

**Branch:** `expedition_bridge_mvp`, from `main` after Step 3 merges.
**Goal:** the itch.io MVP. Expedition Bridge as a Mercenaries-style score attack in single player and multiplayer, plus a pure PvP variant.
**Status:** early outline. You said you'll have much more to say when you get here. This captures what's decided so far, the technical pieces it needs, and the questions to answer first.

---

## 4.1 What's decided so far

| Entry in the map list | Mode | Players | What happens |
|---|---|---|---|
| Expedition Bridge | Single player | 1 | You have your units. Neutral enemies spawn on the map; kill them for points. Reinforcements spawn so you don't run out of units. |
| Expedition Bridge | Co-Op | 2-4 | Same, all players on one team, shared score. |
| Expedition Bridge | Archon | 2+ | Same, partners share one army. |
| Expedition Bridge | Head-to-Head | 2-4 | Neutrals still spawn. Players compete for points (and can fight each other). |
| **Expedition Bridge Deathmatch** | Head-to-Head only | 2-4 | Same map, **no neutrals**. Player vs. player only. |

**Deathmatch already exists by now (Step 3, 3.2).** `ExpeditionBridgeDeathmatch.tscn` is the base scene and `ExpeditionBridge.tscn` inherits from it and adds the neutrals. The spawn director goes on `ExpeditionBridge.tscn` only, so Deathmatch needs no "neutrals off" flag. (The original idea was a second `MapInfo` sharing one `scene_path`. That doesn't work, because the lobby, save/load and restart all identify a map by its scene path.)

**Also carried over from Step 3:**
- Lay the map out for real: up to 4 starting areas (`StartSlot0`-`StartSlot3`), `max_players = 4`. Do the layout in the base (Deathmatch) scene so both maps get it.
- The 3-4 player test rows: H2H at 3 and 4, Co-Op at 4, Archon as two pairs.
- Single player on Expedition Bridge. `MapSetup.gd` hides `for_multiplayer` maps, so change its filter to "maps that support 1 player" (`min_players <= 1`) and set `min_players = 1` on Expedition Bridge (not Deathmatch).

The score/combo system is already the Mercenaries part. Co-Op and Archon share a team score (`GameManager.Teams[team].score_manager`); H2H gives each team its own, which is what "compete for points" needs.

## 4.2 Technical pieces this needs

**1. Spawning units mid-match (the big one).** Neutrals and reinforcements are the first units that don't come from the scene file. In multiplayer every peer must create the same unit with the **same node name**, because commands, attack targets and synchronizers all find units by path.

- The host decides what spawns, where, and the name (e.g. `"Spawn_%d" % _next_spawn_id`), then sends one `authority, call_local, reliable` RPC that every peer runs to instantiate it. Same pattern as deaths and bounty.
- Pull `BaseMap`'s per-unit setup (owner, valid commanders, selection, movement group, fog) into one `_register_unit(unit)` so scene units and spawned units go through the same code.
- Godot's `MultiplayerSpawner` is the built-in alternative. It handles naming and replication, but owner/team setup would need a custom spawn function anyway. The RPC approach matches the rest of the codebase. Decide when you start.
- Single player uses the same path (the "host" is just local).
- Expect a few "node not found" lines if the host's synchronizer sends before a client has spawned the unit. Watch whether they stop right after.

**2. A spawn director (host only).** Waves or a trickle, spawn points (`Marker2D`s on the map), difficulty ramping over time or by player count. One node, host-only, like `MatchController`. Turned off when `neutral_spawns` is false.

**3. Reinforcements.** Rules to decide (4.3). Technically the same spawn RPC with a player's `player_id`.

**4. Match rules.** Most likely a time limit, highest score wins (H2H) or a score to beat / rank grade (SP, Co-Op). Deathmatch keeps "last team standing", maybe with a time limit tiebreak. This is where `MatchController`'s rules (Step 3.3) probably get split per mode.

**5. HUD.** Match timer, and in H2H every team's score (today the HUD shows your own team only).

**6. Neutral bounty.** Neutrals give score through the existing bounty path. Check that kills credited to a team work when the victim has no owner. In H2H, decide whether killing another player's units gives points too.

## 4.3 Questions to answer before starting

**Match structure**
- How does a match end? Time limit (Mercenaries style), score target, or survive N waves?
- Time extensions for kills or pickups (like Mercenaries' time bonuses)?
- Rank grades (S/A/B) on the end screen? They're already a long-term goal for the campaign.

**Neutrals**
- Which units are neutrals (Deathknights?), how many, how often, where from?
- Do they hunt players, wander, or guard spots? (Ties into the old Hide & Seek ideas: enemy bands, score crystals.)
- Does difficulty scale with player count?

**Reinforcements**
- Trigger: a timer, falling below N units, or something you earn (score/combo)?
- Where do they arrive: your start area, or near your units?
- Is there a cap?

**Head-to-Head**
- Up to 4 players, free-for-all. Teams (2v2) too?
- Points for killing other players' units, or only neutrals?
- Kill credit when two players hit the same neutral: last hit (simplest; it's what the bounty path does now, verify).

**Deathmatch**
- Win condition: last team standing, kill count, or score in a time limit?
- Reinforcements on or off?

**Release**
- Web build (SP only) in the MVP or not? (`multiplayer_sync.md` 3.3)
- The itch.io "Playing online" section from `multiplayer_sync.md` 3.2.

## 4.4 Done when

To be filled in once the questions above are answered.
