# dynamic-island

iPhone-style Dynamic Island for the Mac notch — **skeleton (step 1: engine only)**.

Two styles:
| Style | Looks like | Used on |
|---|---|---|
| `notch` | iPhone 13 notch: glued to the top edge, concave shoulders, rounded bottom | MacBooks with a notch |
| `island` | iPhone 14 Pro+ Dynamic Island: detached floating capsule | Macs / displays without a notch |
| `auto` | picks one per screen | default |

States (same as iPhone): `collapsed` → `compact` (content left/right of the notch) → `expanded` (hover/click).

## Run
```sh
swift build && .build/debug/DynamicIsland
# or: open Package.swift   (Xcode)
```
A capsule icon appears in the menu bar: switch style, toggle the demo activity
(compact state), force expand, quit. Hover the notch to expand.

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
3. Polish: hide in full-screen apps, multi-display, gooey Metal morph, launch at login.
