# dynamic-island

iPhone-style Dynamic Island for the Mac notch: Now Playing, volume and brightness, battery, calendar, file shelf.

Two styles:
| Style | Looks like | Used on |
|---|---|---|
| `notch` | iPhone 13 notch: glued to the top edge, concave shoulders, rounded bottom | MacBooks with a notch |
| `island` | iPhone 14 Pro+ Dynamic Island: detached floating capsule | Macs / displays without a notch |
| `auto` | picks one per screen | default |

States (same as iPhone): `collapsed` → `compact` (content left/right of the notch) → `expanded` (hover/click).

## What it does
| Card / activity | What you get |
|---|---|
| Now Playing | artwork, scrubbing, transport, synced lyrics (LRCLIB), volume and outputs on demand, source swapper |
| Calendar | Today and Tomorrow columns, countdown, Join |
| Timer | presets and a stopwatch; countdown in the band or the bubble |
| Shelf | drop files on the notch, drag them out, AirDrop |
| Mirror | camera preview (camera runs only while the card is open) |
| Claude Code | wakes while a chat works, plan limits, every open chat; Allow / Deny and answers to Claude's questions right from the island |
| Battery | percentage and state |
| Banners | volume, brightness, charging, AirPods (with battery levels), notifications, Focus, downloads, camera / mic in use |

## Live Activities from anything
Apps, scripts and Shortcuts can show something in progress (a ride, a bus, a delivery, a build):
```sh
scripts/island-activity start bus "Bus 42" "Arrives at Main St" --ends 8m --symbol bus.fill --tint orange
scripts/island-activity update build --progress 0.6 --subtitle "Linking"
scripts/island-activity end bus "Arrived"
```
or open a link: `dynamicisland://start?id=bus&title=Bus%2042&ends=480` (`update`, `end`, `clear`).
`--ends` takes seconds, `8m`, `1h` or an ISO date; `--symbol` any SF Symbol; `--tint` a name or hex.
iPhone Live Activities that macOS 26 shows in the menu bar are mirrored when available (experimental).

## Claude Code
The island follows your Claude Code chats from Claude Code's own local files (nothing is sent anywhere):
a coral star turns in the band while a chat works, a banner says when one needs you or finishes, and the
card shows your plan limits (session and week) and every open chat. Click a chat to bring its terminal forward.

**Connect** (Settings, Claude Code, or `"Dynamic Island.app/Contents/MacOS/DynamicIsland" --claude-connect`)
adds two things to `~/.claude/settings.json`, both run by the app's own binary (no script to install):
- a status line command that saves Claude Code's status JSON (plan limits, context size) for the island,
  then runs your own status line with the same input, so you still see it;
- a `PermissionRequest` hook: when Claude asks to use a tool or asks you a question, the island opens on the
  prompt with Allow / Deny (and Always Allow when Claude Code offers a rule) or the question's choices.
  "Terminal" steps aside and lets the terminal ask. If the island is not running, the hook does nothing.

A copy of your settings is kept once as `settings.json.bak-dynamic-island`; `--claude-disconnect` (or the
switch) takes it all out again and gives your own status line back. Already open chats pick it up after a restart.
Try it with `scripts/claude-live-test.command`.

## Install (the real app)
```sh
scripts/build-app.sh --install     # → Launchable/Dynamic Island.app (in this folder), then launches it
```
- Menu bar capsule → **Settings…**: Launch at login, which display, full-screen behaviour, every module.
- First launch asks for **Calendar** and **Accessibility** (to replace the volume / brightness bar).
- Signed ad-hoc: after a rebuild macOS may ask for Accessibility again. Use a stable
  identity to avoid that: `SIGN_IDENTITY="My Cert" scripts/build-app.sh --install`.
- Only one copy runs at a time (a second launch exits).

## Develop
```sh
swift build && .build/debug/DynamicIsland
swift scripts/island.swift expand|collapse|peek|volumehud|settings|shelf open …
```
Debug builds have a Developer menu and the test hooks; in the installed app enable them with
`defaults write local.dynamicisland debugHooks -bool YES`.

## Layout
```
Sources/DynamicIsland/
  App/       main.swift, AppDelegate (menu-bar app + debug menu)
  Core/      IslandState, IslandMetrics (ALL design + motion tokens), ScreenGeometry (notch detection)
  Engine/    IslandController (state machine, hover, click-through)
             IslandPanel (borderless NSPanel over the menu bar)
             IslandView + IslandShape (one morphing black shape) + IslandTransitions
  Modules/   IslandModule protocol + ModuleRegistry (priority), DemoModule (placeholder)
references/  cloned upstream repos — study only, git-ignored
```

## Where each idea comes from
| Reference | License | Used for |
|---|---|---|
| DynamicNotchKit | MIT | notch math + notch path (adapted, see THIRD_PARTY_NOTICES.md); state model |
| boring.notch, Atoll | **GPL-3** | ideas only (hover/click-through behaviour, module structure). **No code copied** — copying would make this project GPL. |
| jordibruin/Dynamic-Islands | none stated | iPhone layouts (artwork 22pt/r5 compact, 62pt/r18 expanded) |
| Mesh-Transform-Animation | see repo | spring reference (damping 0.75, response 0.8); gooey morph = future work |
| NotchTransition | MIT | Metal notch transitions = future work |

## Next steps
1. **Tune feel**: record an iPhone island, compare frame-by-frame, adjust `IslandMetrics` / `Motion`.
2. **Wiring (step 2)**: real modules — Now Playing (MediaRemote), battery (IOKit), HUD, calendar.
3. Polish: gooey Metal morph, AirPods battery.
