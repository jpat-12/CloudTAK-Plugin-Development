# 00 — What changed in CloudTAK 14

Read this first if you learned CloudTAK plugins on 13.x, or if you are porting a plugin. Checked
against **CloudTAK v14.17.3** (2026-12-15): `app/plugin.ts`, `app/src/main.ts`,
`app/src/plugin-loader.ts`, `api/bin/plugin.ts`, `api/stateless/routes/plugin.ts`,
`.dockerignore`, `Dockerfile` and `CHANGELOG.md` at that tag.

The short version: **there are now two ways to ship a plugin**, the source tree moved, and the
Docker build silently drops plugin folders that used to work.

---

## 1. Two delivery models

| | **Runtime bundle** (new in 14.2) | **Compiled in** (the 13.x model, still works) |
|---|---|---|
| What you ship | `.tar.gz` with `manifest.json` + one `index.js` | Source files copied into a CloudTAK checkout |
| Built by | [`@tak-ps/plugin`](https://www.npmjs.com/package/@tak-ps/plugin) (`cloudtak-plugin build`) | CloudTAK's own image build (`vue-tsc` + eslint + vite) |
| Installed by | Admin uploads it: **Admin → Plugins**, or `cloudtak-plugin upload` (`POST /api/plugin/bundle`) | `install.sh`, `WEB_PLUGINS`, or infra-TAK, then an API image rebuild |
| Rebuild CloudTAK? | No | Yes, 5–15 min |
| Who runs it | Each user opts in under **Settings → Plugins**; it is stored on the device and runs offline, also on iOS/Android | Everyone, always |
| Server half (`/api/...` routes, own DB tables) | **Not possible**: a bundle is browser code only | Yes |
| Can import CloudTAK internals (`../../../src/...`) | No: only `PluginAPI` and the four shared modules | Yes (unsupported, breaks on upgrades) |
| `api.settings` (per-plugin JSON on the server) | Yes | No: throws, the API isn't scoped to a plugin |
| Version gate | `cloudtak` semver range in the manifest; server and client refuse outside it | Whatever your README says |

**Which to pick:**

- Web-only plugin (menu, panels, map, controls, bottom bar, reading features) → **runtime bundle**.
  It's what upstream now documents ([`dfpc-coe/CloudTAK-Plugin-Sample`](https://github.com/dfpc-coe/CloudTAK-Plugin-Sample)
  was converted to it on 2026-12-11).
- Needs its own `/api/...` endpoints, its own Postgres tables, server-held secrets, or a
  CloudTAK internal (CoT writes through `mapStore.worker.db`, mission chat) → **compiled in**.
  This repo's [`template/`](../template/) is a compiled-in plugin.

Upstream marks runtime plugins **beta**: "the plugin API may change between releases"
(CHANGELOG v14.2.0).

## 2. The source tree moved (13.102 → 14)

| Thing | 13.14-era path | 14.x path |
|---|---|---|
| Web app root | `api/web/` | `app/` |
| The contract | `api/web/plugin.ts` | `app/plugin.ts` (published as `@tak-ps/cloudtak`) |
| Plugin loader | `api/web/src/main.ts` | `app/src/main.ts` + `app/src/plugin-loader.ts` |
| Web plugins | `api/web/plugins/<name>/` | `app/plugins/<name>.ts` (a folder needs `plugins-local/`, see §3) |
| Server routes | `api/routes/` | `api/stateless/routes/` |
| Route imports | `../lib/auth.js`, `../lib/config.js` | `../../common/auth.js`, `import type Config from '../config.js'` |
| API lint | eslint | oxlint (`api/.oxlintrc.json`, `--type-aware`) |
| `WEB_PLUGINS` handler | inline in `api/Dockerfile` | `api/bin/plugin.ts`, run from the root `Dockerfile` |

`app/` moved in v13.102.0; routes moved to `api/stateless/` with the stateful/stateless API
split. infra-TAK 10.3.x shipped a 13.77 build that mixes them (web under `api/web/`, routes under
`api/stateless/routes/`), so an installer should detect the layout rather than assume one.
[`template/install.sh`](../template/install.sh) does.

## 3. `.dockerignore` drops plugin folders (since 13.116.1)

CloudTAK's `.dockerignore` contains:

```
app/plugins/*
!app/plugins/*.ts
!app/plugins/README.md
```

So a folder you copy to `app/plugins/<name>/` **passes every local check** (`npm run check`,
`npm run lint`, `vite build` on your machine) **and then is not in the Docker build context**.
The image builds without it and the plugin silently never loads. Only single files
`app/plugins/<name>.ts` reach the image.

The fix used by the CrowdCAD plugin (and now `template/install.sh`):

```
app/plugins-local/<name>/index.ts        ← the whole plugin folder (not ignored)
app/plugins-local/<name>/components/…
app/plugins-local/<name>/lib/…
app/plugins/<name>.ts                    ← one-line shim, matched by the ../plugins/*.ts glob:
    export { default } from '../plugins-local/<name>/index.ts';
```

`plugins-local/<name>/` sits at the same depth as `plugins/<name>/`, so relative reach-ins such
as `../../../src/std.ts` from `lib/` still resolve. Remove any old `app/plugins/<name>/` folder
when you add the shim, or a local build loads the plugin twice.

Two side effects to know:

- `npm run lint` in `app/` lints `./plugins/` only, so code under `plugins-local/` is **not
  linted** by CloudTAK's build. It is still type-checked (`vue-tsc` follows the shim's import).
  Lint it yourself (see [`06-troubleshooting.md`](06-troubleshooting.md)).
