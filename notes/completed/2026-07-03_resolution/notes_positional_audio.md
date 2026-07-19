# Notes: Positional Audio (Future — Phase 6)

**Status:** Not started — future planning doc, not on the immediate roadmap. Relevant when Phase 6 ("UI, Fog of War, Audio") is reached — that phase already lists "Audio settings" as a target.
**Phase:** Phase 6.
**Relates to:** `refactor_camera.md` (the "current camera" fix is a prerequisite for this working correctly in multiplayer — see below), `resolution_and_display_settings.md` (the audio-settings UI will likely extend the same `OptionsManager`/`OptionsScreen` pattern built for display settings).

---

## Why This Doc Exists

Came out of a question about why RTS games naturally make distant combat quieter or silent unless you scroll to it, and slightly-offscreen units sound fainter rather than either full-volume or silent. The short answer is that this isn't special-cased logic at all — it falls directly out of how positional audio works once you understand the mechanism, and Godot has this built in. This doc captures that mechanism, plus two things that are easy to miss until you're actually building it: a dependency on the camera-ownership fix already tracked in `refactor_camera.md`, and a real risk specific to this game's stated long-term goal of "hundreds of units on screen."

---

## The Core Mechanism: Distance Attenuation, Not Visibility

There is no "is this on screen" check anywhere in this model. Instead:

