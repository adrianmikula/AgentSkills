# roblox-ts Patterns

Use this resource for architecture and implementation patterns in a `roblox-ts` + Rojo + Knit/Roact codebase. Adapt names to the project; preserve the boundaries and lifecycle rules.

## Architecture boundaries

### Server-authoritative model

The server owns:

- Canonical entity state.
- Player inventory, currency, progression, and persistence.
- Validation of every client action.
- Spawning/despawning authoritative objects.
- Economy, rewards, cooldowns, and anti-abuse checks.

The client owns:

- Rendering, animation, camera, UI, and input capture.
- Local cosmetic prediction where safe.
- Requesting actions from the server.
- Displaying server-confirmed state.

Shared code owns:

- Type definitions.
- Constants and balance/config values.
- Pure helpers and serializers.
- Asset ID registries.

### Module organization

Prefer small modules with one responsibility:

- `services/` for framework entrypoints and remote exposure.
- `managers/` or `systems/` for domain logic.
- `shared/types/` for contracts.
- `shared/config/` for tunables.
- `client/components/` for Roact UI.
- `client/controllers/` for input/state orchestration.

Avoid giant service files that mix lifecycle, domain logic, networking, and UI. Extract pure logic so it can be tested without Roblox instances.

## TypeScript rules

- Enable strict mode.
- Use `@rbxts/services` for engine services.
- Use `typeIs`/`typeOf` or explicit type guards instead of JavaScript `typeof` where roblox-ts semantics differ.
- Avoid `any`; use `unknown` plus narrowing or a precise cast.
- Prefer `export =` for module-style files and `export const/class` consistently with the existing codebase.
- Use `ReadonlyArray`, `Record`, and explicit interfaces for network payloads.
- Treat JSON imports as config/registry data, not hidden behavior.

### Network serialization

Do not send these across remotes unless the transport explicitly supports them:

- `Map`
- `Set`
- Functions/callbacks
- Roblox `Instance` references unless the API contract expects them and replication is guaranteed
- Circular or deeply nested custom objects

Serialize to:

- Arrays for ordered collections.
- `Record<string, T>` or tuples for keyed data.
- Primitive fields plus IDs for entities.
- Explicit DTOs rather than leaking internal state objects.

Example DTO shape:

```ts
interface EntitySyncData {
    id: string;
    position: Vector3;
    state: string;
    revision: number;
}
```

Send only the fields the client needs. Keep server-only fields out of sync payloads.

## Knit lifecycle

Knit is a common choice, but the same rules apply to any service/controller framework.

### Server

- `KnitInit()` should perform synchronous setup only: assign dependencies, configure fields, register callbacks that do not yield.
- Do not call yielding APIs in `KnitInit()` (`WaitForChild`, `DataStore`, `InsertService`, HTTP, `task.wait`). They can delay service registration and client startup.
- Move yielding work into `task.spawn` inside `KnitStart()` or a dedicated async initialization method.
- Start background loops in `KnitStart()`, not before services are registered.
- Connect player lifecycle events in `KnitStart()`.

### Client

- The client cannot assume the server has finished initialization.
- If the framework requires a replicated folder/module state created by the server, wait for it before starting the client framework.
- Connect `RemoteSignal` handlers only after the framework start promise has resolved, unless the signal proxy is guaranteed to exist earlier.
- Put remote-signal wiring in a dedicated method invoked after start resolves.

### RemoteFunctions vs RemoteSignals

- Use request/response RemoteFunctions for actions that need a result.
- Use RemoteSignals/events for state updates and notifications.
- Validate arguments on the server for every remote.
- Return serializable results or `{ ok: boolean; error?: string }`-style envelopes for expected failures.
- Do not trust client timestamps, positions, ownership, currency, or cooldown state.

### Client proxy context

When wrapping Knit service methods in client proxies, preserve the intended receiver. Framework proxies can change `this`; pass the service instance explicitly or call a named function rather than relying on method shorthand context.

## Roact UI patterns

- Keep components presentational where possible.
- Store server-confirmed state in a controller/store; components receive props.
- Use Roact hooks/state for local UI state.
- Do not call services directly from deeply nested components; expose controller methods.
- Clean up timers, connections, and subscriptions on unmount.
- Design for mobile and gamepad if the project targets them.
- Avoid rebuilding large trees every frame; memoize or split components when profile shows UI cost.

## Persistence

For player data:

- Define a versioned profile template in shared config/types.
- Use ProfileStore or the chosen DataStore wrapper according to its documented lifecycle.
- Load data before granting authoritative state that depends on it, or use an explicit loading gate.
- Save on leave and on important checkpoints; handle session locking and retries per the library contract.
- Validate and migrate old profiles instead of silently resetting them.
- Never let the client write persistent state directly.

## Spawning and lifecycle

- Server creates authoritative entities and assigns IDs.
- Clients receive creation/update/removal events or snapshots.
- Every spawned entity needs an owner/manager responsible for cleanup.
- Disconnect signals, destroy instances, clear timers, and release pooled objects on removal.
- Use object pooling only when ownership and cleanup are explicit.
- Guard against double-spawn, stale callbacks, and re-entrant state transitions.

## Performance patterns

- Batch state sync instead of sending per-entity updates when many entities change.
- Use level-of-detail or distance culling for expensive visuals.
- Keep server tick rates reasonable; move cosmetic interpolation to clients.
- Avoid per-frame table allocations in hot loops.
- Cache service references and asset lookups.
- Profile before optimizing; document measured bottlenecks.

## Error handling and observability

- Log errors with module/operation context and `tostring(err)` or stack traces where available.
- Use environment-aware logging: verbose in Studio/dev, quieter in production.
- Do not silently swallow errors. If a fallback is required, make it explicit, logged, and reviewed.
- Isolate failures per entity/player where possible so one bad actor does not stall the whole loop.
- Add admin/debug commands for health checks, state inspection, and asset verification.

## Security rules

- Treat every remote argument as hostile.
- Rate-limit expensive actions and validate range/type/ownership.
- Do not expose server-only modules through `ReplicatedStorage`.
- Do not put secrets, API keys, or sensitive place IDs in client-visible code unless they are intentionally public.
- Audit payload surfaces beyond script source: GUI text, attributes, and value objects can carry injected asset URLs or encoded code that script-only scans miss.
- Sanitize text displayed to other players where the platform allows rich text.
