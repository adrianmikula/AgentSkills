# Troubleshooting

Use this resource when diagnosing Roblox/`roblox-ts`/Rojo/Knit/Roact/TestEZ failures. Match the symptom first, then verify the root cause before changing code.

## Startup and lifecycle failures

### Infinite yield waiting for a framework folder/service

**Likely causes:**

- Client started before server-created replicated state existed.
- A `KnitInit`/init hook yielded on network, DataStore, asset loading, or `WaitForChild`.
- Rojo mapping placed a module where the runtime cannot find it.
- A circular dependency or missing import prevented server startup.

**Checks:**

- Confirm server script actually ran and reached framework start.
- Move yielding work out of init hooks into spawned post-start tasks.
- On client, wait for the required replicated marker before framework start.
- Verify `default.project.json` maps compiled output into the expected services.

### `attempt to index nil with 'Connect'` or missing remote after framework start

**Likely causes:**

- Remote/event proxy connected before it was created/replicated.
- Client lifecycle hook ran before server remote creation completed.
- Service/controller name mismatch.

**Fix pattern:**

- Keep init fast.
- Connect remote signals only after the framework start promise resolves.
- Use explicit typed accessors instead of assuming proxy fields exist.

### Client/server API mismatch

**Examples:**

- Using a client-only callback on the server.
- Using a server-only service/property on the client.
- Assuming chat, GUI, physics, or DataStore APIs behave identically on both peers.

**Fix:**

- Check the Roblox API page for where the API is implemented.
- Prefer `RBXScriptSignal` subscriptions over callback properties when the callback is client-only.
- Keep legacy fallbacks only when the project supports both chat systems and dedupe appropriately.

## roblox-ts compile/runtime issues

### `Could not find Rojo data` or unresolved modules

**Likely causes:**

- `node_modules/@rbxts` is not mapped into the Rojo tree.
- `tsconfig` paths/baseUrl do not match source aliases.
- `out/` is stale or `npm run build` was not run.
- Package scope folders are missing from `default.project.json`.

**Checks:**

- Rebuild after dependency/config changes.
- Confirm the Rojo project includes the package include folder and scoped package path.
- Confirm imports use configured aliases.

### TypeScript passes but runtime fails

**Likely causes:**

- Roblox-only globals unavailable in Lune tests.
- `script.Parent` assumptions differ between runtime and test mocks.
- `Map`/`Set`/instances/functions crossed a remote boundary.
- Yielding code ran in a context that cannot yield.
- `typeof`/`typeIs` confusion or incorrect enum usage.

**Checks:**

- Reproduce in Studio output, not just compiler.
- Add a targeted unit test for serialization/pure logic.
- Verify every remote payload is a plain serializable DTO.

### `string.format` drops arguments

**Cause:** extra args without matching placeholders are ignored.

**Fix:** prefer template literals or ensure every arg has a `%s`/`%d` placeholder. Coerce non-string values intentionally.

## Knit/framework issues

### Service methods unavailable or wrong `this`

**Likely causes:**

- Client proxy invoked without preserving service context.
- Component tried to access a service directly instead of through the controller/framework boundary.
- Service not imported/registered before start.

**Fix:**

- Preserve explicit receiver/context.
- Register services/controllers through the framework.
- Keep client components behind controller methods.

### Slow startup or client hangs

**Likely causes:**

- Yielding calls in init hooks.
- Asset/model/data preloading on the startup path.
- Wait loops without timeout or progress reporting.

**Fix:**

- Move slow work to spawned tasks after framework start.
- Show progress for long loads.
- Cache/preload assets during loading screens or idle periods.

## UI issues

### Roact UI does not update

**Likely causes:**

- State mutated without triggering re-render.
- Props not passed/reactive store not subscribed.
- Component unmounted/remounted incorrectly.
- Server event connected after mount assumption.

**Checks:**

- Verify state update path and subscription cleanup.
- Check component tree keys and props.
- Confirm remote event fires after UI is ready.

### Mobile/gamepad input fails

**Likely causes:**

- Keyboard/mouse-only input handling.
- GUI buttons not selectable/gamepad-compatible.
- Touch target sizes too small.

**Fix:**

- Use Roblox input abstractions and UI selection.
- Test with actual device/gamepad where possible.

## Physics, characters, and tools

### Character/humanoid missing errors

**Likely causes:**

- Code ran before character spawn.
- Character was removed/reset.
- Tool equipped before character hierarchy existed.

**Fix:**

- Wait for `CharacterAdded` and validate `Humanoid`/`RootPart` before use.
- Re-check references after respawn.
- Disconnect old character connections.

### ProximityPrompt not working

**Likely causes:**

- Prompt attached to a part that cannot support it.
- Prompt created before the target instance existed.
- Distance/line-of-sight/hold settings wrong.
- Multiple prompts or parent hierarchy changed.

**Fix:**