- Each sound-emitting thing (a unit's attack, an explosion, ambient loops) is an `AudioStreamPlayer2D` node positioned in world space — typically as a child of the unit or spawned at the effect's location.
- `AudioStreamPlayer2D` has a `max_distance` property and an attenuation model (a falloff curve — Godot's default is inverse-distance-squared-like, configurable via the `attenuation` exponent). As the distance between the emitter and the **listener** increases, volume drops continuously toward zero at `max_distance`, rather than snapping between "full volume" and "muted."
- It also computes stereo panning automatically based on the emitter's position relative to the listener along the horizontal axis, so something to the left of your view sounds louder in the left channel.

This one mechanism produces every behavior you described: a unit near the edge of your view is still relatively close to the listener in world-distance terms, so it's quieter and panned toward that edge, not silent — while something clear across the map is past `max_distance` and produces no sound at all. No branching logic on visibility is needed; it's a continuous function of distance.

## The Listener Is the Active Camera

Godot's audio system needs to know "where is the player listening from" — that's the **listener**. In a 2D scene, if there's no explicit `AudioListener2D` node present, Godot uses the position of the currently-active `Camera2D` as the implicit listener. That's almost certainly the right default for this game — no need to add an explicit `AudioListener2D` node — but it means "what am I hearing" is entirely downstream of "which camera is currently controlling my view," which is exactly the mechanism `refactor_camera.md` already investigated for a different reason.

**This is a real dependency, not just a coincidence worth noting.** `refactor_camera.md` identified that no code in the project currently designates which `Camera2D` should be "current" for a given multiplayer client — every `Player` node (including remote players') has its own camera, and nothing marks the local one as active via `make_current()`. If that bug is real and unfixed by the time audio is built, a client wouldn't just be looking through the wrong camera — they'd also be *listening* from the wrong position, hearing combat near whichever player's camera happens to be current rather than their own.

**Update 2026-07-16: the code fix is already in place.** `Player.gd:42` now calls `camera.make_current()` under the multiplayer-authority gate — confirmed by reading the current file. What `refactor_camera.md` still flags as open is the *verification* half: an actual 2-client LAN test confirming each client's camera (and, by extension, each client's audio listener) responds only to their own input. If Phase 6 audio work starts before that test has actually been run, it's worth running it first — the fix being in code is a good sign, but this doc's dependency is really on the *verified* behavior, not just the presence of the call.

## Zoom Interaction — Confirmed Acceptable Behavior

Attenuation is computed from **world-space** distance, not screen pixels, but how much world-space is visible on screen depends on the current camera zoom. Practical effect: zoomed out, you can see more of the map, but sounds still fall off at the same fixed world-space `max_distance` — so something visible near the edge of a zoomed-out view may already be silent, while zoomed in, most of what's making noise nearby is probably well within range.

**Explicitly confirmed as acceptable, not a bug to design around:** everything on screen being generally fainter/quieter when zoomed out (because more of it is farther from the listener on average, and more individual sound sources are competing for the same mix) is fine as a natural consequence of showing more battlefield at once. No dynamic `max_distance`-scales-with-zoom logic is planned or needed. If this stops feeling right once it's actually in the game, it's a tuning pass on `max_distance`/attenuation curve values, not an architecture change — revisit then, not now.

## The Risk Specific to This Game: Sound Flooding at "Hundreds of Units"

This project's stated long-term direction (see the canvas-size discussion in `canvas_resize_blast_radius.md` and `notes_ui_scaling_and_command_card.md`) is to eventually show hundreds of units on screen at once. That has a direct, easy-to-miss consequence for audio: Godot's audio buses mix simultaneous sounds by simple additive summing. If fifty units are all attacking within earshot of the listener at once, and each one independently triggers its own attack sound the instant it happens, you get fifty overlapping waveforms summed together — which reads as either an overwhelming wall of noise or actual audio clipping, not "fifty distinct, readable attack sounds." This is a well-known problem in games with many simultaneous sound sources (RTS games chief among them), and it's worth planning for now rather than discovering it as a scaling bug later, since the fix is a design decision, not a quick patch.

Standard mitigations, any combination of which is reasonable here:

- **Per-sound-type instance caps.** Before playing a given sound (e.g., "Lizardkin attack swing"), check how many instances of that same sound are already playing within some radius of the listener, and skip or throttle if already at a cap. Prevents forty identical swing sounds from stacking in the same instant.
- **Distance-based priority culling.** If the audio bus is near its polyphony limit, prioritize the closest N sounds to the listener and drop (or don't start) the rest, rather than letting everything play and clip together.
- **A short per-emitter or per-sound-type cooldown.** Simplest option: after a unit (or unit type, scoped per area) plays its attack sound, don't let it (or others of the same type nearby) play again for some small window (e.g. 50–100ms), so overlapping attack cycles across many units don't all land in the exact same audio frame.
- **Volume ducking on the SFX bus based on concurrent voice count.** Godot audio buses support this kind of dynamic gain adjustment — automatically pull the bus volume down slightly as more sounds are actively playing on it, so a large battle gets louder overall but individual sounds don't clip against each other.

None of these need to be decided now — this is a "know it's coming" note, not a spec. But it's worth designing the attack/sound-trigger code path (whenever it's built — likely alongside the `deal_damage()` method-track work described in `refactor_animation_controller.md`) with *some* throttling hook in mind from the start, rather than wiring "on attack, play sound" directly and discovering the flooding problem only once hundreds of units are actually on screen fighting at once.

### How bad is this if it gets forgotten and built naively first?

Realistically: not very. This is a polish/UX issue that scales with success, not a correctness bug — it doesn't corrupt data, desync multiplayer, or break anything structurally, and it won't manifest at all until you're actually testing large battles. Given hundreds-of-units combat is a deliberate goal here, that playtest is going to happen, and a wall of clipped/distorted audio during it is viscerally obvious — this gets caught by self-playtesting, not shipped unnoticed.

The retrofit cost hinges entirely on one thing: **whether sound-triggering ends up going through a single call point or gets scattered across every unit type independently.** If every unit type's animation controller calls `.play()` on its own `AudioStreamPlayer2D` with no shared bookkeeping, fixing this later means hunting down every call site. If it goes through one function or a small `SoundManager`-style autoload from the start — even if that function initially does nothing but call `.play()` — adding a throttle later is a change in one place. This costs nothing extra over the naive version; it's purely about where the `.play()` call physically lives.

There's also a genuinely free safety net, no code required: **add an `AudioEffectLimiter` (or `AudioEffectCompressor`) to the SFX bus** whenever the bus layout gets set up (see below). It's a one-time editor setting on the bus, not something that needs to be remembered per sound-trigger call site, and it caps the summed output so overlapping sounds get squashed into "loud and dense" instead of actually clipping into harsh digital distortion. It doesn't solve the "can't parse individual sounds in a huge fight" readability problem, but it kills the worst failure mode permanently, for free, regardless of whether any of the throttling strategies above ever get built.

**Bottom line:** if everything else in this section gets forgotten, doing just these two cheap things when the sound system is first built — route triggering through one function, put a limiter on the SFX bus — fully preserves the option to fix flooding properly later with an afternoon of work, instead of a redesign.

## Audio Settings and Bus Structure

Phase 6 already lists "Audio settings" as a target. The natural structure, and the thing worth setting up early so nothing needs restructuring later: separate Godot audio buses for at least **Master**, **Music**, and **SFX** (and optionally a fourth for **UI** sounds, e.g. button clicks, so UI feedback doesn't get affected by combat-volume tuning). Each bus gets its own volume, independently adjustable. This maps directly onto a standard "volume sliders" options screen, and — worth calling out since it's a direct precedent already in this codebase — should extend the exact same `OptionsManager`/`OptionsScreen` pattern built for the resolution/display settings in `resolution_and_display_settings.md`: new persisted fields (one float per bus), new `OptionButton`/`HSlider` controls, applied immediately via `AudioServer.set_bus_volume_db()`. This is the same "extend `OptionsManager`, extend `OptionsScreen`, apply immediately, persist to `Options.json`" shape already used for scroll rate and (eventually) resolution — no new pattern needs to be invented when this is built.

## Multiplayer

Same story as camera and resolution, covered in `notes_multiplayer.md`: the listener is local to each client (their own camera), so what each player hears is a pure client-side presentation concern that never needs to be synchronized over the network. The one dependency is the camera-ownership fix noted above — once that's in place, positional audio needs zero additional multiplayer-specific work, for the same underlying reason resolution and zoom don't.

---

## Summary

| Question | Answer |
|---|---|
| How does distance-based volume work? | `AudioStreamPlayer2D`'s built-in `max_distance` + attenuation curve — continuous falloff, not on/off |
| How does "faint near the edge of the screen" happen without extra code? | It's just distance attenuation relative to the camera; screen edges have no special meaning to the audio system |
| What decides the listening position? | The currently-active `Camera2D`, automatically, with no `AudioListener2D` needed |
| Does this need the camera "current" bug fixed first? | Yes — same mechanism `refactor_camera.md` already flagged; do that fix before or during this work |
| Is quieter-when-zoomed-out a problem to solve? | No — confirmed acceptable, a natural and desired consequence of showing more of the battlefield at once |
| What's the real risk for this game specifically? | Sound flooding/clipping once hundreds of units are fighting on screen simultaneously — needs a throttling strategy, decided when the attack-sound trigger is actually built |
| How bad is it if this gets forgotten and built naively? | Low — it's a polish issue, not a correctness bug, and you'll catch it yourself in the first big playtest. Cheap insurance either way: route sound-triggering through one call point (not scattered per unit type), and put an `AudioEffectLimiter` on the SFX bus when it's created |
| Does multiplayer need special handling? | No, same reasoning as camera/resolution — purely client-local, contingent on the camera-ownership fix |
| Where do audio settings (volume sliders) fit? | Godot audio buses (Master/Music/SFX/UI) + the same `OptionsManager`/`OptionsScreen` pattern already used for display settings |
