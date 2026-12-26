# Multiplayer → MVP: Overview and Branch Plan (2026-11-27)

**What this is:** the multiplayer sync pass got big, so this folder splits the remaining work into four steps, each on its own branch. Every step should be small enough to test and merge on its own.

**Existing notes stay as they are.** `notes/2026-11-25_multiplayer-sync/multiplayer_sync.md` is still the reference for *how* the netcode works (NetworkManager, authority, synced start, disconnects, combo payout, desync monitor, position smoothing, MatchController). These notes cover *what order to ship it in* and the menu, map and mode work around it.

---

## Where things are (checked against `multiplayer_improvements`, 2026-11-27)

Landed on the branch (code written; mostly untested):

| multiplayer_sync.md | Status |
|---|---|
| 1.1 `NetworkManager` autoload | Written and registered. **The lobby screen doesn't call it yet** (see Step 1) |
| 1.2 Player names + authority, `authority` RPCs | Done (`BaseMap._instantiate_players`, `Player._ready`, `CommandIssuer.apply_command`) |
| 1.3 Synchronized start | Written in `BaseMap`. Has a race (Step 1, Fix B) |
| 1.4 Disconnects | Written in `BaseMap` |
| 1.5 Host-decided combo payout | Done (`ScoreManager`, `GameManager.sync_combo_payout`) |
| 1.6 Desync monitor | Done |
| 1.7 `net_position` + smoothing | Done (`Unit.gd`, unit scenes) |
| 2.1 `MatchController` | Written, no UI (`end_match` has a TODO) |
| 2.2 / 2.3 Co-Op and Archon lobby pickers | Not started. Now Step 2 |
| `PauseMenu` calls `NetworkManager.leave()` | Not started. Now Step 1 |

**Why the old multiplayer map doesn't work:** `ui/MultiplayerSetup.gd` still makes its own `ENetMultiplayerPeer`, never registers anyone in `GameManager.Players`, and `_on_start_game_pressed()` is a `pass` (the old `start_game` RPC is commented out). So hosting and joining open a connection, but nobody is in the lobby and nothing loads the map.

---

## The four steps

| Step | Branch (suggested) | Goal | Notes file |
|---|---|---|---|
| 1 | `multiplayer_improvements` (this one). **Done for now (2026-11-27):** a 2-player match runs. | The old Host / Join / Start / color screen works again on top of `NetworkManager`, so the branch's netcode can be tested on `MultiplayerTestMap`. Hacky on purpose. | `step1_reconnect_test_map.md` |
| 2 | `multiplayer_menu` | A real multiplayer menu: **Create Game** (pick map + mode, then wait in a lobby) and **Find Game** (list open games, join one). Only `MultiplayerTestMap` for now. | `step2_multiplayer_menu.md` |
| 3 | `expedition_bridge_changes` | On a 2-player test layout: **Expedition Bridge** (the base map, Head-to-Head only, no neutrals) and **Expedition Bridge Bounty** (an inherited scene that adds neutrals; Head-to-Head, Co-Op, Archon). Proves each mode works. Adds empty-slot removal, per-slot camera starts, mode-aware match rules, a **match countdown timer**, and a minimal end screen. | `step3_expedition_bridge_modes.md` |
| 4 | `expedition_bridge_mvp` | The MVP. The map laid out for real (2 players this release; 4 next, 2026-12-18). **Expedition Bridge Bounty** becomes a Mercenaries-style score attack: neutral units spawn, light AI, you kill them for points before time runs out, reinforcements arrive. SP, Co-Op, Archon, Head-to-Head. The base Expedition Bridge gets the same layout for PvP. Rank grades and a Leaderboard. | `step4_mercenaries_mvp.md`, code in `step4_code_spawning.md`, `step4_code_rules.md`, `step4_code_leaderboard.md` |

Each step branches from `main` after the previous one merges.

### Scope rules (to stop scope creep)

- **Step 1:** no new screens, no new scene nodes unless one is unavoidable. Hardcoded IP and names are fine. If it isn't needed to run two instances on `MultiplayerTestMap`, it waits for Step 2.
- **Step 2:** UI and lobby plumbing only. No new maps, no new game rules. Modes only change lobby defaults (team / slot), which the netcode already supports.
- **Step 3:** making every mode work on a 2-player test layout of Expedition Bridge and Expedition Bridge Bounty, and making every match end properly (rules per mode, countdown timer, end screen). No neutral spawns, no AI, no reinforcements, no scoring changes, no "make it fun" layout work.
- **Naming rule (2026-11-29):** the base map is the plain one. A variant like *Bounty* inherits it and only adds. Same in code: things every map needs go in `BaseMap` / `MatchController`.
- **Step 4:** the MVP game loop. Expect this doc to grow a lot once you start it.

### Things that change from the 2026-11-25 plan

- The "Hide & Seek MVP" is now the **Expedition Bridge Mercenaries MVP** (Step 4). Expedition Bridge was always the Hide & Seek map. Hide & Seek ideas (score crystals, enemy bands) can still feed into Step 4 or come later.
- "Find open games" (Step 2) only finds games **on your LAN** until the Go server exists. Over the internet you still join by IP (port forwarding / UPnP / Tailscale, `multiplayer_sync.md` Part 3.2). Step 2 is set up so the Go lobby list can drop in later without touching the screens.
- `multiplayer_sync.md` Part 5 steps 7-8 (Co-Op/Archon pickers, the test matrix) are spread across Steps 2 and 3 here.

### When to close out the old docs

- `notes/notes_multiplayer.md` → `notes/completed/` once Step 1 merges (everything it tracked is covered by `multiplayer_sync.md`).
- `multiplayer_sync.md` → `notes/completed/` once its Part 4 test matrix passes on Expedition Bridge. Step 3 covers the 2-player rows; the 3-4 player rows wait for Step 4's layout (changed 2026-11-29).
