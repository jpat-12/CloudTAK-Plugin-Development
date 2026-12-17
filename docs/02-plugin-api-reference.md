# 02 — PluginAPI reference

Complete reference for the object your plugin receives in `install(app, api)` and stores as
`this.api`. Source of truth: `app/plugin.ts` in the CloudTAK repo (13.x before 13.102:
`api/web/plugin.ts`), verified against **14.17.3**. Upstream also publishes TypeDoc for it
(`npm run doc` in `app/`). Import types from `@tak-ps/cloudtak`.

```ts
import type { PluginAPI, PluginInstance, MenuItemConfig, ControlConfig,
              BottomBarItemConfig, FloatingPane, DBFeature } from '@tak-ps/cloudtak';
```

In a compiled-in plugin `@tak-ps/cloudtak` is a Vite alias to `app/plugin.ts`; in a runtime
bundle it is the npm types package of the same file (types only; the object comes from the
client at runtime).

---

## The `PluginInstance` / `PluginStatic` contract

```ts
export interface PluginStatic {
    // Called once at startup. Set up routes/clients here. Return the instance.
    install(app: App, api: PluginAPI): PluginInstance | Promise<PluginInstance>;
}

export interface PluginInstance {
    // Called when the user/server has the plugin enabled and the map is ready. Add UI here.
    enable(): Promise<void>;
    // Called to remove ALL user-facing functionality. Remove the UI here (not routes).
    disable(): Promise<void>;
}
```

Your default export is a class implementing `PluginInstance` with a `static install`. See the
lifecycle rules in [`01-architecture.md`](01-architecture.md#the-lifecycle-web-half) and
`AGENTS.md` §2.

---

## `PluginAPI` top-level

| Member | Type | Notes |
|--------|------|-------|
| `api.plugin` | `{ id, name }` or `undefined` | The server's record of a runtime bundle. `undefined` for compiled-in plugins. |
| `api.app` | `App` (Vue) | The root Vue app instance. |
| `api.router` | `Router` (vue-router) | The app router. Prefer `api.routes.add`. |
| `api.pinia` | `Pinia` | The store instance. Rarely needed directly. |
| `api.menu` | `{ add, remove }` | Main (right-side) menu. |
| `api.routes` | `{ add }` | Register vue-router routes. |
| `api.map` | `maplibre-gl.Map` | The live MapLibre map. |
| `api.controls` | `{ add, remove }` | Buttons in the map control column (14.5.1+). |
| `api.feature` | `{ list, stream, streamOne }` | Read/observe features in the local CoT DB. |
| `api.cot` | `{ history, historyAll }` | CoT history from the TAK Server (≤ 24 h). |
| `api.breadcrumb` | `{ live: {…}, history: {…} }` | Breadcrumb-trail recording and history points. |
| `api.float` | `{ add, remove, has }` | Floating panes over the map. |
| `api.profile` | `{ get, stream, list }` | The user's profile settings, read-only. |
| `api.settings` | `{ list, get, set, delete }` | Per-plugin JSON stored on the server. **Runtime bundles only** (14.7.0+). |
| `api.bottomBar` | `{ add, remove }` | Widgets in the floating pane at the bottom centre of the map. |

Each getter pulls the relevant Pinia store on access, so always go through `api.*` rather than
caching a sub-object across a map reload.

---

## `api.menu` — the main menu

```ts
api.menu.add(item: MenuItemConfig): void   // validates route exists unless routeExternal
api.menu.remove(key: string): void         // safe if not present / map not loaded
```

`add` warns and bails if `item.route` isn't a registered route (and `routeExternal` is
falsy) — **register the route first** (`AGENTS.md` R2). `route` may be a route name or a path
starting with `/`. Since 14.x, adding a key that already exists **replaces** that item, and
removing a key of a core CloudTAK item restores the original instead of deleting it.

### `MenuItemConfig` schema

| Field | Type | Req | Meaning |
|-------|------|-----|---------|
| `key` | `string` | ✓ | Unique id; the handle for `remove`. Namespace it: `plugin-<name>`. |
| `label` | `string` | ✓ | Display text in the menu list. |
| `route` | `string` | ✓ | Route **name** to navigate to (or external URL if `routeExternal`). |
| `routeExternal` | `boolean` | | If true, `route` is an external URL; skips the route-exists check. |
| `tooltip` | `string` | ✓ | Hover tooltip. |
| `description` | `string` | | Sub-text shown in tile/expanded layouts. |
| `icon` | `Component` | ✓ | A Vue component — typically a Tabler icon. **`markRaw` it.** |
| `badge` | `string \| Ref<string \| undefined> \| () => string \| undefined` | | Badge text; a ref or getter follows a live value (14.5.0+). |
| `order` | `number` | | Default position, lowest first. Core items use 100, 200, … A user's saved order wins. |
| `visibility` | `string` | | Visibility hint (see core menu module for accepted values). |
| `requiresSystemAdmin` | `boolean` | | Only show to system admins. |
| `requiresAgencyAdmin` | `boolean` | | Only show to agency admins. |

