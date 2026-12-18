# Standing Working Rules (regeln)

## Build, Syntax Check & Verification
- **Build & test only on Mac (Xcode):** Never run `xcodebuild` on the VPS or Mac terminal for TCC permission testing; never claim a green build from the VPS. Report `"syntaktisch sauber, nicht kompiliert, Build in Xcode ist der Test"`.
- **Tree-sitter syntax check on VPS:** Always run `/root/.hermes/cache/scratch/swiftcheck/bin/python /root/.hermes/skills/autonomous-ai-agents/antigravity-cli/scripts/swift_syntax_check.py <directory>`. **Must pass a directory** (file paths silently print `0 files, 0 with problems`). Copy changed files to an empty scratch dir and compare against `git show HEAD:<path>` in a baseline dir. Never use custom brace-counting scripts.
- **No new `.swift` files unless added to `project.pbxproj`:** Put new code into existing Xcode-target files (`cursor_buddyApp.swift`, `OverlayWindow.swift`, `AppleFoundationModelsVoiceClient.swift`, etc.).
- **Syncthing conflict copies (`* 2.swift`):** Concurrent Mac+VPS edits create `Name 2.swift`. Folder-based `PBXFileSystemSynchronizedRootGroup` compiles them, causing `Invalid redeclaration`. Check `find . -name '* [0-9].swift' -not -path './.git/*'` before diagnosing build errors; ask user before deleting.

## UI, Language & Brand Rules
- **Visible brand is `Klick`:** No `"OpenClicky"` or `"Clicky"` visible to users in menus, titles, buttons, bubbles, dialogs, or `Info.plist`. Keep internal symbols, bundle IDs, `PRODUCT_NAME = OpenClicky`, `UserDefaults` keys (`openClicky*`), `[OpenClicky][...]` log tags, and disk paths unchanged.
- **UI language & copy:** English-only UI; Settings copy must be short, plain, and jargon-free. Less UI is better — prefer removing clutter over adding elements.
- **Status pills:** Every status/action pill must show both icon and short word (`.help` / `accessibilityLabel` alone are insufficient).
- **No emoji** unless the user explicitly asks for them.

## Inference, RAM & Secrets Rules
- **Money rule (within-provider ordering):** Claude = `ClaudeAgentSDKAPI` first, `ClaudeAPI` HTTP fallback only. OpenAI/Codex = Codex app-server first, `OpenAIAPI` key fallback (except realtime speech models). Never delete `ClaudeAPI.swift` or short-circuit to direct REST.
- **RAM rules (binding):** Never add a chat-model size limit, lazy-start, or idle-stop (twice rejected by user). Never run `mlx_lm` and `mlx_audio` simultaneously.
- **Keychain fields:** Never bind API key fields to `@AppStorage` (`persistSecret` deletes the `UserDefaults` key, wiping the field while typing). Use `@State` + `loadConfiguredSecretsForEditing()`.

## `agy` Dispatch & Git Rules
- **Never run two `agy` jobs simultaneously** in the same repo (`ps -eo pid,etime,cmd | grep -i "agy --model" | grep -v grep`).
- Always pass `--dangerously-skip-permissions` to `agy`; store briefs in `/root/.hermes/cache/scratch/<topic>-brief.txt` (do not create `AUFTRAG-*.md` in repo).
- On 429 mid-run in `accept-edits`, run a Gemini verification pass on edited files; on 429 at start, switch to `gemini-4-neon-high --effort high`.
- Never push to `origin` (`jasonkneen/openclicky`); user repo is `mine` (`Mykola-Zhmurko/openclickyWithAllModells`). Never `git commit` without user instruction.
