# Overview (ueberblick)

Klick is a native macOS 14.2+ (Apple Silicon) menu-bar AI assistant (`LSUIElement=true`) by Mykola Zhmurko, built on OpenClicky by Jason Kneen and inspired by Farza's Clicky.

## Product vs. Code Naming
- **Product / User-facing brand:** `Klick` (Dock, Cmd-Tab, menus, windows, bubbles, dialogs, `Info.plist` display name).
- **Code / Folder / Internal identifiers:** `OpenClicky` and `cursor-buddy` (repo folder, Xcode project `cursor-buddy.xcodeproj`, scheme `cursor-buddy`, `PRODUCT_NAME = OpenClicky`, bundle ID `com.mykolazhmurko.openclicky` / `com.jkneen.openclicky`, log tags `[OpenClicky][...]`, `UserDefaults` keys `openClicky*`, `~/Library/Application Support/OpenClicky/`).
- **Capabilities:** Push-to-talk voice & dictated text, screen-aware answers (ScreenCaptureKit + Vision OCR for text-only models), second cursor overlay (`OverlayWindow.swift`), Agent Mode (Codex runtime / MCP / browser / computer use), local MLX models (`mlx_lm`, `mlx_audio`), and cloud providers (OpenAI, Anthropic, Gemini, Deepgram).

## Repository Layout
- **VPS working copy (Syncthing mirror):** `/root/syncthing_data/hermes_data/openclicky` (Mac copy: `/Users/mykolazhmurko/Desktop/AI/hermes_data/openclicky`).
- **Project knowledge (ai-memory, this project):** `analyse/heyclicky-app` (analysis of the commercial HeyClicky app), `verlauf/2026-11` and `verlauf/2026-12` (change journal, 26/11–15/12/2026, German), plus `overview/ueberblick`, `status/wo-sind-wir`, `architecture/wo-was-aendern`, `architecture/lokale-server`, `entscheidungen/uebersicht`, `conventions/regeln`.
- **Remotes:** `origin` = `jasonkneen/openclicky` (never push), `mine` = `Mykola-Zhmurko/openclickyWithAllModells` (branch `main`; shallow clone needs `git fetch --unshallow origin` before first push).
- **Swift file count:** **166** `.swift` files total (`cursor-buddy/`: 115, `Packages/`: 39, `cursor-buddyTests/`: 7, `KlickWidgets/`: 3, `cursor-buddyUITests/`: 2). Note: `SKILL.md` mentions ~127 app/test files + packages.
- **10 Local SwiftPM Packages (`Packages/`):**
  - `OCCore` -> `OCUI` -> `OCMarkdown`, `OCMemory`, `OCBrowser` (macOS 26)
  - `OC3D` (`OC3DCore` -> `OCTripo`, macOS 10.15)
  - `OCFoundation` (macOS 10.13)
  - `OCAutomation` (macOS 10.15)
  - `OCAudioCore` (macOS 10.15)
  - `OCComputerUseCore` (macOS 10.15)
- **Other folders:** `AppResources/Klick/` (agent instructions, skills, wiki seed, `SOUL.md`; früher `AppResources/OpenClicky/`), `KlickWidgets/` (Widget-Erweiterung; früher `OpenClickyWidgets/`), `docs/`, `scripts/`, `skills/system/`.
