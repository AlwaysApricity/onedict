# 一典 Onedict

**English** · [简体中文](README.zh-CN.md)

![License](https://img.shields.io/badge/license-Apache--2.0-blue) ![Platform](https://img.shields.io/badge/macOS-13%2B-black) ![Version](https://img.shields.io/badge/version-1.0.0-green)

> A quiet, beautiful, blazing-fast dictionary for macOS.

Onedict is a native macOS dictionary app. It loads your **local MDX/MDD dictionary files** and gives you a fast, elegant lookup experience — with global text-selection lookup, favorites, history, Wikipedia, and pronunciation. Everything stays on your Mac.

Its guiding idea is simple: **simple is beautiful**, and **typography is the interface**. The dictionary content is the most beautiful material; design's whole job is to give the words a quiet, precise stage — and then disappear.

## Screenshots

> _Add screenshots here — the two-column main window, the ⌥D selection HUD (light & dark), and the capsule navigation._

## Features

- **Aggregated lookup** — multiple dictionaries on one page in your own order, with a sticky capsule bar for one-tap jumps. Wildcards (`* ?`), lemmatization, and fuzzy "did you mean" matches.
- **Global selection lookup (⌥D)** — select text in any app (browser, PDF, e-book) and a definition HUD pops up next to your cursor. The hotkey is rebindable.
- **Beautiful reading** — a native serif headword header, per-dictionary CSS isolation (Shadow DOM) so dictionaries never leak styles into each other, and a distraction-free reading mode.
- **Dark mode** — smart-inverts light-only dictionaries into a legible dark theme (toggle off for native colors on a soft off-white page).
- **Wikipedia** — Chinese / English Wikipedia appended as an online source, cached, and hidden when offline.
- **Pronunciation** — real audio embedded in the MDD when available, otherwise system TTS.
- **Favorites & history** — one-tap save, revisit by Today / Yesterday / Earlier. Stored only on your Mac.
- **Menu-bar mini search** and a system **Services** entry.

## What Onedict deliberately does *not* do

No flashcards, no translation, no AI assistant, no dictionary store, no accounts, no cloud sync, no ads. These "nots" are part of the design.

## Requirements

- macOS 13 (Ventura) or later
- Your own `.mdx` / `.mdd` dictionary files (Onedict ships **no** dictionary content)

## Install

1. Download the latest `.dmg` from the [Releases](../../releases) page.
2. Drag **一典 Onedict** into your Applications folder and open it.
3. For global selection lookup (⌥D), grant Accessibility permission when prompted (System Settings → Privacy & Security → Accessibility). This is required for any global-hotkey app.

## Build from source

Requirements: **Rust** (stable), **Xcode 15+**, and **XcodeGen** (`brew install xcodegen`).

```sh
git clone https://github.com/dososo/onedict.git
cd onedict/macos/Onedict
./build-app.sh                 # builds the Rust core → xcframework → the app
open .build/xcode/Build/Products/Debug/Onedict.app
```

The platform-independent Rust core lives in [`core/`](core/); the native macOS shell in [`macos/`](macos/).

## Dictionaries

Onedict reads the **MDX/MDD** files common in the dictionary-hobbyist community — bring your own. Onedict does not distribute, bundle, or host any dictionary content; you are responsible for the dictionaries you load.

## Privacy

All data — the dictionary index, favorites, and history — is stored only on your Mac at `~/Library/Application Support/Onedict/`. No account, no telemetry, never uploaded. Only when you enable Wikipedia does the app request summaries from Wikipedia (which you can turn off in Settings).

## License

[Apache License 2.0](LICENSE) © 2026 爆裂队长NEXT (BLCaptain)

The MDX/MDD parsing core is an independent, clean-room implementation of the file format (the format itself is not copyrightable) and contains no third-party dictionary content.

## Author

**爆裂队长NEXT (BLCaptain)**

- X / Twitter: [@thinkszyg](https://x.com/thinkszyg)
- GitHub: [dososo](https://github.com/dososo)
- Email: blteam2026@outlook.com
