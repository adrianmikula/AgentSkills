# Platform Patterns and Gotchas

Hard-won rules for IntelliJ plugin development. Each item exists because the failure mode is common, silent, or expensive.

## Threading and actions — the #1 source of bugs

- **Never block the EDT.** Long analysis, file I/O, network, parsing → `Task.Backgroundable`/`ProgressManager`, coroutines on `Dispatchers.Default`/`IO`, or your own single-thread executor. Kotlin: prefer suspending `readAction`/`withContext`; Java: `ReadAction.compute`, `ApplicationManager.invokeLater`.
- **PSI/document reads** require read access: `ReadAction.compute { }`, suspending `readAction`, or the fixture's helpers in tests. The old blocking `ApplicationManager.runReadAction` still exists but prefer non-blocking variants on modern platforms.
- **PSI/document mutation** requires *all* of: EDT, write action, and a command (`CommandProcessor.executeCommand`). Use `ReadonlyStatusHandler.ensureFilesWritable` for read-only files, and `PsiDocumentManager.doPostponedOperationsAndUnblockDocument`/`commitDocument` so caret/format state stays consistent.
- **Formatting/imports**: `CodeStyleManager.reformat`, `ImportOptimizer`/`JavaCodeStyleManager`, or the language's formatter — don't hand-edit whitespace around PSI mutations.
- **Never cache `PsiElement`, `Document`, or `VirtualFile`-derived PSI across actions.** PSI is invalidated by any modification; hold `SmartPsiElementPointer`s, re-resolve, and check `element.isValid`.
- Threading annotations help reviewers and the verifier: `@RequiresBackgroundThread`, `@RequiresReadLock`, `@RequiresWriteAccess`, `@RequiresEdt`, `@RequiresNonModalWriteAccess`, `@RequiresDispatchThread`, `@RequiresBackgroundProcess`. Use `ModalityState` and `ProgressIndicatorUtils`/`ProgressManager` for cancellable work.
- Listeners (`DocumentListener`, `CaretListener`, `FileEditorManagerListener`) fire on the EDT — keep them O(1); debounce expensive reactions (see Editor integration).
- Always `Disposer.register` listeners/timers/executors/coroutine scopes that hold project state.

## Indexing and dumb mode

Any plugin that scans project-wide (references, "find usages", custom analysis) must survive dumb mode — the window after project open before indexes finish.

- Implement `DumbAware` on actions/services that can run without indexes; dumb-aware code must not query indexes/stubs (`FileBasedIndex`, `StubIndex`, `PsiSearchHelper` caches that depend on them).
- Use `DumbService`/`DumbService.isDumb` to gate index-dependent work; `DumbAwareAction`/`DumbAware` extension points for UI that should stay usable.
- Prefer `backgroundPostStartupActivity` over `postStartupActivity` for anything index-dependent — it runs after indexes are ready.
- Indexes/stubs: use `FileBasedIndex`/`ScalarIndex`/stub indexes for scalable lookups; register via `plugin.xml` `<fileBasedIndex>`/`stubIndex` extensions. Keep index keys/inputs/filters versioned — changing them requires an index version bump.
- Handle `IndexNotReadyException` defensively; never swallow it silently.
- Test the dumb-mode path (see `testing-and-verification.md`).

## Services, listeners, and disposal

- Prefer **light services** (`@Service` annotation, Kotlin/Java) for internal services — no `plugin.xml` entry needed, constructor-injected dependencies, proper disposal. Use `plugin.xml` `<applicationService>`/`<projectService>`/`<moduleService>` only when you need: service overrides in tests (`testServiceImplementation`, `headlessImplementation`), exposure as plugin API, or non-default scopes.
- Scope correctly: application (global, survives projects), project (per-project state), module (per-module). Wrong scope = state leaking between projects or services outliving their project.
- Service lookup: `project.service<T>()`/`service<T>()` in Kotlin, `ServiceManager.getService`/`project.getService` in Java. Constructor injection into other services where the platform supports it; never `new` a service.
- Coroutine scopes: inject/use the service's own `CoroutineScope` tied to its `Disposable`; cancel on dispose.
- Listeners: implement statelessly; connect to the message bus with `project.messageBus.connect(disposable)`/`application.messageBus.connect(...)`. Register `<applicationListeners>`/`<projectListeners>`/`<projectListeners>` in plugin.xml where declarative registration is required.
- **Disposer rules**: parent disposables must be the *correct* lifetime — `Disposer.register(parentDisposable, child)`. Never use `Application`/`Project` instances themselves as ad-hoc parents for short-lived objects (they live forever); register on the component's own `Disposable` (service, activity, tool window content).
- `Configurable` settings pages: implement `SearchableConfigurable` (settings search) and `Configurable.WithEpDependencies` when the page depends on extensions that may load later (dynamic plugins).

