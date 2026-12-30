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

## Setup

1. Open Klick from the menu bar and grant Accessibility, Screen Recording, Microphone and Speech Recognition under Settings → System → Core permissions.
2. Settings → Models: pick the main model — a cloud provider or any OpenAI-compatible endpoint with your own API key, or a local model (MLX, Ollama or another local server). Set Voice — speak (TTS) and Voice — listen (STT) separately: cloud, local, or the Mac's own voice and speech recognition.
3. Optional, Settings → Agents: Agent Mode, chat HUD, sidebar, Automations and MCP servers need a harness (Claude Code, Codex, Antigravity, Gemini CLI, Aider, OpenCode, Cursor Agent). Without one Klick works in API mode.
4. Settings → Basic → Voice controls: push-to-talk, wake word, answer mode and captions. Keys stay in the macOS Keychain; app data lives in `~/Library/Application Support/Klick`.

## What it does

- Push-to-talk: ask out loud or dictate text, Klick answers out loud
- Screen-aware answers: it sees the screen you are working on
- A second cursor that points at the element it means
- Real work: files, shell, browser, GitHub via MCP, native computer use as a fallback
- Results as answers, reports, PDFs, DOCX, spreadsheets and images

## Project structure

```
Klick/
├── cursor-buddy/                 # main app target (Swift + SwiftUI)
│   ├── cursor_buddyApp.swift     app entry, lifecycle, menu bar
│   ├── CompanionManager*.swift   central facade, delegates to the coordinators below
│   ├── VoiceRouter.swift         voice routing + provider dispatch
│   ├── ScreenContextCoordinator.swift   screenshots, screen + window context
│   ├── ComputerUseCoordinator.swift     pointing, clicking, typing
│   ├── AgentOrchestrator.swift   background agent sessions
│   ├── ExternalControlBridge.swift      local HTTP bridge for automations
│   ├── CompanionPersistence.swift       settings + state persistence
│   ├── CompanionChatLog.swift           chat and voice transcript log
│   ├── CompanionPermissionsCoordinator.swift  permission prompts
│   ├── CompanionCaptionCoordinator.swift      captions
│   ├── KlickUpdateChecker.swift  update check against GitHub Releases
│   ├── Codex*.swift, Claude*.swift, *Provider.swift   harness + model clients
│   ├── *Window*.swift, OverlayWindow.swift, *View*.swift  windows and UI
│   └── ...
├── Packages/                     # local SwiftPM packages
│   ├── OCCore/                   models, settings, theme, shared state
│   ├── OCUI/                     design system, reusable views
│   ├── OCBrowser/                embedded browser workspace + browser agent
│   ├── OCComputerUseCore/        computer-use core: screens, AX, coordinates
│   ├── OCAudioCore/              audio capture and playback helpers
│   ├── OCMemory/                 memory store
│   ├── OCMarkdown/               markdown rendering
│   ├── OCAutomation/             automation primitives
│   ├── OCFoundation/             low-level shared helpers
│   └── OC3D/                     3D generation helpers
├── KlickWidgets/                 WidgetKit extension
├── AppResources/Klick/           bundled resources: prompts (SOUL.md, AGENTS.md),
│                                 skills, harness templates, computer-use runtime,
│                                 Claude Agent SDK bridge
├── cursor-buddyTests/            unit tests
├── cursor-buddyUITests/          UI tests
├── cursor-buddy.xcodeproj        Xcode project (scheme: cursor-buddy)
├── docs/                         docs and screenshots
└── skills/, scripts/, examples/  development helpers
```

How a request flows:

```mermaid
flowchart LR
    subgraph Input
        direction TB
        A1["Hotkey / push-to-talk"]
        A2["Wake word"]
        A3["Chat & notch UI"]
        A4["Automations / local HTTP bridge"]
    end

    subgraph App["cursor-buddy (app target)"]
        CM["CompanionManager<br/>central facade"]
        VR["VoiceRouter"]
        SC["ScreenContextCoordinator"]
        CU["ComputerUseCoordinator"]
        AO["AgentOrchestrator"]
        UP["KlickUpdateChecker"]
    end

    subgraph Engines["Models, engines & harnesses"]
        direction TB
        E1["Speech: TTS / STT<br/>Apple · cloud · local"]
        E2["Models: Apple on-device<br/>Claude · OpenAI · Deepgram · local"]
        E3["Harness CLIs<br/>Claude Code · Codex · …"]
        E4["Screen capture + Accessibility<br/>OCComputerUseCore"]
    end

    A1 & A2 & A3 & A4 --> CM
    CM --> VR --> E1 & E2
    CM --> SC --> E4
    CM --> CU --> E4
    CM --> AO --> E3
    CM --> UP
```

Where to look first: `cursor-buddy/cursor_buddyApp.swift` for startup, `CompanionManager.swift` for the main entry points, and one coordinator file at a time for the actual behaviour. The Xcode scheme is `cursor-buddy`; the product is named Klick.

## Screenshots

![Ask Klick](docs/screenshots/ask-klick.png)

*Ask from anywhere — type or speak.*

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
| Native UI | Yes — Swift/SwiftUI, menu bar, notch, shortcuts | — | Yes — macOS app | — |
| Models | Any: OpenAI, Anthropic, Gemini, OpenRouter, local | Any | OpenAI only | Chosen by the vendor |
| Your own harness | Claude Code, Codex, Gemini CLI, Aider, OpenCode, Cursor Agent | — | No | No |
| Local voice and speech | Yes — the Mac's own voice and speech, or local models | — | No | No |
| Platforms | macOS | macOS, Windows and Linux (preview) | macOS | macOS and Windows |
| Account | None — keys and settings stay on the Mac | — | ChatGPT Pro | — |
| Price | Free, you pay your model usage | Free, you pay your model usage | ChatGPT Pro, from $100 a month | Free tier, $20 and $100 plans |

Details for other products as of December 2026. `—` means not offered or not documented.

What Klick adds on top of the other open-source option: a native Swift/SwiftUI app (menu bar, notch, shortcuts, no web wrapper), the Mac's own voice and speech or local models for a fully local setup, your existing harnesses (Claude Code, Codex, Gemini CLI and more) instead of only one, background agent sessions, MCP servers, and built-in update checking.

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
