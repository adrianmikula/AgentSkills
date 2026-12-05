# Security Scanning

Use this resource when auditing a Roblox codebase or place file for malicious scripts, backdoors, exploit-prone patterns, and leaked secrets. Security scanning has two distinct layers — do not confuse them:

1. **Source scanning (CLI)** — analyzes your roblox-ts/Luau code for exploit holes and unsafe patterns. Catches bugs in *your* code.
2. **Place/DataModel scanning (Studio plugins + place-file scripts)** — inspects the live place for injected scripts and payloads hidden in third-party models. Catches malware that never touches your repo.

A complete audit needs both. Malware from free/marketplace models lives in the place file, so CLI source scanners alone will miss it; conversely, Studio plugins cannot see your roblox-ts `src/` TypeScript.

## CLI scanners (roblox-ts / Rojo projects)

For roblox-ts projects, scanners must run against the **compiled Luau in `out/`** (what Rojo syncs into Studio), not `src/*.ts`. Run `npm run build` first.

| Tool | Install | Notes |
|------|---------|-------|
| **luau-lens** | `npm i -D github:isaiahagi/luau-lens` | Free, MIT. Rules: `remote-unvalidated`, `client-reward`, `datastore-unprotected`, `require-asset-id`, `loadstring`, `busy-loop`. Run `luau-lens out`. Known false positive: roblox-ts compiles `for` loops into `while true do ... break`, tripping `busy-loop` — treat those as noise; use `--fail-on never` for report mode until the rule matures. |
| **Plut** | `cargo install --git https://github.com/XopoIII/Plut` | Rust, Apache-2.0/MIT. 40+ taint-style rules tracking client-controlled values into server-trusted operations. Requires recent rustc (1.88+; check `rustc --version` before installing). Has `plut studio`/`plut place` modes for non-Rojo sources and SARIF/CI output. |
| **onyx-scan** | `pip install onyx-scan` (PyPI) | Scans `.rbxlx` place files; includes an executing emulator that replays findings under a mocked Roblox API. Source-available under FSL-1.1 — do not build a competing hosted service on it. |
| **GuardBlox** | Same author as Plut (XopoIII) | Earlier sibling, 37 rules, CI-focused. Superseded by Plut for new setups. |

Suggested `package.json` wiring:

```json
"audit:security": "npm run build && luau-lens out --fail-on never"
```

Keep it report-mode initially; promote to a failing gate only after triaging false positives.

## Studio plugins (place-file / DataModel scanning)

Install from the Creator Store or GitHub. Prefer open-source plugins whose code you can read — a security plugin executes with full Studio permissions, so it is itself a trust decision.

| Plugin | Source | Best for |
|--------|--------|----------|
| **roblox-backdoor-scanner** (theluckystrike) | github.com/theluckystrike/roblox-backdoor-scanner | 23 rules: `require` by asset ID, `loadstring`/`HttpGet`, `game:GetObjects`/`InsertService:LoadAsset`, `string.char` payload building, obfuscator markers (Luraph, IronBrew, MoonSec), Discord webhooks, known virus script names. Read-only, no web requests. |
| **Exploit Auditor** (Ibrahim9876Q) | github.com/Ibrahim9876Q/roblox-exploit-auditor | Backdoors plus remote-security review and a live play-test that tries speed/fly/noclip cheats against your own character. Everything local. |
| **Advanced Anti-Backdoor** | DevForum (un1ND3X) | Heuristic checks plus optional cloud LLM verification of flagged scripts (confidence score + line number). BYOK supported; sends flagged script code to a third-party backend — review privacy terms first. |
| **Luaudit** | luaudit.com / Creator Store | AI-assisted audit via MCP or hosted Claude audit. Paid subscription; plugin sends place scripts to their service. Good for periodic deep audits, not daily scanning. |
| **ShieldScan**, **Sniper's Anti-Virus** | DevForum | Lighter-weight script-source scanners; fine as a second opinion. |

## Coverage gaps scanners miss

Real-world incidents show payloads hiding **outside script source**. When auditing a place file, also check:

- `TextLabel.Text` / `TextButton.Text` / `TextBox.Text` inside GUI elements (including GUIs nested inside Workspace models — they don't render but still carry payloads).
- Instance **attributes** holding long encoded/reversed strings.
- `StringValue.Value` and other string-bearing properties.
- Obfuscated decoder scripts: tiny LocalScripts that read an attribute, reverse/`string.char` a string, and write it into a GUI `Text` property — the payload then appears only at runtime.
- Fake "error" dialogs: fullscreen GUIs instructing the user to paste a command-bar script are social engineering, not real Roblox errors. Legitimate Roblox errors never ask you to run scripts.

For `.rbxl` place files, extend Lune-based audits (e.g. `lune/asset-ownership.luau`-style scripts) to gmatch asset IDs and suspicious API names inside decompressed place data — raw byte scans see nothing in LZ4-compressed files.

## Workflow

1. `npm run build` then `npm run audit:security` (CLI layer) — triage findings, fix or document false positives.
2. In Studio, run a backdoor-scanner plugin over the place before every publish, especially after inserting any third-party/free model.
3. Run the place-file/Lune audit for asset IDs, GUI text payloads, and attributes.
4. Treat unreferenced subtrees in third-party models (`Credits`, `FX*`, `VFX*`, `Runtime`) as hostile until proven safe — delete rather than sanitize.
5. If a finding is confirmed malicious: remove the subtree, save the place, and re-run all scans. Warn collaborators not to run any "suggested fix" scripts from error dialogs.
