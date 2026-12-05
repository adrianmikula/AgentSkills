# Assets and Publishing

Use this resource whenever a Roblox project references meshes, models, decals, textures, sounds, animations, videos, UI images, places, or Open Cloud APIs.

## Core rule

Every asset ID must be intentional, registered, owned/authorized, and verified before it ships. Third-party marketplace/free-model assets can carry nested references that break a place at runtime or violate permissions.

## Asset registry pattern

Centralize IDs instead of scattering literals through code.

Recommended structure:

```text
assets/
  model-ids.json
  image-ids.json
  audio-ids.json
  animation-ids.json
  manifest.json
src/shared/config/
  asset-ids.ts
  asset-registry.ts
```

Each entry should capture:

- Logical name.
- Asset type.
- `rbxassetid://` value or `0`/empty placeholder.
- Source (uploaded file, external provider, engine default, temporary placeholder).
- Owner/creator context if known.
- Status (`draft`, `uploaded`, `moderating`, `verified`, `deprecated`).

Code should consume registries through typed helpers, not raw strings when avoidable.

## Validation checklist

Before using an asset:

- [ ] ID format is valid (`rbxassetid://<numeric-id>` or the API's expected format).
- [ ] ID is nonzero and not a placeholder.
- [ ] Asset type matches the property consuming it (Image vs Decal vs Mesh vs Animation vs Audio).
- [ ] Creator/group owns the asset or has granted permission.
- [ ] Asset is not still in moderation if it must load immediately.
- [ ] Fallback behavior is explicit and logged.
- [ ] Repo-side audit passes.

## Repo-side audits

Implement or adapt scripts that check:

- Empty strings and malformed IDs.
- `rbxassetid://0`.
- IDs missing from registries.
- Duplicate IDs with conflicting metadata.
- Asset references embedded in script source, attributes, StringValues, and JSON.
- `.rbxl`/`.rbxm` place/model files for nested asset references where tooling permits.

A useful split:

- Fast repo audit: scan source/config/registry files.
- Ownership audit: query Roblox APIs or inspect creator metadata.
- Studio audit: enumerate the live DataModel and preload assets.

## Place-file and DataModel audits

Place files can contain objects not represented in source control. Audit them before publish:

- Scan instance properties that accept asset IDs.
- Scan GUI text properties (`TextLabel.Text`, `TextButton.Text`, `TextBox.Text`), attributes, `StringValue.Value`, and other string-bearing properties for embedded `rbxassetid://` literals or encoded payloads — injected asset URLs routinely hide outside script source.
- Scan script source for dynamically loaded asset IDs and injection-prone calls.
- Treat unreferenced subtrees inside third-party models (e.g., `Credits`, `Runtime`, `FX*`/`VFX*`-style generated folders) as hostile until proven safe; deleting the subtree is usually safer than sanitizing it.
- On `StreamingEnabled` places, streamed-out instances may be missing during scans — audit the saved place file or disable streaming while scanning.
- Ignore plugin-only UI containers when they cannot ship with the place.
- Distinguish Roblox-owned/default assets from third-party assets.

Remediation options:

- Delete junk/test subtrees carrying bad references.
- Re-upload assets under the project's creator account and rewrite IDs.
- Obtain permission from the owner/group.
- Replace with project-owned or Roblox-owned assets.

## Open Cloud publishing rules

When automating asset uploads:

- Use least-privilege API keys.
- Confirm required API systems, operations, creator access, and IP allowlist settings.
- Treat `403 PERMISSION_DENIED` as a credentials/scope/allowlist problem until proven otherwise.
- Read the current API docs before writing upload code; multipart field names, endpoints, and async operation shapes change.
- Poll asynchronous operations until `done` before reading the resulting asset ID.
- Verify the returned asset type and ID before writing it to a registry.
- Expect new assets to pass through moderation before reliable runtime use.

Common failure modes to check first:

- Wrong multipart field name.
- Missing API scope or creator access.
- IP-restricted API key.
- `.env` parsing dropping the last line when no trailing newline exists.
- Using an HTTP client helper that does not support the needed method or returns different field casing.
- Assuming an upload endpoint is synchronous.
- Downloading third-party asset content without the required session/auth path.
- Compressing/encrypted CDN responses that the HTTP client cannot decode.

## Asset-type constraints

Roblox asset types have different rules. Verify current documentation before bulk publishing:

- Meshes may require content obtained through allowed delivery paths.
- Animations may require Roblox-produced model files and may not be downloadable/re-uploadable through generic asset delivery.
- Images for `ImageLabel`, `Decal.Texture`, `Texture.Texture`, skyboxes, and viewport images need image-compatible asset IDs.
- Audio uploads can have monthly/account limits.
- Some asset types cannot be freely re-uploaded or moderated quickly.

Do not build a generic "upload anything" pipeline without checking these constraints.

## Safe publishing workflow

1. Build the place locally with Rojo.
2. Run repo-side asset audit.
3. Run DataModel/place-file audit if a place file exists.
4. Verify ownership/permissions for every non-owned or uncertain ID.
5. Upload required assets and update registries.
6. Re-run audits.
7. Playtest in Studio.
8. Get explicit human approval.
9. Publish place/assets.
10. Re-audit the published place or verify in a live/test session.

## Agent safety

- Never commit `.env`, cookies, API keys, or session tokens.
- Never paste secrets into scripts, docs, logs, or prompts.
- Do not run publish commands autonomously.
- Do not rewrite IDs in binary place files by hand; use supported tooling or Studio workflows.
- If an asset's ownership cannot be proven, treat it as unsafe.
