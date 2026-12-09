---
name: build-roblox-game
description: Scaffold and build Roblox games with roblox-ts, Rojo, Wally, Knit, Roact, TestEZ/Lune, Selene/Luau-lsp, and Open Cloud asset/publishing workflows. Use when creating a new Roblox experience, converting a game design into a repo-ready vertical slice, debugging Roblox/roblox-ts startup or networking issues, debugging Roblox Studio/Player runtime issues on Linux (Vinegar/Sober), setting up agent-friendly verification, or auditing assets/place files before publish.
version: 1.1.0
---

# Build Roblox Game

Build Roblox experiences as typed, testable, agent-maintainable codebases. Prefer a server-authoritative architecture, strict TypeScript compiled by `roblox-ts`, Rojo file sync, Wally/Rokit-managed dependencies, and fast local verification before any Studio or publishing step.

## Operating model

Treat the repository as the source of truth. Roblox Studio is a runtime and asset environment, not the primary place to invent architecture. Keep durable decisions in docs, commands in a catalogue, recurring failures in a common-issues doc, and production-impacting operations behind explicit human approval.

## Workflow

### 1. Intake and architecture

Before writing code, establish:

- Core gameplay loop and MVP scope.
- Client/server responsibilities and authoritative state.
- Persistence requirements, if any.
- UI framework choice (`Roact` is the default for typed UI).
- Networking model: Knit services/controllers, RemoteFunctions, RemoteSignals, or a simpler explicit remote layer.
- Asset pipeline: mesh/model/image/audio/animation sources, ownership, and registry format.
- Testing boundary: pure Luau/TS unit tests via Lune, Studio integration checks, and manual playtest checklist.
- Publishing requirements: place upload, asset upload, Open Cloud scopes, and approval gates.

For state machines, persistence, remotes, retries, scheduling, spawning/lifecycle, or other critical flows, first consult the `upstream-reference` skill and mirror the documented contract of the chosen library or platform pattern.

### 2. Scaffold the repository

Create a conventional layout:

```text
src/
  client/       # LocalScripts/controllers/UI entrypoints
  server/       # Scripts/services/bootstrap
  shared/       # Types, config, pure utilities
  __tests__/    # or colocated *.spec.ts files
docs/
  codebase/     # architecture and environment docs
  development/  # setup and troubleshooting guides
  standards/    # review checklists
  tasks/        # active plans/status, if used
lune/           # CLI test runner and mocks
assets/         # source assets and ID registries
scripts/        # reusable operational scripts
```

Use the templates in `resources/templates/` as starting points, then adapt names and commands to the project. Do not hand-edit generated directories such as `out/`, `Packages/`, `DevPackages/`, Wally `_Index` folders, or compiled Lua output.

### 3. Build a vertical slice first

Implement one complete loop before broad systems:

- Server owns state and validates actions.
- Client renders state and sends intent.
- Shared types/config define the contract.
- At least one fast automated test covers the critical pure logic.
- `npm run build` and the fast test command pass before expanding scope.

### 4. Harden Roblox-specific behavior

Apply the lifecycle, networking, asset, performance, and testing rules in the resources below. The highest-risk areas are startup races, yielding inside framework init hooks, client/server API mismatches, unvalidated remotes, unsafe asset references, and flaky tests caused by real time or incomplete mocks.

### 5. Verify before review or publish

Minimum verification for code changes:

- TypeScript build passes.
- Fast unit tests pass.
- Lint/typecheck for touched Luau files passes when applicable.
- Relevant docs/checklists are updated.
- No secrets, generated files, or managed package directories are changed.
- Studio playtest is performed for runtime-visible changes when feasible.
- Security scans pass before publish: CLI source scan (`audit:security` or equivalent) and a Studio/place-file backdoor scan, per `resources/security-scanning.md`.

Publishing assets or places is production-impacting. Require explicit human approval and follow `resources/assets-and-publishing.md`.

## Required resources

Load only the resources needed for the current phase:

| Need | Resource |
|------|----------|
| New repo layout, config files, starter code | `resources/project-scaffold.md` |
| Agent workflow, docs, issue/PR discipline, living documentation | `resources/agent-workflow.md` |
| Knit lifecycle, remotes, services/controllers, Roact, persistence, performance | `resources/roblox-ts-patterns.md` |
| Lune/TestEZ setup, mocks, flaky-test prevention, verification ladder | `resources/testing-and-verification.md` |
| Asset registries, permissions, Open Cloud publishing, place-file audits | `resources/assets-and-publishing.md` |
| Security scanning: CLI source scanners (luau-lens, Plut, onyx-scan) and Studio anti-backdoor plugins | `resources/security-scanning.md` |
| Symptom-to-cause debugging for common Roblox/roblox-ts failures | `resources/troubleshooting.md` |
| Copyable config/source/doc templates | `resources/templates/` |

## Non-negotiables

- Server is authoritative for gameplay state and rewards.
- Client code renders, predicts cautiously, and requests intent; it does not own truth.
- Strict TypeScript; avoid `any` unless unavoidable and documented.
- No `Map`/`Set`/complex objects across remotes unless the transport explicitly supports them; serialize to arrays/plain tables.
- No yielding work inside framework init hooks that block startup.
- No silent fallback logic. Log failures with enough context to diagnose them.
- No secrets in source control; use `.env` and fail fast with clear errors.
- No asset ID should be unregistered or unverified before publishing.
- No `git commit`, `git push`, force operation, branch deletion, or production publish without explicit human approval.

## Output expectations

When using this skill:

- State the chosen architecture and why.
- Keep `SKILL.md`-level guidance concise; put detailed checklists/examples in `resources/`.
- For implementation work, report files changed, verification commands run, and any Studio/manual steps still required.
- For debugging work, identify the root cause before changing code and preserve a regression test where practical.
