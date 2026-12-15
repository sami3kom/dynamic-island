<h1 align="center">Dynamic Island for Mac</h1>

<p align="center">
  <b>The iPhone's Dynamic Island, living in your MacBook's notch.</b><br>
  Music, timers, files, your calendar and your Claude Code chats, one glance away.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white" alt="Swift 6">
  <img src="https://img.shields.io/badge/SwiftUI-native-0A84FF" alt="SwiftUI">
  <img src="https://img.shields.io/badge/idle%20CPU-~0.4%25-34C759" alt="Idle CPU about 0.4%">
  <img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license">
</p>

<p align="center">
  <img src="docs/screenshots/claude-permission.png" width="640" alt="Claude asks to run a command; Allow or Deny right from the notch">
</p>

The notch stops being dead space. It stays a plain black notch until something happens, then grows
around the camera like the iPhone's island: a song starts, a timer runs, Claude is working, a
meeting is coming up. Hover or click to open it, swipe to move between cards, scroll up to tuck it away.

Native Swift and SwiftUI, no Electron, no web views. It reads the real notch size of your Mac, follows
iOS spring physics, and turns into a floating island on screens without a notch.

---

## Highlights

### Now Playing
<p align="center">
  <img src="docs/screenshots/now-playing.png" width="640" alt="Now Playing: artwork, scrubbing, controls and the output picker"><br>
  <sub>Artwork, a scrubbable progress bar, shuffle and repeat, synced lyrics, and the speaker or headphones it plays on.
  Works with Spotify, Apple Music and browsers.</sub>
</p>
<p align="center">
  <img src="docs/screenshots/compact-music.png" width="520" alt="Closed island: artwork and equalizer around the notch, Claude working in the bubble"><br>
  <sub>Closed, the music sits around the camera. A second activity, here Claude at work, gets its own bubble.</sub>
</p>

### Claude Code, in the notch
<p align="center">
  <img src="docs/screenshots/compact.png" width="520" alt="Claude working: the star turns beside the notch, with the time spent"><br>
  <sub>While a chat works, Claude's star turns beside the notch with the time spent. When nothing works, the island sleeps.</sub>
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/claude.png" alt="Plan limits and every open chat"></td>
    <td width="50%"><img src="docs/screenshots/claude-question.png" alt="Answer Claude's questions from the island"></td>
  </tr>
  <tr>
    <td><b>Every chat at a glance.</b> Session and weekly plan limits, what each chat is doing right now
      (the command, the file), how long, and how full its context is. Click a chat to jump to its terminal.</td>
    <td><b>Answer without switching windows.</b> When Claude asks for permission or asks you a question,
      the island opens on it: Allow, Deny, Always Allow, or pick an answer. A chime tells you when a chat finishes.</td>
  </tr>
</table>

### Everything else
<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/timer.png" alt="Timer presets and stopwatch"></td>
    <td width="50%"><img src="docs/screenshots/shelf.png" alt="File shelf"></td>
  </tr>
  <tr>
    <td><b>Timer.</b> One click presets and a stopwatch. The countdown lives beside the notch.</td>
    <td><b>Shelf.</b> Drop files on the notch to park them, drag them out later, AirDrop them.</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/volume.png" alt="Volume banner"></td>
    <td><img src="docs/screenshots/battery.png" alt="Battery"></td>
  </tr>
  <tr>
    <td><b>Volume and brightness.</b> The keys show an iOS style bar in the island instead of the macOS box.</td>
    <td><b>Battery.</b> Charging, low battery, and your AirPods' battery when they connect.</td>
  </tr>
</table>

| Card | What you get |
|---|---|
| **Now Playing** | Artwork, scrubbing, play / pause / skip, synced lyrics, volume and output picker, works with Spotify, Music and browsers |
| **Claude Code** | Live status of every chat, plan limits, Allow / Deny and question answers, finish chime |
| **Calendar** | Today and Tomorrow, a countdown before meetings, one click Join |
| **Timer** | Presets and a stopwatch |
| **Shelf** | A drop zone for files, with AirDrop |
| **Mirror** | A quick look at yourself before a call (the camera runs only while the card is open) |
| **Battery** | Level, charging, AirPods and other accessories |
| **Live banners** | Volume, brightness, notifications, Focus, downloads, camera and microphone in use |

