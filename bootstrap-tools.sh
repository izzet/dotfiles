#!/bin/sh
# Install command-line tools without root, using pixi. Run by hand on machines
# where apt is not available. Set PIXI_HOME first if your home quota is small.
set -eu
PIXI_HOME="${PIXI_HOME:-$HOME/.pixi}"
export PIXI_HOME
if [ ! -x "$PIXI_HOME/bin/pixi" ]; then
    curl -fsSL https://pixi.sh/install.sh | PIXI_NO_PATH_UPDATE=1 sh
fi
for tool in zsh tmux nvim ripgrep fd-find fzf jq; do
    "$PIXI_HOME/bin/pixi" global install "$tool"
done
