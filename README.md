# CloudTAK Plugin Development

A practical guide, reference, and working scaffold for building **CloudTAK plugins** —
extensions that add UI panels, map behavior, and API endpoints to a
[CloudTAK](https://github.com/dfpc-coe/CloudTAK) deployment (CloudTAK is the web/mobile
client for the [TAK](https://tak.gov) — Team Awareness Kit — ecosystem).

This repo is documentation + a copy-paste template. It is **not** itself a plugin you
install. Use it to understand the plugin contract, then build your own plugin against it.

## What it looks like

![A panel titled Example Plugin beside a map, with a Call server route button and a list of three widgets](docs/images/template-panel.png)

*The template's panel after pressing its button, which reads a list from the plugin's own server route. Made-up data; this is the template's panel shown outside CloudTAK.*

**Is this for you?** Yes, if you want to add your own screen or tool to CloudTAK and can write some
TypeScript. TAK is a family of map apps that show a team where everyone is, and CloudTAK is the one that
runs in a web browser. If you only want to *use* CloudTAK, see
[CloudTAK's own repo](https://github.com/dfpc-coe/CloudTAK).

## Quick start: get the template running

You need a CloudTAK server you can safely rebuild (not one people rely on), a login there that can use `docker`,
git, and some knowledge of TypeScript and [Vue 3](https://vuejs.org).

1. Get this repo and install the template plugin into your CloudTAK folder. This rebuilds CloudTAK, so it takes
   several minutes:

   ```bash
   git clone https://github.com/jpat-12/CloudTAK-Plugin-Development.git
   cd CloudTAK-Plugin-Development/template
   ./install.sh /path/to/CloudTAK
   ```

2. In CloudTAK, choose **Settings → Refresh App**. The template's item should now be in the menu.
3. Copy `template/` to a new repo, rename it, and change it a little at a time. The recipes in
   [`docs/05-recipes.md`](docs/05-recipes.md) cover the common jobs.

To take the template out again: `./install.sh --remove /path/to/CloudTAK`. If something fails, see
[`docs/06-troubleshooting.md`](docs/06-troubleshooting.md).

> Written against **CloudTAK 14.17.3** (2026-12-15); the template also builds on **14.19.2** (2026-12-21). CloudTAK 14 added runtime plugin bundles,
> moved the source tree and changed how compiled-in plugins must be laid out:
> **[`docs/00-cloudtak-14.md`](docs/00-cloudtak-14.md)** lists what changed. The plugin API is
> still moving — see [`docs/01-architecture.md`](docs/01-architecture.md#versioning--stability)
> for how to pin, survive version drift, and pick the tag of this guide for your CloudTAK.

---

## TL;DR — what a CloudTAK plugin is

Since CloudTAK 14.2 there are two ways to ship a plugin:

| Model | What you ship | Install | Server half? |
|-------|---------------|---------|--------------|
| **Runtime bundle** | `.tar.gz` (`manifest.json` + `index.js`) built with `@tak-ps/plugin` | Admin uploads it (Admin → Plugins); users opt in under Settings → Plugins. No rebuild. | No — browser code only |
| **Compiled in** | Source files copied into a CloudTAK checkout | Copy both halves, rebuild the API image | Yes |

A compiled-in plugin has up to **two halves**, deployed into two places in a CloudTAK checkout:

| Half | Lives in (CloudTAK 14) | What it does | Required? |
|------|------------------------|--------------|-----------|
| **Web plugin** | `app/plugins-local/<name>/` + one-line `app/plugins/<name>.ts` | A Vue 3 + TypeScript module. Adds menu items, routes/panels, map controls, floating panes, bottom-bar widgets, map markers. | Yes |
| **Server routes** | `api/stateless/routes/*.ts` | Express/TypeBox route files that add `/api/...` endpoints (own DB tables, proxies, etc). | Only if your plugin needs its own backend |

Both halves are **compiled into the CloudTAK image at build time**. "Installing" means copying
files into the CloudTAK tree and **rebuilding the API container**. A plain folder in
`app/plugins/` is silently dropped from the Docker build on 14.x — hence `plugins-local/`. See
[`docs/04-build-install-deploy.md`](docs/04-build-install-deploy.md).

The smallest possible plugin is one file:

```ts
// app/plugins/hello.ts   (compiled in; as a runtime bundle, import from '@tak-ps/cloudtak')
import type { App } from 'vue';
import type { PluginAPI, PluginInstance } from '../plugin.ts';

export default class HelloPlugin implements PluginInstance {
    static async install(app: App, api: PluginAPI): Promise<PluginInstance> {
        return new HelloPlugin();
    }
    async enable(): Promise<void>  { console.log('hello plugin enabled'); }
    async disable(): Promise<void> { console.log('hello plugin disabled'); }
}
```

---

## Read this in order

0. **[`docs/00-cloudtak-14.md`](docs/00-cloudtak-14.md)** — what changed in CloudTAK 14:
   runtime bundles vs compiled in, the moved source tree, the `.dockerignore`/`plugins-local/`
   layout, `WEB_PLUGINS` changes, new API members, and a porting checklist.
1. **[`AGENTS.md`](AGENTS.md)** — operating manual for AI agents (and a tight checklist for
   humans). Hard rules, the lifecycle gotchas that will bite you, and a decision tree.
   **Start here if you are an automated agent.**
2. **[`docs/01-architecture.md`](docs/01-architecture.md)** — the two delivery models; how
   plugins are discovered, built, and driven at runtime; the `install → enable/disable` lifecycle; the two halves;
   versioning and stability.
3. **[`docs/02-plugin-api-reference.md`](docs/02-plugin-api-reference.md)** — the complete
   `PluginAPI` surface with field-by-field schemas (`menu`, `controls`, `routes`, `map`,
   `feature`, `cot`, `breadcrumb`, `float`, `profile`, `settings`, `bottomBar`).
4. **[`docs/03-server-routes.md`](docs/03-server-routes.md)** — writing the server half:
   route files, TypeBox schemas, auth, the database, the `std()` client the web half
   uses to call it, and what CloudTAK 14 does and doesn't offer server-side.
5. **[`docs/04-build-install-deploy.md`](docs/04-build-install-deploy.md)** — building and
   uploading a runtime bundle; the compiled-in pipeline, `WEB_PLUGINS` and its limits,
   `install.sh` and the `plugins-local/` layout, infra-TAK, and the service-worker gotcha.
6. **[`docs/05-recipes.md`](docs/05-recipes.md)** — task-oriented cookbook: add a menu panel,
   drop a CoT marker on the map, add an API endpoint, open a floating pane, add a bottom-bar
   widget, stream features reactively.
7. **[`docs/06-troubleshooting.md`](docs/06-troubleshooting.md)** — running the build's checks
   locally, lint rules, CSP, `WEB_PLUGINS` limits, common build/load and bundle-upload errors.
8. **[`template/`](template/)** — a minimal, correct, copy-paste compiled-in plugin (web +
   server route + DB table + layout-detecting `install.sh`) you can rename and build on.

## Reference implementations to read

- **[`template/`](template/)** in this repo — minimal and heavily commented.
- **`app/plugins/example.ts`** inside the CloudTAK repo — the upstream no-op example.
- **`dfpc-coe/CloudTAK-Plugin-Sample`** on GitHub — the upstream sample, a runtime bundle since
  December 2026, built with **`@tak-ps/plugin`** (`dfpc-coe/plugin-base`).
- The contract itself: **`app/plugin.ts`** in the CloudTAK repo (13.x: `api/web/plugin.ts`) is
  the source of truth.
  When these docs and that file disagree, the file wins. Please
  [open an issue](https://github.com/jpat-12/CloudTAK-Plugin-Development/issues) so the docs can be fixed.
