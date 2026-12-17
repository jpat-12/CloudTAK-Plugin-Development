# AGENTS.md — Operating manual for building CloudTAK plugins

This file is written for an AI coding agent (Claude Code, Cursor, etc.) that has been asked
to **create or modify a CloudTAK plugin**. It front-loads the rules and the failure modes so
you don't have to rediscover them. Humans: this doubles as a tight checklist.

Conventions used below: **MUST / MUST NOT / SHOULD** carry their normal RFC-2119 weight.

---

## 0. Orient before you write

Before generating any code, establish these facts about the target environment. Do not assume.

1. **CloudTAK version.** Read `package.json` `version` at the CloudTAK repo root. The plugin
   API differs across minor versions (controls, settings, runtime bundles, bottom bar,
   breadcrumb history were all added over time). These docs are verified against **14.17.3**;
   [`docs/00-cloudtak-14.md`](docs/00-cloudtak-14.md) lists what changed from 13.x.
2. **The layout.** `app/plugin.ts` + `api/stateless/routes/` = 14.x (and 13.1xx). `api/web/plugin.ts`
   = 13.x before 13.102. Paths below are 14.x; `docs/00` has the mapping.
3. **The contract file.** Read `app/plugin.ts` in the CloudTAK checkout. It is the single
   source of truth for `PluginAPI`, `PluginInstance`, `PluginStatic`, and the config types.
   If it disagrees with this manual, **the file wins.**
4. **The loader.** Read `app/src/main.ts` and `app/src/plugin-loader.ts`. Confirm the discovery
   glob and the `isMapLoadedFully` watcher still look like what Section 2 describes.
5. **Delivery model.** Web-only and no internal reach-ins → a **runtime bundle**
   (`@tak-ps/plugin`, `docs/04` Path 0). Needs persisted server data, a server-held secret,
   `/api/...` endpoints, or CloudTAK internals → **compiled in**, with a **server half** if it
   needs a backend (`docs/03-server-routes.md`). A runtime bundle cannot have a server half.
6. **Repo conventions.** If the plugin repo was made from the TAK development template
   (`TAK-Template-AgentWorkspace`), its `CLAUDE.md` (secrets, SDK licensing, branch and commit
   rules, secret-scan preflight) applies on top of this file; use its
   `templates/gitignore/webtak-cloudtak.gitignore` (copied to `template/.gitignore` here).

---

## 1. Hard rules (the ones that cause real bugs)

- **R1 — Register routes in `install()`, NOT in `enable()`/`disable()`.**
  For compiled-in plugins the runtime calls your `disable()` *before* your first `enable()`
  (the `isMapLoadedFully` watcher runs with `immediate: true` and starts `false`). If `disable()` removes a route,
  the next `enable()`'s `menu.add` fails with *"route not found"*. Add routes once in
  `install()`; never remove them in `disable()`. See Section 2.

- **R2 — `routes.add` BEFORE `menu.add`.**
  `menu.add` validates that the route exists (unless `routeExternal: true`) and silently
  warns + bails if it doesn't. Order matters.

- **R3 — Make `enable()`/`disable()` idempotent and symmetric.**
  `enable()` adds exactly the user-facing surface (menu item, bottom-bar widget, floating
  pane). `disable()` removes exactly that surface and nothing else. Both may be called more
  than once. Wrap removals in `try/catch` — the map store may not be loaded yet.

- **R4 — `markRaw()` every Vue component / icon you hand to the API.**
  Menu icons, route components, floating-pane components, bottom-bar components. Vue must not
  make them reactive. Tabler icons in particular: `markRaw(IconFoo)`. (The float and bottom
  bar APIs `markRaw` internally, but doing it at the call site is harmless and consistent.)

- **R5 — Keys, route names and file names MUST be globally unique and namespaced to your plugin.**
  e.g. menu key `plugin-tak-dispatcher`, route name `home-menu-tak-dispatcher`. A colliding
  menu key replaces the other item (14.x); a colliding bottom-bar key is skipped. Don't name the
  web folder/shim after a file CloudTAK ships (`app/plugins/example.ts`).

- **R6 — Web half MUST type-check and lint clean** with CloudTAK's own config. The image
  build runs `npm run lint && npm run check` in `app/` and **fails the whole build** if your
  plugin doesn't pass. There is no "loaded but broken" state — a bad plugin means no CloudTAK.
  CloudTAK's `npm run lint` doesn't cover `app/plugins-local/`, so lint it explicitly
  (`docs/06-troubleshooting.md`). Runtime bundles aren't checked by CloudTAK at all: run
  `npm run check && npm run lint` in the plugin.

