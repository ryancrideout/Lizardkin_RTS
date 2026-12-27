# Step 2: A Real Multiplayer Menu (2026-11-27)

**Branch:** `multiplayer_menu`, from `main` after Step 1 merges.
**Goal:** Multiplayer → **Create Game** (pick map and mode, create, wait for players, start) or **Find Game** (see open games, join one).
**Maps:** `MultiplayerTestMap` only. This step tests menu layout and lobby plumbing, not gameplay.
**Not in scope:** new maps, new match rules, the Go server, internet game discovery.
**Status:** plan. Code detail gets written out when you start this step.
**Tests:** `step2_multiplayer_tests.md`. Add them first; most pass on the Step 1 code and will guard the lobby changes. It also has a real lobby bug and its fix (T2.1: a player who joins after someone leaves can get a slot that's already taken).

---

## 2.1 Screen flow

**Code notes:** `step2_screen_flow_code.md` (scene trees, scripts, the `NetworkManager` changes the screens need, build order, tests). Then `step2_lobby_rules_code.md` for everything else in 2.3-2.6 (lobby phase, refusing joins, version check, duplicate colors, LAN discovery, optional UPnP). Its section 0 maps every Step 2 item to where it's done.

```
Title ─► Multiplayer Menu ─┬─► Create Game ─► Lobby (host) ─► match
                           └─► Find Game ───► Lobby (client) ─► match
```

| Screen | What's on it |
|---|---|
| **Multiplayer Menu** | Player name `LineEdit` and color dropdown (saved between sessions, see 2.6). Buttons: Create Game, Find Game, Back. |
| **Create Game** | Map list (`MapRegistry`, `for_multiplayer` maps only) with thumbnail, mode dropdown (only the modes that map supports), game name (defaults to "<name>'s game"). Create / Back. |
| **Find Game** | List of open games: name, map, mode, players (e.g. 1/2), host. Refresh, Join (selected game), and a **Join by IP** field + button. Back. |
| **Lobby** | Game name, map, mode. One row per player: name, color, and team / slot dropdowns (host only, depending on mode). Start (host only, enabled when the player count fits the map and mode). Leave. |

`Create Game` reuses ideas from `MapSetup` (map `ItemList` + preview). Copy the pattern rather than sharing the scene. `MapSetup` is single-player and has its own team picker.

The lobby is one scene for both host and client. Host-only controls are hidden on clients, the same way Start is in Step 1.

## 2.2 Modes as data

Modes only change lobby defaults in this step. The netcode already supports all three (`multiplayer_sync.md` Part 2).

Add to `resources/MapInfo.gd`:

```gdscript
enum Mode { HEAD_TO_HEAD, CO_OP, ARCHON }

@export var supported_modes: Array[Mode] = [Mode.HEAD_TO_HEAD]
```

Set `MultiplayerTestMap.tres` to all three.

| Mode | Default `team` | Default `player_id` | Host can change |
|---|---|---|---|
| Head-to-Head | join order (0, 1, ...) | join order | nothing |
| Co-Op | 0 for everyone | join order | nothing in this step (one team vs. the map's ownerless units) |
| Archon | 0 for everyone | 0 for everyone | slot, so 4 players could be 2 Archon pairs later |

Player counts per mode on the test map: H2H 2, Co-Op 2, Archon 2 (both on slot 0, slot 1's units stay ownerless and act as the enemy). If one `min_players` / `max_players` per map stops being enough, move the counts into a per-mode entry then, not now.

## 2.3 Lobby state in `NetworkManager`

The lobby needs match settings next to the player list, and they have to be host-decided like everything else.

- Add `var match_settings := {"game_name": "", "map_path": "", "mode": 0}` to `NetworkManager`. The host sets it in Create Game. `_broadcast_lobby()` / `sync_lobby` send it along with `GameManager.Players`.
- `_add_player()` takes the defaults for the current mode from 2.2 instead of always `team = slot`.
- `start_match()` takes no argument and uses `match_settings.map_path`.
- Changing mode in the lobby (if you allow it) re-applies the defaults to everyone.
- Track a lobby phase: `LOBBY`, `LOADING`, `IN_MATCH`. The host rejects new peers outside `LOBBY` and when the lobby is full (`multiplayer.multiplayer_peer.disconnect_peer(id)` in `register_player`, after an RPC telling the client why). Fix the Step 1 known gap here too: re-check the loaded count in `_on_peer_disconnected` while `LOADING`.
- Duplicate colors: host rejects or bumps the second pick to the next free color.
- Send a **version string** in `register_player` (and in the discovery beacon, 2.4). The host refuses mismatched builds. This saves a lot of confusing bugs once friends are playing builds from different days.

## 2.4 Finding games

**Without a server, "find open games" only works on the same LAN.** Over the internet a client can't see a game unless something tells it the address. That's the Go server's job later (`multiplayer_sync.md` Part 3.4, option A). So this step has two ways in:

1. **LAN discovery.** The host broadcasts a small UDP packet once a second while in `LOBBY`. Find Game listens and lists what it hears.
2. **Join by IP.** For internet play (port forwarding, UPnP, Tailscale, per `multiplayer_sync.md` Part 3.2).

LAN discovery sketch (a new `LanDiscovery` node owned by `NetworkManager`, port `8911` so it doesn't clash with ENet's `8910`):

- Host: `PacketPeerUDP`, `set_broadcast_enabled(true)`, `set_dest_address("255.255.255.255", 8911)`, send `JSON.stringify({game_name, map, mode, players, max_players, port, version})` every second. Stop when the match starts or the lobby closes.
- Browser: `PacketPeerUDP.bind(8911)`, poll in `_process`, keep entries keyed by `get_packet_ip()`, drop ones not heard from in 3 seconds, emit `games_changed`.
- Gotchas: the OS firewall prompt shows up the first time; some Wi-Fi networks (guest networks, some mesh setups) block broadcast. Join by IP still works then.

**Seam for the Go server:** Find Game only reads `games_changed` and a list of `{game_name, map, mode, players, max_players, address, port}`. Later, a Go lobby client is a second node that emits the same thing. Don't build an interface or base class for it now; just keep the screen from knowing where the list came from.

## 2.5 Leaving and errors

- Leave in the lobby → `NetworkManager.leave()` → back to the Multiplayer Menu.
- Host leaves the lobby → clients get `server_lost` → back to the Multiplayer Menu with a "Host closed the game" message, instead of the title screen.
- Join refused (full, in progress, wrong version) or failed → message on Find Game, not just the console.
- A small reusable message label/popup covers all of these.

## 2.6 Small things

- Save the player name and color in `OptionsManager` so you don't retype them.
- Web build: hide the Multiplayer button and show "Download the game for multiplayer" (`multiplayer_sync.md` Part 3.3). Only if the web build is in the MVP.
- Delete Step 1's hacky `MultiplayerSetup` screen (or turn it into the Multiplayer Menu).
- Optional: UPnP in `NetworkManager.host()` (`multiplayer_sync.md` Part 3.2, step 2). It runs on its own and logs whether it worked.

## 2.7 Desync monitor tweak (from the first Step 1 run, 2026-11-27)

Not lobby work, but do it early in this branch so every test from here on has cleaner output.

**What the first 2-player run on `MultiplayerTestMap` showed** (ticks 6-14, ~15 ms latency, all during gameplay):
- **No health mismatches.** Host-decided damage and death are in sync.
- **State mismatches, mostly the client one step behind** (`host=ATTACKING me=ENGAGING`, `host=ENGAGING me=MOVING`), mostly gone by the next tick. Expected for option A (`multiplayer_sync.md` 3.1): the snapshot is ~15 ms old when compared, and the client's positions trail slightly, so it reaches attack range a bit later.
- **Position gaps of 32-53 px during combat.** Acceptable (tolerance 32, snap at 64). Re-check on the 100 ms / 2% loss test.
- **`Lizardkin37: exists on host only`.** Almost certainly the death-animation race: each peer frees a dying unit when its death animation finishes, which can land on different frames. The old monitor included dying units, so it caught one in that gap.
- **Tick 14, the one real finding:** Lizardkin8 still `ATTACK_MOVE` on the host but `NONE` on the client, and Lizardkin23 the reverse. "Arrived" is decided locally (`StopTimer` / `MovementCommandTimer`, from local position), so commands can finish at different times on each peer. The log ended right after, so it's unknown whether it cleared. **Watch for this.** If the same units keep showing it, the next shift-queued command would start at different times on each peer. That's the option B signal in `multiplayer_sync.md` 3.1.

**The tweak:**
- Skip dying units. Removes the death race. A unit dead on one side and alive on the other still shows as "exists on X only".
- Only report state/command mismatches that last two ticks in a row. One-tick differences are just timing.
- Print state and command names instead of numbers.

Full replacement for `src/globals/DesyncMonitor.gd`:

```gdscript
extends Node

# Host sends a snapshot every INTERVAL. Clients compare and print what differs.
# Debug builds only. Answers "network hiccup or real bug?"
# Health and existence mismatches always print. State/command mismatches only print
# when the same unit still differs on the next tick (one-tick differences are timing).

const INTERVAL := 2.0
const POSITION_TOLERANCE := 32.0

var _time := 0.0
var _tick := 0
var _differed_last_tick: Dictionary = {}  # unit name -> true

func _physics_process(delta: float) -> void:
	if not multiplayer.is_server() or multiplayer.get_peers().is_empty():
		return
	_time += delta
	if _time < INTERVAL:
		return
	_time = 0.0
	_tick += 1
	compare.rpc(_tick, Time.get_ticks_msec(), _snapshot())

func _snapshot() -> Dictionary:
	var snapshot := {}
	for unit in get_tree().get_nodes_in_group("Unit"):
		# Dying units free at the end of their death animation, which can land on
		# different frames per peer. Leaving them out avoids false "exists on" reports.
		if is_instance_valid(unit) and not unit.is_dying():
			snapshot[String(unit.name)] = [
				unit.health_component.value,
				unit.state_machine.state,
				unit.position,
				unit.state_machine.active_command_type,
			]
	return snapshot

@rpc("authority", "reliable")
func compare(tick: int, host_msec: int, host_snapshot: Dictionary) -> void:
	var problems := _diff(host_snapshot, _snapshot())
	if not problems.is_empty():
		print("[Desync] tick %d (host sent at %d ms, received at %d ms local): %d issue(s)" \
				% [tick, host_msec, Time.get_ticks_msec(), problems.size()])
		for problem in problems:
			print("  ", problem)

# Split out of compare() so tests can call it directly (see step2_multiplayer_tests.md T7).
# Only side effect: remembers which units differed, for the two-ticks-in-a-row rule.
func _diff(host_snapshot: Dictionary, mine: Dictionary) -> Array[String]:
	var problems: Array[String] = []
	var differed_now: Dictionary = {}
	for unit_name in host_snapshot:
		if not mine.has(unit_name):
			problems.append("%s: exists on host only" % unit_name)
			continue
		var h = host_snapshot[unit_name]
		var m = mine[unit_name]
		if h[0] != m[0]:
			problems.append("%s: health host=%s me=%s" % [unit_name, h[0], m[0]])
		if h[2].distance_to(m[2]) > POSITION_TOLERANCE:
			problems.append("%s: position off by %.0f px" % [unit_name, h[2].distance_to(m[2])])
		if h[1] != m[1] or h[3] != m[3]:
			differed_now[unit_name] = true
			if _differed_last_tick.has(unit_name):
				problems.append("%s: STILL differs: state host=%s me=%s, command host=%s me=%s" % [
					unit_name,
					UnitStateMachine.State.keys()[h[1]], UnitStateMachine.State.keys()[m[1]],
					UnitStateMachine.Commands.keys()[h[3]], UnitStateMachine.Commands.keys()[m[3]],
				])
	for unit_name in mine:
		if not host_snapshot.has(unit_name):
			problems.append("%s: exists on client only" % unit_name)
	_differed_last_tick = differed_now
	return problems
```

After this, any output is worth a look. Things to report: any health or "exists on" line, and a "STILL differs" with mismatched commands that keeps coming back for the same units.

## Open questions (with a recommendation)

| Question | Recommendation |
|---|---|
| Can the host change map/mode after creating the lobby? | Yes for mode, no for map (map change = create a new game). Keeps the lobby screen simple. |
| Max players on the test map? | Keep it at 2. 3-4 players get tested on Expedition Bridge in Step 3. |
| Ready-up checkbox for clients? | Skip. The host starts when everyone's in. |
| Chat in the lobby? | Skip for the MVP. |

## Done when

- [ ] Create Game → Lobby → Start works for H2H, Co-Op and Archon on `MultiplayerTestMap`, with the right teams/slots in game.
- [ ] A second instance on the same machine and a second machine on the LAN both see the game in Find Game and can join it.
- [ ] Join by IP works.
- [ ] Full lobby, game in progress and version mismatch are refused with a message.
- [ ] Leave / host leaves / exit to menu always lands on a sensible screen with the peer closed. Host → leave → host again works.
- [ ] Desync monitor tweak (2.7) in. Several 2-player fights show no health / "exists on" lines, and no repeating "STILL differs" for the same units.
- [ ] Step 1's test checklist still passes. GUT green.
