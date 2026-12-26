#!/usr/bin/env bash
#
# install.sh — deploy this CloudTAK plugin into a CloudTAK checkout (the "compiled in" model).
#
# A CloudTAK plugin has two halves that must land in two different places, then the API image
# must be rebuilt so both are baked in. Where they land depends on the CloudTAK version, which
# this script detects (see ../docs/00-cloudtak-14.md):
#
#   layout "split"  (13.1xx+ and 14.x: app/plugin.ts + api/stateless/routes/)
#     plugin/      → <CloudTAK>/app/plugins-local/<NAME>/      (web half; entry = <NAME>/index.ts)
#                  + <CloudTAK>/app/plugins/<NAME>.ts           (one-line re-export the loader finds)
#     server/*.ts  → <CloudTAK>/api/stateless/routes/
#   layout "web+stateless"  (13.77.x, shipped by infra-TAK 10.3.x)
#     plugin/      → <CloudTAK>/api/web/plugins/<NAME>/
#     server/*.ts  → <CloudTAK>/api/stateless/routes/
#   layout "legacy"  (<= ~13.19: api/web/plugin.ts + api/routes/)
#     plugin/      → <CloudTAK>/api/web/plugins/<NAME>/
#     server/*.ts  → <CloudTAK>/api/routes/  (imports rewritten to ../lib/auth.js, ../lib/config.js)
#
# Why plugins-local/ on 14.x: CloudTAK's .dockerignore drops every folder under app/plugins/ and
# keeps only app/plugins/*.ts. A folder there passes local checks but is missing from the image,
# so the plugin silently never loads. The folder lives beside it, at the same depth, so relative
# imports such as ../../../src/std.ts still resolve.
#
# CloudTAK's WEB_PLUGINS can't install a two-half plugin: it clones the whole repo (nesting the
# web entry one level too deep for the plugins/*/index.ts glob) and never places server routes.
# See ../docs/04-build-install-deploy.md.
#
# Usage:
#   Install:  ./install.sh [/path/to/CloudTAK]
#   Update:   ./install.sh --pull [/path/to/CloudTAK]   (git pull this repo, then reinstall + rebuild)
#   Remove:   ./install.sh --remove [/path/to/CloudTAK]
#
# Options:
#   /path/to/CloudTAK   Your CloudTAK checkout (the dir containing docker-compose.yml). Default: ~/CloudTAK
#   --pull              git pull this plugin repo first (latest version).
#   --no-build          Copy/remove files only; skip the docker rebuild + restart.
#   --remove            Uninstall: delete the copied files, then rebuild.
#
# Requires: bash; git (only for --pull); and (unless --no-build) docker + docker compose.

set -euo pipefail

# Web-plugin folder name (and shim file name). Change this to your plugin's name. It must not
# match a file CloudTAK ships: 14.x already has app/plugins/example.ts, which is why the
# template uses "example-plugin".
INSTALL_DIR_NAME="example-plugin"

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '/^# Usage:/,/^# Requires:/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

# --- parse args --------------------------------------------------------------------
CT_DIR=""; DO_BUILD=1; DO_PULL=0; ACTION="install"
for arg in "$@"; do
    case "$arg" in
        --pull)     DO_PULL=1 ;;
        --no-build) DO_BUILD=0 ;;
        --remove)   ACTION="remove" ;;
        -h|--help)  usage; exit 0 ;;
        -*)         echo "Unknown option: $arg" >&2; echo >&2; usage >&2; exit 2 ;;
        *)          CT_DIR="$arg" ;;
    esac
done
CT_DIR="${CT_DIR:-$HOME/CloudTAK}"

# --- validate the CloudTAK checkout and detect its layout ---------------------------
[ -d "$CT_DIR" ] || { echo "ERROR: CloudTAK dir not found: $CT_DIR" >&2; exit 1; }
if [ "$DO_BUILD" -eq 1 ] && [ ! -f "$CT_DIR/docker-compose.yml" ]; then
    echo "ERROR: no docker-compose.yml in $CT_DIR — re-run with --no-build to copy only." >&2; exit 1
fi

WEB_SHIM=""
if [ -f "$CT_DIR/app/plugin.ts" ] && [ -d "$CT_DIR/api/stateless/routes" ]; then
    LAYOUT="split"
    WEB_DEST="$CT_DIR/app/plugins-local/$INSTALL_DIR_NAME"
    WEB_SHIM="$CT_DIR/app/plugins/$INSTALL_DIR_NAME.ts"
    OLD_WEB="$CT_DIR/app/plugins/$INSTALL_DIR_NAME"     # a folder here is dropped by .dockerignore
    ROUTES_DEST="$CT_DIR/api/stateless/routes"
elif [ -f "$CT_DIR/api/web/plugin.ts" ] && [ -d "$CT_DIR/api/stateless/routes" ]; then
    LAYOUT="web+stateless"
    WEB_DEST="$CT_DIR/api/web/plugins/$INSTALL_DIR_NAME"
    OLD_WEB=""
    ROUTES_DEST="$CT_DIR/api/stateless/routes"
elif [ -f "$CT_DIR/api/web/plugin.ts" ] && [ -d "$CT_DIR/api/routes" ]; then
    LAYOUT="legacy"
    WEB_DEST="$CT_DIR/api/web/plugins/$INSTALL_DIR_NAME"
    OLD_WEB=""
    ROUTES_DEST="$CT_DIR/api/routes"
else
    echo "ERROR: $CT_DIR doesn't look like a CloudTAK checkout (no app/plugin.ts or api/web/plugin.ts)." >&2
    exit 1
