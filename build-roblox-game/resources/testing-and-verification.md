# Testing and Verification

Use this resource to establish a fast, deterministic verification loop for a Roblox `roblox-ts` project.

## Verification ladder

Run checks in this order:

| Stage | Purpose | Typical command | When |
|---|---|---|---|
| Signal | Fast compile/test/lint feedback | `npm run build`, `npm run test`, `npm run lint` | Every change |
| Confidence | Broader tests or project-specific audits | `npm run test:all`, `npm run audit:*` | Before PR |
| Runtime | Studio sync/playtest or headless Roblox execution | `npm run rojo:serve`, Studio Play Solo, Open Cloud test place | Runtime-visible changes |
| Production | Place/asset publish | project publish script | Explicit approval only |

Keep the inner loop fast. Defer slow Studio/Open Cloud checks to confidence or release stages.

## Test taxonomy

### Unit tests

Best for:

- Pure TypeScript/Luau functions.
- Config validation.
- Serializers/deserializers.
- State transitions.
- Economy/progression rules.
- AI decision helpers with injected dependencies.

Write them in `src/**/*.spec.ts` or `src/**/__tests__/*.spec.ts`, compile with the project, and run through the Lune/Jest-style runner.

### Integration tests

Best for:

- Service/controller interactions with mocked Knit.
- Remote payload validation.
- Profile load/save migrations with mocked stores.
- Asset registry validation.

Keep engine dependencies mocked. Do not call live DataStores, Open Cloud, or asset delivery from unit tests.

### Studio/runtime tests

Best for:

- Rojo mapping correctness.
- Knit startup order.
- Remote replication timing.
- Proximity prompts, tools, character spawning, physics, animations.
- UI rendering and input.

Use manual checklists, in-game test commands, TestEZ in Studio, or Open Cloud execution sessions when appropriate. Document the exact steps because agents cannot always operate Studio.

## Lune + Jest/TestEZ setup

A CLI runner must bridge compiled `roblox-ts` output and the Lune runtime. The runner generally needs to:

1. Discover compiled spec modules under `out/` or source-mapped spec locations.
2. Create mock Roblox globals (`game`, `workspace`, `script`, services, enums, datatypes).
3. Mirror the filesystem/DataModel hierarchy so `WaitForChild` and `script.Parent` resolve.
4. Hook `require` to load compiled modules lazily.
5. Provide task scheduling shims (`task.spawn`, `task.defer`, `task.wait`, `task.delay`).
6. Provide signal mocks with `Connect`, `Fire`, `Wait`, and `Disconnect`.
7. Isolate `beforeEach`/`afterEach` state per spec.
8. Print failures with file, test name, and stack/context.

See `resources/templates/lune/jest.luau` for a starter skeleton. It is intentionally minimal; expand mocks only for APIs the code actually uses.

## Mocking rules

- Mock at boundaries: services, remotes, DataStores, asset providers, time, random, and Roblox-only APIs.
- Prefer real pure functions over mocking them.
- Keep mocks faithful to the Roblox API contract, including signal argument order and `IsA` class relationships where relevant.
- Reset mutable global state between tests.
- Do not let one spec's mock leak into another.

## Flaky-test prevention

Avoid tests that depend on:

- Real elapsed time.
- Randomness without seeds or injected RNG.
- Physics simulation timing.
- Network/asset availability.
- Studio-only services.
- Order-dependent global state.

Use:

- Fixed timestamps or injected clocks.
- Deterministic seeds.
- Threshold assertions for movement (`distance decreased`) rather than exact coordinates.
- Explicit waits/polling only when testing async orchestration, with bounded retries.
- Per-test cleanup and deterministic spec ordering.

When a flaky test appears, fix the test or the nondeterministic boundary; do not just retry forever.

## Useful test commands

Typical package scripts:

```json
{
  "test": "lune run lune/jest",
  "test:watch": "lune run lune/jest --watch",
  "test:ci": "lune run lune/jest --ci",
  "audit:assets": "lune run lune/asset-audit",
  "audit:ownership": "lune run lune/asset-ownership"
}
```

Adapt to the project's runner. `COMMANDS.md` should list expected durations and commands that are known broken.

## Studio verification checklist

For runtime-visible changes, verify as applicable:

- [ ] `rojo serve` connects and syncs without missing instances.
- [ ] Server starts without errors.
- [ ] Client starts without infinite yields or nil remote errors.
- [ ] UI appears and responds to input.
- [ ] Server-authoritative action round-trips correctly.
- [ ] Disconnect/reconnect or second-player behavior works.
- [ ] Output window has no unexpected errors/warnings.
- [ ] Assets load and fallback behavior is intentional.

## CI recommendations

A practical CI pipeline:

1. Install Node dependencies and toolchain.
2. `npm run build`.
3. `npm run test`.
4. Lint generated/source Luau if the project checks it.
5. Optional asset audit.
6. Optional `rojo build` to prove the place file builds.
7. Optional Studio/Open Cloud smoke test on a non-production place.

Do not make publishing part of ordinary CI. Publishing is a separate approved release action.
