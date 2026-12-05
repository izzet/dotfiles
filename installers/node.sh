#!/bin/bash
# Make Node.js $NODE_VERSION, installed through fnm, the default. Checks for
# itself, so rerunning changes nothing.
set -eu
: "${NODE_VERSION:?set NODE_VERSION in packages.txt}"
eval "$(fnm env --shell bash)"
if [ "$(fnm default 2>/dev/null || true)" = "v$NODE_VERSION" ]; then
    echo "present: node $NODE_VERSION"
    exit 0
fi
fnm install "$NODE_VERSION"
fnm default "$NODE_VERSION"
