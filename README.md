# Klick

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Latest release](https://img.shields.io/github/v/release/Mykola-Zhmurko/Klick?label=release)](https://github.com/Mykola-Zhmurko/Klick/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/Mykola-Zhmurko/Klick/total?label=downloads)](https://github.com/Mykola-Zhmurko/Klick/releases)
![macOS 14.2 or later](https://img.shields.io/badge/macOS-14.2%2B-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-black?logo=apple)

**Talk to your Mac. It sees your screen, points at the right spot and gets things done — with your own models, on your own machine.**

Klick is a native macOS assistant that lives in the menu bar. Press a key, speak or type: Klick looks at the screen, explains what is on it, points at the button you mean and can run longer tasks as an agent. Think of it as Skydive from ChatGPT — but open, with any model you like and full control in your hands.

## Install

- Download the DMG from the [Releases page](https://github.com/Mykola-Zhmurko/Klick/releases/latest) (`OpenClicky.dmg`), drag Klick to Applications and open it once.
- Or build it yourself: [Build and run](#build-and-run).

The first open of the DMG needs a right-click → Open (or System Settings → Privacy & Security → Open Anyway), because the app is not signed with an Apple Developer ID yet.

Download only from the [Releases page](https://github.com/Mykola-Zhmurko/Klick/releases) or build from this repository — other copies are not official.

## What it does

- Push-to-talk: ask out loud or dictate text, Klick answers out loud
- Screen-aware answers: it sees the screen you are working on
- A second cursor that points at the element it means
- Real work: files, shell, browser, GitHub via MCP, native computer use as a fallback
- Results as answers, reports, PDFs, DOCX, spreadsheets and images

## Screenshots

![Ask Klick](docs/screenshots/ask-klick.png)

*Ask from anywhere — type or speak.*

![Ask Klick focused in the app](docs/screenshots/ask-klick-focused.png)

*Focused in the app you are in — Klick asks about Telegram while you chat there.*

![Chat](docs/screenshots/chat-home.png)

*Voice, Ask, Chat and the menu-bar window — every conversation in one place.*

![Settings → Basic](docs/screenshots/settings-basic.png)

*Voice route, push to talk and app control.*

## Any model — cloud, local, or the Mac itself

All set in Settings → Models, and only the one you pick is used:

- **Cloud:** OpenAI, Anthropic, Gemini, Deepgram — with your own API key or any OpenAI-compatible endpoint (e.g. DeepSeek)
- **Local:** models on your own Mac (MLX, Ollama or another local server) — no API key, nothing leaves the machine; Apple's on-device model works too
- **Mac voice & Mac speech:** built-in macOS text-to-speech and speech recognition as options for speaking and listening — no server, no API key, no internet

## Works with your harness

Claude Code, Codex, Antigravity, Gemini CLI, Aider, OpenCode, Cursor Agent — Klick uses whatever is installed on the Mac. No harness? Then Klick still works in API mode.

## Native macOS, full control

- Real macOS app (Swift/SwiftUI): menu bar, notch, shortcuts, permissions
- Keys and settings stay on your Mac — no account, no cloud sync
- You decide the model, voice, speech recognition and harness

## Requirements

- macOS 14.2 or newer, Apple Silicon
- Xcode with the macOS SDK and a signing team
- Your own API keys, kept outside the repository (only for cloud models)

## Build and run

```sh
open cursor-buddy.xcodeproj
```

In Xcode: pick the `cursor-buddy` scheme, set your signing team, press `Cmd+R`, and grant Accessibility, Microphone and Screen Recording when macOS asks. Build from Xcode, not `xcodebuild` — macOS ties those permissions to the signed app, and command-line builds cause permission loops.

## Klick compared

|  | Klick | Freefall | OpenAI Skydive | HeyClicky |
| --- | --- | --- | --- | --- |
| Open source | Yes, MIT | Yes, MIT | No | No |
| Models | Any: OpenAI, Anthropic, Gemini, OpenRouter, local | Any | OpenAI only | Chosen by the vendor |
| Platforms | macOS | macOS, Windows and Linux (preview) | macOS | macOS and Windows |
| Price | Free, you pay your model usage | Free, you pay your model usage | ChatGPT Pro, from $100 a month | Free tier, $20 and $100 plans |

Details for other products as of December 2026.

## FAQ

**Is Klick free?** Yes. MIT license — you only pay for the model you pick (or nothing with a local model).

**Do I need a ChatGPT subscription?** No. Klick works with your own API key or a local model — or with the harness you already use (Claude Code, Codex, Gemini CLI and more).

**Can it run fully local?** Yes: local models on your Mac (MLX, Ollama or another local server), macOS speech and the Mac voice — no API key, nothing leaves the machine.

**Which models can I use?** Any. Main model, speaking (TTS) and listening (STT) are set separately — cloud, local, or the Mac itself.

**What leaves my Mac?** Only what is sent to the provider you chose — keys and settings stay on the Mac, no account, no cloud sync.

## License

MIT.

## Based on these two open-source repos

- https://github.com/jasonkneen/openclicky
- https://github.com/farzaa/clicky

Built on OpenClicky by Jason Kneen, inspired by Clicky by Farza.
