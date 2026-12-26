# CLAUDE.md: CloudTAK-Plugin-Development

**Read [`AGENTS.md`](AGENTS.md) before writing or changing any plugin code.** It has the hard
rules, the plugin lifecycle and the checklist; they are not repeated here. This file covers
working on this repo: a guide (`docs/`) and a copy-paste plugin (`template/`).

## Framework
Work here follows the TAK-Template-AgentWorkspace framework: its root CLAUDE.md plus
`templates/claude/CLAUDE.cloudtak.md`. Where that file's paths differ (it shows the older 13.x
layout), AGENTS.md wins. Run the template's secret-scan preflight and stage files by name before
every commit. Pull requests go into `dev`, never `main`. Branch names: `feat/`, `fix/`, `bug/`,
`sec/` or `req/` plus 1 to 4 words.

## Build environment
- Nothing builds on its own. Check the template inside a separate, throwaway CloudTAK checkout at
  the tag in `CLOUDTAK_TAG` (`.github/workflows/build-in-cloudtak.yml`), never inside this repo.
- `template/install.sh --no-build <CloudTAK>`, then `npm install` in its `api/` and `app/`.
- In `app/`: `npm run lint`, `npx eslint --config eslint.config.js plugins-local/` (CloudTAK's
  own lint skips that folder), `npm run check`, `npm run build`.
- In `api/`: `npm run lint`, `npm run build`.
- This proves the template compiles, not that it works in a running CloudTAK.

## Versioning
- The guide is tagged per CloudTAK version checked (`cloudtak-<version>`); steps are in
  `docs/01-architecture.md`. Don't claim a version that wasn't checked.
- `version` in `template/plugin/package.json`: bump PATCH only unless Jon asks otherwise.

## Never run without Jon asking
- `template/install.sh` on a real CloudTAK. Without `--no-build` it rebuilds and restarts it.
- Anything that pushes, tags or publishes.
- Never commit a CloudTAK checkout, `node_modules/`, server URLs, tokens or real CoT data.

## Done means
- Template changes: every command above passes. Docs changes: checked against CloudTAK's source.
- Secret-scan preflight clean.
