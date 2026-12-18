# HeyClicky – Analyse der kommerziellen App

Stand [26/11/2026]. Quelle: REA + Ghidra (arm64-Schnitt der App aus „Programme"), nur Client — Server-Logik ist nicht enthalten.

## Aufbau

- Swift/SwiftUI, 66 MB, 82 Frameworks, 5036 Imports, Auto-Update über Sparkle.
- Bildschirm: **ScreenCaptureKit** (`SCStream`, `SCStreamConfiguration`, `SCStreamOutput`).
- Stimme: **Speech** + AVFoundation; Texterkennung im Bild: **Vision**; Wiedergabe/Streams: WebKit, Mux.
- Berechtigungen: Bildschirmaufnahme, Bedienungshilfen (`AXUIElement…`), Mikrofon — nach dem Umlegen der Bildschirmaufnahme verlangt die App einen Neustart.

## Zweiter Zeiger („zweite Maus")

- Ein Overlay-Fenster je Bildschirm: `OverlayWindow`, `OverlayWindowManager` (Eintrag pro Bildschirm, Neuaufbau bei Monitorwechsel).
- Zeiger selbst: `PointerCursorView` / `PointerCursorNSView`, für Textfelder `IBeamCursorNSView`, Ziel-Markierung `BlueCursorView` (mit `guidedClickTarget`, `annotationHighlight`).
- Sprechblase neben dem Zeiger: `CursorMessageBubbleView`, Platzierung `CursorAdjacentPanelPlacement`.
- Eigene Cursor-Farbe (Farbwähler in den Einstellungen), Denk-Punkte, Waveform am Zeiger.
- Fenster-Ebene über `CGWindowLevelForKey`. Versuch, den echten System-Cursor zu steuern, scheitert an privaten WindowServer-Symbolen („Background cursor control refused by the WindowServer") → daher eigenes Overlay.

## Auswahl / Markieren

- `HandoffRegionSelectOverlay` mit `HandoffRegionSelectPanel`, `HandoffRegionSelectCanvasView`, `HandoffRegionSelectDimLayers` = Vollbild-Overlay, Umgebung abgedunkelt, Auswahlrahmen auf einer Zeichenfläche.
- Zeichnen auf dem Bildschirm: `ScreenDrawing*` (`3DStage`, `TextShaper` über CoreText, `SVGPath`, `Clock`, `StaleWatch`), `AnnotationOverlay` / `AnnotationShapeOverlayView`, `ScreenDrawingPenCursorController` (Stroke/Flight); Linien als Kapseln über einen Metal-Shader.
- Der Ablauf wird vom Modell als Textprotokoll gesteuert: `say(…)` für Sprache, `highlight(x, y, w, h)` für Markierungen — die App rendert nur.

## Eingaben

- Globaler Maus-/Tastatur-Mitschnitt über `CGEventTapCreate`/`CGEventTapEnable`.
- Vier eigene Hotkey-Varianten: `voiceHold`, `dictationHold`, `handsFreeDictation`, `textTrigger` (`ClickyHotkeyConfiguration`, `ClickyHotkeyRecorder`).

## Server-Endpunkte

- `api.heyclicky.com` (eigener Backend-Dienst, u. a. `/agent/openai/v1`)
- `api.openai.com` — u. a. `wss://api.openai.com/v1/realtime?model=…` (Sprache in Echtzeit), `/v1/models`
- `generativelanguage.googleapis.com` — Gemini Live (`BidiGenerateContentConstrained`)
- Supabase (Anmeldung/Sitzung, Token-Refresh)
- PostHog (Nutzungsmessung), Canny (Feedback), Mux (Tutorial-Videos), `team.heyclicky.com`

## Gesicherter Bestand (Sync-Ordner `rea/heyclicky`)

- `swift-symbole.txt` — 2119 Swift-Klassen/Funktionen (vollständiger Bestand aus dem Binary)
- `quelldateien.txt` — 301 interne Quelldatei-Namen (Karte aller Funktionen)
- `klassenkarte.md` — nach Themen gruppiert (Zeiger, Overlay, Auswahl, Zeichnen, Notch, Berechtigungen)
- `abfragen.jsonl` — Rohantworten aller Abfragen

## Bildschirm-Übertragung

- Bildschirmbild geht als **Base64-JPEG** an den Dienst: `submitScreenContext(jpegData:contextLabel:)`, Präfix `data:image/jpeg;base64,`
- Es gibt einen „Screenshot compatibility mode" (Fallback, wenn die Aufnahme blockiert), inkl. Rettung über den Hotkey

## Grenzen

- Modellwahl, Prompts und Ablauflogik liegen im Backend — nicht in der App, nicht kopierbar.
- Sichtbar ist nur: was gesendet wird (Bildschirmbild, Audio, Text) und wie die App es darstellt.

## Was wir daraus selbst bauen

1. Ein randloses Overlay-Fenster je Bildschirm, über allen Apps, Mausklicks durchlassend.
2. Zweiter Zeiger als eigene Ebene mit Animation; Textfeld-Variante (IBeam) über Eingabefeldern.
3. Auswahl: Vollbild-Overlay, alles außerhalb des Rechtecks abgedunkelt, Rahmen auf einer Zeichenfläche.
4. Zeichnen: Linien als Kapseln (Metal), Text über CoreText, Befehle kommen als `say`/`highlight(x,y,w,h)`.
5. Technik: SwiftUI + AppKit — eigener Code, keine Übernahme.
