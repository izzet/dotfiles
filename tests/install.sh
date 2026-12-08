#!/bin/sh
# Checks install.sh and installers/*.sh against stubbed apt, pixi, curl and fnm.
# Installs nothing.
set -eu
# shellcheck source-path=SCRIPTDIR source=helpers.sh
. "$(dirname "$0")/helpers.sh"

echo "== syntax"
sh -n install.sh
sh -n tests/install.sh
bash -n installers/node.sh
if have shellcheck; then
    shellcheck -x --severity=warning install.sh tests/install.sh installers/*.sh
fi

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

echo "== node script installs the pinned version once"
mkdir -p "$t/node/bin"
cat >"$t/node/bin/fnm" <<'STUB'
#!/bin/sh
case $1 in
    env) ;;
    install) echo "fake install $2" ;;
    default) if [ $# -gt 1 ]; then echo "v$2" >"$STATE"; else cat "$STATE" 2>/dev/null; fi ;;
esac
STUB
chmod +x "$t/node/bin/fnm"
for run in first second; do
    STATE="$t/node/default" NODE_VERSION=1.2.3 PATH="$t/node/bin:$PATH" bash installers/node.sh >"$t/node/$run" || fail "node script $run run"
done
grep -qx 'fake install 1.2.3' "$t/node/first" || fail "node not installed"
grep -qx 'present: node 1.2.3' "$t/node/second" || fail "node reinstalled"

echo "== apt gets only the missing packages"
mkdir -p "$t/apt/bin"
cp install.sh "$t/apt/"
printf '#!/bin/sh\necho "fake apt-get $*"\n' >"$t/apt/bin/apt-get"
printf '#!/bin/sh\nexit 0\n' >"$t/apt/bin/apt-cache"
printf '#!/bin/sh\n[ "$1" != -n ] || shift\nexec "$@"\n' >"$t/apt/bin/sudo"
cp "$t/dry/bin/dpkg-query" "$t/apt/bin/"
chmod +x "$t"/apt/bin/*
printf 'here\ngone\n' >"$t/apt/packages.txt"
env -i HOME="$t/apt" PATH="$t/apt/bin:/usr/bin:/bin" "$t/apt/install.sh" --apt >"$t/apt/out" || fail "apt run"
grep -qx 'fake apt-get install -y --no-upgrade gone' "$t/apt/out" || fail "apt got the wrong packages"
echo here >"$t/apt/packages.txt"
env -i HOME="$t/apt" PATH="$t/apt/bin:/usr/bin:/bin" "$t/apt/install.sh" --apt >"$t/apt/out" || fail "apt rerun"
if grep -q 'fake apt-get' "$t/apt/out"; then fail "apt called with nothing missing"; fi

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

echo "== pixi mode names curl tools and ignores nested module paths"
mkdir -p "$t/mod/bin" "$t/mod/px/bin"
cp install.sh "$t/mod/"
cat >"$t/mod/packages.txt" <<'EOF'
faketool apt:- pixi:- curl:https://example.invalid/i.sh
openmpi-bin pixi:- unless:nonexistent_mpirun_cmd module:openmpi,mpich
EOF
printf '#!/bin/sh\nexit 0\n' >"$t/mod/bin/faketool"
printf '#!/bin/sh\nexit 0\n' >"$t/mod/px/bin/pixi"
cat >"$t/mod/bin/bash" <<'STUB'
#!/bin/sh
cat <<'OUT'
/sw/lmod/gcc/11.4.0:
openmpi/5.0.5-x2kvx5l
/sw/lmod:
gcc/11.4.0/openmpi/5.0.5-x2kvx5l
openmpi/5.0.5-x2kvx5l/gcc/11.4.0/py-ppi-jarvis-cd/main-puystwh
OUT
STUB
chmod +x "$t"/mod/bin/* "$t/mod/px/bin/pixi"
env -i HOME="$t/mod" PIXI_HOME="$t/mod/px" PATH="$t/mod/bin:/usr/bin:/bin" "$t/mod/install.sh" --pixi --dry-run >"$t/mod/out" || fail "pixi module dry run"
grep -qx 'present: faketool' "$t/mod/out" || fail "pixi curl tool name"
grep -qF 'module load openmpi/5.0.5-x2kvx5l   # openmpi-bin' "$t/mod/out" || fail "top-level module not matched"
if grep -q 'py-ppi-jarvis-cd' "$t/mod/out"; then fail "nested hierarchical module matched"; fi

echo "== pnpm under PNPM_HOME/bin is detected as present"
mkdir -p "$t/pnpm/.local/share/pnpm/bin" "$t/pnpm/.local/bin" "$t/pnpm/.pixi/bin"
printf '#!/bin/sh\nexit 0\n' >"$t/pnpm/.local/share/pnpm/bin/pnpm"
printf '#!/bin/sh\nexit 0\n' >"$t/pnpm/.local/bin/fnm"
printf '#!/bin/sh\nexit 0\n' >"$t/pnpm/.pixi/bin/pixi"
chmod +x "$t/pnpm/.local/share/pnpm/bin/pnpm" "$t/pnpm/.local/bin/fnm" "$t/pnpm/.pixi/bin/pixi"
env -i HOME="$t/pnpm" PIXI_HOME="$t/pnpm/.pixi" PATH="/usr/bin:/bin" "$repo/install.sh" --pixi --dry-run --tags=node >"$t/pnpm/out" || fail "pnpm dry run"
grep -qx 'present: pnpm' "$t/pnpm/out" || fail "pnpm under PNPM_HOME/bin not detected"
if grep -q 'get.pnpm.io' "$t/pnpm/out"; then fail "pnpm installer scheduled despite binary"; fi

echo "== pixi-installed zsh plugins are detected as present"
mkdir -p "$t/zshplug/px/bin" "$t/zshplug/px/envs/zsh-autosuggestions/share/zsh/plugins/zsh-autosuggestions"
cp install.sh "$t/zshplug/"
echo 'zsh-autosuggestions' >"$t/zshplug/packages.txt"
printf '#!/bin/sh\nexit 0\n' >"$t/zshplug/px/bin/pixi"
chmod +x "$t/zshplug/px/bin/pixi"
touch "$t/zshplug/px/envs/zsh-autosuggestions/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh"
env -i HOME="$t/zshplug" PIXI_HOME="$t/zshplug/px" PATH="/usr/bin:/bin" "$t/zshplug/install.sh" --pixi --dry-run >"$t/zshplug/out" || fail "zsh plugin dry run"
grep -qx 'present: zsh-autosuggestions' "$t/zshplug/out" || fail "pixi zsh plugin not detected"
if grep -q 'pixi global install' "$t/zshplug/out"; then fail "pixi zsh plugin reinstalled"; fi

echo "== iperf3 installed via pixi iperf is detected as present"
mkdir -p "$t/iperf/px/bin"
printf '#!/bin/sh\nexit 0\n' >"$t/iperf/px/bin/pixi"
printf '#!/bin/sh\nexit 0\n' >"$t/iperf/px/bin/iperf3"
chmod +x "$t/iperf/px/bin/pixi" "$t/iperf/px/bin/iperf3"
env -i HOME="$t/iperf" PIXI_HOME="$t/iperf/px" PATH="/usr/bin:/bin" "$repo/install.sh" --pixi --dry-run --tags=perf >"$t/iperf/out" || fail "iperf dry run"
grep -qx 'present: iperf' "$t/iperf/out" || fail "iperf3 not detected for pixi:iperf"
if grep -q 'pixi global install iperf' "$t/iperf/out"; then fail "iperf reinstalled despite iperf3"; fi

echo "== just is detected as present"
mkdir -p "$t/just/px/bin" "$t/just/bin"
printf '#!/bin/sh\nexit 0\n' >"$t/just/px/bin/pixi"
printf '#!/bin/sh\nexit 0\n' >"$t/just/bin/just"
chmod +x "$t/just/px/bin/pixi" "$t/just/bin/just"
env -i HOME="$t/just" PIXI_HOME="$t/just/px" PATH="$t/just/bin:/usr/bin:/bin" "$repo/install.sh" --pixi --dry-run >"$t/just/out" || fail "just dry run"
grep -qx 'present: just' "$t/just/out" || fail "just not detected"
if grep -q 'pixi global install just' "$t/just/out"; then fail "just reinstalled despite just"; fi

echo "== just never comes from apt"
# apt's is too old for justfiles that set a minimum version.
grep -Eq '^just[[:space:]]+apt:-[[:space:]]+pixi:just' packages.txt || fail "just row must be apt:- pixi:just"

echo "== clang-tools binaries are detected as present for cpp tag"
mkdir -p "$t/cpp/px/bin"
printf '#!/bin/sh\nexit 0\n' >"$t/cpp/px/bin/pixi"
printf '#!/bin/sh\nexit 0\n' >"$t/cpp/px/bin/clang-format"
printf '#!/bin/sh\nexit 0\n' >"$t/cpp/px/bin/clang-tidy"
chmod +x "$t/cpp/px/bin/pixi" "$t/cpp/px/bin/clang-format" "$t/cpp/px/bin/clang-tidy"
env -i HOME="$t/cpp" PIXI_HOME="$t/cpp/px" PATH="/usr/bin:/bin" "$repo/install.sh" --pixi --dry-run --tags=cpp >"$t/cpp/out" || fail "cpp dry run"
[ "$(grep -cx 'present: clang-tools' "$t/cpp/out")" = 2 ] || fail "clang-tools unless: not honored"
if grep -q 'pixi global install clang-tools' "$t/cpp/out"; then fail "clang-tools reinstalled"; fi

echo "== rustup already installed is detected as present"
mkdir -p "$t/rust/px/bin" "$t/rust/bin"
printf '#!/bin/sh\nexit 0\n' >"$t/rust/px/bin/pixi"
printf '#!/bin/sh\nexit 0\n' >"$t/rust/bin/rustup"
chmod +x "$t/rust/px/bin/pixi" "$t/rust/bin/rustup"
env -i HOME="$t/rust" PIXI_HOME="$t/rust/px" PATH="$t/rust/bin:/usr/bin:/bin" "$repo/install.sh" --pixi --dry-run --tags=rust >"$t/rust/out" || fail "rust dry run"
grep -qx 'present: rustup' "$t/rust/out" || fail "rustup not detected"
if grep -q 'sh.rustup.rs' "$t/rust/out"; then fail "rustup installer scheduled despite rustup"; fi

# Needs current apt lists, so only on request.
if [ "${CHECK_APT_NAMES:-}" = 1 ]; then
    echo "== apt package names exist"
    missing=
    for name in $(sed 's/#.*//' packages.txt | awk 'NF && !/[[:space:]]apt:-/ {print $1}'); do
        apt-cache show "$name" >/dev/null 2>&1 || missing="$missing $name"
    done
    [ -z "$missing" ] || fail "no apt package:$missing"
fi

echo "All install checks passed"
