---
name: run-sketchsketchsketch
description: Build, run, install, test, or screenshot the SketchSketchSketch iPad app — on the simulator or a physically connected iPad. Use when asked to run the app, deploy to a device, take a screenshot, or run the UI/package tests.
---

# Running SketchSketchSketch

Native SwiftUI iPad app (no Tauri/Electron/web — browser and Tauri MCP
drivers do NOT apply). Everything is driven through
`.claude/skills/run-sketchsketchsketch/run.sh` (paths relative to repo
root). The Xcode project is **generated** — never commit
`SketchSketchSketch.xcodeproj`; the driver regenerates it each run.

## Prerequisites

- Xcode 26+ with an Apple ID signed in (Xcode → Settings → Accounts).
  Team `BZ7UTZY2UQ` is pinned in `project.yml`.
- `brew install xcodegen`

## Run (agent path)

```bash
.claude/skills/run-sketchsketchsketch/run.sh units        # 54 package tests, fast, no project needed
.claude/skills/run-sketchsketchsketch/run.sh sim          # build+install+launch on simulator, screenshot → /tmp/sketch-sim.png
.claude/skills/run-sketchsketchsketch/run.sh device       # build+install+launch on the physical iPad
.claude/skills/run-sketchsketchsketch/run.sh test-sim     # UI tests on simulator (erases sim first; ~7 min, see gotchas)
.claude/skills/run-sketchsketchsketch/run.sh test-device  # UI tests on the iPad (device must be unlocked)
```

Defaults: simulator `iPad Pro 13-inch (M5)`, device UDID
`840FD2D9-…C1C0` (the household iPad Pro 11"). Override with
`SIM_NAME=...` / `DEVICE_ID=...` env vars; list candidates with
`xcrun simctl list devices available | grep iPad` and
`xcrun devicectl list devices`.

**Always look at the screenshot** after `sim` — a correct run shows the
Library sidebar (All Notebooks / Recents / Favorites / Trash) and the
notebook grid.

## Run (human path)

`xcodegen generate && open SketchSketchSketch.xcodeproj`, pick a
destination, ⌘R.

## One-time physical-device gates (each was hit for real)

1. **Developer Mode off** → build fails with "Developer Mode disabled".
   iPad: Settings → Privacy & Security → Developer Mode → on → reboot.
2. **"No Accounts" / "No profiles for com.davidneto…"** → no Apple ID in
   Xcode. Sign in via Xcode → Settings → Accounts; the driver's
   `-allowProvisioningUpdates` then mints the profile itself.
3. **"No Account for Team XY8898NCQ2"** → a stale keychain cert's team.
   The signed-in account's real team is in
   `~/Library/Developer/Xcode/UserData/IDEProvisioningTeams.plist`
   (`plutil -p`). `project.yml` carries the current one (`BZ7UTZY2UQ`).
4. **"Device isn't registered in your developer account"** → the driver
   passes `-allowProvisioningDeviceRegistration`; nothing to do.
5. **UI tests: "Timed out while enabling automation mode"** → iPad must
   be **unlocked** AND Settings → Developer → **UI Automation** on.

## Gotchas

- **UI test runtime ≈ 7 minutes.** Every context-menu long-press waits
  ~60 s for "App animations complete notification" (XCUI/iPadOS quirk
  with `UIContextMenuInteraction`). Not app slowness; don't "fix" it
  with sleeps.
- **UI tests need a clean simulator** — app data persists between runs
  (`UITest Book v2` left behind breaks re-runs). `test-sim` does
  `simctl erase` first; that also kills any booted sim.
- **Context-menu buttons can't be found by accessibility identifier**
  in XCUITest — only by label predicate. Identifiers don't propagate
  through the system menu rendering; the test file already uses
  `NSPredicate(format: "label == ...")`.
- **`swift test` tail shows "0 tests … passed"** — that's the (empty)
  Swift Testing runner. The XCTest results are the `Executed N tests`
  lines above it; grep for those.
- **SourceKit/IDE diagnostics show phantom "No such module" errors**
  for all package imports — the LSP lacks the generated project's
  context. `xcodebuild`/`swift test` are the ground truth.
- Launch perf reference points: ~1.5 s cold launch on simulator,
  ~0.40 s on the iPad Pro 11" (budget: < 2 s, BIBLE X-02).

## Troubleshooting

- `sed -i '' …` quoting fails in some shells here — use a real editor
  tool for `project.yml` edits, then `xcodegen generate`.
- Simulator name drift: plans referenced "M4"; this machine has
  `iPad Pro 13-inch (M5)`. Always confirm with `simctl list` before
  hardcoding a destination.
