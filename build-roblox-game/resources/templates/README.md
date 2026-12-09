# Starter Templates

Copy these files into a new Roblox game repository and adapt names, versions, and commands to the project.

## Suggested copy targets

| Template | Target |
|---|---|
| `package.json` | `package.json` |
| `tsconfig.json` | `tsconfig.json` |
| `default.project.json` | `default.project.json` |
| `wally.toml` | `wally.toml` |
| `rokit.toml` | `rokit.toml` |
| `foreman.toml` | `foreman.toml` |
| `selene.toml` | `selene.toml` |
| `.gitignore` | `.gitignore` |
| `.env.example` | `.env.example` |
| `src/server/main.server.ts` | `src/server/main.server.ts` |
| `src/client/main.client.ts` | `src/client/main.client.ts` |
| `src/shared/utils/logger.ts` | `src/shared/utils/logger.ts` |
| `src/shared/config/asset-ids.ts` | `src/shared/config/asset-ids.ts` |
| `lune/jest.luau` | `lune/jest.luau` |
| `docs/AGENTS.md.template` | `AGENTS.md` |
| `docs/COMMANDS.md.template` | `COMMANDS.md` |
| `docs/COMMON_ISSUES.md.template` | `docs/COMMON_ISSUES.md` |
| `docs/code-review-checklist.md.template` | `docs/standards/code-review-checklist.md` |

## Notes

- Treat all files as starting points, not production-final code.
- Replace placeholder game names and service names.
- Keep generated/package directories out of source control according to the project `.gitignore`.
- Expand the Lune mock runner only for APIs the project actually uses.
- Read `../project-scaffold.md`, `../roblox-ts-patterns.md`, and `../testing-and-verification.md` before adapting the templates.
