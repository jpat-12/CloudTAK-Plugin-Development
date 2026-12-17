# 06 — Troubleshooting

Symptoms, causes and fixes, checked against **CloudTAK 14.17.3**. Paths are 14.x; for 13.x read
`api/web/` for `app/` and `api/routes/` for `api/stateless/routes/`.

---

## Run the build's checks before you build

A compiled-in plugin is checked by CloudTAK's image build, and a failure there costs a 5–15 minute
rebuild. Run the same checks in a CloudTAK checkout first (Node 24; once: `npm install` in
`app/` and `api/` — if `npm ci` complains the lock file is out of sync, use `npm install`):

```bash
./install.sh --no-build /path/to/CloudTAK

cd /path/to/CloudTAK/app
npx vue-tsc --noEmit                                           # = npm run check
npx eslint --config eslint.config.js plugins/ plugins-local/   # npm run lint skips plugins-local/

cd /path/to/CloudTAK/api
npx tsc --noEmit                                               # server half, = the API build's tsc
npx oxlint --type-aware stateless/routes/plugin-<name>.ts      # = npm run lint, for your file

cd - && ./install.sh --remove --no-build /path/to/CloudTAK
```

The image build runs, in order: `api/bin/plugin.ts` (WEB_PLUGINS), then in `app/`
`npm run lint && npm run check && npm run build`, then in `api/` `npm run lint && npm run build`.
The first failure stops the image.

---

## Lint rules that fail the web build

`app/eslint.config.js` is `@eslint/js` recommended + `typescript-eslint` recommended +
`eslint-plugin-vue` `flat/recommended`, plus these errors:

| Rule | What it wants | Typical failure |
|---|---|---|
| `vue/html-quotes: single` | `class='x'`, not `class="x"` | Every attribute in a template copied from elsewhere. `npx eslint --fix` rewrites them. |
| `vue/html-indent: 4` | 4-space template indent | 2-space templates. `--fix`. |
| `vue/component-api-style: script-setup` | `<script setup>` only | Options API / `defineComponent({ … })` in an SFC. Rewrite, or build the component with `h()` in a `.ts` file. |
| `vue/block-lang: ts` | `<script setup lang='ts'>` | Plain JS `<script>`. |
| `@typescript-eslint/no-explicit-any` | no `any` | `as any` casts. Use `unknown` + a narrow, or a real type. |
| `@typescript-eslint/no-unused-vars` | no unused imports/variables | Leftover imports after editing a component. (An unused parameter before a used one, like `app` in `install(app, api)`, is allowed.) |
| `@typescript-eslint/ban-ts-comment` | warning only | `// @ts-ignore` passes lint but hides real errors from `vue-tsc`. |

Warnings (`vue/max-attributes-per-line`, `vue/singleline-html-element-content-newline`, …) don't
fail the build; `--fix` clears most of them anyway.

Vendored third-party code under your plugin folder is linted too. Put `/* eslint-disable */` on
line 1 of each vendored file (and keep its license file next to it).

## Lint rules that fail the API build

`api/.oxlintrc.json`: the `correctness` category plus `no-explicit-any`,
`no-floating-promises`, `prefer-const`, `no-unused-expressions`, `ban-ts-comment` and others,
with `--type-aware`. A plugin route opts out with `/* eslint-disable */` **as line 1** (oxlint
honours eslint comments). `tsc` still type-checks it, so type errors still fail the build.

---

## Common build and load errors

