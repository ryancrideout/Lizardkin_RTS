# Release: Desktop builds (Windows, macOS, Linux) (2026-12-26)

**Goes with:** `release_web_build.md` (web, and Phase 3 for the itch.io page). Same commit for every platform.
**Version:** `project.godot` already says `config/version="0.7.0"`. Tag that commit `v0.7.0` once the builds are uploaded.

Desktop is the easy half: no browser limits, and it's the only way to play multiplayer. Most of this is export settings.

---

## Part 1: One-time setup

1. **Export templates** are already installed (the web build needed them). The same download covers Windows, macOS and Linux.
2. **Project → Export → Add...** one preset each: **Windows Desktop**, **macOS**, **Linux**.
3. **Export paths:** outside the Godot project, next to the web build, e.g. `../builds/windows/`, `../builds/macos/`, `../builds/linux/`. Same reason as the web build: Godot scans everything inside `kobolds_rts/`. `builds/` should already be in `.gitignore`.
4. **Every preset:** leave **Embed PCK** off. You get an executable plus a `.pck` next to it, which is normal. (Turning it on gives one file instead, which is also fine. Pick one and stay consistent.)

## Part 2: Per-platform settings

### Windows Desktop

- **Architecture:** `x86_64`.
- **Export path:** `../builds/windows/LizardkinRTS.exe`.
- **Application → Icon:** optional. Godot uses its own icon if you leave it blank. A custom `.ico` is a nice touch, not a blocker.
- **Code signing:** off. That means Windows SmartScreen shows "Windows protected your PC" on first launch. Players click **More info → Run anyway**. Say so on the itch.io page. Real signing costs money every year, which isn't worth it for an MVP.
- **First multiplayer launch:** Windows Firewall asks whether to allow network access. The host has to click **Allow**, or nobody can join. Put that on the page too.

### Linux

- **Architecture:** `x86_64`.
- **Export path:** `../builds/linux/LizardkinRTS.x86_64`.
- Nothing to sign. Players may need to `chmod +x` the file, but itch.io's own app does that for them. A one-line note on the page covers manual downloads.

### macOS

- **Export it on your Mac** if you can. Godot can export macOS from Windows, but signing is simpler on a Mac.
- **Export path:** `../builds/macos/LizardkinRTS.zip`. Godot packs the `.app` into a zip itself.
- **Architecture:** **Universal** (one build for Intel and Apple Silicon Macs).
- **Codesign:** **Built-in (ad-hoc only)**. Apple Silicon Macs won't run an app with no signature at all. An ad-hoc signature costs nothing and doesn't need an Apple account. It isn't a "trusted" signature, so Gatekeeper still warns (below).
- **Notarization:** off. It needs the paid Apple developer account.
- **What players do:** on first launch macOS says it can't verify the app. On recent macOS (15 Sequoia and later), right-click → Open is no longer enough. Players open the app once, then go to **System Settings → Privacy & Security**, scroll down, and click **Open Anyway**. On older macOS, right-click → Open → Open works. Put both on the page. `release_web_build.md` Phase 3 step 7 has only the right-click version, so use this one instead.

## Part 3: Every export: debug off

In the export dialog, **untick "Export With Debug"** for every build you upload. That matters here:

- The test maps disappear (`MapRegistry.visible_maps()` checks `OS.is_debug_build()`).
- `DesyncMonitor` doesn't run, and its log lines go away.
- The `[0s] wave …` lines from the director still print, and so do `[UPnP]` and `BountyDirector seed:`. That's harmless: players never see a console in a release build unless they start it from a terminal.

Keep a debug export for yourself if you want, for netcode checks between two machines.

## Part 4: Check before uploading

On the release builds, not the editor:

- [ ] **Windows:** launch, title screen, Single Player → Custom Scenario shows only Bounty, no Skirmish button. Play a minute of Bounty, then exit cleanly.
- [ ] **Windows, two machines** (or two copies of the exe on one machine): Multiplayer → host / join over LAN, a short Co-Op run. The firewall prompt appears on the host, and the match plays.
- [ ] **macOS:** download the zip *through a browser* (from itch.io as a restricted or draft page, or anything that adds the "downloaded from the internet" flag). Copying it over by USB skips Gatekeeper, so it would hide the warning players will see. Confirm the Open Anyway steps work.
- [ ] **Linux:** if you have no Linux machine, say "untested" on the page rather than skip the build. Godot's Linux exports are reliable, and someone will tell you if it breaks.
- [ ] The leaderboard survives a restart on each desktop build (it saves to `user://`, which is a different folder per platform).

## Part 5: Zip and upload

- **Windows:** zip the `windows/` folder (the `.exe` and `.pck` together). The zip name shows on itch.io, e.g. `LizardkinRTS-0.7.0-windows.zip`.
- **Linux:** zip the `linux/` folder the same way.
- **macOS:** Godot already made the zip. Rename it to match: `LizardkinRTS-0.7.0-macos.zip`.
- **On itch.io**, mark each upload with its platform (the Windows / macOS / Linux checkboxes next to the file). That lets the itch.io app and the download button pick the right one.
- Then finish `release_web_build.md` Phase 3: same page, web build playable in the browser, desktop zips as downloads.

**Page text checklist** (everything above in one place):

- Browser version: single player only. Multiplayer needs the download.
- Windows: SmartScreen → More info → Run anyway. Allow the firewall prompt to host.
- macOS: the Open Anyway steps (and right-click → Open for older macOS).
- Linux: untested if so, and `chmod +x` for manual downloads.
- Playing online: the port forwarding / Tailscale section from `multiplayer_sync.md` 3.2.
- Early alpha: greyed-out buttons are coming later. Feedback welcome.
- A link to the GitHub repo.
