#!/bin/sh
# Install the tools in packages.txt: apt where we have root on a Debian-like
# system, otherwise pixi in the home directory. Packages that source lacks can
# name a curl installer. Running it again only installs what is missing.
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

# Print "apt-name pixi-name commands module-names url env args tty os", "-" for none.
# A script: path is returned as the url. for each selected package.
packages() {
    sed 's/#.*//' "$list" | while read -r name rest; do
        [ -n "$name" ] || continue
        apt=$name pixi=$name cmds='' mods='' tag='' url=- vars=- args=- tty=- os=-
        for field in $rest; do
            case $field in
                apt:*) apt=${field#apt:} ;;
                pixi:*) pixi=${field#pixi:} ;;
                unless:*) cmds=${field#unless:} ;;
                module:*) mods=${field#module:} ;;
                tag:*) tag=${field#tag:} ;;
                os:*) os=${field#os:} ;;
                curl:*) url=${field#curl:} ;;
                script:*) url=${field#script:} ;;
                args:*) args=${field#args:} ;;
                tty:*) tty=${field#tty:} ;;
                scoop:* | ps:*) ;;
                env:*)
                    [ "$vars" = - ] || { echo "packages.txt: use one env: field for $name" >&2; exit 1; }
                    vars=${field#env:}
                    ;;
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
        echo "$apt $pixi $cmds $mods $url $vars $args $tty $os"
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

# Replace a literal $HOME. Nothing else in packages.txt is expanded.
expand() {
    printf '%s\n' "$1" | sed "s|[$]HOME|$HOME|g"
}

# True if one of the comma-separated commands, or the zsh plugin, exists.
present() {
    for c in $(echo "$1" | tr ',' ' '); do
        case $c in */*) c=$(expand "$c") ;; esac
        command -v "$c" >/dev/null 2>&1 && return 0
        [ -f "/usr/share/$c/$c.zsh" ] && return 0
        [ -f "${PIXI_HOME:-$HOME/.pixi}/envs/$c/share/zsh/plugins/$c/$c.zsh" ] && return 0
    done
    return 1
}

PIXI_HOME="${PIXI_HOME:-$HOME/.pixi}"
export PIXI_HOME
pixi_bin="$PIXI_HOME/bin/pixi"

# Install pixi itself if needed.
ensure_pixi() {
    [ ! -x "$pixi_bin" ] || return 0
    if [ -n "$dry_run" ]; then
        [ -n "${pixi_announced:-}" ] || echo "would install pixi into $PIXI_HOME"
        pixi_announced=1
        return 0
    fi
    installer=$(mktemp)
    curl -fsSL https://pixi.sh/install.sh -o "$installer" &&
        PIXI_NO_PATH_UPDATE=1 sh "$installer"
    status=$?
    rm -f "$installer"
    return $status
}

# True if pixi has exactly the version pinned in $1 (name=version).
pinned_present() {
    for meta in "$PIXI_HOME/envs/${1%%=*}/conda-meta/${1%%=*}-${1#*=}-"*.json; do
        [ -f "$meta" ] && return 0
    done
    return 1
}

# Install pixi package $1, recording a failure.
pixi_install() {
    if [ -n "$dry_run" ]; then
        ensure_pixi
        echo "would run: pixi global install $1"
    elif ! { ensure_pixi && "$pixi_bin" global install "$1"; }; then
        failed="$failed  $1: see the error above$nl"
    fi
}

# Run the installer at $1, a URL or a script in this repo, with the
# comma-separated KEY=value pairs in $2 and arguments in $3. $4 is "no" to run without a terminal. No eval.
run_installer() {
    url=$1 vars=$2 args=$3 tty=$4
    if [ -n "$dry_run" ]; then
        note=
        [ "$vars" = - ] || note=" with $(expand "$vars")"
        [ "$args" = - ] || note="$note args $(expand "$args")"
        [ "$tty" != no ] || note="$note (without a terminal)"
        echo "would run installer: $url$note"
        return 0
    fi
    status=0 downloaded=
    case $url in
        *://*)
            script=$(mktemp) || return 1
            downloaded=1
            curl -fsSL "$url" -o "$script" </dev/null || status=1
            ;;
        *) script="$dir/$url" ;;
    esac
    if [ "$status" -eq 0 ]; then
        # Some installers need bash, so follow the script's first line.
        shell='sh'
        case $(head -n 1 "$script") in '#!'*bash*) shell='bash' ;; esac
        set -f
        old_ifs=$IFS
        IFS=,
        set -- "$shell" "$script"
        for arg in $args; do
            [ "$arg" = - ] || set -- "$@" "$(expand "$arg")"
        done
        for pair in $vars; do
            case $pair in
                -) ;;
                [A-Za-z_]*=*) set -- "$(expand "$pair")" "$@" ;;
                *) echo "bad env entry: $pair" >&2; status=1 ;;
            esac
        done
        IFS=$old_ifs
        set +f
        # A new session has no /dev/tty for the installer to prompt on.
        if [ "$tty" = no ] && command -v setsid >/dev/null 2>&1; then
            set -- setsid -w env "$@"
        else
            set -- env "$@"
        fi
        [ "$status" -ne 0 ] || "$@" </dev/null || status=1
    fi
    [ -z "$downloaded" ] || rm -f "$script"
    return $status
}

# Display name for a packages.txt entry: preferred field ($1), fallback ($2),
# or the first unless: command basename ($3).
pkg_name() {
    if [ "$1" != - ]; then
        printf '%s\n' "$1"
    elif [ "$2" != - ]; then
        printf '%s\n' "$2"
    else
        set -- "${3%%,*}"
        printf '%s\n' "${1##*/}"
    fi
}