- **R7 — Server route files MUST NOT break CloudTAK's own lint.**
  CloudTAK lints its routes with its own house rules (14.x: oxlint, `no-explicit-any` is an
  error; 13.x: eslint), which change between versions. Put `/* eslint-disable */` **on line 1**
  of each server route file you ship (oxlint honours it) and rely on your own checks plus
  CloudTAK's `tsc`, which still type-checks the file.

- **R8 — Never edit CloudTAK core files to make a plugin work.**
  A plugin is additive: files dropped into `app/plugins-local/<name>/`, a shim
  `app/plugins/<name>.ts`, and `api/stateless/routes/`. If you
  find yourself patching `plugin.ts`, `main.ts`, a core route, or a core store, stop — that's a
  CloudTAK change, not a plugin, and it won't survive an upgrade. Raise it with the user.

- **R9 — Prefer the public surface (`@tak-ps/cloudtak`) over reaching into internals.**
  See Section 4. Reaching into `../../../src/...` works (compiled in only) but is unsupported
  and breaks on upgrades. Do it only when the public API genuinely can't express what you need, and isolate
  it in a `lib/` client so there's one place to fix later.

---

## 2. The lifecycle (memorize this)

Discovery and execution, from `app/src/main.ts` + `app/src/plugin-loader.ts` (14.17.3):

```ts
// BUILD TIME: a static glob compiles every compiled-in plugin into the bundle.
const plugins = import.meta.glob(['../plugins/*.ts', '../plugins/*/index.ts'], { eager: true });

// STARTUP: install() runs once per plugin. If the map is already loaded, enable() follows at once.
for (const path in plugins) await installPlugin(path, plugins[path].default);
void startPlugins();          // runtime bundles stored on the device, loaded the same way

// RUNTIME: enable on map-ready, disable on map-not-ready. immediate:true ⇒ for compiled-in
// plugins the FIRST call is disable() with the map not loaded, BEFORE any enable().
watch(() => mapStore.isMapLoadedFully, (isLoaded) => setPluginsEnabled(isLoaded), { immediate: true });
```

Consequences you must design around:
- A runtime bundle usually loads after the map, so it gets `install()` → `enable()` with no
  `disable()` first; an admin disabling or deleting it calls `disable()` on the running client.
- `install(app, api)` is your **one-time setup**: register routes, build clients, detect
  environment. Returns the instance (often `new MyPlugin(api)`).
- `enable()` / `disable()` are a **toggle that fires repeatedly** across the session and on
  every navigation that flips map readiness. Treat them as "show my UI" / "hide my UI", not
  "construct" / "destruct".
- The plugin file's `default` export MUST be a class with a `static install()` and instance
  `enable()`/`disable()` — i.e. it implements `PluginInstance` and its constructor/`install`
  match `PluginStatic`.

---

## 3. File layout the build expects

The discovery glob is `['../plugins/*.ts', '../plugins/*/index.ts']` relative to
`app/src/`. **But** CloudTAK's `.dockerignore` sends only `app/plugins/*.ts` (and `README.md`)
to the Docker build. So on 14.x a compiled-in web half lands as:

```
app/plugins/<name>.ts                     # single-file plugin, or …
app/plugins-local/<name>/index.ts         # multi-file plugin (entry MUST be index.ts) …
app/plugins/<name>.ts                     # … plus this one-line shim:
    export { default } from '../plugins-local/<name>/index.ts';
```

> Silent failure #1: a folder at `app/plugins/<name>/` passes every local check and is missing
> from the image. Silent failure #2: cloning a whole repo with `plugin/index.ts` puts the entry
> one level too deep for the glob (`WEB_PLUGINS` does this). Both "install" fine and never
> appear. See `docs/04-build-install-deploy.md`.

A recommended **source repo** layout for a compiled-in plugin (an installer copies the halves
into place — mirror `template/`):

```
my-plugin/
  plugin/            # → app/plugins-local/<name>/ + shim app/plugins/<name>.ts
    index.ts         #   entry (class implementing PluginInstance)
    package.json     #   dev-only (editor types); not copied into CloudTAK
    tsconfig.json
    components/*.vue
    lib/*.ts         #   API clients, map helpers — isolate internal reach-ins here
  server/            # → each *.ts copied to api/stateless/routes/
    plugin-<name>.ts
  install.sh         # detects the CloudTAK layout, copies both halves, rebuilds
  README.md
```

