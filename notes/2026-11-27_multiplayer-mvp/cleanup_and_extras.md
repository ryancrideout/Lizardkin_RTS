# Clean-up and Extras (2026-11-29)

**Goes with:** the whole multiplayer MVP (Steps 1-4). A running list of small fixes, tidy-ups and "nice to have" work that isn't part of any step's "Done when" list.
**How to use it:** add to it whenever something comes up. Check items off or move them into a step's notes when you do them. Nothing here blocks a step unless it's marked **Blocking**.

---

## From the first Step 2 two-instance test (2026-11-29)

Found while checking `revamp_multiplayer_menu` @ `42ccc45` against `step2_screen_flow_code.md`.

### Blocking: fix before the next test

- [x] **`_broadcast_lobby()` sends one argument.** `sync_lobby.rpc(GameManager.Players)` → `sync_lobby.rpc(GameManager.Players, match_settings)`. Clients drop the RPC, so the joiner has an empty lobby: it stays on "Connecting...", and in the match it has no fog, no team colors, no commands, and it gets the `Game/Player_1/CommandIssuer` and `sync_score_bounty` errors.
- [x] **`_add_player()` ignores the mode.** Use `_mode_defaults()` for `player_id` and `team` (full function in `step2_screen_flow_code.md` section 3). The Co-Op and Archon tests in `test_lobby.gd` should fail until this is in.
- [x] **`connection_failed` still goes to the Step 1 lambda.** `multiplayer.connection_failed.connect(_on_connection_failed)`. The lambda emits `join_failed` with no reason, which errors in `FindGame._on_join_failed(reason)` and leaves the failed peer open.
- [x] **Delete `MultiplayerSetup`** (`ui/MultiplayerSetup.gd`, `.gd.uid`, `.tscn`) from the FileSystem dock, after the fixes above pass a two-instance test.

### Clean-up

- [x] **`start_match()` takes no argument.** Read `match_settings.map_path` inside it, as in the notes. `Lobby._on_start_button_pressed()` then calls `NetworkManager.start_match()`. Do it after `MultiplayerSetup` is gone, since that screen still passes a path.
- [x] **`NetworkManager` header comment.** It says the lobby is `GameManager.Players`. It's `GameManager.Players` plus `match_settings`, and only the host writes either.
- [x] **A client shouldn't load a match it never joined.** `load_match` arrived on a client whose lobby was empty, and it loaded the map anyway. Two layers:
  - 2.3's lobby phase and refusing peers covers the normal case (the host never starts a match with someone it didn't accept).
  - Belt and braces: in `load_match`, if this peer isn't in `GameManager.Players`, call `leave()`, set a message ("Couldn't join the match.") and go to the Multiplayer Menu instead of loading the map. It turns "broken match with odd errors" into "clear message", which would have saved time in this test.
  - **Still open:** when that client bails, the host stays paused on the map forever. `_on_peer_disconnected` doesn't re-check the loaded count (the `TODO 2.3` there). Fixed by 2.3's lobby phase.

### Small fixes

- [ ] **Unit positions are sent every frame, not 20 times a second** (found 2026-11-29). `multiplayer_sync.md` 1.7 planned 20 Hz, but no unit's `MultiplayerSynchronizer` sets *Replication Interval*, and the default `0` means every network frame (~60 Hz). That's about 3x the planned bandwidth: roughly 6-8 Mbps of host upload at 400 units and 3 clients, vs. ~2-3 Mbps at 20 Hz. Fix: set *Replication Interval* to `0.05` in the inspector on the synchronizer in `Unit.tscn`, `Lizardkin.tscn`, `LizardkinScout.tscn` and `Deathknight.tscn` (each has its own replication config). Leave *Delta Interval* alone. Check the desync monitor's position gaps afterwards; smoothing should hide the lower rate.

### Watch list (no action yet)

