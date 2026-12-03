#!/bin/sh
# Install command-line tools: apt where we have root on a Debian-like system,
# otherwise pixi in the home directory.
#
# Usage: ./install.sh [--apt | --pixi] [--dry-run]
set -eu

dir=$(cd "$(dirname "$0")" && pwd)
mode=
dry_run=

for arg in "$@"; do
    case $arg in
        --apt) mode=apt ;;
        --pixi) mode=pixi ;;
        --dry-run) dry_run=1 ;;
        *) echo "usage: $0 [--apt | --pixi] [--dry-run]" >&2; exit 2 ;;
    esac
done

# True if we are root or can use sudo. Only asks for a password when the user
# belongs to a sudo group and there is a terminal to type it into.
have_root() {
    [ "$(id -u)" -eq 0 ] && return 0
    command -v sudo >/dev/null 2>&1 || return 1
    sudo -n true 2>/dev/null && return 0
    id -nG | tr ' ' '\n' | grep -qxE 'sudo|wheel|admin' || return 1
    [ -t 0 ] || return 1
    [ -z "$dry_run" ] || return 0
    sudo -v
}

as_root() {
    if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi
}

run() {
    if [ -n "$dry_run" ]; then echo "would run: $*"; else "$@"; fi
}

if [ -z "$mode" ]; then
    if command -v apt-get >/dev/null 2>&1 && have_root; then
        mode=apt
    else
        mode=pixi
    fi
fi
echo "Installing with $mode"

if [ "$mode" = apt ]; then
    # Word splitting is intended: one argument per package.
    packages=$(cat "$dir/packages.txt")
    run as_root apt-get update
    run as_root apt-get install -y $packages
else
    PIXI_HOME="${PIXI_HOME:-$HOME/.pixi}"
    export PIXI_HOME
    if [ ! -x "$PIXI_HOME/bin/pixi" ]; then
        if [ -n "$dry_run" ]; then
            echo "would install pixi into $PIXI_HOME"
        else
            installer=$(mktemp)
            curl -fsSL https://pixi.sh/install.sh -o "$installer"
            PIXI_NO_PATH_UPDATE=1 sh "$installer"
            rm -f "$installer"
        fi
    fi
    for tool in $(cat "$dir/packages-pixi.txt"); do
        run "$PIXI_HOME/bin/pixi" global install "$tool"
    done
fi
