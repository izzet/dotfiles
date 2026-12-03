#!/bin/sh
# Install the tools in packages.txt: apt where we have root on a Debian-like
# system, otherwise pixi in the home directory.
set -eu

usage() {
    cat <<USAGE
usage: $0 [options]
  --tags=a,b   also install packages with these tags ("all" for every tag).
               Defaults to \$DOTFILES_TAGS.
  --apt        force apt
  --pixi       force pixi
  --all        pixi: install even if the system or a module provides it
  --dry-run    show what would happen
USAGE
}

dir=$(cd "$(dirname "$0")" && pwd)
list="$dir/packages.txt"
mode=
dry_run=
all=
tags=${DOTFILES_TAGS:-}

for arg in "$@"; do
    case $arg in
        --tags=*) tags=${arg#--tags=} ;;
        --apt) mode=apt ;;
        --pixi) mode=pixi ;;
        --all) all=1 ;;
        --dry-run) dry_run=1 ;;
        -h | --help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

# Reject misspelled tags instead of silently installing nothing for them.
known=$(sed 's/#.*//' "$list" | tr ' \t' '\n\n' | sed -n 's/^tag://p' | tr ',' '\n' | grep -vx -e - | sort -u)
for t in $(echo "$tags" | tr ',' ' '); do
    [ "$t" = all ] || echo "$known" | grep -qxF -e "$t" || {
        echo "unknown tag: $t (known: $(echo $known))" >&2
        exit 2
    }
done

# True if a package with tags $1 should be installed.
selected() {
    case $1 in '' | -) return 0 ;; esac
    for t in $(echo "$tags" | tr ',' ' '); do
        [ "$t" = all ] && return 0
        case ",$1," in *",$t,"*) return 0 ;; esac
    done
    return 1
}

# Print "apt-name pixi-name commands module-names" for each selected package.
packages() {
    sed 's/#.*//' "$list" | while read -r name rest; do
        [ -n "$name" ] || continue
        apt=$name pixi=$name cmds= mods= tag=
        for field in $rest; do
            case $field in
                apt:*) apt=${field#apt:} ;;
                pixi:*) pixi=${field#pixi:} ;;
                cmd:*) cmds=${field#cmd:} ;;
                module:*) mods=${field#module:} ;;
                tag:*) tag=${field#tag:} ;;
                *) echo "packages.txt: bad field '$field' for $name" >&2; exit 1 ;;
            esac
        done
        selected "$tag" || continue
        if [ -z "$cmds" ]; then
            if [ "$pixi" = - ]; then cmds=$name; else cmds=$pixi; fi
        fi
        if [ -z "$mods" ]; then
            if [ "$pixi" = - ]; then mods=$name; else mods=$pixi,${cmds%%,*}; fi
        fi
        echo "$apt $pixi $cmds $mods"
    done
}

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

# True if one of the comma-separated commands, or the zsh plugin, exists.
present() {
    for c in $(echo "$1" | tr ',' ' '); do
        command -v "$c" >/dev/null 2>&1 && return 0
        [ -f "/usr/share/$c/$c.zsh" ] && return 0
    done
    return 1
}

# Print the first environment module named like one of the arguments.
# "module" is a shell function, so ask a login shell.
find_module() {
    for n in "$@"; do
        found=$(bash -lc 'type module >/dev/null 2>&1 && module -t avail "$1" 2>&1' _ "$n" 2>/dev/null |
            sed 's/(default)$//' | grep -iE "^$n(/[^ :]+)?\$" | tail -n 1) || true
        if [ -n "$found" ]; then
            echo "$found"
            return 0
        fi
    done
    return 1
}

if [ -z "$mode" ]; then
    if command -v apt-get >/dev/null 2>&1 && have_root; then
        mode=apt
    else
        mode=pixi
    fi
fi
echo "Installing with $mode${tags:+ (tags: $tags)}"

wanted=$(packages)
skipped=
modules=
failed=
nl='
'

if [ "$mode" = apt ]; then
    [ -n "$dry_run" ] || as_root apt-get update
    install=
    while read -r apt pixi cmds mods; do
        if [ "$apt" = - ]; then
            skipped="$skipped  $pixi: not available from apt$nl"
        elif [ -z "$dry_run" ] && ! apt-cache show "$apt" >/dev/null 2>&1; then
            failed="$failed  $apt: apt has no such package here$nl"
        else
            install="$install $apt"
        fi
    done <<LIST
$wanted
LIST
    # Word splitting is intended: one argument per package.
    if [ -n "$dry_run" ]; then
        echo "would run: apt-get install -y$install"
    else
        as_root apt-get install -y $install || failed="$failed  apt-get install failed, see above$nl"
    fi
else
    PIXI_HOME="${PIXI_HOME:-$HOME/.pixi}"
    export PIXI_HOME
    pixi_bin="$PIXI_HOME/bin/pixi"
    if [ ! -x "$pixi_bin" ]; then
        if [ -n "$dry_run" ]; then
            echo "would install pixi into $PIXI_HOME"
        else
            installer=$(mktemp)
            curl -fsSL https://pixi.sh/install.sh -o "$installer"
            PIXI_NO_PATH_UPDATE=1 sh "$installer"
            rm -f "$installer"
        fi
    fi
    while read -r apt pixi cmds mods <&3; do
        name=$pixi
        [ "$pixi" != - ] || name=$apt
        # --all only overrides for packages pixi can actually install.
        if [ -z "$all" ] || [ "$pixi" = - ]; then
            if present "$cmds"; then
                echo "present: $name"
                continue
            fi
            if module=$(find_module $(echo "$mods" | tr ',' ' ')); then
                modules="$modules  module load $module   # $name$nl"
                continue
            fi
        fi
        if [ "$pixi" = - ]; then
            skipped="$skipped  $apt: apt only, not installed with pixi$nl"
        elif [ -n "$dry_run" ]; then
            echo "would run: pixi global install $pixi"
        elif ! "$pixi_bin" global install "$pixi"; then
            failed="$failed  $pixi: see pixi's error above$nl"
        fi
    done 3<<LIST
$wanted
LIST
fi

[ -z "$skipped" ] || printf '\nSkipped:\n%s' "$skipped"
[ -z "$modules" ] || printf '\nAvailable as modules, so not installed. Add what you need to ~/.zshrc.local:\n%s' "$modules"
if [ -n "$failed" ]; then
    printf '\nFailed:\n%s' "$failed" >&2
    exit 1
fi