A runtime bundle's repo is flat: `index.ts`, `lib/`, `vite.config.ts` (`definePlugin`),
`package.json` with `cloudtak-plugin build`/`upload` — see `docs/04` Path 0.

---

## 4. Public API vs. internal reach-ins

**Supported, stable** — import from the published surface:

```ts
import type { PluginAPI, PluginInstance, MenuItemConfig,
              BottomBarItemConfig, DBFeature } from '@tak-ps/cloudtak';
```

`@tak-ps/cloudtak` is a Vite alias to `app/plugin.ts` in a compiled-in plugin, and the npm
types package of the same file for a runtime bundle.
Everything exposed on `PluginAPI` is intended for plugins. Full reference:
[`docs/02-plugin-api-reference.md`](docs/02-plugin-api-reference.md).

**Unsupported but sometimes necessary** — reaching into CloudTAK internals by relative path:

```ts
import { std } from '../../../src/std.ts';                 // authed API client
import { normalize_geojson } from '@tak-ps/node-cot/normalize_geojson';
// mapStore.worker.db.add(...) for placing CoT markers, SubscriptionChat, ProfileConfig, ...
```

None of these work in a runtime bundle. In a compiled-in plugin they are how real plugins
(e.g. the dispatcher) get things the public API doesn't cover yet —
calling your own server routes, dropping CoT markers, posting mission chat. They **will**
break across CloudTAK versions. Rules: keep every reach-in behind a thin wrapper in `lib/`,
comment *why* the public API didn't suffice, and re-verify them on each CloudTAK bump.

---

## 5. Definition of done

Before you tell the user it's finished:

- [ ] Compiled in: `./install.sh --no-build <CloudTAK>`, then CloudTAK's `vue-tsc --noEmit`
      and `eslint --config eslint.config.js plugins/ plugins-local/` in `app/`, and `tsc --noEmit`
      + `oxlint` on your route in `api/`, pass (R6/R7; commands in `docs/06`).
- [ ] Runtime bundle: `npm run check && npm run lint && npm run build` pass; `version` bumped;
      `cloudtak` range set.
- [ ] 14.x: the web half is in `app/plugins-local/<name>/` + shim, not a folder in `app/plugins/`.
- [ ] Routes registered in `install()`; `disable()` removes only what `enable()` added (R1).
- [ ] Every component/icon passed to the API is `markRaw`'d (R4).
- [ ] Keys/route names are namespaced and unique (R5).
- [ ] If there's a server half: each route file starts with `/* eslint-disable */` on line 1 (R7) and
      defines TypeBox `req`/`res` schemas (`docs/03-server-routes.md`).
- [ ] No CloudTAK core file was modified (R8).
- [ ] `install.sh` (or documented steps) copies both halves to the right paths and rebuilds.
- [ ] README states the minimum CloudTAK version you tested against.

## 6. What NOT to do (anti-patterns seen in the wild)

- ❌ Using `WEB_PLUGINS` for a plugin that has a server half. It only handles the web half,
  clones the repo too deep, and drops `server/*.ts` where the web build type-checks and
  fails. Use an installer that places both halves. (`docs/04`.)
- ❌ Copying a plugin folder into `app/plugins/<name>/` on 14.x. `.dockerignore` drops it from the
  image. Use `app/plugins-local/<name>/` + the shim. (`docs/00` §3.)
- ❌ Expecting a runtime bundle to add server routes, or to import `../../../src/...`. It can't.
  (`docs/03`.)
- ❌ Storing secrets in `api.settings`: every signed-in user can read them.
- ❌ Mutating the maplibre map directly with custom layers/sources when CloudTAK's feature DB
  + worker can do it. Markers go through `mapStore.worker.db.add(...)`, not raw `map.addLayer`,
  so they participate in CoT, DataSync, and persistence. (`docs/05`, recipe: CoT marker.)
- ❌ Expecting a hard refresh to load your rebuilt plugin. A service worker intercepts
  requests; the user must do **Settings → Refresh App** (or close all tabs). Runtime bundles
  update via **Settings → Plugins → Restart to update**. (`docs/04`.)
- ❌ Storing secrets/tokens in the plugin. The web half runs in the browser. Auth is the
  user's bearer token, attached automatically by `std()`.
