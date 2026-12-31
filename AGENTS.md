# Klick Agent Instructions

## Non-Negotiable Rules

1. Check model validity before making assumptions about current model releases or identifiers.
2. Never use emoji unless the user explicitly asks for them.
3. Do not run `xcodebuild` from the terminal. Use Xcode for app builds and permission testing.
4. Do not rename the legacy `cursor-buddy` project folder or scheme unless the user explicitly asks.

## Overview

Klick is a macOS menu-bar companion app, based on OpenClicky by Jason Kneen. It uses SwiftUI with AppKit bridging for a custom floating panel, cursor overlay, Agent Mode dashboard, and macOS permission flows.

The product identity is Klick:

- Bundle identifier: `com.mykolazhmurko.openclicky`
- Display name: `Klick`
- Based on OpenClicky by Jason Kneen (MIT)

## Architecture

- App type: menu-bar app using `LSUIElement=true`
- Frameworks: SwiftUI, AppKit, AVFoundation, ScreenCaptureKit
- Pattern: `@MainActor` state orchestration with observable SwiftUI views
- Voice input: push-to-talk via a global CGEvent tap and pluggable transcription providers
- Voice response: Claude through Anthropic API-key configuration
- Text-to-speech: ElevenLabs through local key configuration
- Screen context: ScreenCaptureKit screenshots when the user invokes help
- Agent Mode: bundled Codex runtime or a user-connected external CLI harness (`KlickCLIHarnessSession`, configured in Settings → Agents) and Klick resource pack in `AppResources/Klick`

## Key Files

- `cursor-buddy/cursor_buddyApp.swift`: app entry point and delegate hookup.
- `cursor-buddy/CompanionManager.swift`: central app state machine for voice, screen capture, Claude, TTS, overlay, settings, and Agent Mode.
- `cursor-buddy/MenuBarPanelManager.swift`: menu-bar item and floating panel lifecycle.
- `cursor-buddy/CompanionPanelView.swift`: main Klick panel and settings subscreen.
- `cursor-buddy/OverlayWindow.swift`: cursor overlay, agent dock icons, captions, and response cards.
- `cursor-buddy/CodexHUDWindowManager.swift`: Agent Mode dashboard window.
- `cursor-buddy/CodexHomeManager.swift`: prepares the local Codex home using Klick bundled resources.
- `cursor-buddy/KlickCLIharnessSession.swift`: generic headless CLI harness runner for user-connected external harnesses.
- `cursor-buddy/ClickyCodexConfigTemplate.swift`: renders Codex configuration for Klick Agent Mode.
- `cursor-buddy/ClickyNextStageParityModels.swift`: knowledge index, permission guide, response-card, and handoff support models.
- `cursor-buddy/OpenClickyWakeWordManager.swift`: wake-word listener using Apple on-device `SFSpeechRecognizer` (requires Microphone and Speech Recognition permissions); wake phrase is stored in `UserDefaults` under `openClickyWakeWordPhrase` and configured inline in Settings > Basic > Voice controls when "Always listening" is selected.
- `AppResources/Klick/`: bundled Agent Mode instructions, skills, wiki seed, runtime, completion sound, and `OpenClickySetupReference.md` (setup reference appended to the API-mode main model prompt).

## Configuration

Klick should use local keys and user configuration. Do not add Google login or hosted key sync:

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

**External harnesses must keep working.** Klick drives external agent harnesses (Claude Code, Codex, Gemini CLI, Hermes and the other supported harnesses) through their CLIs/config files. Any change to routing, settings, agent sessions, process launching or refactors of `CompanionManager` must keep every harness path functional and its configuration keys unchanged.


## Development Rules

