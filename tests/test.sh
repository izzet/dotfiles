#!/bin/sh
# Checks for this repo. Installs nothing; tools that are missing are skipped
# locally and are an error when CI=true.
set -eu

repo=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
have() {
    command -v "$1" >/dev/null 2>&1 && return 0
    [ "${CI:-}" != true ] || fail "$1 is required in CI"
    echo "skip: no $1"
    return 1
}

echo "== syntax"
sh -n install.sh
sh -n tests/test.sh
bash -n installers/node-lts.sh
if have shellcheck; then shellcheck --severity=warning install.sh tests/test.sh installers/*.sh; fi

echo "== packages.txt parses"
for mode in --apt --pixi; do
    ./install.sh "$mode" --dry-run --tags=all >"$t/out" || fail "$mode dry run"
done
if ./install.sh --dry-run --tags=nope >/dev/null 2>&1; then fail "unknown tag accepted"; fi

echo "== apt dry run names only missing packages"
mkdir -p "$t/dry/bin"
cp install.sh "$t/dry/"
printf 'here\ngone\n' >"$t/dry/packages.txt"
cat >"$t/dry/bin/dpkg-query" <<'STUB'
#!/bin/sh
for last; do :; done
[ "$last" = here ] && printf installed
STUB
chmod +x "$t/dry/bin/dpkg-query"
PATH="$t/dry/bin:$PATH" DOTFILES_TAGS='' "$t/dry/install.sh" --apt --dry-run >"$t/dry/out" || fail "dry run"
grep -qx 'already installed: 1' "$t/dry/out" || fail "installed count"
grep -qx 'would install: gone' "$t/dry/out" || fail "missing list"

echo "== pinned packages come from pixi, once"
mkdir -p "$t/pin/bin" "$t/pin/px/bin"
cp install.sh "$t/pin/"
echo 'tool apt:- pixi:tool=1.2.3' >"$t/pin/packages.txt"
printf '#!/bin/sh\nexit 0\n' >"$t/pin/bin/apt-get"
printf '#!/bin/sh\n[ "$1" != -n ] || shift\nexec "$@"\n' >"$t/pin/bin/sudo"
cat >"$t/pin/px/bin/pixi" <<'STUB'
#!/bin/sh
echo "fake pixi $*"
mkdir -p "$PIXI_HOME/envs/tool/conda-meta"
touch "$PIXI_HOME/envs/tool/conda-meta/tool-1.2.3-h0.json"
STUB
chmod +x "$t"/pin/bin/* "$t/pin/px/bin/pixi"
for run in first second; do
    env -i HOME="$t/pin" PIXI_HOME="$t/pin/px" PATH="$t/pin/bin:/usr/bin:/bin" "$t/pin/install.sh" --apt >"$t/pin/$run" || fail "pinned $run run"
done
grep -qx 'fake pixi global install tool=1.2.3' "$t/pin/first" || fail "pinned package not installed"
grep -qx 'present: tool=1.2.3' "$t/pin/second" || fail "pinned package reinstalled"

echo "== curl installer runs once"
mkdir -p "$t/bin" "$t/home" "$t/repo"
cp install.sh "$t/repo/"
printf '#!/bin/bash\necho "local script ran"\nmkdir -p "$HOME/node" && touch "$HOME/node/bin" && chmod +x "$HOME/node/bin"\n' >"$t/repo/local.sh"
echo 'fakenode apt:- pixi:- script:local.sh unless:$HOME/node/bin' >"$t/repo/packages.txt"
echo 'faketool apt:- pixi:- curl:https://example.invalid/i.sh env:A=1,DEST=$HOME/.local/bin args:--x,$HOME/y tty:no' >>"$t/repo/packages.txt"
cat >"$t/bin/sudo" <<'STUB'
#!/bin/sh
[ "$1" != -n ] || shift
exec "$@"
STUB
printf '#!/bin/sh\nexit 0\n' >"$t/bin/apt-get"
cat >"$t/bin/curl" <<'STUB'
#!/bin/sh
cat >"$4" <<'SCRIPT'
#!/bin/bash
[[ -n $BASH_VERSION ]] || exit 1
echo "installer ran: A=$A"
echo "args: $*"
mkdir -p "$DEST" && printf '#!/bin/sh\n' >"$DEST/faketool" && chmod +x "$DEST/faketool"
SCRIPT
STUB
printf '#!/bin/sh\n[ "$1" = -w ] && shift\necho "no terminal"\nexec "$@"\n' >"$t/bin/setsid"
chmod +x "$t"/bin/*
for run in first second; do
    env -i HOME="$t/home" PATH="$t/bin:/usr/bin:/bin" "$t/repo/install.sh" --apt >"$t/$run" || fail "$run run"
done
grep -qx 'installer ran: A=1' "$t/first" || fail "installer did not run"
grep -qx 'present: faketool' "$t/second" || fail "second run did not skip"
grep -qx "args: --x $t/home/y" "$t/first" || fail "installer arguments"
[ "$(grep -cx 'no terminal' "$t/first")" = 1 ] || fail "tty:no not applied once"
grep -qx 'local script ran' "$t/first" || fail "local script did not run"
grep -qx 'present: bin' "$t/second" || fail "path in unless: not honored"

echo "== chezmoi apply into an empty home"
if have chezmoi && have zsh; then
    mkdir "$t/dot"
    env -i HOME="$t/dot" PATH="$PATH" chezmoi apply --source "$repo"
    env -i HOME="$t/dot" PATH="$PATH" TERM=dumb zsh -ic true 2>"$t/err" || fail "zsh did not start"
    [ ! -s "$t/err" ] || { cat "$t/err" >&2; fail "zsh printed errors"; }
    ssh -T -G -F "$t/dot/.ssh/config" example.invalid >/dev/null || fail "ssh config"
    git config --file "$t/dot/.gitconfig" --list >/dev/null || fail "git config"
fi

# Needs current apt lists, so only on request.
if [ "${CHECK_APT_NAMES:-}" = 1 ]; then
    echo "== apt package names exist"
    missing=
    for name in $(sed 's/#.*//' packages.txt | awk 'NF && !/[[:space:]]apt:-/ {print $1}'); do
        apt-cache show "$name" >/dev/null 2>&1 || missing="$missing $name"
    done
    [ -z "$missing" ] || fail "no apt package:$missing"
fi

echo "All checks passed"
