# Current State (wo-sind-wir)

As of 2026-12-15, Klick (codebase: OpenClicky / `cursor-buddy`) is actively developed on Mac via Xcode with a Syncthing mirror on the Linux VPS (`/root/syncthing_data/hermes_data/openclicky`).

## Newest Changes (Dec 12–15, 2026)
- **Guided Tour (`KlickTourStep`):** Replaced modal card onboarding with a 7-step live pointer tour (`askHere`, `openWindow`, `panelInput`, `panelModes`, `panelHistory`, `menuBar`, `menuBarSettings` pointing to `.panelSettingsButton` gear icon). Auto-resets on new executable build (`resetGuidedTourForNewBuild()`), pauses on app switch, includes "Skip tutorial" / "Skip step" / `Esc`. After Settings opens it continues with `runKlickTourSettingsSteps()` (4 logical topics: Models → Appearance → Voice → Permissions), switching sections via `klickTourSettingsTarget` and highlighting the real settings group cards.
- **Settings Search & Fullscreen:** Added sidebar search (`settingsSearchIndex`, max 8 results, 350ms auto-jump on single match) and fullscreen support (`collectionBehavior = [.fullScreenPrimary]`) in `OpenClickySettingsWindowManager.swift`.
- **Visible Brand Cleanup (`Klick`):** Display name (`CFBundleDisplayName`/`CFBundleName`) and visible UI/speech/dialog strings updated to `Klick` across 15+ files (`OverlayWindow.swift`, `BrowserWorkspace.swift`, `OpenClickyWakeWordManager.swift`, `CodexHUDWindowManager.swift`, `Info.plist`).
- **API-Mode Gating:** When Codex runtime is absent (`OpenClickyHarnessAccess.isAPIMode`), Agent Mode, Chat HUD, `ConversationSidebarView`, Automations, MCP servers, and `.chat` context meter are dimmed/disabled with `"Only available with a harness like Claude Code or Codex."`.
- **System Tab & Permissions Cleanup:** Shortened Google Workspace/MCP/cuaDriver labels (`OpenClickyGogCLIStatus.swift`); removed 6 duplicate `"Open ... settings"` buttons in `permissionsPanel`; renamed groups (`"Google & MCP actions"`, `"Persona (SOUL.md)"`, `"Permission actions"`).
- **Other Dec 14 updates:** `OpenClickyInterfaceTextSize` (`small`/`medium`/`large`/`extraLarge`), `OpenClickyLocalModelTrust` (MLX `.safetensors` only, `.gguf` rejected), `SOUL.md` no longer overwritten on launch, auto-compaction + 30d/14d retention schedule, context meter (`OpenClickyContextIndicatorView`), solid Light/Dark main panel background, removed `"Warm up Agent Mode"`.

- **Context meter (Dec 15):** `OpenClickyContextUsage` is now per session (`CodexAgentSession.contextUsage`) and nothing is persisted/restored from UserDefaults any more: an empty conversation or a fresh app launch shows no meter; the Ask meter (`OpenClickyContextUsageStore.ask`) starts empty as well. `OpenClickyContextIndicatorView(usage:)` takes the reading directly.
- **Agents tab API mode:** `agentsTab` shows an "Open settings" button under "Harness required" that opens the Settings window directly on the Models tab (`showModelsSection(companionManager:)`, `CompanionManager.showHarnessSettingsWindow()`).

## Open Points & Known Issues
- **Freehand screen drawing:** Metal/CoreText freehand annotation on screen (like commercial HeyClicky) is still open; only the 5pt green `Ctrl+Opt` selection loop is implemented.
- **Test script mismatch:** `scripts/run-provider-catalog-tests.sh` still asserts `ResponseOverlayAutoHidePolicy` base `>= 6s` (actual base was lowered to `4s`, max `12s` in code; note `answer-display.md` mentions `4s` base / `30s` max).
- **Tour cursor visibility:** `OverlayWindow.buddyIsVisibleOnThisScreen` returns `false` whenever `isKlickTourActive` is true, hiding the normal cursor even when the tour is paused.
- **Intentional old-brand paths:** `~/Library/Logs/Clicky/audio`, `~/clicky-audio/...`, `~/Documents/OpenClicky Meeting Notes`, `"OpenPets gallery"`, and internal system prompts remain unchanged.

## Build & Verification Limits on VPS
- **No Swift compiler on VPS:** Never run `xcodebuild` or claim a green build.
- **Syntax check only:** Use tree-sitter via `/root/.hermes/cache/scratch/swiftcheck/bin/python /root/.hermes/skills/autonomous-ai-agents/antigravity-cli/scripts/swift_syntax_check.py <dir>` (must pass a directory, not file paths).
- **Real build/test:** Only in Xcode on the Mac (`Cmd+B`, `Cmd+R`).
