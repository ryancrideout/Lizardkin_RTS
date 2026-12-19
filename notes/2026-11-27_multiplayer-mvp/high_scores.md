# High Score Screen (plan, 2026-12-13), now the Leaderboard

**Update 2026-12-18 (dev):** it's called the **Leaderboard**, opened from the main menu, and it shows each entry's **rank grade** next to the score. The end screen shows the grade too. Code: `step4_code_leaderboard.md`. Where this plan and that file differ, the code file wins.

**Idea (dev, 2026-12-13):** an arcade-style high score table. Shows the best scores and gives players a reason to replay for a higher one.
**Status:** plan, with code notes in `step4_code_leaderboard.md` (2026-12-18).
**When:** **Step 4**, after the Bounty match rules settle (`step4_mercenaries_mvp.md` 4.2 item 5). Reasons below.

---

## Why Step 4 and not Step 3

- **It needs Step 3's pieces:** the countdown (a fixed time to score in), the end screen (where a new high score gets announced), and the host's `final_scores` in `end_match` (the number that gets recorded). See `step3_match_end_code.md`.
- **Scores only mean something on Bounty.** The base map is PvP, and the test maps have no time limit. A table that fills up with test-map scores is noise.
- **Rules will change in Step 4** (time limit, neutral bounty, reinforcements). Scores set under the old rules can't be compared with new ones. Build it once the rules are close to final, and plan to wipe the tables when they change (see "Rules version").

It's a self-contained feature: one data file, one class, one screen, plus a hook on the end screen. If Step 4 gets big, it can be its own small branch right after.

---

## What it looks like

**Title screen → "High Scores"** opens a full-screen table:

```
        EXPEDITION BRIDGE BOUNTY
      < SOLO >   CO-OP 2P   ARCHON

   RANK   NAME   SCORE      GRADE   DATE
    1ST   RYN    00048210   A       12/20
    2ND   AAA    00031900   B       12/19
    3RD   ZED    00027450   B       12/20
    ...
   10TH   ---    00000000   -       --/--
```

- One table per **board**. Left/right (or tabs) switches boards.
- Top 10 per board. Empty rows show `---` and zeros, like a fresh arcade cabinet.
- 8-digit scores, like the score HUD.
- Arcade touches that are cheap: the newest entry blinks, 1ST-3RD in gold/silver/bronze, a monospace pixel font.

**End screen:** if your final score makes the top 10, show **"NEW HIGH SCORE! 3RD"** and ask for initials before the Back button works.

**Initials:** 3 characters, arcade style. Two ways to do it:

| Option | Work | Feel |
|---|---|---|
| A `LineEdit`, max 3 characters, forced to uppercase, prefilled from the player's name | Small | Fine |
| The classic spinner: 3 slots, up/down changes the letter, left/right moves, Enter confirms | A bit more (one small scene) | The real arcade thing. Works with only a keyboard. |

I'd start with the `LineEdit` and swap in the spinner as Phase 8 polish if you want it.

---

## Boards

A score is only comparable with scores from the same map, the same kind of match, and the same number of players (4 players in Co-Op will outscore 1). So a board is:

```
board key = "<map file name>|<kind>|<player count>"
e.g. "ExpeditionBridgeBounty|solo|1", "ExpeditionBridgeBounty|coop|2"
```

- **Kind** comes from the match: `solo` (single player), `coop` (Co-Op), `archon` (Archon). Use `match_settings.mode` plus `GameManager.get_game_type()` to tell solo from the others.
- **Player count** = players in the lobby at the start, not at the end (so a disconnect doesn't move your score to another board).
- **Only PvE matches record a score** (1 team). In Head-to-Head the score is a means to win, not the point. Open question below if you want H2H boards anyway.
- **Only `MapInfo`s that opt in** record a score: a `@export var has_high_scores := false`, on for Bounty. Keeps the test maps out without special cases.
- **Only matches that end normally** (`match_ended` fires) record a score. Exit to menu, a lost host, or a crash records nothing.

**Rules version.** Add `const RULES_VERSION := 1` somewhere central and store it with each board. When you change scoring rules in a way that makes old scores unfair, bump it, and the old boards are ignored (or shown under "Legacy"). Cheap now, annoying to add later.

---

## Multiplayer

- Every peer records the result in its **own** file. Co-Op partners both get the entry on their own machines. No networking needed.
- Everyone records the same number, because it comes from the host's `final_scores`.
- In Co-Op and Archon, the team shares one score, so it's **one entry** per board. Initials: the local player types their own; the entry also stores every player's name for the "details" line (e.g. `RYN + KAT`). Keep it simple: don't wait for the partner's initials over the network.

---

## Data

**File:** `user://high_scores.json`. Not in the save game: it outlives every match and every save.

```json
{
  "rules_version": 1,
  "boards": {
    "ExpeditionBridgeBounty|solo|1": [
      { "initials": "RYN", "score": 48210, "date": "2026-12-20", "players": ["Ryan"] }
    ]
  }
}
```

JSON over `ConfigFile` because it's nested and easy to read by eye. Read it with `FileAccess` + `JSON.parse_string`, and treat a missing or broken file as "no scores yet" (never crash the title screen over it).

**Code shape:**

| File | What it does |
|---|---|
| `src/high_scores/HighScores.gd` (`class_name HighScores`, not an autoload) | `load_board(key) -> Array`, `qualifies(key, score) -> int` (the rank, or -1), `submit(key, entry) -> int` (inserts, sorts, keeps the top 10, saves). The file path is a variable so tests can point it at a temp file. |
| `ui/HighScoreScreen.tscn` | The table, reached from the title screen. |
| `ui/InitialsEntry.tscn` | The `LineEdit` or spinner. Shown inside the end screen. |
| `EndScreen.gd` | After `show_result`, if the map has high scores and the match was PvE: `HighScores.qualifies()`, then initials, then `submit()`. |

No autoload: nothing needs it during a match except the end screen, which calls it once.

**Tie order:** equal scores keep the older entry above the newer one (the arcade rule: you have to beat it, not match it).

**Tests (GUT, unit):** submit 11 scores and only 10 stay; a lower score than 10th doesn't qualify; a tie goes below the existing entry; a missing file loads empty; a broken file loads empty; an older `rules_version` is ignored.

---

## Later, not in the MVP

- **Online leaderboard.** Needs the Go server (`multiplayer_sync.md` 3.4) and some cheat resistance. A local file is trivially editable, which is fine for a local table.
- Per-player stats (kills, best combo) on the table.
- Campaign per-mission high scores (`notes/completed/2026-05-08/general_feedback.md`). Same `HighScores` class, a different board key.

---

## Open questions

| Question | Recommendation |
|---|---|
| H2H boards too? | No for the MVP. If you want it later: record the winner's score only. |
| Separate boards per player count, or one Co-Op board? | Per count. 4 players will always beat 2 otherwise. |
| `LineEdit` or the arcade spinner for initials? | `LineEdit` first, spinner as polish. |
| Default initials? | First 3 letters of the player name, uppercased. |
| Show the table automatically after a new high score? | Yes: after entering initials, show the table with the new row blinking, then Back to menu. That's the arcade moment. |