## Use it like an iPhone

| Gesture | What it does |
|---|---|
| Hover or click the notch | Open it |
| Swipe sideways with two fingers, or turn the mouse wheel | Move between cards |
| Scroll up | Tuck it away |
| Force click | Play / pause |
| Two finger click | Quick menu (timers, shelf, settings) |
| The faint gear on the open island | Settings |

Cards can be reordered by dragging in Settings, hidden, or left in **Smart order**, where whatever is
live right now (music, a timer, Claude working, a meeting) comes first.

## Live Activities from anything
Apps, scripts and Shortcuts can put something in progress on the island: a build, a delivery, a bus.
```sh
scripts/island-activity start bus "Bus 42" "Arrives at Main St" --ends 8m --symbol bus.fill --tint orange
scripts/island-activity update build --progress 0.6 --subtitle "Linking"
scripts/island-activity end bus "Arrived"
```
Or open a link: `dynamicisland://start?id=bus&title=Bus%2042&ends=480` (`update`, `end`, `clear`).

## Install
Requirements: a Mac with macOS 14 or later and Xcode 16 (or the Swift 6 toolchain).
```sh
git clone https://github.com/sami3kom/dynamic-island.git
cd dynamic-island
scripts/build-app.sh --install      # builds Launchable/Dynamic Island.app and opens it
```
- On first launch macOS asks for **Calendar** (meetings) and **Accessibility** (to take over the volume
  and brightness keys). Quit the app and the macOS volume box comes back by itself.
- Optional, so permissions survive rebuilds: run `scripts/make-signing-identity.sh` once.
- Launch at login and every module can be turned on or off in Settings.

### Connect Claude Code
Settings, **Claude Code**, **Connect to Claude Code**. Or from a terminal:
```sh
"Launchable/Dynamic Island.app/Contents/MacOS/DynamicIsland" --claude-connect
```
This adds two entries to `~/.claude/settings.json`, both handled by the app itself (no script, no Python):
- a **status line** that saves your plan limits for the island, then runs your own status line as before;
- a **permission hook** that sends Claude's permission prompts and questions to the island. Pick
  **Terminal** to answer there instead. When the island isn't running, the terminal asks as usual.

Your settings are backed up once as `settings.json.bak-dynamic-island`. Turn the switch off (or run
`--claude-disconnect`) to remove both and get your own status line back. New chats pick up the change.
`scripts/claude-live-test.command` opens a short test chat to try it.

## Privacy
Everything stays on your Mac. The island reads local state only: macOS media and battery info, your
calendar, and Claude Code's own files in `~/.claude`. The one network request is for song lyrics
(LRCLIB, title, artist and length only), and it can be turned off.

## Develop
```sh
swift build && .build/debug/DynamicIsland
swift scripts/island.swift expand            # open the island
swift scripts/island.swift page claude       # jump to a card
swift scripts/island.swift volumehud         # show a banner
```
Debug builds use their own bundle ID, so testing never touches the installed app's permissions.
`scripts/island.swift` lists every test hook.

```
Sources/DynamicIsland/
  App/       entry point, app delegate, Settings window
  Core/      design and motion tokens, notch detection, settings
  Engine/    the island: state machine, morphing shape, hover and click-through, transitions
  Modules/   one folder per card: NowPlaying, ClaudeCode, Calendar, Timer, Shelf, Mirror, Battery...
```

## Roadmap
- Click through the collapsed island to the menu bar items behind it
- Several downloads at once
- A gooey Metal morph between states
- Developer ID signing and notarization, for a downloadable release

## Credits
- Notch geometry adapted from [DynamicNotchKit](https://github.com/MrKai77/DynamicNotchKit) (MIT).
- Claude Code reading and sound cues ported from [Claude Island](https://github.com/MedRu/claude-island) (MIT).
- Now Playing through [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) (BSD-3).
- Ideas (no code) from boring.notch and Atoll.

Full license texts are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
Not affiliated with Apple, Spotify or Anthropic.

## License
[MIT](LICENSE). In short: anyone can use, copy, change, share and even sell this code, for free,
as long as they keep the copyright notice and the license text with it. It comes as is, with no
warranty. The bundled third-party parts keep their own licenses (MIT and BSD-3, both just as permissive).
