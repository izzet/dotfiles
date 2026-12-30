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
sh -n installers/hcloud.sh
sh -n installers/cloudflared.sh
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

echo "== the hpc MPI rows prefer the site's MVAPICH2 module, newest version"
# Uses the real rows, with the commands swapped so a local MPI cannot satisfy them.
mkdir -p "$t/mpi/bin" "$t/mpi/px/bin"
cp install.sh "$t/mpi/"
grep -E '^(openmpi-bin|libopenmpi-dev) ' packages.txt | sed 's/unless:mpirun/unless:nonexistent_mpirun_cmd/; s/unless:mpicc/unless:nonexistent_mpicc_cmd/' >"$t/mpi/packages.txt"
[ "$(wc -l <"$t/mpi/packages.txt")" -eq 2 ] || fail "expected two MPI rows in packages.txt"
printf '#!/bin/sh\nexit 0\n' >"$t/mpi/px/bin/pixi"
cat >"$t/mpi/bin/bash" <<'STUB'
#!/bin/sh
cat <<'OUT'
/sw/modulefiles:
mpifileutils/0.11
mvapich2-tce/2.3.7
mvapich2/2.3.6
mvapich2/2.3.7
openmpi/4.1.2
OUT
STUB
chmod +x "$t"/mpi/bin/* "$t/mpi/px/bin/pixi"
env -i HOME="$t/mpi" PIXI_HOME="$t/mpi/px" PATH="$t/mpi/bin:/usr/bin:/bin" "$t/mpi/install.sh" --pixi --dry-run --tags=hpc >"$t/mpi/out" || fail "mpi module dry run"
grep -qF 'module load mvapich2/2.3.7   # openmpi-bin' "$t/mpi/out" || fail "openmpi-bin did not suggest mvapich2/2.3.7"
grep -qF 'module load mvapich2/2.3.7   # libopenmpi-dev' "$t/mpi/out" || fail "libopenmpi-dev did not suggest mvapich2/2.3.7"
if grep -q -E 'openmpi/4|mvapich2-tce|mpifileutils' "$t/mpi/out"; then fail "suggested a module that is not the named MPI"; fi
grep -qF 'not from your shell startup' "$t/mpi/out" || fail "module advice does not say to load per project"
# A Cray system has cray-mpich (and an ABI variant), no MVAPICH2.
cat >"$t/mpi/bin/bash" <<'STUB'
#!/bin/sh
cat <<'OUT'
/opt/modulefiles:
cray-mpich-abi/8.1.30
cray-mpich/8.1.28
cray-mpich/8.1.30
openmpi/4.1.2
OUT
STUB
env -i HOME="$t/mpi" PIXI_HOME="$t/mpi/px" PATH="$t/mpi/bin:/usr/bin:/bin" "$t/mpi/install.sh" --pixi --dry-run --tags=hpc >"$t/mpi/out" || fail "cray mpi module dry run"
grep -qF 'module load cray-mpich/8.1.30   # openmpi-bin' "$t/mpi/out" || fail "openmpi-bin did not suggest cray-mpich/8.1.30"
if grep -q -E 'cray-mpich-abi|openmpi/4' "$t/mpi/out"; then fail "cray-mpich suggestion picked the ABI variant or openmpi"; fi

echo "== pnpm under PNPM_HOME/bin is detected as present"
mkdir -p "$t/pnpm/.local/share/pnpm/bin" "$t/pnpm/.local/bin" "$t/pnpm/.pixi/bin"
printf '#!/bin/sh\nexit 0\n' >"$t/pnpm/.local/share/pnpm/bin/pnpm"
printf '#!/bin/sh\nexit 0\n' >"$t/pnpm/.local/bin/fnm"
printf '#!/bin/sh\nexit 0\n' >"$t/pnpm/.pixi/bin/pixi"
chmod +x "$t/pnpm/.local/share/pnpm/bin/pnpm" "$t/pnpm/.local/bin/fnm" "$t/pnpm/.pixi/bin/pixi"
env -i HOME="$t/pnpm" PIXI_HOME="$t/pnpm/.pixi" PATH="/usr/bin:/bin" "$repo/install.sh" --pixi --dry-run --tags=node >"$t/pnpm/out" || fail "pnpm dry run"
grep -qx 'present: pnpm' "$t/pnpm/out" || fail "pnpm under PNPM_HOME/bin not detected"
if grep -q 'get.pnpm.io' "$t/pnpm/out"; then fail "pnpm installer scheduled despite binary"; fi

echo "== pnpm under ~/Library/pnpm is detected as present on macOS"
mkdir -p "$t/pnpm-mac/Library/pnpm" "$t/pnpm-mac/.local/bin" "$t/pnpm-mac/.pixi/bin" "$t/pnpm-mac/bin"
printf '#!/bin/sh\nexit 0\n' >"$t/pnpm-mac/Library/pnpm/pnpm"
printf '#!/bin/sh\nexit 0\n' >"$t/pnpm-mac/.local/bin/fnm"
printf '#!/bin/sh\nexit 0\n' >"$t/pnpm-mac/.pixi/bin/pixi"
printf '#!/bin/sh\necho Darwin\n' >"$t/pnpm-mac/bin/uname"
chmod +x "$t/pnpm-mac/Library/pnpm/pnpm" "$t/pnpm-mac/.local/bin/fnm" "$t/pnpm-mac/.pixi/bin/pixi" "$t/pnpm-mac/bin/uname"
env -i HOME="$t/pnpm-mac" PIXI_HOME="$t/pnpm-mac/.pixi" PATH="$t/pnpm-mac/bin:/usr/bin:/bin" "$repo/install.sh" --pixi --dry-run --tags=node >"$t/pnpm-mac/out" || fail "macOS pnpm dry run"
grep -qx 'present: pnpm' "$t/pnpm-mac/out" || fail "pnpm under ~/Library/pnpm not detected"
if grep -q 'get.pnpm.io' "$t/pnpm-mac/out"; then fail "pnpm installer scheduled on macOS despite binary"; fi

echo "== fnm installer skips Homebrew so macOS installs into ~/.local/bin"
grep -Eq '^fnm[[:space:]].*--force-no-brew' packages.txt || fail "fnm row must pass --force-no-brew"

echo "== os:linux packages are skipped on macOS and installed on Linux"
mkdir -p "$t/os/bin" "$t/os/px/bin"
cp install.sh "$t/os/"
cat >"$t/os/packages.txt" <<'EOF'
linuxonly os:linux unless:nonexistent_linuxonly_cmd
everywhere unless:nonexistent_everywhere_cmd
EOF
printf '#!/bin/sh\nexit 0\n' >"$t/os/px/bin/pixi"
cat >"$t/os/bin/uname" <<'STUB'
#!/bin/sh
echo "${FAKE_OS:-Linux}"
STUB
chmod +x "$t/os/px/bin/pixi" "$t/os/bin/uname"
env -i HOME="$t/os" PIXI_HOME="$t/os/px" FAKE_OS=Darwin PATH="$t/os/bin:/usr/bin:/bin" "$t/os/install.sh" --pixi --dry-run >"$t/os/mac" || fail "os:linux macOS dry run"
grep -qx 'would run: pixi global install everywhere' "$t/os/mac" || fail "everywhere not scheduled on macOS"
if grep -q 'pixi global install linuxonly' "$t/os/mac"; then fail "linux-only package scheduled on macOS"; fi
grep -qF '  linuxonly: linux only' "$t/os/mac" || fail "linux-only package not listed under Skipped on macOS"
env -i HOME="$t/os" PIXI_HOME="$t/os/px" FAKE_OS=Linux PATH="$t/os/bin:/usr/bin:/bin" "$t/os/install.sh" --pixi --dry-run >"$t/os/lin" || fail "os:linux Linux dry run"
grep -qx 'would run: pixi global install linuxonly' "$t/os/lin" || fail "linux-only package not scheduled on Linux"
grep -qx 'would run: pixi global install everywhere' "$t/os/lin" || fail "everywhere not scheduled on Linux"
# Real packages.txt: Linux-only perf/hpc/cpp packages must be skipped on macOS.
env -i HOME="$t/os" PIXI_HOME="$t/os/px" FAKE_OS=Darwin PATH="$t/os/bin:/usr/bin:/bin" "$repo/install.sh" --pixi --dry-run --tags=perf,hpc,cpp >"$t/os/real-mac" || fail "real packages.txt macOS dry run"
for pkg in linux-perf valgrind strace sysstat numactl mold; do
    if grep -q "pixi global install $pkg" "$t/os/real-mac"; then fail "$pkg scheduled on macOS"; fi
    grep -qF "  $pkg: linux only" "$t/os/real-mac" || fail "$pkg not skipped on macOS"
done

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

echo "== shellcheck is pinned, from pixi, on every machine"
# Debian ships whatever it ships; clusters can have one too old for the directives the tests use.
mkdir -p "$t/sc/px/bin"
printf '#!/bin/sh\nexit 0\n' >"$t/sc/px/bin/pixi"
chmod +x "$t/sc/px/bin/pixi"
for mode in --apt --pixi; do
    env -i HOME="$t/sc" PIXI_HOME="$t/sc/px" PATH="/usr/bin:/bin" "$repo/install.sh" "$mode" --dry-run --tags=dev >"$t/sc/out" || fail "shellcheck $mode dry run"
    grep -q 'would run: pixi global install shellcheck=[0-9][0-9.]*$' "$t/sc/out" || fail "shellcheck not pinned from pixi with $mode"
done

echo "== tree-sitter-cli is pinned from pixi, and a pinned one counts as present"
mkdir -p "$t/ts/px/bin"
printf '#!/bin/sh\nexit 0\n' >"$t/ts/px/bin/pixi"
chmod +x "$t/ts/px/bin/pixi"
env -i HOME="$t/ts" PIXI_HOME="$t/ts/px" PATH="/usr/bin:/bin" "$repo/install.sh" --apt --dry-run --tags=dev >"$t/ts/out" || fail "tree-sitter-cli dry run"
grep -q 'would run: pixi global install tree-sitter-cli=[0-9][0-9.]*$' "$t/ts/out" || fail "tree-sitter-cli not pinned from pixi"
ts_pin=$(grep '^tree-sitter-cli ' packages.txt | grep -o 'tree-sitter-cli=[0-9.]*' | cut -d= -f2)
[ -n "$ts_pin" ] || fail "tree-sitter-cli row has no pinned version"
mkdir -p "$t/ts/px/envs/tree-sitter-cli/conda-meta"
echo '{}' >"$t/ts/px/envs/tree-sitter-cli/conda-meta/tree-sitter-cli-$ts_pin-h0_0.json"
env -i HOME="$t/ts" PIXI_HOME="$t/ts/px" PATH="/usr/bin:/bin" "$repo/install.sh" --apt --dry-run --tags=dev >"$t/ts/out2" || fail "tree-sitter-cli present dry run"
grep -qx "present: tree-sitter-cli=$ts_pin" "$t/ts/out2" || fail "installed pinned tree-sitter-cli not detected"

echo "== bat and delta are pinned from pixi, so both have the same theme everywhere"
mkdir -p "$t/bd/px/bin"
printf '#!/bin/sh\nexit 0\n' >"$t/bd/px/bin/pixi"
chmod +x "$t/bd/px/bin/pixi"
for mode in --apt --pixi; do
    env -i HOME="$t/bd" PIXI_HOME="$t/bd/px" PATH="/usr/bin:/bin" "$repo/install.sh" "$mode" --dry-run >"$t/bd/out" || fail "bat $mode dry run"
    for pkg in bat git-delta; do
        grep -q "would run: pixi global install $pkg=[0-9][0-9.]*\$" "$t/bd/out" || fail "$pkg not pinned from pixi with $mode"
    done
done
for pkg in bat git-delta; do
    pin=$(grep -o "pixi:$pkg=[0-9.]*" packages.txt | cut -d= -f2)
    mkdir -p "$t/bd/px/envs/$pkg/conda-meta"
    echo '{}' >"$t/bd/px/envs/$pkg/conda-meta/$pkg-$pin-h0_0.json"
done
env -i HOME="$t/bd" PIXI_HOME="$t/bd/px" PATH="/usr/bin:/bin" "$repo/install.sh" --apt --dry-run >"$t/bd/out2" || fail "bat present dry run"
for pkg in bat git-delta; do
    grep -q "^present: $pkg=" "$t/bd/out2" || fail "installed pinned $pkg not detected"
done

echo "== graphviz is detected by its dot command, and installed from pixi when missing"
mkdir -p "$t/gv/px/bin" "$t/gv/bin"
printf '#!/bin/sh
exit 0
' >"$t/gv/px/bin/pixi"
chmod +x "$t/gv/px/bin/pixi"
# A host may have dot in /usr/bin, so the missing case swaps in a command no host has.
mkdir -p "$t/gv/repo"
cp install.sh "$t/gv/repo/"
grep '^graphviz ' packages.txt | sed 's/unless:dot/unless:nonexistent_dot_cmd/' >"$t/gv/repo/packages.txt"
[ "$(wc -l <"$t/gv/repo/packages.txt")" -eq 1 ] || fail "expected one graphviz row in packages.txt"
env -i HOME="$t/gv" PIXI_HOME="$t/gv/px" PATH="/usr/bin:/bin" "$t/gv/repo/install.sh" --pixi --dry-run --tags=dev >"$t/gv/out" || fail "graphviz dry run"
grep -q 'would run: pixi global install graphviz$' "$t/gv/out" || fail "graphviz not installed from pixi"
printf '#!/bin/sh
exit 0
' >"$t/gv/bin/dot"
chmod +x "$t/gv/bin/dot"
env -i HOME="$t/gv" PIXI_HOME="$t/gv/px" PATH="$t/gv/bin:/usr/bin:/bin" "$repo/install.sh" --pixi --dry-run --tags=dev >"$t/gv/out2" || fail "graphviz present dry run"
grep -qx 'present: graphviz' "$t/gv/out2" || fail "dot on PATH did not count as graphviz"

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

echo "== cloud tools already installed are detected as present"
mkdir -p "$t/cloud/px/bin" "$t/cloud/bin"
printf '#!/bin/sh\nexit 0\n' >"$t/cloud/px/bin/pixi"
for c in hcloud age cloudflared; do printf '#!/bin/sh\nexit 0\n' >"$t/cloud/bin/$c"; done
chmod +x "$t/cloud/px/bin/pixi" "$t/cloud/bin/"*
env -i HOME="$t/cloud" PIXI_HOME="$t/cloud/px" PATH="$t/cloud/bin:/usr/bin:/bin" "$repo/install.sh" --pixi --dry-run --tags=cloud >"$t/cloud/out" || fail "cloud dry run"
for c in hcloud age cloudflared; do
    grep -qx "present: $c" "$t/cloud/out" || fail "$c not detected"
done
if grep -q 'installers/' "$t/cloud/out"; then fail "cloud installer scheduled despite the tools"; fi

echo "== hcloud.sh and cloudflared.sh install the pinned release after checking it"
sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{ print $1 }'
    else
        shasum -a 256 "$1" | awk '{ print $1 }'
    fi
}
rel=$t/rel
mkdir -p "$rel/bin" "$rel/src"
printf '#!/bin/sh\necho "hcloud 1.2.3"\n' >"$rel/src/hcloud"
printf '#!/bin/sh\necho "cloudflared version 1.2.3 (built today)"\n' >"$rel/src/cloudflared"
chmod +x "$rel/src/hcloud" "$rel/src/cloudflared"
tar -czf "$rel/src/hcloud-linux-amd64.tar.gz" -C "$rel/src" hcloud
cp "$rel/src/hcloud-linux-amd64.tar.gz" "$rel/src/hcloud-linux-arm64.tar.gz"
cp "$rel/src/hcloud-linux-amd64.tar.gz" "$rel/src/hcloud-darwin-amd64.tar.gz"
cp "$rel/src/hcloud-linux-amd64.tar.gz" "$rel/src/hcloud-darwin-arm64.tar.gz"
cp "$rel/src/cloudflared" "$rel/src/cloudflared-linux-amd64"
cp "$rel/src/cloudflared" "$rel/src/cloudflared-linux-arm64"
tar -czf "$rel/src/cloudflared-darwin-amd64.tgz" -C "$rel/src" cloudflared
cp "$rel/src/cloudflared-darwin-amd64.tgz" "$rel/src/cloudflared-darwin-arm64.tgz"
hsum=$(sha256 "$rel/src/hcloud-linux-amd64.tar.gz")
csum=$(sha256 "$rel/src/cloudflared")
printf '%s  hcloud-linux-amd64.tar.gz\n%s  hcloud-linux-arm64.tar.gz\n%s  hcloud-darwin-amd64.tar.gz\n%s  hcloud-darwin-arm64.tar.gz\n' \
    "$hsum" "$hsum" "$hsum" "$hsum" >"$rel/src/checksums.txt"
# The API returns the release notes as one JSON string. For Darwin .tgz assets,
# Cloudflare's release notes publish the checksum of the extracted binary.
printf '{"body":"### SHA256 Checksums:\\ncloudflared-darwin-amd64.tgz: %s\\ncloudflared-darwin-arm64.tgz: %s\\ncloudflared-fips-linux-amd64: %s\\ncloudflared-linux-amd64: %s\\ncloudflared-linux-amd64.deb: %s\\ncloudflared-linux-arm64: %s\\n"}\n' \
    "$csum" "$csum" "$(printf %064d 0)" "$csum" "$(printf %064d 0)" "$csum" >"$rel/src/release.json"
cat >"$rel/bin/curl" <<'STUB'
#!/bin/sh
# curl -fsSL <url> -o <file>
echo "$2" >>"$STUB_LOG"
case $2 in
    */checksums.txt) cp "$SRC/checksums.txt" "$4" ;;
    https://api.github.com/*) cp "$SRC/release.json" "$4" ;;
    */releases/download/*) cp "$SRC/${2##*/}" "$4" ;;
    *) exit 22 ;;
