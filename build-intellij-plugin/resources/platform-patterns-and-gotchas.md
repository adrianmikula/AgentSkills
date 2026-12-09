# Platform Patterns and Gotchas

Hard-won rules for IntelliJ plugin development. Each item exists because the failure mode is common, silent, or expensive.

## Threading — the #1 source of bugs

- **Never block the EDT.** Long analysis, file I/O, network, parsing large files → `Task.Backgroundable`/`ProgressManager`, or your own single-thread executor with `invokeLater` for UI updates.
- **PSI access requires read access**: wrap in `ReadAction.compute`/`runReadAction` (or `ApplicationManager.getApplication().runReadAction`). Accessing PSI without it throws or corrupts state under write actions.
- **UI updates must happen on the EDT**: `ApplicationManager.getApplication().invokeLater { ... }` or `SwingUtilities.invokeLater`.
- Listeners (`DocumentListener`, `CaretListener`, `FileEditorManagerListener`) fire on the EDT — keep them O(1); debounce expensive reactions.
- Always `Disposer.register` listeners/timers/services that hold project state; leaks survive across plugin reloads and tests.

## Services and extension registration

- Declare in `plugin.xml`: `<applicationService>`, `<projectService>`, `<applicationConfigurable>`, `<toolWindow>`, `<actions>`, `<postStartupActivity>`, etc.
- Look up via `ApplicationManager.getApplication().service<T>()` or `project.service<T>()`. Never `new` a service class manually.
- Service scope matters: project services are per-project (correct for editor/project features); application services are global (settings, caches). Wrong scope = state leaking between projects or missing disposal.
- `postStartupActivity` (the `ProjectActivity` API) is the current startup hook; the old `StartupActivity`/`<application-components>`/`<project-components>` registrations are legacy — don't use them in new plugins.
- Tool windows: prefer declarative `<toolWindow>` + factory in plugin.xml. Programmatic registration (`ToolWindowManager.registerToolWindow(RegisterToolWindowTask...)`) is needed when the window must be created conditionally — check deprecation status for your target build before choosing.

## Parsing and analysis — per-language dispatch

- **Never assume a parser fails loudly on the wrong language.** Many parsers (JavaParser, tree-sitter grammars, regex fallbacks) return *empty results* or partial trees instead of throwing when fed foreign syntax. Always dispatch on file extension/mime type first.
- For multi-language support, maintain an explicit extension→parser map. Unsupported extensions must be skipped, not parsed with a fallback parser.
- "Corruption"/"parse failure" detection should require failure from the *appropriate* parser for that file type — and for robustness, consider requiring two independent parsers to agree before declaring a file corrupt.
- PSI-based analysis (Java/Kotlin via `com.intellij.psi`) is more accurate than regex; use PSI when the language module is available, third-party parsers (tree-sitter, JavaParser) only when PSI isn't.

## Editor integration

- Actions: extend `AnAction`, implement `update()` (enable/disable cheaply, no I/O) and `actionPerformed()`; register in plugin.xml `<actions>` with `<add-to-group>` anchors.
- UI construction: prefer `FormBuilder`/`DialogWrapper` for dialogs and settings pages, `ContentFactory` + `ToolWindow.contentManager` for tool window content, and `JBUI`/`UIUtil` scale-aware APIs for spacing and icons. Raw Swing layouts (`null` layout, hand-positioned components) produce the classic clipped/overlapping-widget bugs and break HiDPI.
- Editor feedback: `LineMarkerProvider`, `SyntaxEditorHighlighter`/`EditorCustomiser`, `InlayProvider`, `IntentionAction`, `DocumentListener` for live analysis.
- **Debounce anything triggered per keystroke.** Per-file cooldowns, `MergingQueueUiExecutor`, or a dirty-flag + single-flight runner. Scanning on every `DocumentEvent` will melt the EDT.
- Read file content via `VirtualFile`/`FileDocumentManager` APIs, not `java.io.File` paths — handles VFS, unsaved buffers, and remote files correctly.

## Settings and persistence

- Use `PersistentStateComponent` (`@State`) for settings; store under `PathManager.getConfigDir()`-managed storage automatically.
- Validate/degrade gracefully on load: corrupted persisted state must not crash plugin startup — wrap deserialization, provide defaults.
- Never persist absolute machine-specific paths or secrets in component state.

## Compatibility and deprecation

- Check API deprecation **against your `since-build`**, not against latest. An API deprecated in 2025.2 is fine if your floor is 2024.2 — but will break when you raise the floor; track these as tech debt.
- Common migration patterns:
  - `ToolWindowFactory` → still valid, but programmatic `RegisterToolWindowTask` for conditional windows.
  - `StartupActivity` → `ProjectActivity` (`postStartupActivity` in plugin.xml).
  - `ContentFactory.createContent` signature changes across versions — check the API of your floor.
  - Swing `JBUI`/`UIUtil` scale-aware APIs for HiDPI — don't hardcode pixel sizes.
- When bumping `since-build`, re-audit every extension point and re-run the full test ladder on the new floor.

## Licensing and monetization

- Paid plugins: use the **JetBrains Marketplace Trial API / Licensing API** (`com.intellij.licensing` or the marketplace's `product-descriptor` flow). Do not implement local trial counters, expiry timestamps in plaintext, or "phone home" checks — they are trivially bypassed and violate marketplace expectations.
- `<product-descriptor>` requires: `code` (starts with `P`, 4–15 uppercase letters), `release-date` (`YYYYMMDD` of the major release), `release-version` (≥2 digits), `optional="true"` if offering free functionality.
- Keep license checks on background threads; never block UI on license validation.

## Silent-failure checklist

Before shipping, grep your own code for:

- `catch (Exception)` / `catch (Throwable)` swallowing errors without logging.
- `!!` on platform lookups that can return null (`service<T>()`, `findClass`, `VirtualFile.findFileByUrl`).
- Hardcoded UI strings bypassing `.properties`.
- Direct `java.io`/`File` access where VFS APIs exist.
- Listeners/timers/executors never disposed.
- plugin.xml entries pointing at classes that don't exist or wrong packages.
- Declared `<depends>` on modules you don't actually need (shrinks your install base unnecessarily — and missing ones you do need).
- Version/compat metadata duplicated in multiple files without a patching mechanism.