## Dynamic plugins

Goal: plugin should enable/disable without IDE restart unless documented otherwise.

- Only use extension points marked dynamic; `<application-components>`/`<project-components>` and most `<depends>`-heavy features require restart — mark the plugin `<require-restart>true</require-restart>` when needed (native libs, instrumentation, service overrides).
- No service overrides (`testServiceImplementation`, `serviceImplementation` swaps) in dynamic plugins.
- Keep `ActionGroup` IDs stable — dynamic plugins update action groups by ID; unstable IDs break refresh.
- Handle `DynamicPluginListener`/plugin reload events; ensure listeners/subscriptions are disposed on unload (Plugin Verifier reports leaks).
- Settings UIs depending on optional extensions must use `Configurable.WithEpDependencies`.

## Dependencies and packaging

- Keep Gradle dependencies and `plugin.xml` `<depends>` in sync. `bundledPlugin("com.intellij.java")` ↔ `<depends>com.intellij.modules.lang</depends>` or the plugin dep; `plugin(...)`/`compatiblePlugin(...)` ↔ `<depends>` entries.
- Verify real plugin/module IDs with `./gradlew printBundledPlugins`/`printBundledModules` — directory names are not IDs (`java` ≠ `com.intellij.java`).
- Optional deps: `<depends optional="true">` + runtime `PluginManagerCore.isLoaded`/plugin-id checks before touching the optional API. `config-file` deps load the other plugin's descriptor for conditional availability.
- Third-party libs: declare as `implementation`/`compileOnly` correctly; they are packaged under `lib/`. Avoid bundling libs the IDE already ships (Kotlin stdlib via `kotlin.stdlib.default.dependency=false`, JPS/java libs) — duplicates cause `LinkageError`/`NoClassDefFoundError`.
- `instrumentCode` (default on) rewrites bytecode for `@NotNull`/form instrumentation; keep it enabled unless you have a reason, and ensure `externalPrefixes` excludes packages you don't want instrumented (e.g. bundled shaded libs).
- Distribution size matters for marketplace; audit `lib/` before release.

## Remote development / split mode

- Decide explicitly: monolith (default), backend-only, or split (frontend/backend/shared modules). UI/typing assistance that must work in JetBrains Client/remote dev needs frontend modules.
- Requires platform 241.14473+ (`since-build` ≥ 241). Configure `intellijPlatform.splitMode`/`pluginInstallationTarget` and use `runIdeBackend`/`runIdeFrontend`/`runIdeSplitMode` tasks.
- Frontend code must not touch backend-only services/indexes; keep shared code in a module usable by both.
- Test latency: every backend round-trip is user-visible; batch/coalesce aggressively.

## Editor integration