| Symptom | Cause | Fix |
|---|---|---|
| Plugin works with `npm run serve`/a local build but is missing from the Docker image | Folder at `app/plugins/<name>/`, dropped by `.dockerignore` | `app/plugins-local/<name>/` + shim `app/plugins/<name>.ts` ([`00`](00-cloudtak-14.md#3-dockerignore-drops-plugin-folders-since-131161)) |
| Plugin loads twice | Old `app/plugins/<name>/` folder left next to the new shim | Delete the folder (`template/install.sh` does) |
| Installed but never appears | Entry not at `plugins/<name>.ts` or `plugins/<name>/index.ts` (e.g. `WEB_PLUGINS` repo with `plugin/index.ts`) | Put the entry at the repo root for `WEB_PLUGINS`, or use an installer |
| `vue-tsc` errors in `plugins/<name>/server/...` | Backend `.ts` under the web tree (`WEB_PLUGINS` cloned a two-half repo) | Install with `install.sh`; keep `server/` out of `app/` |
| `Cannot find module '../../../src/std.ts'` | Reach-in path wrong for where the file landed, or the file moved in this CloudTAK version | Plugin folder must be 1 level below `app/plugins*/`; re-check `app/src/` at your tag |
| `Cannot find module '../lib/auth.js'` in a route | 13.x imports on the 14.x layout | `../../common/auth.js` and `import type Config from '../config.js'` |
| `Failed to add menu item, route '…' not found` (console) | `menu.add` before `routes.add`, or the route was removed in `disable()` | Routes in `install()`, never removed (AGENTS.md R1/R2) |
| Menu item missing, no warning | Same `key` as another plugin or core item (14.x: the later one replaces it) | Namespace keys: `plugin-<name>` |
| `BottomBar item with key '…' already exists — skipping` | `bottomBar.add` twice without `remove` | Remove in `disable()` |
| `Settings are only available to plugins installed on the server` | `api.settings` in a compiled-in plugin | Use a server route + table, or ship as a runtime bundle |
| New version doesn't show after rebuild | Service worker serving the old bundle | **Settings → Refresh App** |
| Plugin `public/` files missing | Only `WEB_PLUGINS` copies `public/` | Use `WEB_PLUGINS`, or have your installer copy into `app/public/` (namespace the folder) |
| `Plugin '<name>' public assets would overwrite core CloudTAK assets` | A `public/` file has the same path as a CloudTAK file | Put assets under `public/<plugin-name>/` |
| `npm ci` in your plugin: `patch-package: not found` | `@tak-ps/cloudtak` before 14.16.0 | Use `@tak-ps/cloudtak` ≥ 14.16.0 |

---

## Content Security Policy

CloudTAK's nginx sends (14.17.3, `api/nginx.conf.js`; not sent when the API URL is `localhost`):

```
default-src 'self'; script-src 'self' blob:; img-src 'self' data: blob:; media-src 'self' data: blob:;
font-src 'self' data:; worker-src 'self' blob:; style-src-elem 'self' 'unsafe-inline';
style-src-attr 'unsafe-inline'; connect-src 'self'
```

(plus the API host for `img/media/connect/default/script-src`.) What that means for a plugin:

| You try to | Result | Do instead |
|---|---|---|
| `fetch('https://other.host/…')` | Blocked (`connect-src 'self'`) | `POST /api/proxy` to an origin the admin whitelisted (Plugin Proxy config; size/timeout limits per origin since 14.14.0), or a server route |
| `<img src='https://other.host/x.png'>` | Blocked | `GET /api/proxy/image?url=…` (any public origin), or a `data:`/`blob:` URL |
| WebAssembly (Draco, KTX2, meshopt decoders, …) | Blocked (no `'wasm-unsafe-eval'`) | Avoid, or the admin adds it with `NGINX_CSP_DEFAULT_SRC` / `NGINX_CSP_SCRIPT_SRC` |
| `eval` / `new Function` | Blocked | Don't |
| Inline `<style>` / `style=` | Allowed | — |
| `fetch(blob:…)` | Blocked (`connect-src` has no `blob:`) | Libraries that `fetch` blob URLs (e.g. three.js `ImageBitmapLoader`) need an `<img>`-based path |

Admins extend any directive with `NGINX_CSP_<DIRECTIVE>` env vars (comma-separated sources), e.g.
`NGINX_CSP_CONNECT_SRC='https://tiles.example.org'`. Your README should say which, if any, your
plugin needs. Testing on `localhost` hides CSP problems because the header isn't sent there.

---

## `WEB_PLUGINS` limits

- Web half only; no server routes.
- Repo root must be the plugin (entry `index.ts` at the root).
- Everything in the repo is type-checked and linted with CloudTAK's rules — including tools and
  examples. Keep non-plugin code that wouldn't pass out of the repo or make it pass.
- `git clone --depth 1` with no LFS and no credentials helper: public repos or credentialed URLs
  only; LFS files arrive as pointers.
- Unpinned URLs build whatever `HEAD` is; pin with `#<tag|sha>`.
- `public/` is copied into the web root; collisions with CloudTAK files fail the build.
- The clone happens during `docker build`, so the build host needs to reach the git host.

---

## Runtime bundle errors

| Message | Where | Cause |
|---|---|---|
| `Bundle is missing manifest.json` / `index.js`, `Unexpected bundle entry` | upload | Archive must hold exactly those two files at its root; build with `cloudtak-plugin build` |
| `<name> <version> has already been uploaded` | upload | Bump `version` in `package.json` |
| `index.js does not match the sha256 in manifest.json` | upload | Archive edited after the build; rebuild |
| `Plugin requires CloudTAK <range> but this server is <version>` | upload | `cloudtak` range excludes this server |
| `Bundle exceeds 26214400 bytes` | upload | 25 MB limit; trim dependencies, don't inline big assets |
| `A bundle must be uploaded before a Plugin can be enabled` | Admin → Plugins | Upload first |
| `<name> requires CloudTAK <range>, this is <version>` | client | The client app is outside the range (e.g. an old mobile build) |
| `<name> does not export a CloudTAK plugin` | client | Default export has no `static install` |
| `CloudTAK host does not provide <module>` | client | Bundle built for a shared module this client doesn't offer; check `@tak-ps/plugin` vs CloudTAK version |
| Update downloaded but old version still running | client | Expected: **Settings → Plugins → Restart to update** |
