# 03 — Server routes (the backend half)

When your plugin needs its own tables, a proxy that holds a secret, or its own `/api/...`
endpoints, you add a **server route file** to CloudTAK's routes folder. CloudTAK loads
everything there at boot, so a plugin backend is just one (or a few) `*.ts` files. Verified
against **CloudTAK 14.17.3**: the [`template/`](../template/) route below type-checks with
CloudTAK's `tsc` and passes its oxlint.

> You only need this half if the web half can't do the job client-side. Pure UI/map plugins
> skip it entirely, and should usually be runtime bundles.

---

## Server-side plugins in CloudTAK 14

CloudTAK 14's new plugin system (runtime bundles, `/api/plugin`) is **browser-only**. A bundle is
`manifest.json` + one `index.js`; the server stores it and hands it to clients, and never runs
it. There is no API for a bundle to add routes, run SQL or hold a secret, and none is announced
in the changelog up to 14.17.3. A bundle also can't import CloudTAK's `std()`, so even calling a
route someone else installed means re-implementing auth from internals.

So, as of 14.17.3:

| You need | Use |
|---|---|
| Your own `/api/...` endpoints, your own Postgres tables, a secret kept on the server | **Compiled-in plugin with a server half** (this page, [`template/`](../template/)). Requires an API image rebuild to install or update. |
| A small amount of config or shared state that admins set and everyone reads | **Runtime bundle + `api.settings`**: ≤ 1 MB a value, ≤ 5 MB a plugin, admin-only writes ([`02`](02-plugin-api-reference.md#apisettings--per-plugin-server-storage-runtime-bundles-1470)). No rebuild. |
| Data from another host | **`POST /api/proxy`** (admin whitelists the origin under the Plugin Proxy config) or `GET /api/proxy/image`. Works from either model; a bundle needs the user's token to call it, which `PluginAPI` doesn't expose, so in practice this is easiest from a compiled-in plugin. |
| Per-user state on one device | Browser storage (IndexedDB/localStorage), either model. |

Why not just ship routes alongside a bundle? Because "installing" them still means copying a
file into `api/stateless/routes/` and rebuilding the image, so you are back to a compiled-in
install, with two version numbers to keep in step. If you need a server half, make the whole
plugin compiled in.

---

## How routes are loaded

The stateless API (`api/stateless/lib/server/api.ts`) calls:

```ts
await schema.load(new URL('../../routes/', import.meta.url), config, { silent: !!config.silent });
```

i.e. every file in **`api/stateless/routes/`** that default-exports a `router` function is
mounted under `/api` (13.x before the stateful/stateless split: `api/routes/`, loaded from
`api/index.ts`). Your plugin drops `plugin-<name>.ts` there (an installer copies it — see
[`04-build-install-deploy.md`](04-build-install-deploy.md)). Name it distinctively
(`plugin-<name>.ts`) so it can't collide with a core route file. In a split deployment the
stateless API tasks are the ones that load it; the stateful hub doesn't serve routes.

---

## Anatomy of a route file

CloudTAK routes use [`@openaddresses/batch-schema`](https://www.npmjs.com/package/@openaddresses/batch-schema)
(`Schema`), [`@sinclair/typebox`](https://github.com/sinclairzx81/typebox) (`Type`) for
request/response schemas, `@openaddresses/batch-error` (`Err`) for errors, and a `Config`
object that carries the DB and models.

```ts
/* eslint-disable */                       // ← line 1: opt out of CloudTAK's route lint (oxlint honours it)
import { Type } from '@sinclair/typebox';
import Schema from '@openaddresses/batch-schema';
import Err from '@openaddresses/batch-error';
import Auth from '../../common/auth.js';   // .js — NodeNext resolution of CloudTAK's own .ts
import type Config from '../config.js';    // ConfigStateless (13.x: import Config from '../lib/config.js')

export const Widget = Type.Object({
    id:   Type.String(),
    name: Type.String(),
});

export default async function router(schema: Schema, config: Config) {
    await schema.get('/widget', {
        name: 'List Widgets',
        group: 'Widget',                     // groups it in the generated API docs
        description: 'Return all widgets',
        query: Type.Object({
            limit: Type.Optional(Type.Integer({ minimum: 1, default: 50 })),
        }),
        res: Type.Object({
            total: Type.Integer(),
            items: Type.Array(Widget),
        }),
    }, async (req, res) => {
        try {
            const user = await Auth.as_user(config, req);   // validates the bearer token
            const items = await loadWidgets(config, req.query.limit ?? 50);
            res.json({ total: items.length, items });
        } catch (err) {
            Err.respond(err, res);                          // uniform error envelope
        }
    });

    await schema.post('/widget', {
        name: 'Create Widget',
        group: 'Widget',
        description: 'Create a widget',
        body: Type.Object({ name: Type.String({ minLength: 1 }) }),
        res: Widget,
    }, async (req, res) => {
        try {
            await Auth.as_user(config, req);
            const widget = await createWidget(config, req.body.name);
            res.json(widget);
        } catch (err) {
            Err.respond(err, res);
        }
    });
}
```

Key points:
- `schema.get/post/put/patch/delete(path, definition, handler)`. Paths are relative to `/api`.
- `query`, `body`, `res` are **TypeBox** schemas — requests are validated in, responses
  validated out. This is also what generates CloudTAK's API docs.
- Always wrap handlers in `try/catch` and finish errors with `Err.respond(err, res)`. Throw
  `new Err(<status>, null, '<message>')` for expected failures (e.g. `new Err(404, null, 'Not
  found')`).
- `/* eslint-disable */` as **line 1**: CloudTAK 14 lints routes with oxlint
  (`api/.oxlintrc.json`: `no-explicit-any`, `no-floating-promises` and more are errors), 13.x
  with eslint and different house rules. Both honour the comment. Rely on your plugin repo's own
  typecheck/lint and on CloudTAK's `tsc`, which still type-checks the file (`AGENTS.md` R7).

### Imports by CloudTAK layout

| Layout | Routes folder | Auth | Config |
|---|---|---|---|
| 14.x, 13.1xx (`app/` + `api/stateless/`) | `api/stateless/routes/` | `import Auth from '../../common/auth.js'` | `import type Config from '../config.js'` |
| 13.77.x (`api/web/` + `api/stateless/`) | `api/stateless/routes/` | same | same |
| ≤ ~13.19 (`api/web/` + `api/routes/`) | `api/routes/` | `import Auth from '../lib/auth.js'` | `import Config from '../lib/config.js'` |

Write the file for 14 and let the installer rewrite the two imports for the oldest layout, as
[`template/install.sh`](../template/install.sh) does.

---

## Auth

```ts
const user = await Auth.as_user(config, req);   // throws if the bearer token is invalid
// user.email, etc. Combine with config.models.Profile for profile data:
const profile = await config.models.Profile.from(user.email);
```

The web half's `std()` attaches the logged-in user's bearer token automatically, so an
authenticated CloudTAK session "just works" against your route. There's also
`Auth.as_resource` for connection/service tokens — read `api/common/auth.ts` (13.x:
`api/lib/auth.ts`) for the variants in your version. For an admin-only endpoint, add
`security: Auth.security({ admin: true })` to the definition (as CloudTAK's own
`routes/plugin.ts` does) and check `user.access === AuthUserAccess.ADMIN` in the handler.

---

## Data: your own tables, or CloudTAK's models

`config` carries:

- **`config.pg`** — a `@openaddresses/batch-generic` `Pool`, which is Drizzle over CloudTAK's Postgres. Run raw SQL with
  `config.pg.execute(sql\`…\`)`. Own your tables with `CREATE TABLE IF NOT EXISTS` (idempotent;
  runs on every load) so they survive image rebuilds without touching CloudTAK's migrations:

  ```ts
  import { sql } from 'drizzle-orm';

  export default async function router(schema: Schema, config: Config) {
      // best-effort bootstrap so a transient DB hiccup can't block CloudTAK startup
      try {
          await config.pg.execute(sql`
              CREATE TABLE IF NOT EXISTS myplugin_widgets (
                  id   TEXT PRIMARY KEY,
                  name TEXT NOT NULL,
                  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
              );
          `);
      } catch (err) { console.error('myplugin bootstrap failed', err); }

      // execute() returns the driver RowList; cast to your row shape:
      async function listWidgets(): Promise<Array<{ id: string; name: string }>> {
          const rows = await config.pg.execute(sql`SELECT id, name FROM myplugin_widgets ORDER BY name`);
          return rows as unknown as Array<{ id: string; name: string }>;
      }
      // … schema.get/post wiring as above …
  }
  ```

  Prefix table names with your plugin (`myplugin_*`) to avoid collisions. `jsonb` columns may
  come back as JSON strings from the driver — unwrap defensively before using them.

- **`config.models.*`** — CloudTAK's own data models (`Profile`, connections, layers, …). Use
  these to read/write core CloudTAK data rather than hitting its tables directly.

---

## Proxying an external service

A server route is also the place to put a keyed proxy (so secrets stay server-side) or to
talk to another TAK Server plugin. Pattern: validate the user with `Auth.as_user`, read config
from env/`config`, `fetch()` the upstream, normalize, and return a TypeBox-validated response.
Keep secrets in the API process's environment — never in the web half (it ships to the
browser).

---

### Migrations and removal

CloudTAK's Drizzle migrations (`api/migrations/`) belong to CloudTAK: don't add files there.
`CREATE TABLE IF NOT EXISTS` covers creation; for a later column, add an idempotent
`ALTER TABLE myplugin_widgets ADD COLUMN IF NOT EXISTS …` next to it. Uninstalling the plugin
leaves its tables in place (deliberately: the data survives a reinstall); document a
`DROP TABLE` for admins who want it gone.

---

## Calling your route from the web half: `std()`

The web half calls the API through `std()` (from `app/src/std.ts`; 13.x `api/web/src/std.ts`),
which attaches the user's bearer token and standardizes errors. Because it's a CloudTAK
internal, import it by relative path and isolate calls in a `lib/` client (`AGENTS.md` §4).
CloudTAK 14.16 moved its own code to the typed `server` client, which only knows core routes;
`std()` is still exported in 14.17.3 and `plugin.ts` itself uses it, but check it on every
upgrade. A runtime bundle can't import either.

```ts
import { std } from '../../../src/std.ts';

export interface Widget { id: string; name: string }

export async function listWidgets(): Promise<Widget[]> {
    const r = await std('/api/widget', { method: 'GET' }) as { items?: Widget[] };
    return Array.isArray(r?.items) ? r.items : [];
}

export async function createWidget(name: string): Promise<Widget> {
    const r = await std('/api/widget', { method: 'POST', body: { name } }) as Widget;
    return r;
}
```

`std(url, opts)` options: `{ token?, download?, headers?, body?, method?, signal?, timeout? }`.
Pass `body` as a plain object (it's JSON-encoded for you). A bare path like `/api/widget` is
resolved against the runtime server URL.

Keep a typed client module per server route (one `lib/<thing>-client.ts` mirroring the route's
request/response shapes) so the web↔server contract lives in one place. This is exactly how the
dispatcher plugin's `lib/events-client.ts` mirrors `server/plugin-dispatcher.ts`.

---

## Checklist for a server route file

- [ ] Filename `plugin-<name>.ts`, default-exports `async function router(schema, config)`.
- [ ] `/* eslint-disable */` as line 1 (R7).
- [ ] Imports match the target layout (table above).
- [ ] Every endpoint has `query`/`body`/`res` TypeBox schemas and `name`/`group`/`description`.
- [ ] Every handler validates auth (`Auth.as_user`) and wraps in `try/catch` → `Err.respond`.
- [ ] Own tables created with `CREATE TABLE IF NOT EXISTS`, names prefixed with your plugin.
- [ ] A matching typed `lib/<thing>-client.ts` in the web half using `std()`.

---

## Worked example

[`template/`](../template/) is a complete two-half plugin with a server route and a DB table:

- [`template/server/plugin-example.ts`](../template/server/plugin-example.ts) — `GET` and
  `POST /api/example/widgets`, `Auth.as_user` on both, TypeBox schemas, and an idempotent
  `CREATE TABLE IF NOT EXISTS example_widgets` at load.
- [`template/plugin/lib/api-client.ts`](../template/plugin/lib/api-client.ts) — the typed
  `std()` client the panel uses.
- [`template/install.sh`](../template/install.sh) — puts the route in the right folder for the
  detected layout and rewrites the imports for the oldest one.

Verified on 14.17.3 with `install.sh --no-build`, then CloudTAK's `tsc --noEmit` and
`oxlint --type-aware` in `api/`, and `vue-tsc` + eslint in `app/`. Not run against a live
database or in an image build.
