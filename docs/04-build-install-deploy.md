# 04 — Build, install & deploy

How a plugin gets into a running CloudTAK. Verified against **CloudTAK 14.17.3**.

- **Runtime bundle** (14.2+, web-only): build a `.tar.gz`, upload it, users opt in. No rebuild.
- **Compiled in** (any version, needed for a server half): copy both halves into a CloudTAK
  checkout, rebuild the API image, then **Settings → Refresh App** in the browser.

---

## Path 0 — runtime bundle (CloudTAK 14.2+)

For web-only plugins. Upstream's [`CloudTAK-Plugin-Sample`](https://github.com/dfpc-coe/CloudTAK-Plugin-Sample)
is the reference; the build tool is [`@tak-ps/plugin`](https://www.npmjs.com/package/@tak-ps/plugin)
(0.1.0 at the time of writing; Node 24).

```
my-plugin/
  index.ts           # default export: the plugin class (install / enable / disable)
  lib/*.vue, *.ts
  vite.config.ts     # export default definePlugin({ name: 'My Plugin', logo: 'lib/logo.svg', cloudtak: '>=14.7.0' })
  env.d.ts           # /// <reference types="@tak-ps/plugin/client" />
  tsconfig.json      # { "extends": "@tak-ps/plugin/tsconfig.json", "include": ["**/*.ts", "**/*.vue"] }
  package.json       # scripts: build = cloudtak-plugin build, upload = cloudtak-plugin upload
                     # devDeps: @tak-ps/plugin, vue, vue-router, @tak-ps/vue-tabler (+ maplibre-gl if used)
                     # deps:    @tak-ps/cloudtak (types)
```

```bash
npm install
npm run check && npm run lint      # your own vue-tsc + eslint: CloudTAK doesn't check a bundle
npm run build                      # → dist/cloudtak-plugin-<slug>-<version>.tar.gz
CLOUDTAK_URL=https://map.example.org CLOUDTAK_TOKEN=<System Admin API token> npm run upload
```

Or upload the `.tar.gz` under **Admin → Plugins**, then enable it there. Users load it under
**Settings → Plugins** (with a confirmation prompt); it is stored on their device and runs on
every start, also offline.

Rules the server enforces on upload (`api/stateless/lib/plugin-bundle.ts`):

| Rule | Limit |
|---|---|
| Archive contents | exactly `manifest.json` and `index.js` at the root; anything else is refused |
| Archive size | 25 MB uncompressed |
| `name` | unique on the server; it creates or updates the plugin by name |
| `version` | `^[a-zA-Z0-9][a-zA-Z0-9._+-]*$`, ≤ 64 chars; **re-uploading the same version is refused** — bump it |
| `sha256` | must match `index.js` |
| `cloudtak` | optional semver range; the upload is refused if this server is outside it |
| `logo` | data URI ≤ 100 000 chars (png, jpeg, webp, svg) |

Updating: upload a new version. Running clients download it in the background and show
**Restart to update**; it runs on the next start. Disabling or deleting the plugin unloads it
from clients the next time they check (on start and when the app returns to the foreground).

What a bundle can't do: add server routes, import anything from CloudTAK's `src/`, or reach
another origin directly (CSP `connect-src 'self'`). See [`03`](03-server-routes.md#server-side-plugins-in-cloudtak-14).

---

## What "install" means for a compiled-in plugin

Compiled-in plugins are **baked into the CloudTAK API image at build time** (see
[`01-architecture.md`](01-architecture.md)). Every install/update/remove is:

1. Place files into the CloudTAK source tree (CloudTAK 14 paths; older in the table below):
   - web half → `app/plugins-local/<name>/` (entry `<name>/index.ts`) **plus** a one-line shim
     `app/plugins/<name>.ts`: `export { default } from '../plugins-local/<name>/index.ts';`
   - server half → each `server/*.ts` → `api/stateless/routes/`
2. Rebuild the API image (`docker compose build --no-cache api`) — **5–15 minutes**.
3. Recreate the container (`docker compose up -d --force-recreate api`).
4. In the browser: **Settings → Refresh App** (see the service-worker note below).

| CloudTAK | Web half | Server half |
|---|---|---|
| 14.x, 13.116.1+ | `app/plugins-local/<name>/` + shim `app/plugins/<name>.ts` | `api/stateless/routes/` |
| 13.102–13.116.0 | `app/plugins/<name>/` (no `.dockerignore` rule yet) | `api/stateless/routes/` |
| 13.77.x (infra-TAK 10.3.x) | `api/web/plugins/<name>/` | `api/stateless/routes/` |
| ≤ ~13.19 | `api/web/plugins/<name>/` | `api/routes/` |

**Why `plugins-local/`:** CloudTAK's `.dockerignore` excludes `app/plugins/*` except `*.ts` and
`README.md`. A folder at `app/plugins/<name>/` builds fine on your machine but is not sent to
`docker build`, so the image has no plugin and nothing errors. Only a real image build shows the
difference. Details: [`00-cloudtak-14.md`](00-cloudtak-14.md#3-dockerignore-drops-plugin-folders-since-131161).

Three ways to do steps 1–3, below.

---

## Path A — the native `WEB_PLUGINS` build arg (web-only plugins)

Set `WEB_PLUGINS` (CloudTAK's `.env`, passed to the build by `docker-compose.yml`) to git URLs,
separated by commas or whitespace. During the image build `api/bin/plugin.ts`:

- clones each into `app/plugins/<repo-name>/` (`git clone --depth 1`);
- checks out a pin if the URL ends in `#<tag|branch|sha>`:
  `WEB_PLUGINS=https://github.com/you/my-plugin.git#v1.2.0`;
- copies the repo's `public/` folder into the web app's `public/` (refuses to overwrite a core
  CloudTAK file), so a plugin or a data-only repo can serve static files.

Because the clone happens inside the build, the `.dockerignore` rule doesn't affect it. It
works **only for a web-only plugin whose repo root is the plugin folder**:

| Limitation | Why it bites |
|------------|--------------|
| Clones the **whole repo** into `app/plugins/<repo>/` | If your entry is `plugin/index.ts`, it ends up at `app/plugins/<repo>/plugin/index.ts` — **one level too deep** for the glob. Plugin never loads. |
| Only touches `app/` | It **cannot** install a server half. Your `/api/...` routes never reach `api/stateless/routes/`, so every call 404s. |
| Everything under `app/plugins/` is type-checked and linted by the web build | A repo that also contains `server/*.ts` fails the image build on backend code. |
| Plain `git clone` | No Git LFS: LFS files arrive as pointer files. Private repos need credentials in the URL or build environment. |
| Pull at build time | The build needs network access to every URL; an unpinned URL builds whatever `HEAD` is that day. Pin releases. |

`bin/build.js --plugin <url>` (CloudTAK's AWS build) resolves each URL to its current SHA.

---

## Path B — `install.sh` (standalone CloudTAK, two-half plugins)

Ship an `install.sh` that detects the layout, copies both halves and rebuilds — what
[`template/install.sh`](../template/install.sh) does (the CrowdCAD plugin's installer works
the same way):

```bash
./install.sh /path/to/CloudTAK            # install (defaults to ~/CloudTAK)
./install.sh --pull /path/to/CloudTAK     # git pull the plugin, then reinstall + rebuild
./install.sh --remove /path/to/CloudTAK   # uninstall
./install.sh --no-build /path/to/CloudTAK # copy files only, rebuild yourself later
```

What it does on 14.x:
- `plugin/` → `app/plugins-local/<name>/` (replaced wholesale so deleted files don't linger;
  dev-only `package.json`/`tsconfig.json`/`node_modules` are left out — a `package.json` inside
  CloudTAK's tree can be picked up as a workspace)
- writes the shim `app/plugins/<name>.ts`, refusing to overwrite a file it didn't write
  (CloudTAK ships `app/plugins/example.ts`), and removes an old `app/plugins/<name>/` folder
- every `server/*.ts` → `api/stateless/routes/` (→ `api/routes/` with rewritten imports on
  the oldest layout)
- `docker compose build --no-cache api && docker compose up -d --force-recreate api`

`--no-cache` matters: a cached layer from before the files changed can carry the old bundle.

On an infra-TAK host, CloudTAK is started with extra compose files and env files. A bare
`docker compose build` in the CloudTAK folder can miss them; read them from the running
container's labels (`com.docker.compose.project.config_files`,
`...environment_file`) and pass them back, as the CrowdCAD installer does.

---

## Path C — infra-TAK plugin marketplace (managed deployments)

If the CloudTAK was deployed by [infra-TAK](https://github.com/takwerx/infra-TAK), its console
has a **CloudTAK Plugins** marketplace that installs/updates/removes plugins and rebuilds, with
no terminal. Point users there when they're on an infra-TAK-managed stack, and check which
CloudTAK layout that infra-TAK version ships before relying on paths.

---

## The service-worker refresh gotcha (compiled-in plugins)

CloudTAK is a PWA with a **service worker that intercepts requests**. After a rebuild, a
normal hard refresh (Cmd/Ctrl-Shift-R) **does not** pick up the new plugin — the SW serves the
old bundle. The user must either:

- **Settings → Refresh App** inside CloudTAK (activates the new service worker), **or**
- close **all** CloudTAK tabs and reopen.

Always say this in your plugin's install output and README. Runtime bundles don't have this
problem: they update through **Settings → Plugins → Restart to update**.

---

## Build-failure modes to expect

See [`06-troubleshooting.md`](06-troubleshooting.md) for the full table (lint rules, CSP,
`WEB_PLUGINS`, bundle upload errors).

---

## Pre-ship checklist

Compiled in:
- [ ] `./install.sh --no-build <CloudTAK>` then CloudTAK's own checks pass:
      `app/`: `npx vue-tsc --noEmit` and `npx eslint --config eslint.config.js plugins/ plugins-local/`;
      `api/`: `npx tsc --noEmit` and `npx oxlint --type-aware stateless/routes/plugin-<name>.ts`.
- [ ] On 14.x the web half is in `app/plugins-local/<name>/` with the shim — not a folder in `app/plugins/`.
- [ ] Each `server/*.ts` starts with `/* eslint-disable */` on line 1.
- [ ] `install.sh --remove` cleans up both halves and the shim.
- [ ] README states the CloudTAK version tested and the **Settings → Refresh App** step.

Runtime bundle:
- [ ] `npm run check && npm run lint && npm run build` clean.
- [ ] `version` bumped; `cloudtak` range set to the lowest version you tested.
- [ ] `disable()` removes everything `enable()` added (admins can unload it at any time).
