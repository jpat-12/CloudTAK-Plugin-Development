# 01 — Architecture

How CloudTAK plugins are discovered, built, and run. Read this once and the rest of the docs
are reference. Verified against **CloudTAK 14.17.3**. Coming from 13.x? Read
[`00-cloudtak-14.md`](00-cloudtak-14.md) first.

---

## Two delivery models

Since 14.2 a web plugin reaches users in one of two ways:

- **Runtime bundle.** Built with `@tak-ps/plugin` into a `.tar.gz` (`manifest.json` + one
  `index.js`), uploaded by an admin, and loaded by each client at runtime (web, iOS, Android).
  No CloudTAK rebuild. Browser code only.
- **Compiled in.** Source files copied into a CloudTAK checkout and baked into the API image by a
  rebuild. Everyone gets it. The only model that can carry a server half.

Both use the same contract (`PluginStatic` / `PluginInstance` / `PluginAPI` from `app/plugin.ts`)
and the same lifecycle. The rest of this page covers both; differences are called out.

---

## The two halves (compiled-in plugins)

CloudTAK 14 is one repo with an Express/Node **API** (`api/`) and a Vue 3 **web client**
(`app/`), built into one image:

```
CloudTAK/
  app/
    plugin.ts                ← THE CONTRACT (PluginAPI, PluginInstance, config types)
    src/main.ts              ← plugin discovery (build-time glob) and lifecycle wiring
    src/plugin-loader.ts     ← installPlugin(), runtime bundle loading, enable/disable
    src/std.ts               ← std() / server: authed API clients (internal)
    plugins/                 ← <name>.ts files only reach the Docker build (.dockerignore)
      example.ts             ← upstream no-op example
      <name>.ts              ← your one-line shim → ../plugins-local/<name>/index.ts
    plugins-local/<name>/    ← WEB HALF of a multi-file plugin (see 00-cloudtak-14.md §3)
  api/
    index.ts                 ← boots the stateful hub and/or the stateless API
    stateless/lib/server/api.ts ← schema.load('../../routes/') = api/stateless/routes/
    stateless/routes/        ← SERVER HALF lands here: plugin-<name>.ts
    common/auth.ts           ← Auth.as_user() etc.
  .dockerignore              ← app/plugins/* except *.ts and README.md
```

- **Web half** → a Vue/TS module. This is the part everyone calls "the plugin." Required.
- **Server half** → optional route files, only if your plugin needs its own `/api/...`
  endpoints (its own DB tables, a proxy that holds a secret, etc).