- [ ] **Command completion differs between peers** (`step2_multiplayer_menu.md` 2.7, "Tick 14"). Seen again 2026-11-29: `Lizardkin47: STILL differs: state host=IDLE me=MOVING, command host=NONE me=ATTACK_MOVE`, once in a test session, then quiet. Cause: "arrived" or "stuck, give up" is decided on each peer from its own timers (`_on_StopTimer_timeout`, `_on_MovementCommandTimer_timeout` in `UnitStateMachine.gd`). The client's position is pulled toward the host's, so it may not reach its own target when the host's unit stopped short. Harmless when nothing is queued: the position correction puts the unit in the same place. It matters when a **shift-queued command** follows, because the next command then starts at different times on each peer.
  - **Act when:** the same units keep showing it in real matches, or a queued command visibly goes different ways on two screens.
  - **Then, smallest fix first:** have the host decide command completion only. The host broadcasts "unit X finished its command" (an `authority, call_local, reliable` RPC, the same pattern as deaths), and clients stop completing commands on their own. That's much smaller than `multiplayer_sync.md` 3.1's option B (clients become puppets), so try it before B.
- [ ] **Position gaps of 32-53 px during combat** (38 px on 2026-11-29). Within the snap distance (64), and corrected by smoothing. Recheck on the 100 ms / 2% packet-loss test in Step 3.
- [ ] **Units can't get past a wall of friendly units** (found 2026-12-17). Order a unit through a tight line of idle allies and it pushes against them, makes no progress, then gives up.
  - **Cause:** the navmesh only knows terrain, so the path goes straight through the line. The 40 px rays can steer around one or two units, not a full line, and then `MovementCommandTimer` ends the move.
  - **Act when:** it gets in the way in real matches (Expedition Bridge's narrow bridges are the likely spot).
  - **Then:** idle allies step aside for a moving ally, as in StarCraft 2, and units on Hold stay put. Not routing around units: that means constantly updating the navmesh, and it still fails when the wall fills a bridge.
  - **Watch out for:** each peer simulates movement locally, so who steps aside, and which way, has to come out the same on every peer or be decided by the host.

### Before release

- [ ] **Keep `MultiplayerTestMap`, hide it from players.** It's the 24 v 24 Step 1 map. Keep it: it's the quickest netcode check (48 units is a good load for the desync monitor and position smoothing), its ownerless enemy army lets Co-Op/Archon run without neutrals, and `test_lobby.gd` uses its `MapInfo`. Hide it in release builds, e.g. a `dev_only` flag on `MapInfo` that `get_multiplayer_maps()` skips when `not OS.is_debug_build()`. `StressTestMap` and `SingleplayerTestMap` need the same treatment in Skirmish.

### Extras (only if it starts to bother you)

- [ ] **"Exit to main menu" in `PauseMenu` goes to the Title screen** during a multiplayer match. Going to `Screens.MULTIPLAYER_MENU` is likely nicer, since you probably want to play again.
- [ ] **A bad IP takes tens of seconds to fail.** ENet keeps retrying. After `create_client()` in `NetworkManager.join()`, `peer.get_peer(1).set_timeout(...)` shortens it. Back already cancels.
- [ ] **The host's slot dropdown closes when someone joins** (Archon), because the lobby rebuilds every row on `lobby_changed`. Fix by updating rows in place if it gets annoying.
- [ ] **Joining feedback.** "Connecting to <ip>..." is the only sign anything is happening. Once fix 1 is in, the screen change to the Lobby is the confirmation. If connecting feels slow, add a small spinner or dots to the status label.

---

## Not here on purpose

These are planned work in a step's notes, not clean-up. Listed so they don't get added twice.

- Lobby phase, refusing joins (full / in progress / version), duplicate colors: `step2_multiplayer_menu.md` 2.3, the `TODO 2.3` comments in `NetworkManager.gd`.
- LAN discovery: `step2_multiplayer_menu.md` 2.4.
- Web build "download for multiplayer", UPnP: `step2_multiplayer_menu.md` 2.6.