# Print the first environment module named like one of the arguments.
# "module" is a shell function, so ask a login shell.
find_module() {
    [ -n "$has_module" ] || return 1
    for n in "$@"; do
        found=$(bash -lc 'type module >/dev/null 2>&1 && module -t avail "$1" 2>&1' _ "$n" 2>/dev/null |
            sed 's/(default)$//' | grep -iE "^$n(/[^ /:]+)?\$" | tail -n 1) || true
        if [ -n "$found" ]; then
            echo "$found"
            return 0
        fi
    done
    return 1
}

case $(uname -s) in
    Linux) host_os=linux ;;
    Darwin) host_os=macos ;;
    *) host_os=other ;;
esac

os_matches() {
    case $1 in '' | -) return 0 ;; esac
    case ",$1," in *",$host_os,"*) return 0 ;; esac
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

has_module=
if [ "$mode" != apt ] && bash -lc 'type module >/dev/null 2>&1' >/dev/null 2>&1; then
    has_module=1
fi

if [ "$host_os" = macos ]; then
    default_pnpm_home="$HOME/Library/pnpm"
    default_fnm_dir="$HOME/Library/Application Support/fnm"
else
    default_pnpm_home="$HOME/.local/share/pnpm"
    default_fnm_dir="${XDG_DATA_HOME:-$HOME/.local/share}/fnm"
fi
pnpm_home="${PNPM_HOME:-$default_pnpm_home}"
fnm_dir="${FNM_DIR:-$default_fnm_dir}"
# So tools installed earlier are found even if the shell does not list these.
PATH="$PATH:$HOME/.local/bin:$HOME/.cargo/bin:${PIXI_HOME:-$HOME/.pixi}/bin:$HOME/.opencode/bin:$pnpm_home/bin:$pnpm_home"
# fnm's default Node goes first, so installers that need it find it.
PATH="$fnm_dir/aliases/default/bin:$PATH"
export PATH

wanted=$(packages)
installers=
pinned=
skipped=
modules=
failed=
nl='
'