- Actions: extend `AnAction`, implement `update()` (enable/disable cheaply, no I/O) and `actionPerformed()`; register in plugin.xml `<actions>` with `<add-to-group>` anchors.
- UI construction: prefer `FormBuilder`/`DialogWrapper`, `ContentFactory` + `ToolWindow.contentManager`, `JBUI`/`UIUtil` scale-aware APIs, `SearchEverywhere`/`ToolWindowContentUiType` where applicable. Raw Swing layouts produce clipped/overlapping-widget bugs and break HiDPI.
- Editor feedback: `LineMarkerProvider`, `SyntaxEditorHighlighter`/`EditorCustomiser`, `InlayProvider`, `IntentionAction`, `DocumentListener`, `ParserDefinition`+`Lexer`+PSI/stubs/indexes for custom languages, `LocalInspectionTool`/`ExternalAnnotator` for inspections, completion contributors for completion.
- **Debounce anything triggered per keystroke.** Per-file cooldowns, `MergingQueueUiExecutor`, or dirty-flag + single-flight runners. Scanning on every `DocumentEvent` melts the EDT.
- Read file content via `VirtualFile`/`FileDocumentManager`/`PsiDocumentManager` APIs, not `java.io.File` — handles VFS, unsaved buffers, remote files correctly.
- Localization: externalize strings to `messages*.properties`; use `@PropertyKey`/annotations or `AbstractBundle` where the platform supports it; never concatenate translated fragments.

## Icons — plugin logo vs in-plugin icons (two different mechanisms)

Confusing these is the classic "wrong logo" bug. They live in different places and are resolved differently.

### Plugin logo (Marketplace/Plugin Manager)

- **No `plugin.xml` attribute exists.** `<idea-plugin>` only supports `url`, `require-restart`, `visibility`. Do not add `icon=` to the root element — it is invalid and ignored/flagged.
- The logo is **auto-discovered** from `src/main/resources/META-INF/pluginIcon.svg` (light) and `pluginIcon_dark.svg` (optional dark variant). It must land in `META-INF/` inside the built jar — check `unzip -l` output for it.
- Requirements: SVG only (no PNG), 40×40 px, ideally < 2–3 kB, ≥ 2 px transparent padding, legible at 40 px and 80 px, visible on both light and dark backgrounds (separate `_dark` file if needed). Plugin DevKit's *Plugin descriptor → Plugin Logo* inspection flags a missing/invalid logo (2024.3+).

### Action / tool window / extension icons

- The `icon` attribute on `<action>` and extension points accepts **three** forms, tried as icon-path → Icons-class constant → `AllIcons` constant:
  1. **Path**: `/icons/myAction.svg` — relative to the resources root, **leading slash required**.
  2. **Icons class constant**: `MyIcons.MyAction` resolves only if the class is in the **top-level `icons` package**; otherwise the **fully-qualified** name is required (`com.example.plugin.MyIcons.MyAction`). An unqualified name in a custom package silently fails to resolve — this is the usual "wrong/blank icon" cause.
  3. **Platform icon**: `AllIcons.Actions.Refresh` etc. — prefer reusing platform icons when a suitable one exists (browse the Icons list / `AllIcons` sources).
- Icons holder class convention:

  ```kotlin
  package icons
  object MyIcons {
      @JvmField val MyAction = IconLoader.getIcon("/icons/myAction.svg", javaClass)
  }
  ```

  `IconLoader.getIcon(path, Clazz)` requires a leading `/`; it fails loudly when missing. `findIcon` returns `null` — use it only when null is expected. `createLazy` defers loading. Do **not** use internal `IconManager.loadRasterizedIcon` (Plugin Verifier flags internal API).
- File naming in one directory: `name.svg` (light), `name_dark.svg` (dark), `name@2x.svg` / `name@2x_dark.svg` (HiDPI). The platform picks the best variant automatically. SVG needs explicit `width`/`height` (defaults to 16×16) and proper vector structure — icons exported from tools like Inkscape can lack `stroke`/structure the tinting engine expects and render wrong on New UI.
- Sizes: action/toolbar/node/filetype **16×16** (1 px transparent padding — art inside 14×14); tool window **13×13**; gutter **12×12**; New UI tool window adds **20×20** (`@20x20`) + 16×16 compact variants.
- **New UI support** (optional but expected for toolbar/toolwindow icons): create `icons/expui/` variants, a `$PluginName$IconMappings.json` mapping file in resources, and register it via `<iconMapper mappingFile="..."/>` under `com.intellij.iconMapper`. Prescribed content colors: light `#6C707E`, dark `#CED0D6` — wrong colors break contrast when the button is active.
- **Icon caching**: `IconLoader` caches by resource URL — editing an SVG during development often requires an IDE restart/plugin reload to see changes; a stale cached icon is a common "wrong logo" report. Verify icons in a fresh `runIde`, not a hot-reloaded one.
- Animated/progress: `AnimatedIcon`, `AsyncProcessIcon`, `AnimatedIcon.Default`/`Big` — don't hand-roll frame timers.

