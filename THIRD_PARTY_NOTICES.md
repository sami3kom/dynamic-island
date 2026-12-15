# Third-party notices

## Claude Island — MIT License
https://github.com/MedRu/claude-island

Ported to Swift in this project: how Claude Code chats are read from Claude Code's
local files (session status, transcript title / tool / context, plan limits) in
`Modules/ClaudeCode/`, and its synthesised sound cues (`ClaudeSounds.swift`).

```
MIT License

Copyright (c) 2026 Mohamed HAMANA

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## DynamicNotchKit — MIT License
https://github.com/MrKai77/DynamicNotchKit

Adapted in this project: notch detection math (`Core/ScreenGeometry.swift`) and
the notch path with concave shoulders (`Engine/IslandShape.swift`).

```
MIT License

Copyright (c) 2025 Kai Azim

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## mediaremote-adapter — BSD 3-Clause License
https://github.com/ungive/mediaremote-adapter — © 2025 Jonas van den Berg and contributors

Built from source and vendored in `Vendor/MediaRemoteAdapter/` (framework, Perl
script, test client). Full license text: `Vendor/MediaRemoteAdapter/LICENSE`.
Used by `Modules/NowPlaying/MediaRemoteBridge.swift` to read Now Playing info on
macOS 15.4+ (runs under Apple-signed `/usr/bin/perl`, which is entitled to MediaRemote).