```ts
import { markRaw } from 'vue';
import { IconHeadset } from '@tabler/icons-vue';

api.menu.add({
    key:         'plugin-tak-dispatcher',
    label:       'Dispatcher',
    route:       'home-menu-tak-dispatcher',
    tooltip:     'CloudTAK Dispatcher',
    description: 'Dispatch incidents on the map',
    icon:        markRaw(IconHeadset),
});
```

---

## `api.controls` — map control buttons (14.5.1+)

Buttons in the control column on the left of the map. CloudTAK's own controls use the same API.

```ts
api.controls.add(control: ControlConfig): void   // replaces a control with the same key
api.controls.remove(key: string): void
```

| Field | Type | Req | Meaning |
|-------|------|-----|---------|
| `key` | `string` | ✓ | Unique id. Namespace it. |
| `group` | `string` | | Panel to draw in: `map` joins CloudTAK's controls, any other key is its own panel; default `plugins`. |
| `order` | `number` | | Position, lowest first; core controls use 100, 200, … |
| `icon` | `Component` | ✓ | Gets `size`, `stroke`, `color` props, as Tabler icons accept. |
| `title` | `MaybeRefOrGetter<string>` | ✓ | Tooltip and accessible name. |
| `label` | `MaybeRefOrGetter<string \| undefined>` | | Short text under the icon. |
| `active`, `color`, `visible` | refs/getters | | Highlight, explicit colour, hide while false. |
| `badge` | `MaybeRefOrGetter<ControlBadge \| undefined>` | | `{ label, text? }`; a dot without text. |
| `onClick` | `() => void \| Promise<void>` | ✓ | |

```ts
this.api.controls.add({
    key: 'plugin-my-locate', icon: markRaw(IconTarget), title: 'Locate thing',
    onClick: () => this.api.map.flyTo({ center: [lon, lat], zoom: 14 }),
});
// disable(): this.api.controls.remove('plugin-my-locate');
```

---

## `api.routes` — vue-router routes

```ts
api.routes.add(route: RouteRecordRaw, parentName?: string): void
```

- No-ops if a route with the same `name` already exists (safe to call repeatedly).
- Pass `parentName` to nest under an existing route. CloudTAK menu panels are nested under
  **`'home-menu'`** so they render in the right-side menu drawer.
- The `component` you pass becomes the panel. `markRaw`/async-import as appropriate.

```ts
api.routes.add(
    { path: 'tak-dispatcher', name: 'home-menu-tak-dispatcher', component: CadMain },
    'home-menu'
);
```

> Do this in `install()`, once. Never remove routes in `disable()` (`01-architecture.md`).

---

## `api.map` — the MapLibre map

```ts
const map: maplibregl.Map = api.map;   // full MapLibre GL JS API
```

The live map. You *can* call raw MapLibre (`flyTo`, `getBounds`, event listeners). **But for
placing TAK data, do not hand-roll layers/sources** — go through the worker DB (below /
`05-recipes.md`) so your markers are real CoT and participate in DataSync, persistence, and
the rest of CloudTAK. Use `api.map` for camera/inspection, the feature DB for data.

---

## `api.feature` — the local CoT feature database

Read and reactively observe the features currently in the client's local DB (CoT markers,
drawings, etc). `DBFeature` is exported from `@tak-ps/cloudtak`.

```ts
// One-shot snapshot:
api.feature.list(opts?: { filter?: (f: DBFeature) => boolean }): Promise<DBFeature[]>

// Reactive stream (RxJS Observable, backed by Dexie liveQuery) — re-emits on every change:
api.feature.stream(opts?: { filter?: (f: DBFeature) => boolean }): Observable<DBFeature[]>

// One feature by UID (undefined while it doesn't exist):
api.feature.streamOne(uid: string): Observable<DBFeature | undefined>
```

```ts
const sub = api.feature
    .stream({ filter: (f) => f.properties?.type?.startsWith('a-h') })  // hostile tracks
    .subscribe((hostiles) => { /* update your panel */ });
// remember to sub.unsubscribe() in disable()
```

> `list`/`stream` are **read** APIs. To *create/update/remove* a feature, write a CoT through
> the worker DB (`05-recipes.md`, "Drop a CoT marker").

---

## `api.cot` — CoT history from the TAK Server

