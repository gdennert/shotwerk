# Shotwerk

The screenshot tool for the Mac, modeled on [Greenshot](https://getgreenshot.org): capture a region,
a window or the whole screen, annotate it in a fast editor and send it wherever it needs to go.
Native Swift app for macOS 15 or later on Apple silicon.

⬇️ **[Download Shotwerk 1.0 (DMG)](releases/Shotwerk-1.0.dmg)** – signed and notarized by Apple.

📘 **[Download the user manual (PDF)](docs/Shotwerk-Manual.pdf)** – with screenshots and an explanation of every feature.

![The Shotwerk image editor](docs/images/editor.png)

## Features

- **Region, window, full screen** and **last region** – each with its own global shortcut
  (default ⌥⇧4 / ⌥⇧5 / ⌥⇧3 / ⌥⇧6, function keys such as F13 work too)
- Freeze-frame region selection with magnifier, pixel-exact size display and window detection
- Destinations: image editor, clipboard, save directly, save as, print, open with, share –
  or a menu after every capture
- **Image editor** with rectangle, ellipse, line, arrow, freehand, text, speech bubble, counter,
  highlighter, obfuscation (pixelate/blur) and crop – every object stays editable
- Effects: drop shadow, torn edges, border, grayscale, invert, rotate, resize, auto crop
- Automatic file names with placeholders (`${YYYY}`, `${title}`, `${NUM}` …), PNG/JPEG/TIFF/HEIC
- Control via URLs (`open shotwerk://region`) for Shortcuts, Raycast, Stream Deck …
- English and German user interface, language selectable in the settings

## Installation

With [Homebrew](https://brew.sh):

```bash
brew trust --cask gdennert/tap/shotwerk && brew install --cask gdennert/tap/shotwerk
```

Newer Homebrew versions only load casks from third-party taps after `brew trust`.

Updates: `brew upgrade --cask shotwerk`. Or install manually:

1. Open `Shotwerk-1.0.dmg` and drag **Shotwerk** onto **Applications**.
2. Start Shotwerk – it lives in the menu bar.
3. The first capture asks for **Screen Recording** permission
   (*System Settings › Privacy & Security › Screen & System Audio Recording*), then restart Shotwerk.

## Project layout

| Folder | Contents |
|---|---|
| `App/` | Swift sources: capture (ScreenCaptureKit), region selection, editor, settings |
| `Resources/` | App icon, string catalogs (`Localizable.xcstrings`, `InfoPlist.xcstrings`) |
| `project.yml` | XcodeGen project definition (the Xcode project is generated from it) |
| `scripts/install.sh` | Build a release, install it to /Applications and start it |
| `scripts/release.sh` | Build, sign, notarize and package the DMG |
| `scripts/update-cask.sh` | Update the Homebrew cask to the current DMG |
| `docs/manual/` | Source of the PDF manual |

## Building

Requirements: Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`),
an Apple developer account (team in `project.yml`).

```bash
./scripts/install.sh
```

## Building a release

```bash
./scripts/release.sh               # → releases/Shotwerk-<version>.dmg
```

Then publish the DMG as a GitHub release (tag `v<version>`) and update the Homebrew cask in
[gdennert/homebrew-tap](https://github.com/gdennert/homebrew-tap):

```bash
./scripts/update-cask.sh
```

`release.sh` builds the manual and a release, signs it with *Developer ID*, packs the app, a link to Applications
and the manual into a DMG, has it notarized by Apple and copies it to `releases/`. The version comes
from `MARKETING_VERSION` in `project.yml`. Notarization needs a keychain profile once
(app-specific password from appleid.apple.com):

```bash
xcrun notarytool store-credentials kadrumo-notary --apple-id <Apple ID> --team-id C2389YN677
```

## Rebuilding the manual

```bash
python3 docs/manual/build.py
```

Creates `docs/Shotwerk-Manual.pdf` from `docs/manual/build.py` and the screenshots in `docs/images`
(needs Google Chrome). The screenshots show a fictitious dashboard (`docs/manual/demo.html`).

## Localization

German is the source language of the string catalog (the German texts are the keys); English is the
development language and fallback. After adding texts: build, then run
`xcrun xcstringstool sync Resources/Localizable.xcstrings --stringsdata <*.stringsdata from the build>`
and add the English translations.

Shotwerk is an independent implementation inspired by Greenshot; it contains no Greenshot code.

## License

Copyright © 2026 Guido Dennert

Shotwerk is free software: you can redistribute it and/or modify it under the terms of the
[GNU General Public License](LICENSE) as published by the Free Software Foundation, either version 3
of the License, or (at your option) any later version. It is distributed in the hope that it will be
useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR
A PARTICULAR PURPOSE.