fi
# "|| true": only shown below, and without it a missing package.json ends the script with no message.
CT_VERSION="$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' "$CT_DIR/package.json" 2>/dev/null | head -1 || true)"

echo "CloudTAK:  $CT_DIR (${CT_VERSION:-unknown version}, $LAYOUT layout)"
echo "Plugin:    $REPO_DIR"
echo "Action:    $ACTION"
echo

# --- optional self-update ----------------------------------------------------------
if [ "$DO_PULL" -eq 1 ]; then
    [ -d "$REPO_DIR/.git" ] || { echo "ERROR: --pull given but $REPO_DIR is not a git checkout." >&2; exit 1; }
    echo "Pulling latest plugin source..."; git -C "$REPO_DIR" pull; echo
fi

rel() { echo "${1#"$CT_DIR"/}"; }

if [ "$ACTION" = "remove" ]; then
    # --- uninstall -----------------------------------------------------------------
    if [ -n "$WEB_SHIM" ] && [ -f "$WEB_SHIM" ] && ! grep -q "Generated by install.sh" "$WEB_SHIM"; then
        echo "WARNING: leaving $(rel "$WEB_SHIM"): this script didn't write it." >&2
        WEB_SHIM=""
    fi
    for p in "$WEB_DEST" "$WEB_SHIM" "$OLD_WEB"; do
        if [ -n "$p" ] && [ -e "$p" ]; then rm -rf "$p"; echo "Removed: $(rel "$p")"; fi
    done
    for src in "$REPO_DIR"/server/*.ts; do
        [ -e "$src" ] || continue
        fname="$(basename "$src")"
        if [ -f "$ROUTES_DEST/$fname" ]; then rm -f "$ROUTES_DEST/$fname"; echo "Removed server route: $(rel "$ROUTES_DEST")/$fname"; fi
    done
else
    # --- install / update ----------------------------------------------------------
    [ -d "$REPO_DIR/plugin" ] || { echo "ERROR: $REPO_DIR/plugin not found — run from the plugin repo." >&2; exit 1; }
    mkdir -p "$(dirname "$WEB_DEST")" "$ROUTES_DEST"

    # Web half: replace the dir wholesale so removed files don't linger, and so the entry lands
    # at the correct depth (<folder>/<NAME>/index.ts). package.json/tsconfig.json/node_modules
    # are dev-only and stay behind: a package.json inside CloudTAK's tree can be picked up as a
    # workspace, and node_modules would be type-checked.
    rm -rf "$WEB_DEST"; mkdir -p "$WEB_DEST"
    ( cd "$REPO_DIR/plugin" && tar cf - --exclude=node_modules --exclude=package.json \
        --exclude=package-lock.json --exclude=tsconfig.json --exclude=eslint.config.js . ) | tar xf - -C "$WEB_DEST"
    echo "Installed web plugin: $(rel "$WEB_DEST")"

    if [ -n "$WEB_SHIM" ]; then
        if [ -f "$WEB_SHIM" ] && ! grep -q "Generated by install.sh" "$WEB_SHIM"; then
            echo "ERROR: $(rel "$WEB_SHIM") exists and wasn't written by this script (a CloudTAK file?)." >&2
            echo "       Pick another INSTALL_DIR_NAME." >&2
            exit 1
        fi
        if [ -n "$OLD_WEB" ] && [ -d "$OLD_WEB" ]; then rm -rf "$OLD_WEB"; echo "Removed old folder: $(rel "$OLD_WEB") (would load twice)"; fi
        printf '%s\n' \
            "// Generated by install.sh: CloudTAK's .dockerignore keeps only app/plugins/*.ts," \
            "// so the plugin lives in app/plugins-local/$INSTALL_DIR_NAME/." \
            "export { default } from '../plugins-local/$INSTALL_DIR_NAME/index.ts';" > "$WEB_SHIM"
        echo "Installed loader shim: $(rel "$WEB_SHIM")"
    fi

    # Server half: every *.ts in server/ → the routes folder. The source is written for the
    # stateless layout; the legacy layout's routes import CloudTAK's libs from ../lib/.
    shopt -s nullglob
    for src in "$REPO_DIR"/server/*.ts; do
        fname="$(basename "$src")"
        if [ "$LAYOUT" = "legacy" ]; then
            sed -e "s#from '../../common/auth.js'#from '../lib/auth.js'#" \
                -e "s#^import type Config from '../config.js';#import Config from '../lib/config.js';#" \
                "$src" > "$ROUTES_DEST/$fname"
        else
            cp "$src" "$ROUTES_DEST/$fname"
        fi
        echo "Installed server route: $(rel "$ROUTES_DEST")/$fname"
    done
    shopt -u nullglob
fi
echo

# --- rebuild -----------------------------------------------------------------------
if [ "$DO_BUILD" -eq 0 ]; then
    echo "Skipped rebuild (--no-build). To apply, run in $CT_DIR:"
    echo "    docker compose build --no-cache api && docker compose up -d --force-recreate api"
    exit 0
fi

echo "Rebuilding CloudTAK API image — this takes 5-15 minutes..."
( cd "$CT_DIR" && docker compose build --no-cache api )
echo "Restarting CloudTAK API container..."
( cd "$CT_DIR" && docker compose up -d --force-recreate api )

echo
if [ "$ACTION" = "remove" ]; then
    echo "✓ Plugin removed."
else
    echo "✓ Plugin installed."
    echo "  → In CloudTAK: Settings → Refresh App to activate the new service worker."
    echo "    (A hard refresh does NOT work — the service worker intercepts requests.)"
    echo "    The plugin appears at the bottom of the right-side menu."
fi
