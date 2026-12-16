/* eslint-disable */
// ^ Must stay line 1. CloudTAK 14 lints routes with oxlint (no-explicit-any is an error), 13.x
//   with eslint; both honour this comment. A plugin can't satisfy every version's house rules,
//   so it opts out and relies on its own checks (AGENTS.md R7).
//
// CloudTAK plugin — example scaffold (server half).
//
// Once installed, this file lands at:
//   CloudTAK 14.x / 13.1xx:  CloudTAK/api/stateless/routes/plugin-example.ts   (as written here)
//   CloudTAK <= ~13.19:      CloudTAK/api/routes/plugin-example.ts            (install.sh rewrites
//                            the two CloudTAK imports to ../lib/auth.js and ../lib/config.js)
// CloudTAK loads every file in that folder at boot (schema.load), so dropping this here adds the
// endpoints below under /api. See ../../docs/03-server-routes.md.
//
// Only a compiled-in plugin can have this half: a CloudTAK 14 runtime bundle is browser code only.
import { Type } from '@sinclair/typebox';
import { sql } from 'drizzle-orm';
import { randomUUID } from 'node:crypto';
import Schema from '@openaddresses/batch-schema';
import Err from '@openaddresses/batch-error';
import Auth from '../../common/auth.js';
import type Config from '../config.js';

// Response/row shape, mirrored by the web client (plugin/lib/api-client.ts).
const Widget = Type.Object({
    id:   Type.String(),
    name: Type.String(),
});

// Cast helper: config.pg.execute() returns the driver's RowList; cast to the SELECTed shape.
async function query<T>(config: Config, statement: ReturnType<typeof sql>): Promise<T[]> {
    const result = await config.pg.execute(statement);
    return result as unknown as T[];
}

export default async function router(schema: Schema, config: Config) {
    // Idempotent table bootstrap. CREATE TABLE IF NOT EXISTS is safe to re-run on every load
    // and survives API image rebuilds without touching CloudTAK's own drizzle migrations.
    // Best-effort so a transient DB hiccup can't block CloudTAK startup. Prefix tables with the
    // plugin name to avoid collisions.
    try {
        await config.pg.execute(sql`
            CREATE TABLE IF NOT EXISTS example_widgets (
                id         TEXT PRIMARY KEY,
                name       TEXT NOT NULL,
                created_at TIMESTAMPTZ NOT NULL DEFAULT now()
            );
        `);
    } catch (err) {
        console.error('example plugin: table bootstrap failed', err);
    }

    await schema.get('/example/widgets', {
        name: 'List Widgets',
        group: 'Example',
        description: 'Return all widgets created by the example plugin',
        res: Type.Object({
            total: Type.Integer(),
            items: Type.Array(Widget),
        }),
    }, async (req, res) => {
        try {
            await Auth.as_user(config, req); // validate the caller's bearer token
            const items = await query<{ id: string; name: string }>(
                config,
                sql`SELECT id, name FROM example_widgets ORDER BY created_at DESC`,
            );
            res.json({ total: items.length, items });
        } catch (err) {
            Err.respond(err, res);
        }
    });

    await schema.post('/example/widgets', {
        name: 'Create Widget',
        group: 'Example',
        description: 'Create a widget',
        body: Type.Object({
            name: Type.String({ minLength: 1 }),
        }),
        res: Widget,
    }, async (req, res) => {
        try {
            await Auth.as_user(config, req);
            const id = randomUUID();
            await config.pg.execute(
                sql`INSERT INTO example_widgets (id, name) VALUES (${id}, ${req.body.name})`,
            );
            res.json({ id, name: req.body.name });
        } catch (err) {
            Err.respond(err, res);
        }
    });
}