esac
STUB
cat >"$rel/bin/uname" <<'STUB'
#!/bin/sh
case ${1:-} in
    -s) echo "${FAKE_OS:-Linux}" ;;
    -m) echo "${FAKE_ARCH:-x86_64}" ;;
    *) exit 1 ;;
esac
STUB
chmod +x "$rel/bin/curl" "$rel/bin/uname"
for pair in Linux:linux:x86_64:amd64 Darwin:darwin:arm64:arm64; do
    os=${pair%%:*}; rest=${pair#*:}
    os_l=${rest%%:*}; rest=${rest#*:}
    arch_m=${rest%%:*}; arch_a=${rest#*:}
    relenv() { env -i HOME="$rel/home-$os_l" SRC="$rel/src" STUB_LOG="$rel/log-$os_l" FAKE_OS="$os" FAKE_ARCH="$arch_m" PATH="$rel/bin:/usr/bin:/bin" "$@"; }
    : >"$rel/log-$os_l"
    relenv HCLOUD_VERSION=1.2.3 sh installers/hcloud.sh >"$rel/h1-$os_l" || fail "hcloud.sh $os first run"
    relenv CLOUDFLARED_VERSION=1.2.3 sh installers/cloudflared.sh >"$rel/c1-$os_l" || fail "cloudflared.sh $os first run"
    [ "$("$rel/home-$os_l/.local/bin/hcloud")" = "hcloud 1.2.3" ] || fail "hcloud not installed ($os)"
    [ "$("$rel/home-$os_l/.local/bin/cloudflared")" = "cloudflared version 1.2.3 (built today)" ] || fail "cloudflared not installed ($os)"
    grep -q "/releases/download/v1.2.3/hcloud-$os_l-$arch_a.tar.gz" "$rel/log-$os_l" || fail "hcloud.sh did not ask for $os_l-$arch_a"
    case $os_l in
        linux) cf_asset="cloudflared-linux-$arch_a" ;;
        darwin) cf_asset="cloudflared-darwin-$arch_a.tgz" ;;
    esac
    grep -q "/releases/download/1.2.3/$cf_asset" "$rel/log-$os_l" || fail "cloudflared.sh did not ask for $cf_asset"
    calls=$(wc -l <"$rel/log-$os_l")
    relenv HCLOUD_VERSION=1.2.3 sh installers/hcloud.sh >"$rel/h2-$os_l" || fail "hcloud.sh $os second run"
    relenv CLOUDFLARED_VERSION=1.2.3 sh installers/cloudflared.sh >"$rel/c2-$os_l" || fail "cloudflared.sh $os second run"
    grep -qx 'present: hcloud 1.2.3' "$rel/h2-$os_l" || fail "hcloud.sh did not recognise its install ($os)"
    grep -qx 'present: cloudflared 1.2.3' "$rel/c2-$os_l" || fail "cloudflared.sh did not recognise its install ($os)"
    [ "$(wc -l <"$rel/log-$os_l")" -eq "$calls" ] || fail "an installed tool was downloaded again ($os)"
done
# A checksum that does not match must install nothing.
zeros=$(printf %064d 0)
sed "s/^[0-9a-f]\{64\}/$zeros/" "$rel/src/checksums.txt" >"$rel/src/checksums.bad"
mv "$rel/src/checksums.bad" "$rel/src/checksums.txt"
sed "s/: [0-9a-f]\{64\}/: $zeros/g" "$rel/src/release.json" >"$rel/src/release.bad"
mv "$rel/src/release.bad" "$rel/src/release.json"
for os in Linux Darwin; do
    badenv() { env -i HOME="$rel/bad-$os" SRC="$rel/src" STUB_LOG="$rel/log-bad" FAKE_OS="$os" FAKE_ARCH=x86_64 PATH="$rel/bin:/usr/bin:/bin" "$@"; }
    if badenv HCLOUD_VERSION=1.2.3 sh installers/hcloud.sh >/dev/null 2>&1; then fail "hcloud.sh accepted a bad checksum ($os)"; fi
    if badenv CLOUDFLARED_VERSION=1.2.3 sh installers/cloudflared.sh >/dev/null 2>&1; then fail "cloudflared.sh accepted a bad checksum ($os)"; fi
    [ ! -e "$rel/bad-$os/.local/bin/hcloud" ] && [ ! -e "$rel/bad-$os/.local/bin/cloudflared" ] || fail "a failed install left a binary ($os)"
done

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
