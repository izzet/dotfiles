#!/bin/bash
# Install the latest Node.js LTS through fnm and make it the default.
set -eu
eval "$(fnm env --shell bash)"
fnm install --lts --use
fnm default "$(fnm current)"