```ts
api.cot.history(uid, { start?, end?, secago? }): Promise<DBFeature[]>       // one UID's points
api.cot.historyAll({ start?, end?, secago?, bbox?, filtered? }): Promise<DBFeature[]>
```

The TAK Server answers at most 24 hours. Nothing is stored; see `breadcrumb.history.loadAll`
to record and draw the result.

---

## `api.breadcrumb` — breadcrumb trails

```ts
api.breadcrumb.live.add(uid: string): Promise<void>      // start recording a trail
api.breadcrumb.live.remove(uid: string): Promise<void>   // stop
api.breadcrumb.live.list(): Promise<string[]>            // UIDs currently recording
api.breadcrumb.live.stream(): Observable<string[]>

api.breadcrumb.history.load(uid, window?)                // fetch + store one UID's history
api.breadcrumb.history.loadAll({ …window, bbox?, … })    // fetch + store everything visible
api.breadcrumb.history.record(features, { source? })     // store your own points
api.breadcrumb.history.list(opts?) / .stream(opts?)      // read stored points
api.breadcrumb.history.clear(uid?)
api.breadcrumb.history.popup.set(key, renderer) / .remove(key)  // hover popup content
api.breadcrumb.history.style.set(key, styler) / .remove(key)    // per-point style (14.1.1+)
```

Remove popup/style registrations in `disable()`.

---

## `api.float` — floating panes over the map

Draggable/resizable windows that float above the map (independent of the menu drawer).

```ts
api.float.add(opts: {
    uid: string;                       // unique id; handle for remove/has
    name?: string;                     // window title
    component: Component;              // body component (markRaw internally)
    actions?: Component;              // optional header actions component
    props?: Record<string, unknown>;  // props passed to your component
    height?: number; width?: number;  // initial size (px)
    x?: number; y?: number;            // initial position (px)
}): FloatingPane

api.float.remove(uid: string): void
api.float.has(uid: string): boolean
```

`FloatingPane` (returned/queryable): `{ uid, name?, component, config, height, width, x, y }`.
Use `has(uid)` to avoid double-adding the same pane.

---

## `api.profile` — user preferences (read-only)

```ts
await api.profile.get('display_distance')         // value, or undefined until the profile syncs
api.profile.stream('display_distance')            // Observable: current value and every change
await api.profile.list()                       // every synced setting
```

---

## `api.settings` — per-plugin server storage (runtime bundles, 14.7.0+)

JSON values the plugin keeps on the server, shared by every user. Any signed-in user can read;
only System Administrators can write or delete. 1 MB a value, 5 MB and 1000 keys per plugin.
Kept across bundle updates, removed when the plugin is deleted.

```ts
await api.settings.list()                      // keys + sizes, no values
await api.settings.get<MyConfig>('config')     // undefined when unset
await api.settings.set('config', { … })        // admin only: a 403 for everyone else
await api.settings.delete('config')
```

Accessing `api.settings` in a compiled-in plugin **throws** ("Settings are only available to
plugins installed on the server"): the API object isn't scoped to a plugin record.

---

## `api.bottomBar` — bottom-centre widgets

Add a component to the floating plugin pane at the **bottom centre of the map**; the pane is
only drawn while at least one item is registered.

```ts
api.bottomBar.add(item: BottomBarItemConfig): void   // { key, component }
api.bottomBar.remove(key: string): void
```

### `BottomBarItemConfig` schema

| Field | Type | Req | Meaning |
|-------|------|-----|---------|
| `key` | `string` | ✓ | Unique id; handle for `remove`. Duplicate keys are skipped with a warn. |
| `component` | `Component` | ✓ | Rendered in the centre of the status bar (`markRaw` internally). |

---

## Quick map: "I want to…" → API

| Goal | Use |
|------|-----|
| Add a panel reachable from the menu | `routes.add` (install) + `menu.add` (enable) |
| Show a draggable window over the map | `float.add` / `float.remove` |
| Put a live widget at the bottom of the map | `bottomBar.add` / `bottomBar.remove` |
| Add a button to the map controls | `controls.add` / `controls.remove` |
| Keep admin-set config on the server (bundle) | `settings.get` / `settings.set` |
| Follow the user's unit preferences | `profile.stream` |
| React to CoT data on the map | `feature.stream` (or `feature.list`) |
| Move/inspect the camera | `api.map` (MapLibre) |
| Record a track's trail | `breadcrumb.live.add` |
| Place / update / remove a CoT marker | worker DB — `05-recipes.md` |
| Call your own backend (compiled in only) | `std()` → your `api/stateless/routes` route — `03-server-routes.md` |
| Call another host | `POST /api/proxy` (admin whitelist) — CSP blocks direct `fetch` |
