# Lizardkin RTS

The real-time strategy game that I'm making in Godot 4.6, with a combo system (think *Resident Evil: Mercenaries*... but sadly no Wesker). 

Solo project, in active development.

<img width="1279" height="717" alt="Screenshot_5" src="https://github.com/user-attachments/assets/0cdd3435-1ff4-4d0b-8972-79d443eae5a4" />
<img width="1279" height="717" alt="Screenshot_4" src="https://github.com/user-attachments/assets/9bab86a3-d0f5-4168-9b5e-a6850c64a205" />
<img width="1274" height="717" alt="Screenshot_3" src="https://github.com/user-attachments/assets/5faa7206-8629-4142-89ef-0c8daa839270" />
<img width="1273" height="716" alt="Screenshot_2" src="https://github.com/user-attachments/assets/cc7cc022-2960-4883-8c59-fbffa4f74640" />
<img width="1269" height="715" alt="Screenshot_1" src="https://github.com/user-attachments/assets/d375f4cb-46e7-43f0-9e15-bc25688b57e7" />

**▶ [Play it in your browser on itch.io](https://frudgey.itch.io/lizardkin-rts)** (single player).
Windows, macOS and Linux downloads on the same page add online and LAN multiplayer.

## What's in it (v0.7.0)

- **Expedition Bridge Bounty:** Essentially a Resident Evil Mercenaries map but in an RTS. Also features resueable units. 
- **Multiplayer:** 2 players over LAN or the internet, in Co-Op, Archon (two players, one army) or Head-to-Head, with lobby options for the win condition and PvP. LAN game discovery and UPnP port opening.
- **RTS controls:** move, attack-move, patrol, hold, stop; shift-queued orders; box select, control groups, double-click to select a unit type.
- Fog of war with team-shared vision, a minimap, and a navigation mesh baked from the tilemap at load.

## Engineering notes

- **Host-authoritative multiplayer.** One machine decides damage, deaths, spawns and the match result; the others replicate. A debug desync monitor diffs host and client state every two seconds, and in the v0.7.0 test runs it found no health or unit-existence mismatches across ~700 units spawned mid-match.
- **Tests and CI.** 244 tests (GUT) run headless in GitHub Actions on every pull request. Save/load round-trip tests caught serialization bugs that never showed up in play.
- **Performance.** A 400-unit stress test led to replacing always-on vision areas with staggered, polled shape queries.

## How this was built

I wrote and tested every line of game code myself. I used Claude (Anthropic's AI) as the code reviewer and design partner a solo project doesn't have: it diagnosed bugs, wrote up designs and drafted tests, and
I decided what to build, typed the changes in by hand, and checked its work, which sometimes meant correcting it. Those write-ups are in [`notes/`](notes/), dated, as a record of how the project was made.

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


## License

Source is public for viewing. All rights reserved, including art and assets.