if [ "$mode" = apt ]; then
    install=
    while read -r apt pixi cmds mods url vars args tty os; do
        if ! os_matches "$os"; then
            skipped="$skipped  $(pkg_name "$apt" "$pixi" "$cmds"): $os only$nl"
            continue
        fi
        if [ "$apt" = - ]; then
            name=$(pkg_name "$apt" - "$cmds")
            if [ "$url" = - ] && [ "$pixi" != - ]; then
                pinned="$pinned$pixi$nl"
            elif [ "$url" = - ]; then
                skipped="$skipped  $name: not available from apt$nl"
            elif present "$cmds"; then
                echo "present: $name"
            else
                installers="$installers$name $url $vars $args $tty$nl"
            fi
        else
            install="$install $apt"
        fi
    done <<LIST
$wanted
LIST
    # Only missing packages go to apt, so reruns are quiet and need no update.
    have=0
    missing=
    for pkg in $install; do
        if [ "$(dpkg-query -W -f='${db:Status-Status}' "$pkg" 2>/dev/null)" = installed ]; then
            have=$((have + 1))
        else
            missing="$missing $pkg"
        fi
    done
    echo "already installed: $have"
    if [ -n "$dry_run" ]; then
        echo "would install:${missing:- nothing}"
    elif [ -n "$missing" ]; then
        as_root apt-get update
        install=
        for pkg in $missing; do
            if apt-cache show "$pkg" >/dev/null 2>&1; then
                install="$install $pkg"
            else
                failed="$failed  $pkg: apt has no such package here$nl"
            fi
        done
        # Word splitting is intended: one argument per package.
        if [ -n "$install" ]; then
            echo "installing:$install"
            as_root apt-get install -y --no-upgrade $install || failed="$failed  apt-get install failed, see above$nl"
        fi
    fi
    # After apt, so curl is there to fetch pixi.
    for pkg in $pinned; do
        if pinned_present "$pkg"; then
            echo "present: $pkg"
        else
            pixi_install "$pkg"
        fi
    done
else
    ensure_pixi
    while read -r apt pixi cmds mods url vars args tty os <&3; do
        name=$(pkg_name "$pixi" "$apt" "$cmds")
        if ! os_matches "$os"; then
            skipped="$skipped  $name: $os only$nl"
            continue
        fi
        case $pixi in
            *=*)
                if pinned_present "$pixi"; then echo "present: $pixi"; else pixi_install "$pixi"; fi
                continue
                ;;
        esac
        # --all only overrides for packages pixi can install, never curl ones.
        if [ -z "$all" ] || [ "$pixi" = - ]; then
            if present "$cmds"; then
                echo "present: $name"
                continue
            fi
            # One argument per module name.
            # shellcheck disable=SC2046
            if module=$(find_module $(echo "$mods" | tr ',' ' ')); then
                modules="$modules  module load $module   # $name$nl"
                continue
            fi
        fi
        if [ "$pixi" = - ] && [ "$url" != - ]; then
            installers="$installers$name $url $vars $args $tty$nl"
        elif [ "$pixi" = - ]; then
            skipped="$skipped  $apt: apt only, not installed with pixi$nl"
        else
            pixi_install "$pixi"
        fi
    done 3<<LIST
$wanted
LIST
fi

# Run last, so curl is already installed.
while read -r name url vars args tty <&3; do
    [ -n "$name" ] || continue
    run_installer "$url" "$vars" "$args" "$tty" || failed="$failed  $name: installer failed, see above$nl"
done 3<<LIST
$installers
LIST

[ -z "$skipped" ] || printf '\nSkipped:\n%s' "$skipped"
[ -z "$modules" ] || printf '\nAvailable as modules, so not installed. Load them per project or script, not from your shell startup:\n%s' "$modules"
if [ -n "$failed" ]; then
    printf '\nFailed:\n%s' "$failed" >&2
    exit 1
fi
