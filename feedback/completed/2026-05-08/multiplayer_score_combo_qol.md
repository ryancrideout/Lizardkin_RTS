# Multiplayer Score/Combo: Scoped Consistency Fix

**Superseded 2026-07-05 by `refactor_multiplayer_authority.md`.** Two more multiplayer bugs surfaced (a formation-command crash and stale networked-node errors) that turned out to share the exact same root cause as the combo split described here — non-authoritative, per-peer death detection. Rather than three separate patches, `refactor_multiplayer_authority.md` fixes the shared root cause once (host-authoritative death, broadcast to all peers) and this doc's RPC design (Step 4 there) is built on it directly. **The redundant `ScoreHUD` combo timer finding below (the "Bonus find" section) is still accurate and still unfixed — that part of this doc remains relevant.** Everything else here is superseded; go there first.

---

Not a multiplayer overhaul — this is a targeted fix for the combo undercounting bug in `diagnosis_flocking_and_combo.md` (issue 2), scoped deliberately small per the author's direction: LAN co-op with trusted players, no dedicated server, no rework of the broader "each peer simulates independently" model. That broader model is still fine for this game's current scope — see the "What this doesn't fix" section at the end, and `notes_multiplayer.md` for the full picture.

---

## The fix: make score/combo counting host-authoritative

**Root cause recap:** every peer independently detects deaths (`Unit._process() → is_alive()`, `Unit.gd:242-254`) and independently calls `GameManager.receive_score_bounty()` as a plain local function call. There's no single clock deciding "these deaths happened within 10 seconds of each other" — each peer has its own clock, and they can disagree.

**The fix:** only the host should ever decide "a bounty was earned, restart the combo timer." Everyone else should just receive that decision over the network, not compute their own.

### Why `GameManager` is a convenient place to anchor this

`GameManager` (`src/globals/GameManager.gd`) is an autoload with no `MultiplayerSynchronizer`. In Godot 4, any node without an explicit multiplayer authority defaults to authority `1` — which is always the host, by ENet convention (the host is always peer id 1). That means an `@rpc("authority", ...)` method added directly to `GameManager` is *already* restricted to "only the host can successfully call this" with zero new plumbing — no synchronizer setup, no manual peer-id checks. This is the same trick the codebase already leans on implicitly; it just hasn't been used for scoring yet.

### Step 1 — gate the death-triggered scoring call

In `Unit.is_alive()` (`Unit.gd:242-254`), currently:

```gdscript
func is_alive() -> bool:
	if health_component.value <= 0:
		if not is_dying():
			state_machine.set_dying_state.rpc()
			if last_attacker_team != null and bounty_claimed != true:
				GameManager.receive_score_bounty(last_attacker_team, score_bounty)
				bounty_claimed = true
			collision_shape.disabled = true
		return false
	else:
		return true
```

Leave `set_dying_state.rpc()` and `collision_shape.disabled` untouched — those drive the visual "unit is dying" state and are a separate concern (every peer still independently triggers its own death animation locally, which is fine and not part of this bug). Only the scoring branch needs to change, to route through a new networked call instead of the direct local one:

```gdscript
if last_attacker_team != null and bounty_claimed != true:
	GameManager.sync_score_bounty.rpc(last_attacker_team, score_bounty)
	bounty_claimed = true
```

`bounty_claimed` still guards against a single peer double-firing this for the same unit across frames — unchanged, still needed.

### Step 2 — add the authoritative RPC to `GameManager`

New method in `GameManager.gd`, replacing what `receive_score_bounty()` currently does:

```gdscript
@rpc("authority", "call_local", "reliable")
func sync_score_bounty(team_id, score_bounty):
	Teams[team_id].score_manager.add_bounty(score_bounty)
	var players = Teams[team_id].players
	for player in players:
		player.score_hud.add_bounty_to_actual_score(score_bounty)
		player.score_hud.increment_combo()
```

This is functionally identical to today's `receive_score_bounty()` body — the only change is that it's now an RPC. Because it's `"authority"`, only the host's *call* actually executes (on itself and on delivery to every client via `"call_local"` + default broadcast). If a non-host peer's `Unit.is_alive()` calls `sync_score_bounty.rpc(...)`, Godot silently drops it — which is exactly what should happen, since only the host's detection should count.

You can delete `receive_score_bounty()` once nothing else calls it, or just leave it as dead code temporarily while testing — your call.

### Why this actually fixes the split-combo symptom

Today, each peer's `ScoreManager.combo_timer` (`ScoreManager.gd:33-34`) restarts based on *that peer's own* local detection timing — 24 independent detections, on 24 independent little clocks (per peer). After this change, every peer's `ScoreManager.add_bounty()` — and therefore every peer's `combo_timer` restart — is driven by the same sequence of RPC deliveries originating from one source (the host). All peers now restart their combo timers in response to the same events, arriving in the same order, at very nearly the same real time (bounded by ordinary LAN RPC latency, not by cross-peer simulation-detection drift). That's what collapses "N different combo splits depending on whose screen you're looking at" down to "one combo count, decided once."

