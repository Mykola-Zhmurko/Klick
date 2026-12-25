Stand 25/12/2026

# Status — Klick (`openclicky`)

## Kurzstand
- Native macOS-App (Apple Silicon, Produktname `Klick`, interne Codebasis OpenClicky / `cursor-buddy`).
- VPS-Spiegel: `/root/syncthing_data/hermes_data/Projekte/Klick` (früher `.../hermes_data/openclicky`). Branch `main` (`mine/main`, letzter Commit `bd80ed3`); 27 geänderte Dateien im lokalen Spiegel noch uncommittet.
- GitHub-Repo umbenannt zu `Mykola-Zhmurko/Klick` (Redirect von `openclickyWithAllModells`); `origin` (`jasonkneen/openclicky`) nur Upstream, nicht pushen.
- Kein Swift-Compiler auf dem VPS: Änderungen werden hier nur per tree-sitter (`swift_syntax_check.py <dir>`) geprüft; echter Build/Test nur in Xcode auf dem Mac (`Cmd+B`, `Cmd+R`).

## Was läuft / aktueller Stand
- **Branding & Struktur:** Sichtbarer Produktname `Klick`; Top-Level-Ordner `AppResources/Klick` und `KlickWidgets` umbenannt. `cursor-buddy`, Bundle-IDs, App-Group und interne `OpenClicky*`-Symbole bleiben unverändert.
- **Modelle & Sprache:** Eingebaute Optionen `Mac voice` (TTS) und `Mac speech` (STT) in `Models`, zusätzlich zu Cloud-Anbietern und lokalen MLX-Servern.
- **Guided Tour & Settings:** Live-Pointer-Tour (`KlickTourStep`) mit Ziel-Indikatoren (`KlickTourTargetCueView`), Pause/Fortsetzen bei App-Wechsel und Einstellungen aus der Menüleiste. Einstellungen im selben Fenster, Suche, Vollbild (`fullScreenPrimary`). `Persona, Memory und Skills` im System-Reiter gebündelt; `SOUL.md`/`memory.md` werden beim Start über `CodexHomeManager.ensurePersonaFiles` angelegt. Vier Log-Einträge und Log-Viewer entfernt.
- **Chat & Kontext:** Markieren, Kopieren, Zitieren (TextKit-1-Stack-Fix in `KlickSelectableChatText.swift`, Zitat auch für Sprache über `pendingChatQuoteExcerpt`), Copy-/Edit-Buttons unter User-Bubbles. Kontext-Meter ist pro Session, nicht persistent, und liest bei Custom-Endpunkten das Kontextfenster aus `GET /v1/models` (Fallback Katalog / 128k).
- **Status-Pille & Neustart:** Watchdog (`reconcileStatusSurface`, 2 s) und Repair-Logik (`repairPresentationIfWindowBroken`) gegen verschwindende Status-Pille. Auto-Restore nach Neustart entfernt; unterbrochene Aufgaben melden sich per Chat-Nachricht. Umrandung (`Ctrl+Opt`) nutzt 60-Hz-Mausabtastungs-Fallback.
- **Computer Use & Browser:** Zuverlässigeres Tippen (AX vor CGEvent), Browser-Tab-Steuerung, erweiterte native Tools (`scroll`, `drag`, `focus_ref`, `new_tab`, `press_menu`), `OpenClickyPostEventAccessProbe` für macOS 27.3 „Choose Apps“ + `klick-permissions`-Skill. Aktives Control-Glow-Rechteck entfernt. Hybride Steuerung ergänzt um AX-Ereignis-Monitor + Vision-OCR-Fallback (`vN`-Refs) sowie DOM-Settle-Wartezeit nach Tab-Wechseln in Chromium-Browsern (inkl. ego-lite).
- **API-Modus-Gating:** Ohne Codex-Harness sind Agent Mode, Chat HUD, `ConversationSidebarView`, Automations, MCP und `.chat`-Kontext-Meter deaktiviert.

## Nächste Schritte / Offen
- Änderungen vom 24.–25/12 in Xcode auf dem Mac kompilieren, testen und committen (27 Dateien im Spiegel offen).
- Freihand-Zeichnen auf dem Bildschirm (Metal/CoreText) fehlt weiterhin; aktuell nur `Ctrl+Opt`-Umrandung.
- `scripts/run-provider-catalog-tests.sh` prüft noch `ResponseOverlayAutoHidePolicy` base `>= 6s` (Code: `4s`).
- `OverlayWindow.buddyIsVisibleOnThisScreen` liefert `false`, solange `isKlickTourActive` wahr ist (Cursor auch bei pausierter Tour versteckt).
- Tiefere `OpenClicky`-Namen in internen Dateien/Pfaden sind noch nicht bereinigt (`cursor-buddy` bleibt ausdrücklich unverändert).
