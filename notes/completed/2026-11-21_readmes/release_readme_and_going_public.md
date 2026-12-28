# README for v0.7.0, and making the repo public (2026-12-28)

**Updates:** `readmes.md` in this folder (2026-11-21, written before the MVP). That file's **Part 1 (going-public checklist)** and **Part 3 (root README)** are replaced by this one. Its Part 2 (the GIF) still applies. Parts 4 and 5 (the "add a unit" / "add a map" how-tos) are still fine to write later; the corrections they need are at the bottom of this file.
**State checked:** `main` with tag `0.7.0`. Repo is currently **private**. The game is live at https://frudgey.itch.io/lizardkin-rts.

**Order:** do Part 1 (decisions) first, because one of them rewrites history and has to happen before anything is public. Then write the README (Part 2). Then flip the repo to public (Part 3).

---

## Part 0: Should the repo be public? Yes, after Part 1

It helps, for the reason you'd expect: your GitHub profile is on the resume, and a private repo is invisible there. A public repo with a README, a green CI badge and a "Play it in your browser" link turns the resume line into something a reviewer can check in 30 seconds. Most of them will click the itch.io link, not read code; a few will open `src/` or the tests. Both are good outcomes.

How much it helps: it's supporting evidence, not a headline (same as the resume line). It's worth an afternoon. It isn't worth delaying applications for.

What can make it hurt, and Part 1 handles:
- your **work email** on 200 commit entries, public forever once pushed;
- `notes/`: 85 markdown files of mostly Claude-voiced analysis next to ~6,800 lines of game code, which a reviewer could read as "AI wrote this";
- no README, so a visitor lands on a bare file list.

---

## Part 1: Decisions before going public

### 1a. The work email in the history (decide this first)

Checked today: the history has these identities.

| Identity | Commit entries (author + committer lines) |
|---|---|
| `ryancrideout <…@gmail.com>` | 896 |
| `ryan-rideout-podifi <…@podifi.ai>` (work account) | 200 |
| `Ryan Rideout <…@gmail.com>` | 94 |
| `GitHub <noreply@github.com>` (merge buttons) | 94 |

Making the repo public publishes every commit's email. Deleting files or changing settings now doesn't touch old commits.

**Why it matters:** it shows your current employer's domain on a public side project, and that you committed to it from a work account. Whether that bothers you (or Podifi) is your call. Some people don't care; while you're job hunting, I'd lean towards cleaning it.

**Options:**

1. **Clean it, publish to a fresh repo** (what `readmes.md` Part 1 recommended). Rewrite every commit's identity to your personal one with `git filter-repo --mailmap`, push the rewritten history to a **new** GitHub repo, and keep the old one private as an archive. The steps are already written in `readmes.md` Part 1, "Cleaning the author email", and still apply. **Cost:** the new repo starts with no pull request pages. The 93 PRs, with their descriptions, stay viewable only in the private archive. The commits and messages carry over. Tags carry over too (`git push origin --tags`), including `0.7.0`, but they'll point at the rewritten commits.
2. **Clean it in place and ask GitHub Support to purge the old PR refs.** Rewrite, force-push to *this* repo, then contact GitHub Support and ask them to remove cached views and pull-request references to the old commits (their "removing sensitive data" process). Keeps the repo URL and stars, if any. Slower (you wait on Support), and the PR pages may lose their diffs anyway.
3. **Leave it.** Zero effort; the email is public.

I'd pick **1**. Nobody browsing a portfolio repo reads old PR pages. The repo URL changes, so update the itch.io page's GitHub link afterwards.

**Dev decision (2026-12-28): option 3, keep the one repo.** The 93 PR pages are worth more to him than hiding the email, and he'd rather be upfront if anyone asks: he worked on it on his work laptop, using the Claude subscription he was told he could use for anything as long as it was under the work email. So skip the rewrite. Before flipping to public, it's still worth getting the "fine to publish" part in writing (see the note under Part 3). Since there's no rewrite, `notes/` can only leave the current files, not the history (1b).

**If you go with option 1, it's also the one chance to take `notes/` out of history** (1b) in the same rewrite: add `--path notes --invert-paths` to a second `git filter-repo` run on the same fresh clone. Do this only if you decide in 1b that you want them gone from history too, not just from the current files.

Make sure future commits use the personal identity: `git config --global user.email` and, in the working copy, `git config user.email` (a per-repo setting overrides the global one).

### 1b. `notes/`