This also means non-host peers no longer need to detect deaths for *scoring* purposes at all — they just react to what the host tells them. The host still has to detect all 24 deaths itself in a timely fashion (unaffected by this change — it already does, via its own `_process()`), so the residual risk is now just "can the host itself perceive 24 deaths within a 10s window," which is a much smaller and more ordinary case than "can N independently-clocked peers agree."

---

## Bonus find while tracing this: a second, redundant combo timer

While reading `ScoreHUD.gd` for the players-loop call sites above, there's a second, fully independent combo-expiry mechanism that isn't part of the bug you reported but is worth knowing about since it's another latent source of the same class of problem:

```gdscript
# ScoreHUD.gd:87-91
# This should be redundant, but in case the HUD combo timer times out,
# reset the combo. This could lead to desync issues, so I may need to
# remove this.
func _on_ComboHUDTimer_timeout() -> void:
	reset_combo()
```

`ScoreHUD` has its own `combo_hud_timer` (`ScoreHUD.gd:5, 54`), restarted in `increment_combo()`, completely separate from `ScoreManager.combo_timer`. Both are 10-second timers meant to represent the same logical window, started from two different call sites, and either one can independently call `reset_combo()`. In singleplayer these two timers are started in the same frame from the same call chain (`GameManager.receive_score_bounty()` calls `ScoreManager.add_bounty()` then loops to call `score_hud.increment_combo()`), so they stay in lockstep by luck of ordering, not by design. Once RPC delivery timing is involved — even after the fix above — there's no guarantee both timers on a given client fire in the same frame, so it's possible for `ScoreHUD`'s own timer to expire and silently clear the combo display slightly out of step with `ScoreManager`'s authoritative combo count.

**Suggested cleanup (small, optional, same spirit as the main fix):** remove the `_on_ComboHUDTimer_timeout()` → `reset_combo()` call, or repoint `ComboHUDTimer`'s `timeout` signal to nothing. Let `GameManager.reset_combo_timer_for_players()` (already called from `ScoreManager._on_ComboTimer_timeout()`, `ScoreManager.gd:44-48`) be the *only* thing that ever calls `reset_combo()`. `combo_hud_timer` can stay if it's driving `combo_bar`'s visual countdown (`ScoreHUD.gd:31-34` reads `combo_hud_timer.get_time_left()` for the bar fill) — just strip its power to independently reset the combo state.

You'd already flagged this yourself in the comment — this just confirms the suspicion was right and gives a concrete fix.

---

## Optional insurance: widen the combo window for multiplayer

Even with both fixes above, ordinary LAN RPC latency (typically low, but non-zero) means there's still a small residual window where a combo could split if the host's own detection of two kills happens to straddle exactly 10.0 seconds. A cheap, no-architecture-change insurance policy:

```gdscript
# ScoreManager.gd
var default_timer_duration = 10.0 if GameManager.get_game_type() == GameManager.SINGLE_PLAYER else 12.0
```

Purely a tuning knob, not a correctness fix — skip it if you'd rather keep the number identical across modes and see how the two fixes above hold up first.

---

## What this doesn't fix (intentionally out of scope)

- **`HealthComponent.receive_damage` is still `any_peer`** (tracked as item 11 in `general_feedback.md` / issue 1 in `notes_multiplayer.md`). Death *timing itself* is still whatever each peer's own simulation produces from damage RPCs it receives — this fix only makes the *scoring reaction* to death authoritative, not death/damage resolution itself. That's the bigger, deliberately-deferred piece.
- **No new server infrastructure.** Everything above rides on the host already being peer 1 in the existing ENet LAN setup — nothing here requires a dedicated server or matchmaking.
- **Unit position/health still isn't replicated** (`notes_multiplayer.md`, issue 3) — this fix doesn't touch that, and doesn't need to.

## Suggested test plan

1. Singleplayer: confirm score/combo behaves identically to before (should be — `sync_score_bounty` is just `receive_score_bounty`'s old body, called locally via `call_local` even with one peer... actually verify: in singleplayer there's no active `MultiplayerPeer`, confirm `@rpc` calls degrade to plain local calls in that case, which is standard Godot behavior when no multiplayer peer is set).
2. 2-client LAN: mass-kill a wave of units simultaneously (or as close to it as you can arrange) on both host-as-attacker and client-as-attacker, and compare the combo count shown on both screens — they should now match each other and match the actual kill count, instead of splitting.
3. Try to reproduce the original 11+13-style split intentionally (e.g. by killing 24 units over a longer, uneven fight rather than all at once) — confirm this is *expected* combo decay (more than 10s between two individual kills is supposed to break the chain) rather than the bug, so you have a clean mental model of "decay by design" vs. "decay by desync" going forward.