### Verifying icons actually work

- **Unit/fixture test**: `IconLoader.getIcon("/icons/x.svg", MyIcons::class.java)` non-null, `icon.iconWidth`/`iconHeight` as expected, and rasterize (`ImageUtil.toBufferedImage(icon)`) asserting non-transparent pixels — catches blank/broken SVGs that "load" fine.
- **plugin.xml audit**: every `icon=` value must match one of the three forms above; flag any `icon` attribute on `<idea-plugin>` itself.
- **Built zip**: `unzip -l` must show `*/META-INF/pluginIcon.svg` (+ `_dark`) and `*/icons/*.svg`; `unzip -p '*/META-INF/plugin.xml'` confirms no stray root `icon=` attribute.
- **IDE check**: Plugin DevKit *Plugin Logo* + *plugin.xml validity* inspections; `verifyPluginStructure`/`verifyPlugin` catch descriptor problems.

## Settings and persistence

- `PersistentStateComponent` (`@State`) for settings; storage is managed automatically.
- Validate/degrade gracefully on load: corrupted state must not crash startup — wrap deserialization, provide defaults.
- Never persist absolute machine-specific paths or secrets. For secrets use **Credentials Store**: `PasswordSafe.getInstance().set(CredentialAttributes, Credentials)` with `generateServiceName`/`generateServiceNameWithKey`, and `RoamingType.DISABLED` for sensitive persistent state.
- Heavy/large persisted state: consider `@State` with separate storage or XML/JSON files under config dir; keep `loadState`/`getState` cheap.

## Licensing and monetization

- Paid Marketplace plugins: configure `productDescriptor` in `pluginConfiguration` (`code`, `releaseDate`, `releaseVersion`, `optional`, `eap`) and call JetBrains' licensing APIs (`LicensingFacade`/Check License, `com.intellij.licensing`/`com.jetbrains.ls.plugin` depending on platform version — behavior differs pre/post 2024.3). Do **not** implement local trial counters, plaintext expiry, or homegrown "phone home" checks.
- Keep license checks on background threads; never block UI on validation; cache results and handle offline gracefully.
- Freemium (`optional="true"`) descriptors allow the plugin to run with limited functionality — design feature gates accordingly.

## Compatibility and deprecation

- Check API deprecation **against your `since-build`**, not latest. An API deprecated in 2025.2 is fine if your floor is 2024.2 — but breaks when you raise the floor; track as tech debt.
- Plugin Verifier reports `@Deprecated`, `@ScheduledForRemoval`, `@Experimental`, `@Internal`, `@OverrideOnly`, `@NonExtendable` usages — treat warnings as review items, not noise.
- Common migrations: `StartupActivity` → `ProjectActivity` (`postStartupActivity`); legacy `<application-components>`/`<project-components>` → services/listeners; `ContentFactory` signature changes across versions — check the API at your floor.
- When bumping `since-build`, re-audit every extension point and re-run the full verification ladder on the new floor.

## Silent-failure checklist

Before shipping, grep your own code for:

- `catch (Exception)`/`catch (Throwable)` swallowing errors without logging.
- `!!` on platform lookups that can return null (`service<T>()`, `findClass`, `VirtualFileManager.findFileByUrl`).
- Hardcoded UI strings bypassing `.properties`.
- Direct `java.io`/`File` access where VFS APIs exist.
- PSI/`Document`/`PsiElement` references held across actions without pointers/validity checks.
- Index access without dumb-mode guards.
- Listeners/timers/executors/coroutine scopes never disposed.
- plugin.xml entries pointing at classes that don't exist or wrong packages.
- Declared `<depends>` on modules you don't need (shrinks install base) — and missing ones you do need.
- Version/compat metadata duplicated in multiple files without the Gradle patching mechanism.
- Secrets in `PersistentStateComponent`, source, or logs.
