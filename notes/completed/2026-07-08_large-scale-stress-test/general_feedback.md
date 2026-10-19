# Large-Scale Stress Test: Overview

General entry point for this batch, dated 2026-07-08. Direct follow-on to `notes/2026-07-08_main-menu-adjustments/` — the developer wants a second Custom Scenario map (the map registry from that batch already anticipates this), built specifically to stress-test the game at roughly 200 vs. 200 simultaneous units (~400 total), motivated by four goals: (1) exercising Custom Scenario selection with a second real entry, (2) exercising the resolution/camera work from `notes/2026-07-03_resolution/` at a much larger scale, (3) laying groundwork for a future minimap (Phase 6), and (4) genuinely stress-testing pathfinding, save/load, and general performance at a unit count far beyond anything tested so far. A 200-population-per-player cap is also being considered as a real future game rule — this stress test doubles as an early look at what that ceiling feels like, well before any production/training system (Phase 10) exists to enforce it.

---

## What's in this folder

| Doc | Covers |
|---|---|
| `stress_test_map.md` | The actual map: a reusable `UnitSpawner` tool (so 400 units don't need to be hand-placed), registered as a second Custom Scenario via the `MapRegistry` from `main_menu_and_single_player_menu.md`. **Start here.** |
| `scaling_architecture_notes.md` | A "north star" architecture audit — a code-grounded survey of what's likely to break at 200v200 scale, ranked by likely impact, each with a proposed direction and where it would live if built. Explicitly food-for-thought, not a committed implementation plan — most of it should only get built once the stress test actually proves it's needed. |

---

## The headline finding

The instinct that "Godot's pathfinding will be too expensive at this scale" turned out to be premature in an interesting way: **neither existing map has a `NavigationRegion2D` at all.** `NavigationAgent2D` is wired up on every unit, but with no navmesh registered, it degrades to straight-line movement — pathfinding literally isn't being exercised today. The real, already-active risks are elsewhere: an unthrottled full re-sort of each unit's visible-enemy list every physics tick with no caching (the most likely first CPU hotspot), ~23 scene-tree nodes and ~3 physics collision objects per unit with zero pooling or offscreen culling (~9,200 nodes and ~1,200 physics objects at 400 units), and a health bar that renders unconditionally for every unit regardless of selection or damage state. Full detail and proposed directions for each are in `scaling_architecture_notes.md`.

## Recommended order of work

1. `stress_test_map.md` — build the map and spawner tool with the architecture completely unchanged from today, specifically so the stress test measures the *current* codebase, not a moving target.
2. Run it, watch Godot's built-in profiler (Debugger → Profiler/Monitors), and only then open `scaling_architecture_notes.md` to match what you actually observe against its ranked list of likely causes.

## What's explicitly out of scope here

- Actually implementing a 200-population cap/enforcement mechanic — no unit production/training system exists yet to attach it to (that's Phase 10 base-building scope). This batch only stress-tests what that ceiling would feel like.
- A real minimap — this map is groundwork/motivation for one, not the implementation.
- Any of the fixes proposed in `scaling_architecture_notes.md` — they're explicitly deferred until the stress test confirms they're needed, not pre-emptively built.