- Attach prompts to valid BaseParts.
- Create prompts after target setup.
- Verify `MaxActivationDistance`, `RequiresLineOfSight`, `HoldDuration`, and enabled state.
- Rebuild prompts when the target model changes.

### Pathfinding/movement jitter or failure

**Likely causes:**

- Destination inside obstacle or unreachable.
- Agent parameters wrong for character size.
- Movement and animation speeds disagree.
- Direct movement used where pathfinding is required.

**Fix:**

- Validate destination with raycasts/bounds.
- Use pathfinding for obstacle-rich movement.
- Scale animation/movement speeds consistently.
- Add timeout/give-up behavior and state reset.

## Test failures

### Tests pass in Studio but fail in Lune or vice versa

**Likely causes:**

- Mock missing a Roblox API or signal behavior.
- `script` hierarchy differs.
- Test depends on real engine timing.
- Enum/datatype/global not mocked.

**Fix:**

- Improve mock fidelity at the boundary used by the test.
- Prefer pure logic extraction for deterministic tests.
- Keep engine integration tests separate.

### Flaky tests

**Likely causes:**

- Real time/randomness.
- Shared mutable state.
- Async callbacks not awaited.
- Physics/network/asset dependencies.

**Fix:**

- Inject clocks/RNG.
- Reset state in `beforeEach`/`afterEach`.
- Await promises or advance controlled schedulers.
- Remove external dependencies.

### `beforeEach`/`afterEach` leaks

**Cause:** custom runner does not isolate hooks/state per spec.

**Fix:**

- Run setup/teardown around each test.
- Protect teardown with error reporting.
- Reset mocks, signals, tags, and shared registries.

## Asset and publishing failures

### Asset fails to load in Studio or live game

**Likely causes:**

- Invalid/zero/malformed ID.
- Wrong asset type for the property.
- Asset owned by another creator without permission.
- Asset still moderating.
- Nested reference inside a model/place file.

**Checks:**

- Run repo audit and DataModel audit.
- Verify ownership and asset type.
- Check Output for the exact asset ID/property path.

### Open Cloud upload fails

**Likely causes:**

- Missing API scope.
- Creator mismatch.
- IP allowlist.
- Wrong request format/field names.
- Async operation not polled.
- Required asset content not obtainable through allowed API.

**Checks:**

- Verify key scopes and creator ID.
- Read current API docs.
- Inspect status/body without logging secrets.
- Poll operation status to completion.

### `.env` value missing

**Likely causes:**

- File lacks trailing newline and parser drops last line.
- Variable name typo.
- `.env` not loaded by the script.

**Fix:**

- Ensure `.env` ends with newline.
- Use a consistent env loader.
- Fail fast with the variable name, never the value.

## Hidden payloads and injection

### Place scans clean but injected behavior still appears

**Symptoms:**

- Script-source scans (`require(<id>)`, `loadstring`, `GetObjects`, `LoadAsset`, webhook URLs) come back clean, but the place still shows injected UI (fake dialogs, purchase prompts, kick/teleport behavior) or loads remote assets at runtime.
- The payload is not in `LuaSourceContainer.Source` at all — it lives in ordinary instance properties.

**Where payloads hide:**

- GUI text properties: `TextLabel.Text`, `TextButton.Text`, `TextBox.Text`. A benign-looking "Credits"/label element can carry an `rbxassetid://` URL or an encoded blob that a script later consumes.
- Attributes and value objects: `Instance:GetAttributes()`, `StringValue.Value`, and numeric values used as data.
- Unreferenced subtrees inside third-party models — junk folders (`Credits`, `Runtime`, `FX*`/`VFX*`-style generated content) that no game code references are the most common backdoor carriers. Treat them as hostile until proven otherwise; deleting the subtree is usually safer than sanitizing it.
- `StreamingEnabled` places: streamed-out instances may be absent during scans. Audit the saved place file or disable streaming while scanning.

**Obfuscation patterns to recognize:**

- Scripts that read an attribute or GUI text, transform it (`string.reverse`, `string.char`, byte arithmetic, base64), and write it into another property or `loadstring` — the payload never appears literally in source.
- Code pushed far to the right of a line (hundreds of spaces) so it is invisible without horizontal scrolling.
- Strings assembled from pieces (`"re" .. "quire"`, `("gnirtsdaol"):reverse()`).

**Fix pattern:**

- Do not rely on script-source scans alone. Scan every string-bearing surface: GUI `Text`, `Value` on value objects, attributes, and script source.
- For third-party debris, delete the whole unreferenced subtree rather than trying to clean it.
- After cleanup, re-run the scan and Play Solo. If the behavior persists, the trigger script is elsewhere — widen the scan to instance names, attributes, and non-script properties before assuming the place is clean.

## When to escalate

Escalate to a human when:

- Studio or published-place access is required.
- Asset ownership/permission cannot be proven.
- Publishing or destructive data operations are needed.
- A fix would require changing product scope or architecture.
- The same issue persists after the documented checks.
