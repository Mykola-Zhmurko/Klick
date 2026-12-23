# OpenClicky Agent Instructions

## Non-Negotiable Rules

1. Check model validity before making assumptions about current model releases or identifiers.
2. Never use emoji unless the user explicitly asks for them.
3. Do not run `xcodebuild` from the terminal. Use Xcode for app builds and permission testing.
4. Do not rename the legacy `cursor-buddy` project folder or scheme unless the user explicitly asks.

## Overview

OpenClicky is a macOS menu-bar companion app by Jason Kneen. It uses SwiftUI with AppKit bridging for a custom floating panel, cursor overlay, Agent Mode dashboard, and macOS permission flows.

The product identity is OpenClicky:

- Bundle identifier: `com.jkneen.openclicky`
- Display name: `OpenClicky`
- Copyright: Jason Kneen

## Architecture

- App type: menu-bar app using `LSUIElement=true`
- Frameworks: SwiftUI, AppKit, AVFoundation, ScreenCaptureKit
- Pattern: `@MainActor` state orchestration with observable SwiftUI views
- Voice input: push-to-talk via a global CGEvent tap and pluggable transcription providers
- Voice response: Claude through Anthropic API-key configuration
- Text-to-speech: ElevenLabs through local key configuration
- Screen context: ScreenCaptureKit screenshots when the user invokes help
- Agent Mode: bundled Codex runtime and OpenClicky resource pack in `AppResources/OpenClicky`

## Key Files

- `cursor-buddy/cursor_buddyApp.swift`: app entry point and delegate hookup.
- `cursor-buddy/CompanionManager.swift`: central app state machine for voice, screen capture, Claude, TTS, overlay, settings, and Agent Mode.
- `cursor-buddy/MenuBarPanelManager.swift`: menu-bar item and floating panel lifecycle.
- `cursor-buddy/CompanionPanelView.swift`: main OpenClicky panel and settings subscreen.
- `cursor-buddy/OverlayWindow.swift`: cursor overlay, agent dock icons, captions, and response cards.
- `cursor-buddy/CodexHUDWindowManager.swift`: Agent Mode dashboard window.
- `cursor-buddy/CodexHomeManager.swift`: prepares the local Codex home using OpenClicky bundled resources.
- `cursor-buddy/ClickyCodexConfigTemplate.swift`: renders Codex configuration for OpenClicky Agent Mode.
- `cursor-buddy/ClickyNextStageParityModels.swift`: knowledge index, permission guide, response-card, and handoff support models.
- `AppResources/OpenClicky/`: bundled Agent Mode instructions, skills, wiki seed, runtime, and completion sound.

## Configuration

OpenClicky should use local keys and user configuration. Do not add Google login or hosted key sync:

- `ANTHROPIC_API_KEY` for Claude responses
- `ELEVENLABS_API_KEY` for ElevenLabs TTS
- `OPENAI_API_KEY` for Codex/Agent Mode where needed

Do not introduce a hard dependency on a Cloudflare Worker for the final app.

## Inference Routing

Two independent layers — keep them straight:

1. **Provider selection (driven by Settings + bubble/notch selector).** Every model in `OpenClickyModelCatalog` carries a `provider` (`.apple` / `.anthropic` / `.openAI` / `.codex` / `.deepgram`). `CompanionManager.analyzeVoiceResponse` and the element-pointing path switch on the selected model's provider to choose the backend family:
   - `.apple` -> on-device Apple Foundation Models (`AppleFoundationModelsVoiceClient`; free, no API key; text-only)
   - `.anthropic` -> Claude (`ClaudeAgentSDKAPI` then `ClaudeAPI`)
   - `.openAI` -> `OpenAIAPI` (with Codex app-server first for non-speech models)
   - `.codex` -> `CodexVoiceSession` / `CodexPointDetector` (selecting e.g. `gpt-5.6-sol` means Codex handles it)
   - `.deepgram` -> Deepgram Voice Agent
   Coarse family chips (Apple / Codex / Claude) live on the response bubble and notch via `OpenClickyVoiceBackendSelector` + `OpenClickyProviderDiscovery` (auto-detect installed CLI / on-device availability — do not package runtimes).
2. **Within-provider ordering (money rule).** For the Claude branch, the Claude Agent SDK is the PRIMARY path because it uses the local Claude Code sign-in already paid for. Direct `ClaudeAPI` HTTP is FALLBACK ONLY (SDK nil or throws). Never short-circuit to direct REST for latency or capability reasons — direct REST bills per token. The OpenAI/Codex branch follows the same shape: Codex app server first, OpenAI key fallback. Apple is always free/local. EXEMPTION: realtime speech models (`gpt-realtime-2.1-mini` default, `gpt-realtime-2.1`, `gpt-realtime-1.5`; legacy `gpt-realtime-2` aliases to mini) use the direct Realtime API path only.

Do not delete `ClaudeAPI.swift` or the HTTP path — it is the deliberate fallback. Before editing any Claude/OpenAI call site, confirm the order is SDK/app-server -> key fallback.


## Development Rules

