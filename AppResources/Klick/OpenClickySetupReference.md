# Klick setup reference

Klick is a macOS menu-bar assistant. Click the menu-bar icon to open the notch panel; the gear icon at the top right of the main panel opens Settings. Settings has six tabs: Basic, Appearance, Models, Agents, Integrations, System.

## First-run setup

1. Permissions — Settings → System → Core permissions: Accessibility, Screen Recording and Microphone are needed for screen context, pointing, typing and voice; Speech Recognition for Mac speech. Optional rows: Screen Content, Camera, Full Disk Access, System Events Automation. Settings → System → Control other apps allows clicking and typing in other apps. Each row shows its status and opens or requests the matching macOS Privacy & Security permission.
2. Main model — Settings → Models → Main model: Cloud (OpenAI, DeepSeek or any OpenAI-compatible server; set Base URL, Model ID and API key under Settings → Models → Cloud endpoint) or Local (Ollama, OMLX or another local server; set Base URL and Model ID under Settings → Models → Local endpoint, API key optional).
3. Reasoning effort — Settings → Models → Reasoning effort: how much the model thinks before it answers (for models that support it).
4. Voice — Settings → Models: Voice — speak (TTS) and Voice — listen (STT) are chosen separately: cloud provider, local MLX voice server, custom local or cloud endpoint, or the Mac's own voice (Mac voice) and speech recognition (Mac speech). Settings → Basic → Voice route shows the chain Listen, Think, Speak.
5. Voice controls — Settings → Basic → Voice controls: push-to-talk, wake word phrase, answer mode (Klick answers), Klick volume, captions and Restart tutorial (guided tour).
6. Harness — optional, Settings → Agents: Klick detects installed coding harnesses (Claude Code, Codex, Antigravity, Gemini CLI, Aider, OpenCode, Cursor Agent) and lists detected CLI harnesses under Settings → Agents → Installed harnesses so you can connect or disconnect one with a single click. Without the bundled Codex runtime or a connected CLI harness, Klick works in API mode with its built-in tool loop. Agent Mode has its own working directory (Settings → Agents → Agent Mode).

## Where settings live

API keys are stored in the macOS Keychain, all other settings in the app's user defaults; there is no account and no cloud sync. App data lives in ~/Library/Application Support/Klick.

## Common problems

- No answer or an auth error: check the main model, its API key and endpoint under Settings → Models.
- Klick does not see, point at or click the screen: grant Accessibility and Screen Recording under Settings → System → Core permissions.
- Voice input not recognized: grant Microphone and Speech Recognition, and pick a listening model under Settings → Models → Voice — listen (STT).
- No spoken reply: pick a speaking model under Settings → Models → Voice — speak (TTS) and check Klick volume under Settings → Basic → Voice controls.
