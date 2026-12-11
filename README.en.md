<div align="center">

<img src="assets/logo.png" width="116" alt="Onedict" />

# 一典 Onedict

[简体中文](README.md) · **English**

A quiet, beautiful, blazing-fast dictionary for macOS.

[![License](https://img.shields.io/badge/License-Apache%202.0-C7442E.svg)](LICENSE)
[![macOS](https://img.shields.io/badge/macOS-13%2B-222220.svg)](#install)
[![Universal](https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-2E6B4F.svg)](#install)
[![Notarized](https://img.shields.io/badge/Apple-Notarized-222220.svg)](#install)
[![Version](https://img.shields.io/badge/version-1.0.0-8A8378.svg)](https://github.com/dososo/onedict/releases/latest)
[![Built with](https://img.shields.io/badge/Swift%20%2B%20Rust-D98E3A.svg)](#tech-stack--architecture)

</div>

> Load your local **MDX / MDD** dictionaries and look words up — fast and gorgeous — with global text-selection lookup, Wikipedia as a source, and system pronunciation. It does one thing: looking up a word, done quietly and beautifully.

<div align="center">
  <video src="https://github.com/user-attachments/assets/087f4a54-6a96-4b6b-80c8-5e53148aca16" controls playsinline width="82%"></video>
  <br><sub><b>▶ Onedict intro</b> · 54s &nbsp;·&nbsp; 📱 no player in the mobile app? Watch on the <a href="https://dososo.github.io/onedict/">online page</a> (video + all screenshots)</sub>
</div>

---

## What Onedict is

Onedict is a **native macOS dictionary app**. It loads your local MDX/MDD dictionary files and gives you a fast, elegant lookup experience — with Wikipedia as an online source, global text-selection lookup, favorites, history, and pronunciation. **Everything stays on your Mac.**

It is **not** a flashcard app, **not** a translator, **not** an AI study assistant, and **not** a dictionary store — those "nots" are part of its constitution.

## Why Onedict

Dictionary apps today are either bloated and sluggish, stuck in a past decade of design, or turn "looking up a word" into a hobbyist's configuration game.

Onedict believes one thing: **simple is beautiful**. Every feature has to first answer "can we leave it out?" **Typography is the interface** — the dictionary content is the most beautiful material; design's whole job is to give the words a quiet, precise, breathing stage, then disappear.

## A look around

<div align="center">
  <img src="assets/screenshots/home.png" width="90%" alt="A quiet start" />
  <br><sub><b>A quiet start</b> — just type, or select text in any app and press <code>⌃D</code>; the left column holds your recent lookups</sub>
</div>

<br>

<div align="center">
  <img src="assets/screenshots/lookup.png" width="90%" alt="Aggregated lookup" />
  <br><sub><b>Aggregated lookup</b> — many dictionaries on one page, a sticky capsule bar for one-tap jumps; neighboring words on the left, like flipping a paper dictionary</sub>
</div>

<br>

<div align="center">
  <img src="assets/screenshots/selection-popup.png" width="90%" alt="Global selection lookup" />
  <br><sub><b>Global selection lookup</b> — select text in a browser / PDF / e-book and a definition pops up next to your cursor; your clipboard is restored afterward, seamlessly</sub>
</div>

<br>

<div align="center">
  <img src="assets/screenshots/dictionaries.png" width="90%" alt="Your dictionary library" />
  <br><sub><b>Your dictionary library</b> — drag to reorder = priority order for results; drop a <code>.mdx</code> anywhere on the window to import</sub>
</div>

<br>

<div align="center">
  <img src="assets/screenshots/settings.png" width="90%" alt="Restrained settings" />
  <br><sub><b>Restrained settings</b> — light/dark, entry font size, the selection hotkey, Wikipedia sources; everything you need, nothing you don't</sub>
</div>

## Features

- **Aggregated lookup** — multiple dictionaries on one page in your own order, with a sticky capsule bar for one-tap jumps. Wildcards (`* ?`), lemmatization, and fuzzy "did you mean" matches.
- **Two-column reading** — candidates / neighboring words on the left, the entry on the right; `⌘⇧L` collapses into a distraction-free reading mode. Each dictionary's CSS is isolated with a Shadow DOM, so styles never leak between them.
- **Global selection lookup (`⌃D`)** — look up selected text in any app. It reads the selection via Accessibility first, falls back to a simulated `⌘C`, and **restores your clipboard afterward**. The hotkey is rebindable.
- **Wikipedia** — Chinese / English Wikipedia appended at the end of an entry, cached for 7 days, hidden when offline or on timeout.
- **Pronunciation** — real audio embedded in the MDD when available (MP3 / WAV / AAC and Ogg Speex), otherwise system TTS; English/Chinese voice auto-picked from the headword (`⌘P`).
- **Favorites & history** — one-tap save, revisit by Today / Yesterday / Earlier. History is de-duplicated and **stored only on your Mac**.
- **Optional import copy** — on import you can copy a dictionary into Onedict's own library, after which the originals can be deleted; skip it and only the path is recorded.
- **Menu-bar mini search** and a system **Services** lookup entry.

## Keyboard shortcuts

| Shortcut | Action | | Shortcut | Action |
|---|---|---|---|---|
| `⌃D` | Global selection lookup | | `⌘S` | Favorite / unfavorite |
| `⌘F` / type | Focus the search box | | `⌘Y` | History |
| `↑` `↓` `↵` | Move / open candidate | | `⌘⇧F` | Favorites list |
| `⌘P` | Pronounce | | `⌘⇧L` | Collapse the left column |
| `⌘1`…`9` | Jump to the n-th dictionary | | `⌘,` | Settings |
| `⌘[` / `⌘]` | Back / forward | | `⌘O` | Import dictionaries |

## Install

> **Requirements**: macOS 13 (Ventura) or later · native on both Apple Silicon and Intel

1. Download the latest `Onedict-1.0.0-universal.dmg` from [**Releases**](https://github.com/dososo/onedict/releases/latest).
2. Open the DMG, drag **一典 (Onedict)** into your **Applications** folder, and launch it.
3. For global selection lookup (`⌃D`), grant permission when prompted under **System Settings → Privacy & Security → Accessibility** — every global-hotkey app needs this.

**Universal binary**: one download runs natively on Apple Silicon and Intel Macs. Both the app and the DMG are **Apple-notarized (Developer ID) and stapled**, so they open on a double-click without a Gatekeeper prompt.

## Bring your own dictionaries · What are MDX / MDD?

MDX / MDD is the dictionary file format common in the dictionary-hobbyist community; Oxford, Longman, Merriam-Webster and others circulate in it. **MDX** holds the entry text, **MDD** holds images / audio (put a same-named `.mdd` next to the `.mdx` to auto-associate).

Onedict **only reads your local files; it does not distribute, bundle, or host any dictionary content.** Which dictionaries you load, and whether you're entitled to use them, is on you. The dictionaries in the screenshots are the author's own setup and are not shipped with Onedict.

## Privacy

All data — the dictionary index, favorites, and history — is stored only on your Mac at `~/Library/Application Support/Onedict/`. **Never uploaded, no account, no telemetry.** Only when you enable Wikipedia does the app request summaries from Wikipedia (which you can turn off in Settings).

## Build from source

Requires **Xcode 15+**, **XcodeGen** (`brew install xcodegen`), and **Rust**.

```sh
git clone https://github.com/dososo/onedict.git
cd onedict/macos/Onedict
./build-app.sh     # builds the Rust core → xcframework → app, output in .build/xcode/…/Onedict.app
```

To build a **universal binary (arm64 + Intel)** you need rustup to provide the x86_64 std library (Homebrew's `rust` ships only the host arch):

```sh
# one-time: install rustup and add both Apple targets
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
rustup target add aarch64-apple-darwin x86_64-apple-darwin
# build-xcframework.sh then emits a universal static lib; build the app with ARCHS="arm64 x86_64"
```

The platform-independent Rust core lives in [`core/`](core/); the native macOS shell in [`macos/`](macos/).

## Tech stack & architecture

- **Rust core** ([`core/`](core/)) — MDX/MDD parsing, SQLite index, aggregated query, Wikipedia client. Platform-independent, fully offline, independently testable.
- **SwiftUI app** ([`macos/`](macos/)) — the native shell, two-column reading, global selection lookup, menu-bar and Services integration.
- **UniFFI bridge** — the Rust core is compiled into a universal static library (`OnedictCore.xcframework`) and called through auto-generated Swift bindings: single source of truth, no extra runtime dependency.

## License

[Apache License 2.0](LICENSE) © 2026 爆裂队长 NEXT (BLCaptain)

The MDX/MDD parsing core is an independent, clean-room implementation of the file format (the format itself is not copyrightable) and contains no third-party dictionary content.

## Author

**爆裂队长 NEXT (BLCaptain)**

- GitHub: [dososo](https://github.com/dososo)
- X: [@thinkszyg](https://x.com/thinkszyg)
- Email: blteam2026@outlook.com

<div align="center"><sub>© 2026 爆裂队长 NEXT · 一典 Onedict — simple is beautiful.</sub></div>