Two earlier opinions disagreed: `readmes.md` (11/21) said keep them, they show how you think. The portfolio check on 11/23 said they're the biggest presentation risk: 85 files, mostly in Claude's voice, outweighing the code. I'd go with the 11/23 view now that the project is finished: a reviewer skimming the repo sees `notes/` at the top of the file list, opens one, and it reads like an AI wrote the project.

**Recommended:**
- **Move `notes/` out of the public repo.** Keep it locally or in a private repo (the private archive from 1a works). Add `notes/` to `.gitignore` if you keep it in the working folder.
- **Replace it with 2-3 short design records in your own voice** under `docs/decisions/`, e.g. "Host-authoritative state sync, not lockstep", "Save/load: saving references to units that don't exist yet at load time", "Polled vision queries instead of always-on areas". Format: Context / Decision / Alternatives / Consequences, half a page each. These are the "Engineering notes" links in the README. They're optional for going public; the README stands without them.

**Dev decision (2026-12-28): keep `notes/` in the public repo.** It's an honest record of how AI was used, and transparency is the guiding principle. The design records in his own voice move to interview prep (later). What follows from this: since reviewers will see `notes/`, the README should **explain** it instead of letting them discover it. See the "How this was built" section added to the Part 2 draft.

### 1c. Small cleanups

- [ ] **Root clutter:** `notes.txt` (tutorial links) and `Lizardkin_RTS-exploration.md`. Move them into `notes/` (and out with it) or delete them. Loose files at the root look untidy.
- [ ] **`.DS_Store`:** untracked, but the root `.gitignore` doesn't list it. Add `.DS_Store`.
- [ ] **`.claude/`:** untracked today. Add `.claude/` to `.gitignore` so it can't slip in.
- [ ] **Secrets check:** `git log -p | grep -iE "password|secret|token|api[_-]?key"`. There's no server and no API key, so expect nothing.
- [ ] **License:** decide on purpose (Part 2 has the default wording).
- [ ] **Repo description:** currently "This is my RTS project." Change it to something like "A real-time strategy game with arcade score attack and online co-op. Built solo in Godot 4. Play: frudgey.itch.io/lizardkin-rts". Also set the repo's **Website** field to the itch.io link and add topics (`godot`, `gdscript`, `rts`, `game`, `multiplayer`).

---

## Part 2: The root `README.md`

Write it in your own voice. The structure and facts below are checked against the repo at `0.7.0`. Keep it short: the itch.io link and the GIF should be visible without scrolling.

**Yes, include the itch.io link, near the top.** A playable link is the strongest thing a portfolio README can have.

```markdown
# Lizardkin RTS

A real-time strategy game with an arcade-style score attack: command a squad, chain kills into combos,
rescue captured units and beat the clock for a rank. Built solo in Godot 4 over two years.

**▶ [Play it in your browser on itch.io](https://frudgey.itch.io/lizardkin-rts)** (single player).
Windows, macOS and Linux downloads on the same page add online and LAN multiplayer.

![Gameplay](docs/media/gameplay.gif)

[![Tests](https://github.com/<you>/<repo>/actions/workflows/tests.yaml/badge.svg)](https://github.com/<you>/<repo>/actions/workflows/tests.yaml)

## What's in it (v0.7.0)

- **Expedition Bridge Bounty:** a 7-minute score attack. Waves of neutral units, reinforcements,
  rescuable prisoners, combo bonuses, a letter rank from D to SSS, and a local top-10 leaderboard.
- **Multiplayer:** 2 players over LAN or the internet, in Co-Op, Archon (two players, one army) or
  Head-to-Head, with lobby options for the win condition and PvP. LAN game discovery and UPnP port opening.
- **RTS controls:** move, attack-move, patrol, hold, stop; shift-queued orders; box select, control groups,
  double-click to select a unit type.
- Fog of war with team-shared vision, a minimap, and a navigation mesh baked from the tilemap at load.

## Engineering notes

- **Host-authoritative multiplayer.** One machine decides damage, deaths, spawns and the match result;
  the others replicate. A debug desync monitor diffs host and client state every two seconds, and in the
  v0.7.0 test runs it found no health or unit-existence mismatches across ~700 units spawned mid-match.
- **Tests and CI.** 244 tests (GUT) run headless in GitHub Actions on every pull request. Save/load
  round-trip tests caught serialization bugs that never showed up in play.
- **Performance.** A 400-unit stress test led to replacing always-on vision areas with staggered,
  polled shape queries.
<!-- When the design records exist, link them here: docs/decisions/... -->

## How this was built

I wrote and tested every line of game code myself. I used Claude (Anthropic's AI) as the code reviewer
and design partner a solo project doesn't have: it diagnosed bugs, wrote up designs and drafted tests, and
I decided what to build, typed the changes in by hand, and checked its work, which sometimes meant
correcting it. Those write-ups are in [`notes/`](notes/), dated, as a record of how the project was made.

## Running it

1. Install [Godot 4.6](https://godotengine.org/download/).
2. Open `kobolds_rts/project.godot` and press F5.

Tests:

    cd kobolds_rts
    godot --headless -s addons/gut/gut_cmdln.gd

## Project layout

`kobolds_rts/` is the Godot project (the folder name predates the rename to Lizardkin).

    kobolds_rts/
      src/units/        unit scenes and the shared Unit / state machine code
      src/components/   health, vision and targeting components
      src/player/       input, selection, camera, fog of war
      src/bounty/       the Bounty mode: wave director, spawn placement
      src/globals/      autoloads: game state, networking, match rules, save/load
      maps/             map scenes and the BaseMap template
      ui/               menus, lobby, HUD, end screen, leaderboard
      tests/            GUT unit and integration tests

## Status

v0.7.0 is the first public release (December 2026): an early alpha. Next: a new unit, a new tileset and a new map.

## License

The source is public to read. All rights reserved, including art and assets.
```