Most non-trivial compiled-in plugins ship both, and the web half calls the server half over
HTTP via `std()`. A runtime bundle has no server half and no way to import `std()`
([`03-server-routes.md`](03-server-routes.md#server-side-plugins-in-cloudtak-14)).

---

## Discovery & build

### Compiled in

A static glob in `app/src/main.ts`:

```ts
const plugins = import.meta.glob(['../plugins/*.ts', '../plugins/*/index.ts'], { eager: true });
```

- An entry must resolve to **`app/plugins/<name>.ts`** or **`app/plugins/<name>/index.ts`**.
  Nesting deeper (`plugins/<name>/plugin/index.ts`) is invisible to the glob.
- **But** the Docker build only receives `app/plugins/*.ts` (`.dockerignore`). A folder copied
  into `app/plugins/` works locally and is missing from the image. Put the folder in
  `app/plugins-local/<name>/` and add the shim `app/plugins/<name>.ts`:
  `export { default } from '../plugins-local/<name>/index.ts';`
  (`WEB_PLUGINS` clones inside the build, so its folders do reach the glob.)
- `eager: true` and build-time: **adding/removing a plugin requires rebuilding the API image**.
- The image build runs `npm run lint && npm run check && npm run build` in `app/`. A plugin that
  fails type-check fails **the entire image**. `npm run lint` covers `app/plugins/` but not
  `app/plugins-local/`, so lint that yourself ([`06-troubleshooting.md`](06-troubleshooting.md)).

The Vite config (`app/vite.config.ts`) aliases the public import path:

```ts
'@tak-ps/cloudtak': path.resolve(import.meta.dirname, './plugin.ts'),
```

### Runtime bundle

`@tak-ps/plugin` builds your entry (default `index.ts`) into one ES module. Imports of `vue`,
`vue-router`, `@tak-ps/vue-tabler` and `maplibre-gl` resolve to the client's own copies
(`globalThis.__CLOUDTAK__`, filled by `initPluginLoader`); everything else is bundled, CSS is
injected, assets become data URIs. The server stores the bundle in S3; a client that opted in
stores it on the device and `import()`s it from a `blob:` URL on every start.

---

## The lifecycle

From `app/src/main.ts` and `app/src/plugin-loader.ts` (14.17.3, trimmed):

```ts
const api = new PluginAPI(app, router, pinia);
installCorePlugins(api);                          // CloudTAK's own menu items & map controls
useMapStore(pinia).menu.seal();
useMapStore(pinia).controls.seal();
app.use(router);

initPluginLoader(app, api);
for (const path in plugins) await installPlugin(path, plugins[path].default);  // compiled in
void startPlugins();                              // runtime bundles from the device

watch(() => mapStore.isMapLoadedFully, (isLoaded) => setPluginsEnabled(isLoaded), { immediate: true });

// plugin-loader.ts
async function installPlugin(id, plugin, identity?) {
    const instance = await plugin.install(host.app, identity ? host.api.scoped(identity) : host.api);
    if (enabled) await instance.enable();          // map already loaded → enable now
    instances.set(id, instance);
}
async function setPluginsEnabled(state) {
    enabled = state;
    for (const instance of instances.values()) await (state ? instance.enable() : instance.disable());
}
```

| Method | Called | Purpose | Put here |
|--------|--------|---------|----------|
| `static install(app, api)` | once per load | one-time setup | **route registration**, build API clients, environment detection. Returns `new MyPlugin(api)`. |
| `enable()` | when the map is fully loaded (repeats); right after `install()` if it already is | "show my UI" | `menu.add`, `controls.add`, `bottomBar.add`, map layers, default floating panes |
| `disable()` | when the map is not loaded (repeats, **and once before the first enable** for compiled-in plugins); when an admin disables/deletes a runtime bundle | "hide my UI" | remove **only what `enable()` added** |

### The disable-before-enable trap

For compiled-in plugins the watcher is `immediate: true` and the map isn't loaded yet, so the
first lifecycle call is `disable()`. If `disable()` tears down a **route**, the following
`enable()` calls `menu.add` against a missing route and it fails ("route not found"). Fix:

```ts
static async install(app, api) {
    api.routes.add({ path: 'my-panel', name: ROUTE_NAME, component: MyPanel }, 'home-menu');
    return new MyPlugin(api);
}
async enable()  { this.api.menu.add({ key: MENU_KEY, route: ROUTE_NAME, /* … */ }); }
async disable() { try { this.api.menu.remove(MENU_KEY); } catch { /* map not loaded */ } }
```

**Rule:** routes are registered once in `install()` and never removed; `enable`/`disable`
manage the menu/controls/bottom-bar/float surface. (Upstream's runtime sample instead adds the
route in `enable()` and removes it with `api.router.removeRoute()` in `disable()`. That also
works because it re-adds the route before `menu.add` every time; the `install()` pattern is
simpler and safe in both models.)

---

## Server half: route loading (compiled in only)

The stateless API loads every file in `api/stateless/routes/` at boot
(`api/stateless/lib/server/api.ts`):

```ts
await schema.load(new URL('../../routes/', import.meta.url), config, { silent: !!config.silent });
```

So a plugin's server half is: **drop `plugin-<name>.ts` into `api/stateless/routes/`** (13.x
before the API split: `api/routes/`). Each file default-exports
`async function router(schema, config)`. Full pattern in
[`03-server-routes.md`](03-server-routes.md).

The API build runs `npm run lint` (oxlint) then `tsc`. A broken route file fails the image.
Plugin route files start with `/* eslint-disable */` (oxlint honours it) and rely on the plugin
repo's own checks (`AGENTS.md` R7).

---

## Request flow at runtime

```
┌─────────────────────────── Browser (CloudTAK web client) ───────────────────────────┐
│  Vue app                                                                             │
│   ├─ core CloudTAK UI (core plugins: menu, controls)                                 │
│   ├─ compiled-in plugin → std('/api/your-thing')     ← bearer token auto-attached     │
│   │                     → mapStore.worker.db.add(cot) ← place CoT markers (internal)  │
│   └─ runtime bundle     → api.settings / api.feature / api.map … (PluginAPI only)     │
└─────────┼───────────────────────────────────────────────────────────────────────────┘
          │ HTTPS (CSP connect-src 'self': same origin only; other hosts via /api/proxy)
┌─────────▼───────────────────────── CloudTAK API (Node/Express) ─────────────────────┐
│  schema.load('api/stateless/routes/')                                                │
│   ├─ core routes (/api/marti/…, /api/profile, /api/plugin/…, /api/proxy, …)          │
│   └─ your plugin-<name>.ts  →  /api/your-thing                                        │
│         ├─ Auth.as_user(config, req)      ← validate the bearer token                │
│         ├─ config.pg.execute(sql`…`)      ← your own Postgres tables                  │
│         └─ config.models.*                ← CloudTAK's data models                    │
└──────────────────────────────────────────────────────────────────────────────────────┘
```

The web half never holds a service credential. It carries the **logged-in user's bearer
token**, which `std()` attaches and the server half validates with `Auth.as_user`.

---

## Versioning & stability

The plugin API is still moving: 14.x alone added runtime bundles, `controls`, `settings`,
history styling and menu ordering, and removed `api_version` from bundle manifests. Treat it
as a moving target:

- **Pin a version.** State the CloudTAK version you tested in your README. For a bundle, set the
  `cloudtak` semver range (e.g. `>=14.7.0`): the server refuses the upload and clients refuse to
  load it outside that range.
- **The contract file is truth.** `app/plugin.ts` at your target tag (or the TypeDoc upstream
  publishes from it) defines what exists. Don't trust memory or these docs over it.
- **Public surface is stable-ish; internals are not.** Relative reach-ins (`../../../src/...`,
  `mapStore.worker.db`, `SubscriptionChat`, `std()`) break between versions — wrap them in
  `lib/` and re-verify on each bump (`AGENTS.md` §4). Bundles can't use them at all.

### Which tag of this guide to use

This guide is tagged once per CloudTAK version it was checked against: `cloudtak-<version>`, for
example `cloudtak-14.19.2`. Use the newest tag that isn't newer than your CloudTAK. `dev` and `main`
follow the newest check.

| Guide tag | CloudTAK | What was checked |
|---|---|---|
| `cloudtak-14.19.2` | 14.19.2 (2026-12-21) | The template lints, type-checks and builds in CI. `app/plugin.ts`, `app/src/main.ts`, `app/src/plugin-loader.ts`, `api/nginx.conf.js`, `app/eslint.config.js` and `.dockerignore` are the same as in 14.17.3; `app/src/std.ts` gained a tile-config helper (`getTilesConfig`). |
| (not tagged) | 14.17.3 (2026-12-15) | The text of the docs was written against this version. |

To add a version:

1. Run the **Build in CloudTAK** workflow with the new CloudTAK tag. If it fails, fix the template and docs.
2. Compare the files named in the table between the two CloudTAK tags, and update the docs for any change.
3. Set `CLOUDTAK_TAG` in `.github/workflows/build-in-cloudtak.yml`, add a row above, and merge to `main`.
4. Tag that commit `cloudtak-<version>`. If the docs are corrected later for the same version, tag
   `cloudtak-<version>-r2`; don't move a tag.

A tag says the template compiles there. It doesn't say it was run on a server.

---

## Mental model summary

- **Runtime bundle**: a built `.tar.gz` an admin uploads; users opt in; no rebuild; browser
  code only; `PluginAPI` is all you get (plus `api.settings`).
- **Compiled in**: source copied into `app/plugins-local/<name>/` (+ shim) and
  `api/stateless/routes/`, then an image rebuild. Can have a server half and reach internals.
- Both: `install` once (routes), `enable` shows UI, `disable` hides exactly that UI.
