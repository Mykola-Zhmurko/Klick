# Klick

**Talk to your Mac. It sees your screen, points at the right spot and gets things done — with your own models, on your own machine.**

Klick is a native macOS assistant that lives in the menu bar. Press a key, speak or type: Klick looks at the screen, explains what is on it, points at the button you mean and can run longer tasks as an agent. Think of it as Skydive from ChatGPT — but open, with any model you like and full control in your hands.

## What it does

- Push-to-talk: ask out loud or dictate text, Klick answers out loud
- Screen-aware answers: it sees the screen you are working on
- A second cursor that points at the element it means
- Real work: files, shell, browser, GitHub via MCP, native computer use as a fallback
- Results as answers, reports, PDFs, DOCX, spreadsheets and images

## Screenshots

![Ask Klick](docs/screenshots/ask-klick.png)

*Ask from anywhere — type or speak.*

![Chat](docs/screenshots/chat-home.png)

*Voice, Ask, Chat and the menu-bar window — every conversation in one place.*

![Settings → Appearance](docs/screenshots/settings-appearance.png)

*Cursor buddy, accent color and pets.*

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

## License

MIT.

## Based on these two open-source repos

- https://github.com/jasonkneen/openclicky
- https://github.com/farzaa/clicky

Built on OpenClicky by Jason Kneen, inspired by Clicky by Farza.