- Prefer existing design-system tokens and local view patterns.
- Keep UI state updates on the main actor.
- Use async/await for asynchronous work.
- Use AppKit only where SwiftUI cannot provide the needed macOS behavior.
- Keep changes scoped to the requested behavior.
- Preserve user or generated changes in the worktree unless explicitly told to revert them.
- User-facing copy should use the Klick product name.
- The Klick guided tour pauses on app switch (⌘Tab) and resumes on return; any own input (click, key press, scroll) ends the tour, while mouse movement alone does not.
- While the guided tour runs Klick keeps the focus: `OpenClickyInputFocusReturn` remembers no foreign app and never returns focus to another app, and `resetForKlickTour()` clears the remembered return target when the tour starts and ends.
- The guided tour checks in after 30 s without user activity in `klickTourWaitForUserAction`: the bubble asks whether everything is okay, then the step is skipped and the tour continues; mouse movement alone resets the idle timer.
- Chat auto-scroll follows content growth only while the visible rect did not move in that update (`abs(newVisibleMaxY - oldVisibleMaxY) <= 0.5`) and the view was pinned (`isPinnedToBottom`); any visible-rect movement (up or down) is treated as a user scroll (updating `isPinnedToBottom` via `ChatBottomFollowRule.isNearBottom`) and never snaps back.
- Settings troubleshooting text must be actionable: put a button beside the problem that opens the exact macOS Settings pane (or runs the in-app fix). A warning with no Settings fix does not belong in the UI — remove it instead of describing it.
- Settings and the chat share one main panel window: it shows either the chat workspace or the Settings view (state in CompanionManager.settingsPresentation, switched in OpenClickyNotchPanelView.body), never two windows and never a child-window overlay. Escape in full screen simply exits full screen; switching apps must not change the shown mode.
- The main response pipeline (voice and text, normal and speculative paths) applies `[POINT:...]` tags to point the cursor at the target element without clicking, only when the user asks to show something or a visible target directly answers the request.
- A Cloud voice route with an empty Cloud STT Model ID uses the main cloud text model through the Responses API audio input (`transcribeViaResponsesAudioInput: true`); an empty Cloud TTS Model ID never falls back to the chat model ID — speaking requires a set speech model and otherwise fails with "No speech model set".
- Cloud TTS resolves voices per answer language (auto-detected via `CompanionManager.ttsLanguageCode` and `LocalMLXAudioTTSClient.detectSupportedLanguageCode`, including English, with `CompanionManager` pinning `LocalMLXAudioTTSClient.responseLanguageCode` per answer and `ResponseVoiceLock` locking the automatic voice per streaming response): legacy explicit voice (`openClickyCloudTTSVoice`, when `openClickyCloudTTSLanguage` is empty or matches the answer language) -> per-language voice pin (`openClickyCloudTTSVoice_<code>`, active in Automatic language mode too, when the catalog is empty or contains it) -> automatic multilingual-person / first-sorted `<person>_<lang>` selection (Ukrainian maps to `ru`). Piper fallback (`requestSpeechWAVWithPiper`) honours the configured or per-language pinned voice when `<voice>.onnx` exists in `~/piper/voices`, otherwise picks by detected language (`de_`, `en_`, `ru_`, `uk_` falling back to `ru_`, preferring `de_DE-thorsten-high` / `ru_RU-irina-medium`), then script-based defaults.
- Models settings Edit mode is cancelled by clicking outside the controls or pressing Escape: drafts revert to the applied values, nothing is persisted, Edit is enabled and Apply stays disabled.
- The main model "Model ID" row in Models settings offers a "Choose model" dropdown that fetches `GET {base}/models` with the configured API key (`KlickModelListDiscovery`), shows a search field and at most the first 5 matching models, and fills `customProviderModelID` on selection.
- Main window fullscreen uses standard native macOS fullscreen: `OpenClickyMainWindow` is a plain `NSWindow` (`[.titled, .resizable, .fullSizeContentView]`, `collectionBehavior = [.fullScreenPrimary]`) toggled via `toggleFullScreen(nil)`; AppKit owns `styleMask`, `frame`, window level, and traffic lights (`maxSize`/`contentMaxSize` are set to `greatestFiniteMagnitude` only while entering/in fullscreen and restored via `applyMainPanelResizeBehavior()` on exit), Escape is left to macOS in fullscreen, `AppActivationPolicyController` does not change activation policy while any window has `.fullScreen`, the View menu installs an "Enter Full Screen" item (`⌃⌘F`, action `NSWindow.toggleFullScreen(_:)`, target `nil`), and fullscreen SwiftUI content respects the system safe area (no fullscreen `ignoresSafeArea`; `tabStrip` leading padding is `14` in fullscreen vs `84` windowed).
- App launch stays on the default `.regular` activation policy and opens the main window (`showMainInterfacePanel(companionManager:)`); clicking the Dock or Finder icon (`applicationShouldHandleReopen(_:hasVisibleWindows:)`) or selecting Klick in ⌘-Tab (`applicationDidBecomeActive(_:)`, guarded by `OpenClickySelfActivation.wasRecent`, tour state, and `hasVisibleNonMainManagedWindow`) reopens the main window or brings it to front, and internal `NSApp.activate` calls go through `OpenClickySelfActivation.activateFromInside`; closing the last real titled window still demotes the app to `.accessory`.
- Klick switches its own settings tabs deterministically on voice commands like "klicke den Reiter Models an" / "click the Models tab" (`CompanionManager.handleSelfSettingsTabRequest`, only while Klick is frontmost or Klick is named); the click-pointing resolver falls back to the OpenAI-compatible cloud endpoint when the Codex runtime is missing instead of returning an empty answer; the AX snapshot is limited to the target window and the settings sidebar tabs carry accessibility labels.
- Klick changes its own settings on voice/typed commands through deterministic regex routes in `CompanionManager+SelfSettings.swift` (cursor/accent colour stays in `CompanionManager.swift`), gated by `clickySelfSettingsChangeEnabled`: when on the setting is written immediately and confirmed briefly, when off Klick says that the switch "Let Klick change its own settings" must be on, opens Settings at that switch, and changes nothing; no LLM involved.
- **Input from another app keeps that app as context:** `OpenClickyInputFocusReturn` (in `OpenClickyDynamicNotchKitBridge.swift`) remembers the foreign frontmost app before `OpenClickyInputActivation.restore()`; `routeFinalVoiceTranscriptActionIfNeeded` calls `restorePreviousAppIfNeeded()`, and `currentAppSkillContextPrompt`, `CompanionScreenCaptureUtility` and `OpenClickyComputerUseWindowEnumerator.frontmostTargetWindow` read `OpenClickyInputFocusReturn.contextApp` instead of `NSWorkspace.shared.frontmostApplication`. Pending app is cleared only when Klick's own main panel opens.
- Click commands that name the app ("klicke in Safari auf X") are parsed by `nativeClickRequest`, and the Codex pointing path falls back to the configured OpenAI-compatible cloud endpoint when the Codex detector throws, returns nothing, or returns no `[POINT:`/`[REF:` tag (`native_cua.pointing.codex_fallback`).
- The notch/status pill shows the target app from `OpenClickyInputFocusReturn.contextApp`: Klick's own icon and name appear only when Klick's own window (main panel/settings) is the working app, while a remembered foreign app wins whenever Klick is front only to take input.
- Models settings offers "Mac voice" (TTS via `AVSpeechSynthesizer`, `OpenClickyTTSProvider.systemVoice`) and "Mac speech" (STT via `AppleSpeechTranscriptionProvider`, `BuddyTranscriptionProviderID.appleSpeech`) as built-in macOS options requiring no server and no API key. Mac voice is the default for TTS and STT; a local voice option only runs when the probe in `OpenClickyLocalVoiceAvailability` finds a reachable loopback speech server with the configured model; otherwise Klick falls back to `AVSpeechSynthesizer` / `AppleSpeechTranscriptionProvider` and Settings shows a gray "No local model connected …" line under the Voice group.
- Settings → System keeps persona, memory file, skills folder and the memory browser in one "Persona & memory" group; each file row carries "Edit" and "Show in Finder" buttons on the left of its title. Built-in wiki articles and skills loaded from the app bundle are flagged `isBuiltIn` (OCCore `WikiManager`) and shown in the memory browser as "Built-in skill"/"Built-in article" together with the user's skills.
- Persistent memory (`AgentHome/memory.md`) stores only curated durable fact entries separated by `\n§\n` with no headers, dates, timestamps, or task logs, with no LLM compaction and no 30-day memory reset; `appendPersistentMemoryFact` deduplicates case-insensitively and bounds the file to 12,000 characters by dropping oldest whole entries, while `persistentMemoryContext` injects the newest whole entries up to 6,000 characters (2,000 on the Apple lane; `soulContext` injects up to 12,000 characters, 3,000 on the Apple lane). Facts are written by Codex agents editing `memory.md` directly, by the API agent loop's `remember` tool, by silent post-turn extraction on completed voice/realtime turns (`schedulePersistentMemoryExtraction`), and manually via the Memory drawer.
- Multi-step voice and typed computer-use commands ("oeffne Telegram und schreibe Anna: hallo", "open Notes then type hello") are parsed by `CompanionManager.actionChainRequest` (protecting message and typing payloads from connector splitting, supporting German typing and `chat: message` sending via Cmd+F search) and executed sequentially by `runActionChain`; browser tabs always open in the user's external browser and the Tools menu omits the internal Browser Workspace item.
- A requested action blocked by a switch that is off must say (in the user's language) that this exact switch has to be on and open Settings at that switch via `CompanionManager.refuseActionForDisabledSetting(setting:action:)`; never a silent return and never a generic sentence without the switch name.
- Klick brings the app under the click point to the front before clicking (`OpenClickyComputerUseMouseInput.leftClick`, log event `native_cua.click_activation`); `windowOwnerPid` skips Klick's own windows and windows with layer != 0.
- The active control glow rectangle around windows/targets is gone; Klick clicks, types and presses keys without a glowing rectangle.
- API-mode multi-step tasks run through `OpenClickyAPIAgentLoop` (no Codex runtime). The loop supports two transports: OpenAI-compatible chat/completions and the Anthropic Messages API (tools). There is no keyword gate: every API-mode voice request starts the agent loop, and folder, web address, Reminders, Spotify and system volume are agent-loop tools (open_folder, open_url, add_reminder, count_reminders, spotify, set_system_volume) instead of sentence patterns; a question is answered by the loop model through done. Klick's own settings, cursor colour and system volume are set only through the tools set_setting (resolved from the catalog in CompanionManager+SelfSettings.swift, no transcript grammar), settings_tab, set_cursor_color and set_system_volume. Searches type the query into the browser search or address field and press Enter instead of opening a search URL, and open_url/new_tab ask a short URL-free confirmation question when the host is not mentioned in the request.
- Stopping a running agent task via the Control+Option shortcut sends `turn/interrupt` and terminates the entire Codex app-server process tree (including child processes like `cuaDriver` and shell commands), ignores late app-server notifications after stop, and in API mode cancels the in-flight `OpenClickyAPIAgentLoop` model request immediately without running any further tools or resurfacing a response card. A wake word heard while a task or answer is running stops it like the Ctrl+Option shortcut; both the wake word and the shortcut cancel every starting/running agent session (not only sessions with visible activity or a dock item) and ignore nothing except Klick's own playing speech, and a shortcut press that stopped something never starts a recording. In wake-word mode a Ctrl+Option press only interrupts the current task/answer (or cancels current dictation) and otherwise does nothing; it never starts a recording and never pauses or toggles the wake listener, and the wake listener re-arms automatically after a stop in Always-listening mode.
- The API-mode agent loop reads the UI hybrid: `OpenClickyAccessibilityEventMonitor` subscribes to accessibility notifications of the target app via an AXObserver (`ax_events.*` log events) and `refreshAPIAgentUISnapshotIfPossible()` waits for a change notification to settle before rebuilding the snapshot, rejecting `click_ref` on a stale snapshot ("the UI changed since the last UI snapshot"); when the accessibility tree has fewer than 6 elements (or none), `OpenClickyAccessibilityVisionFallback` runs Vision OCR on the target-window screenshot and exposes the hits as clickable `vN` refs (`vision_fallback.*`). For Klick's own Settings window the snapshot is not capped at 200 elements (1200 for Klick's own window) and the agent loop targets Klick's open Settings window even when another app is frontmost, activating Klick before CGEvent input; `settings_tab` takes an optional `query` that resolves the best match in `OpenClickySettingsSearchIndex` and opens Settings scrolled to that group. `OpenClickyAccessibilitySnapshot.insertText` re-reads the focused field before each step, returns `already_present` when the text is already there, and types Chromium-based browsers (including ego lite) with CGEvents after focusing the field; the `press_key` tool activates the target app before posting the key. `click_ref` uses AXPress for native elements and a real mouse click for web-content elements (`isInWebContent`), because AXPress silently no-ops inside web content.
- For Chromium-based browsers (Chrome, Brave, Edge, Vivaldi, Opera, ego(lite)), a tab switch or window-title change makes `waitForBrowserTabSwitchToSettleIfNeeded` poll `webContentSignature` until the `AXWebArea` subtree has changed and stayed quiet (2.5 s cap, 250 ms quiet) before the snapshot is rebuilt (`ax_events.tab_switch_wait`); tab switches are flagged by `isTabSwitchShortcut`, tab elements (`isTabElement`), tab menu items, and `new_tab`.
- The expanded Ask notch collapses back to the compact pill after 6 seconds without interaction (pointer, typing, click, or focus) via `closeNotch()`, except during the guided tour, active voice/agent work, an open context suggestion or inline message, unsent draft content, or an active drop; the timer resets on pointer movement over the panel and on typing or draft changes.
- The API-mode agent loop passes `reasoning_content` back on every assistant message (thinking-mode endpoints such as DeepSeek reject the next call with HTTP 400 without it) and sends the selected reasoning level (`selectedReasoningEffort`, resolved via `cachedHTTPReasoningEffort(for:)`) as `reasoning_effort` in OpenAI-compatible requests; the loop system prompt describes the step flow and browser tab switching.
- The wake listener (`KlickWakeWordManager`) restarts itself completely (`tearDownRecognition` + `start()` after 300-400 ms via `scheduleFreshListenerRestart`) when its input tap delivered no audio buffers (at most once per 3 s, log `voice.wake_listener.audio_tap_rebuilt`) and after TTS playback ends (`voice.wake_listener.voice_processing_disabled`), because a freshly rebuilt engine stays silent after voice processing; voice processing stays enabled until 3 s after the last wake playback finishes (cancelling any pending teardown when another chunk plays, while explicit `stopWakePlayback()` still disables immediately), so the listener restarts fresh once after an answer instead of flapping between sentence chunks; a periodic audio watchdog (`startAudioWatchdog`, every 1.5 s, skipping iterations while paused/voice-processing rather than exiting) also triggers this full listener restart (`voice.wake_listener.audio_tap_rebuilt`) when no input-tap buffer has arrived for more than 2 s while listening. While work runs, `scheduleWakeWordListeningResumeIfNeeded` retries arming the listener every 1 s until it is listening or starting (without requiring the activation shortcut). A wake-word dictation round ends after 3.5 s of trailing silence (`BuddyDictationManager.wakeWordTrailingSilenceSeconds`) and is hard-capped at 20 s (`voiceFollowUpStopTask` in `handleWakeWordDetected`).
- Typing paths (`action_chain`, `typeTextUsingNativeComputerUse`, and the API agent loop `type_text` tool) point Klick and move the system pointer to `TextInsertResult.targetPoint` via `showPointerAtScreenPoint(_:label:displayFrame:source:)` with `source: "type_text"` when a target field center point is available, and pulse the click indicator via `pulseClickIndicator(at:)` when focusing clicked the field (`focusMethod == "centerClick"`).
- External CLI harnesses are cataloged in `KlickHarnessAccess.cliHarnessCatalog` (OpenCode, Gemini CLI, Aider, Cursor Agent, Antigravity CLI, and Codex CLI) and persisted under `AppBundleConfiguration.connectedCLIHarnessIDDefaultsKey` (`connectedCLIHarnessID`). `KlickHarnessAccess.isAPIMode` is true only when neither the bundled Codex runtime is available nor a CLI harness is connected. `KlickCLIHarnessSession` spawns the configured executable directly with `Process.arguments` (passing the prompt as a single argv element, never a shell string), merges stdout/stderr, streams complete lines into the existing `CodexAgentSession` list/dock/HUD sink, and terminates on cancel. The `codex-cli` entry executes `codex exec` (resolved from `PATH` plus `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, `~/.opencode/bin`, `~/.npm-global/bin`, `~/.bun/bin`, `~/.volta/bin`, `~/.asdf/shims`, and `~/.local/share/mise/shims`) only after the user explicitly connects it in Settings → Agents → Installed harnesses; release builds otherwise execute only the bundled Codex runtime.
- In the reverse direction, Klick exposes a loopback MCP server at `POST /mcp` on `KlickExternalControlBridgeServer.defaultPort` (`32123`) protected by the existing bearer-token guard (`AppBundleConfiguration.externalControlBridgeToken()` / `setExternalControlBridgeToken(_:)`, Keychain-backed; empty keeps `/mcp` closed with HTTP 401). Alongside the existing overlay/screenshot/click/speak/notify tools, it implements `ping` (`{}`) and `openclicky_observe`, `openclicky_click_ref`, `openclicky_type`, `openclicky_press_key`, `openclicky_scroll`, `openclicky_run_task` (single concurrent API agent loop task, returning 409 if one is already active), and `openclicky_stop` by reusing the API agent loop's executors (`CompanionManager.apiAgentExecute*` / `executeAPIAgentLoop`), logging tool calls without tokens on lane `"mcp"`. Settings → Agents → "Connect a harness to Klick" shows the server URL, the revealable/saveable bridge token, and per harness (Claude Code, Codex, Cursor, OpenCode, Gemini CLI) a Copy button for its MCP snippet; the snippets themselves are not displayed.

## Verification

Use lightweight checks that do not disturb macOS permissions:

```sh
swiftc -parse <relevant Swift source files>
```

Do not launch unsigned or throwaway builds for TCC permission testing.
