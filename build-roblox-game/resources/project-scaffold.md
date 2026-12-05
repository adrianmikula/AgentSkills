# Project Scaffold

Use this resource when creating a new Roblox game repository or restructuring an existing one around `roblox-ts` + Rojo.

## Recommended repository layout

```text
.
├── src/
│   ├── client/
│   │   ├── main.client.ts
│   │   ├── controllers/
│   │   ├── components/
│   │   └── __tests__/
│   ├── server/
│   │   ├── main.server.ts
│   │   ├── services/
│   │   ├── managers/
│   │   └── __tests__/
│   ├── shared/
│   │   ├── config/
│   │   ├── types/
│   │   ├── utils/
│   │   └── __tests__/
│   └── globals.d.ts
├── lune/
│   ├── jest.luau
│   └── mocks/
├── assets/
│   ├── models/
│   ├── images/
│   └── audio/
├── docs/
│   ├── codebase/
│   ├── development/
│   ├── standards/
│   ├── tasks/
│   └── COMMON_ISSUES.md
├── scripts/
├── default.project.json
├── package.json
├── tsconfig.json
├── wally.toml
├── rokit.toml
├── foreman.toml
├── selene.toml
├── .env.example
└── .gitignore
```

Adapt the layout to the game, but preserve these boundaries:

- `src/shared`: pure types, constants, serializers, and utilities usable by both peers.
- `src/server`: authoritative gameplay, persistence, remote handlers, spawning, economy, anti-cheat checks.
- `src/client`: rendering, input, UI, local prediction/cosmetics, and thin service proxies.
- `lune/`: test runtime only; do not put production code here.
- `assets/`: source media and generated ID registries, not loose one-off IDs scattered through code.
- `scripts/`: reusable shell/Luau operational scripts; document them in `scripts/README.md`.

## Toolchain choices

| Concern | Recommended tool |
|---|---|
| TypeScript → Luau | `roblox-ts` (`rbxtsc`) |
| File sync / place build | Rojo |
| Roblox Lua dependencies | Wally |
| Tool version management | Rokit or Foreman |
| Server/client framework | Knit (`@rbxts/knit`) for service/controller structure |
| UI | Roact (`@rbxts/react`, `@rbxts/react-roblox`) |
| Persistence | `@rbxts/profile-store` or DataStore wrappers chosen deliberately |
| CLI tests | Lune + `@rbxts/jest`/TestEZ-style specs |
| Luau lint | Selene |
| Luau language server | `luau-lsp` |

Install dependencies through package managers. Do not hand-edit `node_modules`, `Packages`, `DevPackages`, `out`, or Wally index folders.

## Minimum package scripts

Adapt names, but keep the fast inner loop explicit:

```json
{
  "scripts": {
    "build": "node node_modules/roblox-ts/out/CLI/cli.js",
    "watch": "node node_modules/roblox-ts/out/CLI/cli.js -w",
    "test": "lune run lune/jest",
    "lint": "selene src",
    "rojo:serve": "rojo serve",
    "rojo:build": "rojo build",
    "wally:install": "wally install"
  }
}
```

If the project uses `rbxtsc` directly, `"build": "rbxtsc"` is acceptable. Prefer one canonical command and document it in `COMMANDS.md`.

## Rojo mapping rules

The Rojo project must map compiled output into the correct Roblox services:

- `out/shared` → `ReplicatedStorage.TS` or another shared replicated location.
- `out/server` → `ServerScriptService.TS`.
- `out/client` → `StarterPlayer.StarterPlayerScripts.TS`.
- `include` or the package include folder → replicated packages consumed by compiled code.
- Static assets referenced by code should be represented explicitly in the project tree or loaded through a controlled asset registry.

Use `$ignoreUnknownInstances` carefully. It is useful for preserving Studio-created content, but it can also hide sync mistakes. Document which service trees are repo-managed versus Studio-managed.

## TypeScript configuration rules

Start from `resources/templates/tsconfig.json`.

Key requirements:

- `strict: true`.
- `rootDir: "src"`, `outDir: "out"`, `baseUrl: "src"`.
- `moduleDetection: "force"` so every file is treated as a module.
- `resolveJsonModule: true` when JSON registries are imported.
- `typeRoots` includes `node_modules/@rbxts`.
- JSX settings only if Roact is used.

Avoid `any`. If a boundary truly requires it, keep it isolated, document why, and prefer `unknown` plus a narrow cast.

## Environment and secrets

Create `.env.example` with placeholders only. Typical variables:

- `ROBLOX_UNIVERSE_ID`
- `ROBLOX_PLACE_ID`
- `ROBLOX_CREATOR_ID`
- `ROBLOX_CREATOR_TYPE`
- `ROBLOX_API_KEY` for Open Cloud, if publishing is automated
- Optional session cookies or tool paths only when a script genuinely requires them

Rules:

- `.env` is gitignored.
- Scripts fail fast with a clear message when a required variable is missing.
- Never print secret values in logs or errors.
- Document each variable in `.env.example`.

## Starter docs to create on day one

- `AGENTS.md` — repo-specific agent rules and pointers to skills.
- `COMMANDS.md` — fast/slow commands and commands to avoid.
- `docs/COMMON_ISSUES.md` — recurring runtime/test/build issues.
- `docs/codebase/ARCHITECTURE.md` — module boundaries and data flow.
- `docs/development/SETUP.md` — toolchain install and first-run steps.
- `docs/standards/code-review-checklist.md` — merge checklist.

These docs are part of the product for agent-assisted development. Do not leave them as optional cleanup.

## First vertical slice checklist

- [ ] Empty repo builds with `npm run build`.
- [ ] Rojo project opens in Studio and syncs without missing modules.
- [ ] Server service starts and client controller connects.
- [ ] One remote path works end-to-end.
- [ ] One shared pure function has a unit test.
- [ ] `npm run test` runs without Studio.
- [ ] `.env.example`, `.gitignore`, and command docs exist.
