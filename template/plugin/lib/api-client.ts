// Typed client for this plugin's server route (../../server/plugin-example.ts).
//
// INTERNAL REACH-IN: std() is a CloudTAK internal (app/src/std.ts on 14.x), imported here by
// relative path. It attaches the logged-in user's bearer token automatically and standardizes
// errors. Isolating it in this one file means there's a single place to fix if CloudTAK moves
// it on an upgrade. See ../../AGENTS.md §4.
//
// Once installed, this file sits at CloudTAK/app/plugins-local/<name>/lib/api-client.ts (14.x)
// or CloudTAK/api/web/plugins/<name>/lib/api-client.ts (older). Both are three levels below the
// web app root, so the path back to CloudTAK's src is ../../../src/std.ts either way.
// CloudTAK 14.16 moved its own calls to the typed `server` client; std() is still exported in
// 14.17.3, but re-check it on every CloudTAK upgrade. A runtime bundle can't import it at all.
import { std } from '../../../src/std.ts';

// Mirror the server route's response shapes here so the web↔server contract lives in one place.
export interface Widget {
    id: string;
    name: string;
}

export async function listWidgets(): Promise<Widget[]> {
    const r = await std('/api/example/widgets', { method: 'GET' }) as { items?: Widget[] };
    return Array.isArray(r?.items) ? r.items : [];
}

export async function createWidget(name: string): Promise<Widget> {
    // std() JSON-encodes `body` for you and attaches auth.
    return await std('/api/example/widgets', { method: 'POST', body: { name } }) as Widget;
}
