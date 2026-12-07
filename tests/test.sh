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
bash -n installers/node.sh tests/statusline-cases.sh \
    home/dot_local/bin/executable_agent-statusline
if have shellcheck; then
    shellcheck --severity=warning install.sh tests/test.sh tests/statusline-cases.sh installers/*.sh \
        home/dot_local/bin/executable_agent-statusline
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

echo "== clang-tools binaries are detected as present for cpp tag"
mkdir -p "$t/cpp/px/bin"
printf '#!/bin/sh\nexit 0\n' >"$t/cpp/px/bin/pixi"
printf '#!/bin/sh\nexit 0\n' >"$t/cpp/px/bin/clang-format"
printf '#!/bin/sh\nexit 0\n' >"$t/cpp/px/bin/clang-tidy"
chmod +x "$t/cpp/px/bin/pixi" "$t/cpp/px/bin/clang-format" "$t/cpp/px/bin/clang-tidy"
env -i HOME="$t/cpp" PIXI_HOME="$t/cpp/px" PATH="/usr/bin:/bin" "$repo/install.sh" --pixi --dry-run --tags=cpp >"$t/cpp/out" || fail "cpp dry run"
[ "$(grep -cx 'present: clang-tools' "$t/cpp/out")" = 2 ] || fail "clang-tools unless: not honored"
if grep -q 'pixi global install clang-tools' "$t/cpp/out"; then fail "clang-tools reinstalled"; fi

echo "== nvim config loads"
if have nvim; then
    mkdir -p "$t/vim/config"
    cp -r "$repo/home/dot_config/nvim" "$t/vim/config/"
    env HOME="$t/vim" XDG_CONFIG_HOME="$t/vim/config" XDG_DATA_HOME="$t/vim/data" \
        XDG_STATE_HOME="$t/vim/state" nvim --headless +qa >"$t/vim.out" 2>&1 ||
        fail "nvim exited with an error"
    [ ! -s "$t/vim.out" ] || { cat "$t/vim.out" >&2; fail "nvim config"; }
fi

echo "== chezmoi apply into an empty home"
if have chezmoi && have zsh; then
    mkdir "$t/dot"
    env -i HOME="$t/dot" PATH="$PATH" chezmoi apply --source "$repo"
    [ ! -e "$t/dot/AppData" ] || fail "AppData created on non-Windows"
    [ ! -e "$t/dot/Documents" ] || fail "Documents created on non-Windows"
    [ ! -e "$t/dot/.local/bin/agent-statusline.cmd" ] || fail "agent-statusline.cmd created on non-Windows"
    [ -f "$t/dot/.claude/settings.json" ] || fail "claude settings not created in empty home"
    [ -f "$t/dot/.gemini/antigravity-cli/settings.json" ] || fail "agy settings not created in empty home"
    [ -f "$t/dot/.codex/config.toml" ] || fail "codex config not created in empty home"
    env -i HOME="$t/dot" PATH="$PATH" TERM=dumb zsh -ic "bindkey '^H'" 2>/dev/null |
        grep -q ' backward-kill-word$' || fail "Ctrl-Backspace binding"
    env -i HOME="$t/dot" PATH="$PATH" TERM=dumb zsh -ic true 2>"$t/err" || fail "zsh did not start"
    [ ! -s "$t/err" ] || { cat "$t/err" >&2; fail "zsh printed errors"; }
    # Key bindings need a terminal; script provides one.
    if have fzf && have script; then
        env -i HOME="$t/dot" PATH="$PATH" TERM=xterm SHELL=/bin/sh \
            script -qec "zsh -ic 'bindkey \"^R\"'" /dev/null </dev/null |
            grep -q fzf-history-widget || fail "fzf not bound to Ctrl-R"
    fi
    ssh -T -G -F "$t/dot/.ssh/config" example.invalid >/dev/null || fail "ssh config"
    git config --file "$t/dot/.gitconfig" --list >/dev/null || fail "git config"
    env -i HOME="$t/dot" PATH="$PATH" TERM=dumb zsh -ic "bindkey '^[[1;5D'; bindkey '^[[1;5C'" >"$t/keys" 2>/dev/null
    grep -q ' backward-word$' "$t/keys" && grep -q ' forward-word$' "$t/keys" || fail "Ctrl-arrow bindings"
    mkdir -p "$t/lmod/init"
    printf 'module() { echo "mod:$*"; }\n' >"$t/lmod/init/zsh"
    mod_out=$(env -i HOME="$t/dot" PATH="$PATH" LMOD_PKG="$t/lmod" TERM=dumb zsh -ic "module avail" 2>/dev/null)
    [ "$mod_out" = "mod:avail" ] || fail "zsh lmod init: $mod_out"
fi

echo "== tmux config loads"
if have tmux; then
    # A private server, so running sessions are untouched.
    mkdir "$t/tmux"
    env -u TMUX HOME="$t/tmux" TMUX_TMPDIR="$t/tmux" tmux -L test -f /dev/null \
        new-session -d \; source-file "$repo/home/dot_tmux.conf" \; kill-server \
        >"$t/tmux.out" 2>&1 || { cat "$t/tmux.out" >&2; fail "tmux config"; }
    # tmux exits 0 on a bad option, so any output counts as a failure.
    [ ! -s "$t/tmux.out" ] || { cat "$t/tmux.out" >&2; fail "tmux config"; }
fi

echo "== agent statusline and modify scripts"
claude_out=$(NO_COLOR=1 HOME=/home/testuser "$repo/home/dot_local/bin/executable_agent-statusline" <<'EOF'
{"model":{"display_name":"Sonnet 4.6"},"workspace":{"current_dir":"/home/testuser/projects/app"},"context_window":{"used_percentage":24.6},"rate_limits":{"five_hour":{"used_percentage":12},"seven_day":{"used_percentage":34}},"cost":{"total_cost_usd":0.145,"total_lines_added":10,"total_lines_removed":2}}
EOF
)
[ "$claude_out" = "Sonnet 4.6 · ~/p/app · +10/-2 · ctx 25% · 5h 12% · 7d 34% · \$0.14" ] || fail "claude statusline: $claude_out"

mkdir -p "$t/claude/.claude"
cat >"$t/claude/.claude/settings.json" <<'EOF'
{
  "effortLevel": "high",
  "modelSettings": {
    "claude-sonnet-5": {
      "effortLevel": "medium"
    }
  }
}
EOF
claude_model_eff=$(NO_COLOR=1 HOME="$t/claude" "$repo/home/dot_local/bin/executable_agent-statusline" <<EOF
{"model":{"id":"claude-sonnet-5","display_name":"Sonnet 5"},"workspace":{"current_dir":"$t/claude/proj"},"cost":{"total_cost_usd":0.1}}
EOF
)
[ "$claude_model_eff" = "Sonnet 5 (medium) · ~/proj · \$0.10" ] || fail "claude modelSettings effort: $claude_model_eff"

claude_def_eff=$(NO_COLOR=1 HOME="$t/claude" "$repo/home/dot_local/bin/executable_agent-statusline" <<EOF
{"model":{"id":"claude-opus-5-5","display_name":"Opus 5.5"},"workspace":{"current_dir":"$t/claude/proj"},"cost":{"total_cost_usd":0.1}}
EOF
)
[ "$claude_def_eff" = "Opus 5.5 (high) · ~/proj · \$0.10" ] || fail "claude effortLevel fallback: $claude_def_eff"

claude_env_eff=$(NO_COLOR=1 HOME="$t/claude" CLAUDE_CODE_EFFORT_LEVEL=max "$repo/home/dot_local/bin/executable_agent-statusline" <<EOF
{"model":{"id":"claude-opus-5-5","display_name":"Opus 5.5"},"workspace":{"current_dir":"$t/claude/proj"},"cost":{"total_cost_usd":0.1}}
EOF
)
[ "$claude_env_eff" = "Opus 5.5 (max) · ~/proj · \$0.10" ] || fail "claude env effort: $claude_env_eff"

cat >"$t/claude/transcript.jsonl" <<'EOF'
{"type":"user","message":{"content":"<local-command-stdout>Set model to `Opus 5.5` and saved as your default for new sessions with `low` effort</local-command-stdout>"}}
EOF
claude_tr_eff=$(NO_COLOR=1 HOME="$t/claude" "$repo/home/dot_local/bin/executable_agent-statusline" <<EOF
{"model":{"id":"claude-opus-5-5","display_name":"Opus 5.5"},"transcript_path":"$t/claude/transcript.jsonl","workspace":{"current_dir":"$t/claude/proj"},"cost":{"total_cost_usd":0.1}}
EOF
)
[ "$claude_tr_eff" = "Opus 5.5 (low) · ~/proj · \$0.10" ] || fail "claude transcript effort: $claude_tr_eff"

agy_out=$(NO_COLOR=1 HOME=/home/testuser "$repo/home/dot_local/bin/executable_agent-statusline" <<'EOF'
{"model":{"display_name":"Gemini 4 Hydrogen","effort":"medium"},"cycle_mode":"auto","workspace":{"current_dir":"/home/testuser/projects/app"},"vcs":{"branch":"main","dirty":true},"context_window":{"used_percentage":14.2},"quota":{"gemini-5h":{"remaining_fraction":0.94},"gemini-weekly":{"remaining_fraction":0.90}},"sandbox":{"enabled":true},"subagents":[{"id":"a1"},{"id":"a2"}],"task_count":1,"cost":{"total_usd":0.4213}}
EOF
)
[ "$agy_out" = "Gemini 4 Hydrogen (medium) · auto · ~/p/app · main* · ctx 14% · 5h 6% · 7d 10% · sandbox · 2 sub · 1 tasks · \$0.42" ] || fail "agy statusline: $agy_out"

win_home_out=$(NO_COLOR=1 HOME=/c/Users/testuser "$repo/home/dot_local/bin/executable_agent-statusline" <<'EOF'
{"model":{"display_name":"Sonnet 4.6"},"workspace":{"current_dir":"C:\\Users\\testuser\\projects\\app"},"cost":{"total_cost_usd":0.1}}
EOF
)
[ "$win_home_out" = "Sonnet 4.6 · ~/p/app · \$0.10" ] || fail "windows home path statusline: $win_home_out"

win_drive_out=$(NO_COLOR=1 HOME=/c/Users/testuser "$repo/home/dot_local/bin/executable_agent-statusline" <<'EOF'
{"model":{"display_name":"Sonnet 4.6"},"workspace":{"current_dir":"D:\\work\\app"},"cost":{"total_cost_usd":0.1}}
EOF
)
[ "$win_drive_out" = "Sonnet 4.6 · D:/w/app · \$0.10" ] || fail "windows drive path statusline: $win_drive_out"

if have chezmoi; then
    mkdir -p "$t/dot2/.claude" "$t/dot2/.codex" "$t/dot2/.gemini/antigravity-cli"
    cat >"$t/dot2/.claude/settings.json" <<'EOF'
{
  "theme": "dark"
}
EOF
    cat >"$t/dot2/.gemini/antigravity-cli/settings.json" <<'EOF'
{
  "trustedWorkspaces": [
    "/work"
  ]
}
EOF
    cat >"$t/dot2/.codex/config.toml" <<'EOF'
model = "gpt-x"

[tui]
screen_reader_detection_done = true

[projects."/work"]
trust_level = "trusted"
EOF
    env -i HOME="$t/dot2" PATH="$PATH" chezmoi apply --source "$repo"
    grep -q '"theme": "dark"' "$t/dot2/.claude/settings.json" || fail "claude theme lost"
    grep -q '"statusLine"' "$t/dot2/.claude/settings.json" || fail "claude statusLine missing"
    grep -q '"/work"' "$t/dot2/.gemini/antigravity-cli/settings.json" || fail "agy trustedWorkspaces lost"
    grep -q '"statusLine"' "$t/dot2/.gemini/antigravity-cli/settings.json" || fail "agy statusLine missing"
    grep -q 'model = "gpt-x"' "$t/dot2/.codex/config.toml" || fail "codex model lost"
    grep -q '\[projects."/work"\]' "$t/dot2/.codex/config.toml" || fail "codex projects lost"
    grep -q '"permissions"' "$t/dot2/.codex/config.toml" || fail "codex permissions missing"
    diff_out=$(env -i HOME="$t/dot2" PATH="$PATH" chezmoi diff --source "$repo")
    [ -z "$diff_out" ] || { printf '%s\n' "$diff_out" >&2; fail "chezmoi modify not idempotent"; }
fi

# Windows checks the same golden file (tests/test.ps1), so Claude Code and
# Antigravity show the same status line on every platform.
echo "== agent statusline output matches tests/statusline.golden"
if have git; then
    bash "$repo/tests/statusline-cases.sh" "$repo/home/dot_local/bin/executable_agent-statusline" "$t/statusline" posix >"$t/statusline.out" 2>&1
    diff -u "$repo/tests/statusline.golden" "$t/statusline.out" >&2 || fail "statusline output differs from tests/statusline.golden"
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