Notes on the draft:
- **Replace `<you>/<repo>`** in the badge with the final repo path (it changes if you take option 1 in 1a). The workflow file is `tests.yaml`, with an **a**; the old draft said `tests.yml`, which would give a broken badge.
- **The engineering-notes numbers are real** (244 tests, ~700 spawned units, zero mismatches, 400-unit stress test). Don't round them up. If you have the stress-test before/after numbers (`notes/completed/2026-10-03_stress-test-profiling/`), one number there ("frame time went from X to Y") is worth more than the sentence.
- **The GIF** (`readmes.md` Part 2) is optional but high value. The steps there still work; record on Expedition Bridge Bounty instead of the map it suggests. Put it in `docs/media/`, outside the Godot project.
- **Mention AI or not?** The README doesn't need to. If you'd like to be upfront (it fits how you'll talk about it in interviews), one line at the end of "Engineering notes" works: "I used Claude as a code reviewer and design sounding board; I wrote and tested the code myself."
- **License wording** is the safe default for a game you might sell later. Pick something else on purpose if you want the code reusable.

---

## Part 3: Flipping it public

1. Part 1 done (identity cleaned or decided, `notes/` decided, cleanups in), README pushed.
   - **Since the history keeps the work account (1a decision):** permission to *use* the subscription isn't quite the same as permission to *publish* code written on a work laptop under a work account. Many employment agreements have an IP clause about work done with company equipment or accounts. A one-line written OK ("I'm making my personal game project's repo public; some commits are under my work account, is that fine?") in Slack or email settles it, and gives you a clean answer if it ever comes up in an interview.
2. **Settings → General → Danger Zone → Change visibility → Public.**
3. Check from a logged-out (incognito) window: README renders, badge is green, the itch.io link works, the file list looks tidy at the top.
4. **Branch protection** is free on public repos: Settings → Branches → protect `main`, require the `test` status check.
5. **Pin it on your GitHub profile** (Customize your pins).
6. **Update the itch.io page** if the repo URL changed (1a option 1).

---

## Corrections for the how-to READMEs (`readmes.md` Parts 4 and 5), whenever you write them

- **Part 4 (units):** the Deathknight script slip it mentions was fixed in `424f118`, so drop that paragraph. The tests folder is `tests/`, not `test/`.
- **Part 5 (maps):**
  - The "Multiplayer maps" section is out of date. Multiplayer now uses the registry: set `for_multiplayer` and `supported_modes` on the `MapInfo`, and `CreateGame` lists it. Delete the "hard-coded in `MultiplayerSetup.gd`" text.
  - Add the newer `MapInfo` fields: `time_limit_sec`, `score_attack`, `neutral_kill_target`, `grade_thresholds`, `dev_only`.
  - Add **StartLocation** (one per slot, with a `StartingForce`) as the way to place starting armies, and point to `notes/.../step4_spawn_locations_guide.md`'s content (SpawnLocation, BountyDirector, waves) for score-attack maps. If `notes/` leaves the repo, copy the key parts into the maps README instead of linking.
  - `MapSetup` no longer hides `for_multiplayer` maps; it lists any map with `min_players <= 1` (`MapRegistry.get_single_player_maps`).
