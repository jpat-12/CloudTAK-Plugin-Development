# CloudTAK Plugin — Example Scaffold

A minimal, correct, two-half CloudTAK plugin you can copy and rename. It adds an **Example**
item to the right-side menu that opens a panel, and a small server route
(`/api/example/widgets`) backed by its own Postgres table (`example_widgets`).

This is a **compiled-in** plugin: it is copied into a CloudTAK checkout and baked into the API
image. That is the only way to ship a server half on CloudTAK 14. If your plugin is web-only,
a CloudTAK 14 **runtime bundle** is simpler: see
[`../docs/00-cloudtak-14.md`](../docs/00-cloudtak-14.md) and
[`../docs/04-build-install-deploy.md`](../docs/04-build-install-deploy.md#path-0--runtime-bundle-cloudtak-142).

Read the docs in the parent repo first — especially [`../AGENTS.md`](../AGENTS.md) and
[`../docs/01-architecture.md`](../docs/01-architecture.md).

## Layout

```
template/
  plugin/                     → CloudTAK 14: app/plugins-local/<name>/ + shim app/plugins/<name>.ts
                                 older:       api/web/plugins/<name>/
    index.ts                  #   entry: class implementing PluginInstance (menu → panel)
    components/Main.vue       #   the panel UI
    lib/api-client.ts         #   typed client for the server route (uses CloudTAK's std())
    package.json, tsconfig.json  #   dev-only: editor types; not copied into CloudTAK
  server/                     → CloudTAK 14: api/stateless/routes/   older: api/routes/
    plugin-example.ts         #   /api/example/widgets endpoints + table bootstrap
  install.sh                  #   detects the CloudTAK layout, copies both halves, rebuilds
  .gitignore                  #   the TAK development template's webtak-cloudtak .gitignore
```

## Make it yours

1. Copy `template/` to a new repo. If you work from the TAK development template
   (`TAK-Template-AgentWorkspace`), its `CLAUDE.md`, security checklist and secret-scan preflight
   apply to that repo too. Rename:
   - `INSTALL_DIR_NAME` in `install.sh` (the web folder and shim name). It must not match a file
     CloudTAK ships: 14.x has `app/plugins/example.ts`.
   - `MENU_KEY` / `ROUTE_NAME` in `plugin/index.ts` (namespace to your plugin).
   - `server/plugin-example.ts` → `server/plugin-<name>.ts`, the `/example/...` paths, the
     `example_widgets` table, and the matching paths in `plugin/lib/api-client.ts`.
   - `name`/`description` in `plugin/package.json`.
2. If you don't need a backend, delete `server/`, `plugin/lib/api-client.ts` and the button
   in `Main.vue` — or better, make it a runtime bundle.

## Check it (the same checks CloudTAK's image build runs)

The authoritative check is CloudTAK's own lint and type-check with the plugin installed in a
CloudTAK checkout (Node 24; `npm install` in `app/` and `api/` once):

```bash
./install.sh --no-build /path/to/CloudTAK
cd /path/to/CloudTAK/app && npx vue-tsc --noEmit \
  && npx eslint --config eslint.config.js plugins/ plugins-local/
cd /path/to/CloudTAK/api && npx tsc --noEmit && npx oxlint --type-aware stateless/routes/plugin-example.ts
./install.sh --remove --no-build /path/to/CloudTAK
```

`plugins-local/` is passed to eslint by hand because CloudTAK's `npm run lint` only covers
`plugins/`. The commands are explained in
[`../docs/06-troubleshooting.md`](../docs/06-troubleshooting.md).

`plugin/package.json` + `tsconfig.json` give your editor types when the plugin repo sits next to
a CloudTAK checkout (`npm install` in `plugin/`); they are not the build's check.

## Install into a CloudTAK deployment

```bash
./install.sh /path/to/CloudTAK            # copies both halves + rebuilds the API image (5-15 min)
./install.sh --remove /path/to/CloudTAK   # uninstall
./install.sh --no-build /path/to/CloudTAK # copy only; rebuild yourself
```

After the rebuild: in CloudTAK go to **Settings → Refresh App** (a hard refresh won't work —
the service worker intercepts requests). The **Example** item appears in the right-side menu.

## Requirements

- CloudTAK 13.2+. Lint and type-check verified against **CloudTAK 14.17.3** (web half:
  `vue-tsc` + CloudTAK's eslint; server half: `tsc` + oxlint), with `install.sh --no-build`
  on the 14.x layout. Not run in a Docker image build or a browser; the 13.x layouts of
  `install.sh` are not tested here.