- `WEB_PLUGINS` is not affected: it clones inside the Docker build, after the context is sent.

## 4. `WEB_PLUGINS` changed

Now `api/bin/plugin.ts`, run by the root `Dockerfile` before the web build:

- Clones each URL into `app/plugins/<repo-name>/` (`git clone --depth 1`), so the repo root must
  hold `index.ts` (glob `../plugins/*/index.ts`). Still web-only; still can't place a server half.
- **Pinning:** `https://github.com/you/plugin.git#v1.2.0` (tag, branch or SHA).
- **Public assets:** the repo's `public/` folder is copied into the web app's `public/`. The
  build fails if a file would overwrite a core CloudTAK asset.
- Separators: commas or whitespace. Set it in CloudTAK's `.env` (`WEB_PLUGINS=`), passed to the
  build by `docker-compose.yml`; `bin/build.js --plugin <url>` resolves each to its current SHA.

## 5. Lifecycle details that changed

From `app/src/main.ts` + `app/src/plugin-loader.ts` (14.17.3):

```ts
installCorePlugins(api);              // CloudTAK's own menu & controls are now "core plugins"
useMapStore(pinia).menu.seal();       // remembers the core menu items
useMapStore(pinia).controls.seal();
app.use(router);

const plugins = import.meta.glob(['../plugins/*.ts', '../plugins/*/index.ts'], { eager: true });
initPluginLoader(app, api);
for (const path in plugins) await installPlugin(path, plugins[path].default);   // compiled in
void startPlugins();                  // runtime bundles from the device, not awaited

watch(() => mapStore.isMapLoadedFully, (isLoaded) => setPluginsEnabled(isLoaded), { immediate: true });
```

- The toggle is now `isMapLoadedFully` (was `isLoaded`). Still `immediate: true`, so a
  compiled-in plugin still gets **`disable()` before its first `enable()`** (AGENTS.md R1 holds).
- `installPlugin()` calls `enable()` right away if the map is already loaded. A runtime bundle
  usually loads after the map, so it gets `install()` → `enable()` with no `disable()` first.
- `menu.add` with a key that already exists now **replaces** the item. `menu.remove` of a core
  key restores the sealed core item rather than deleting it.
- Runtime bundles are unloaded (their `disable()` runs) when an admin disables or deletes the
  plugin; an updated bundle runs on the next app start (**Restart to update**).

## 6. New in `PluginAPI` (13.14 → 14.17)

| Member | Since | What |
|---|---|---|
| `api.controls.add/remove` | 14.5.1 | Buttons in the map control column, in groups |
| `api.settings.list/get/set/delete` | 14.7.0 | Per-plugin JSON on the server: 1 MB a value, 5 MB and 1000 keys a plugin; any user reads, only System Admins write. **Runtime bundles only** |
| `api.plugin` | 14.2.0 | `{ id, name }` of the server's record, runtime bundles only |
| `api.profile.get/stream/list` | 13.116 | Read-only user preferences (units etc.) |
| `api.cot.history/historyAll` | 13.115 | CoT history from the TAK Server |
| `api.breadcrumb.history.*` | 13.115 / 14.1.1 | Load, record, list, stream, clear history points; `popup` and `style` registries |
| `api.feature.streamOne(uid)` | — | Observable of one feature |
| `MenuItemConfig.order`, `badge` (function) | 14.5.0 | Menu position; badges can follow a live count |

Full surface: [`02-plugin-api-reference.md`](02-plugin-api-reference.md). The contract file
wins over these docs: `app/plugin.ts` at your tag, or the TypeDoc upstream publishes from it.

## 7. Other 14.x changes that touch plugins

- **CSP:** `script-src` allows `blob:` (14.2.0) so stored bundles can be imported. `connect-src`
  is still `'self'`: a plugin can't `fetch()` another host. Use the admin-whitelisted proxy
  (`POST /api/proxy`, limits configurable since 14.14.0) or `GET /api/proxy/image` for images.
  Admins can extend the CSP with `NGINX_CSP_<DIRECTIVE>` env vars.
- **`std()`:** CloudTAK's own code moved to the typed `server` client (14.16.0). `std()` is still
  exported from `app/src/std.ts` in 14.17.3 and `plugin.ts` itself uses it, so compiled-in
  plugins that call it keep working, but treat it as an internal that can go away.
- **`@tak-ps/cloudtak` on npm** is the types package for `app/plugin.ts`. Since 14.16.0 it no
  longer fails `npm ci` in a plugin with `patch-package: not found`.
- **Node 24:** `app/` and `@tak-ps/plugin` declare `engines.node >= 24`.

---

## Porting checklist (13.x compiled-in plugin → 14.x)

- [ ] Web half to `app/plugins-local/<name>/` + shim `app/plugins/<name>.ts` (§3), or convert to a
      runtime bundle if it has no server half and no internal reach-ins.
- [ ] Server route to `api/stateless/routes/`, imports rewritten (§2). Keep `/* eslint-disable */`
      as line 1: oxlint honours it, and `no-explicit-any` is an error in 14.
- [ ] Relative reach-ins still resolve from `plugins-local/<name>/` (same depth); re-check each one
      against 14's `app/src/`.
- [ ] `@tak-ps/cloudtak` dev dependency points at `app/`, not `api/web/`.
- [ ] README states the CloudTAK version you tested (and, for a bundle, set `cloudtak` in
      `vite.config.ts`).
- [ ] After install: **Settings → Refresh App**.