- Prefer existing design-system tokens and local view patterns.
- Keep UI state updates on the main actor.
- Use async/await for asynchronous work.
- Use AppKit only where SwiftUI cannot provide the needed macOS behavior.
- Keep changes scoped to the requested behavior.
- Preserve user or generated changes in the worktree unless explicitly told to revert them.
- User-facing copy should use the OpenClicky product name.
- The Klick guided tour finishes (never pauses) when another app becomes frontmost and does not resume on return.
- The guided tour checks in after 30 s without user activity in `klickTourWaitForUserAction`: the bubble asks whether everything is okay, then the step is skipped and the tour continues; a key press, click or scroll during the check-in cancels it, mouse movement alone only resets the idle timer.
- Chat auto-scroll follows content growth only while the visible rect did not move in that update (`abs(newVisibleMaxY - oldVisibleMaxY) <= 0.5`) and the view was pinned (`isPinnedToBottom`); any visible-rect movement (up or down) is treated as a user scroll (updating `isPinnedToBottom` via `ChatBottomFollowRule.isNearBottom`) and never snaps back.
- Settings troubleshooting text must be actionable: put a button beside the problem that opens the exact macOS Settings pane (or runs the in-app fix). A warning with no Settings fix does not belong in the UI — remove it instead of describing it.
- Settings and the chat share one main panel window: it shows either the chat workspace or the Settings view (state in CompanionManager.settingsPresentation, switched in OpenClickyNotchPanelView.body), never two windows and never a child-window overlay. Escape in full screen simply exits full screen; switching apps must not change the shown mode.
- The main response pipeline (voice and text, normal and speculative paths) applies `[POINT:...]` tags to point the cursor at the target element without clicking, only when the user asks to show something or a visible target directly answers the request.
- A Cloud voice route with an empty Cloud STT Model ID uses the main cloud text model through the Responses API audio input (`transcribeViaResponsesAudioInput: true`); an empty Cloud TTS Model ID never falls back to the chat model ID — speaking requires a set speech model and otherwise fails with "No speech model set".
- Cloud TTS has no voice picker: `LocalMLXAudioTTSClient.optionalVoice` returns nil for cloud so the voice is always matched to the answer language (first sorted `<person>_<lang>` voice, Ukrainian maps to `ru`); `CompanionManager` pins `LocalMLXAudioTTSClient.responseLanguageCode` per answer and the streaming path locks one voice per response via `ResponseVoiceLock`, so a single answer never mixes voices.
- Models settings Edit mode is cancelled by clicking outside the controls or pressing Escape: drafts revert to the applied values, nothing is persisted, Edit is enabled and Apply stays disabled.
- Main window fullscreen uses standard native macOS fullscreen: `OpenClickyMainWindow` is a plain `NSWindow` (`[.titled, .resizable, .fullSizeContentView]`, `collectionBehavior = [.fullScreenPrimary]`) toggled via `toggleFullScreen(nil)`; AppKit owns `styleMask`, `frame`, window level, and traffic lights (`maxSize`/`contentMaxSize` are set to `greatestFiniteMagnitude` only while entering/in fullscreen and restored via `applyMainPanelResizeBehavior()` on exit), Escape is left to macOS in fullscreen, `AppActivationPolicyController` does not change activation policy while any window has `.fullScreen`, the View menu installs an "Enter Full Screen" item (`⌃⌘F`, action `NSWindow.toggleFullScreen(_:)`, target `nil`), and fullscreen SwiftUI content respects the system safe area (no fullscreen `ignoresSafeArea`; `tabStrip` leading padding is `14` in fullscreen vs `84` windowed).
- App launch stays on the default `.regular` activation policy and opens the main window (`showMainInterfacePanel(companionManager:)`); clicking the Dock or Finder icon (`applicationShouldHandleReopen(_:hasVisibleWindows:)`) reopens the main window or brings it to front; closing the last real titled window still demotes the app to `.accessory`.
- Klick switches its own settings tabs deterministically on voice commands like "klicke den Reiter Models an" / "click the Models tab" (`CompanionManager.handleSelfSettingsTabRequest`, only while Klick is frontmost or Klick is named); the click-pointing resolver falls back to the OpenAI-compatible cloud endpoint when the Codex runtime is missing instead of returning an empty answer; the AX snapshot is limited to the target window and the settings sidebar tabs carry accessibility labels.
- **Input from another app keeps that app as context:** `OpenClickyInputFocusReturn` (in `OpenClickyDynamicNotchKitBridge.swift`) remembers the foreign frontmost app before `OpenClickyInputActivation.restore()`; `routeFinalVoiceTranscriptActionIfNeeded` calls `restorePreviousAppIfNeeded()`, and `currentAppSkillContextPrompt`, `CompanionScreenCaptureUtility` and `OpenClickyComputerUseWindowEnumerator.frontmostTargetWindow` read `OpenClickyInputFocusReturn.contextApp` instead of `NSWorkspace.shared.frontmostApplication`. Pending app is cleared only when Klick's own main panel opens.
- Click commands that name the app ("klicke in Safari auf X") are parsed by `nativeClickRequest`, and the Codex pointing path falls back to the configured OpenAI-compatible cloud endpoint when the Codex detector throws, returns nothing, or returns no `[POINT:`/`[REF:` tag (`native_cua.pointing.codex_fallback`).
- The notch/status pill shows the target app from `OpenClickyInputFocusReturn.contextApp`: Klick's own icon and name appear only when Klick's own window (main panel/settings) is the working app, while a remembered foreign app wins whenever Klick is front only to take input.
- Models settings offers "Mac voice" (TTS via `AVSpeechSynthesizer`, `OpenClickyTTSProvider.systemVoice`) and "Mac speech" (STT via `AppleSpeechTranscriptionProvider`, `BuddyTranscriptionProviderID.appleSpeech`) as built-in macOS options requiring no server and no API key.

## Verification

Use lightweight checks that do not disturb macOS permissions:

```sh
swiftc -parse <relevant Swift source files>
```

Do not launch unsigned or throwaway builds for TCC permission testing.
