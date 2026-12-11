#!/bin/sh
# Checks what chezmoi apply writes from this repo: into an empty home, over
# existing agent settings (the modify scripts), and again (idempotence).
# Installs nothing.
set -eu
# shellcheck source-path=SCRIPTDIR source=helpers.sh
. "$(dirname "$0")/helpers.sh"

echo "== syntax"
sh -n tests/chezmoi.sh
if have shellcheck; then
    shellcheck -x --severity=warning tests/chezmoi.sh
fi

if have chezmoi; then
    echo "== chezmoi apply into an empty home"
    mkdir "$t/dot"
    env -i HOME="$t/dot" PATH="$PATH" chezmoi apply --source "$repo"
    [ ! -e "$t/dot/AppData" ] || fail "AppData created on non-Windows"
    [ ! -e "$t/dot/Documents" ] || fail "Documents created on non-Windows"
    [ ! -e "$t/dot/.local/bin/agent-statusline.cmd" ] || fail "agent-statusline.cmd created on non-Windows"
    [ -f "$t/dot/.claude/settings.json" ] || fail "claude settings not created in empty home"
    [ -f "$t/dot/.gemini/antigravity-cli/settings.json" ] || fail "agy settings not created in empty home"
    [ -f "$t/dot/.codex/config.toml" ] || fail "codex config not created in empty home"
    # Plain files are applied byte for byte.
    cmp -s home/dot_zshrc "$t/dot/.zshrc" || fail ".zshrc differs from home/dot_zshrc"
    cmp -s home/dot_tmux.conf "$t/dot/.tmux.conf" || fail ".tmux.conf differs from home/dot_tmux.conf"
    cmp -s home/dot_gitconfig "$t/dot/.gitconfig" || fail ".gitconfig differs from home/dot_gitconfig"
    cmp -s home/private_dot_ssh/private_config "$t/dot/.ssh/config" || fail ".ssh/config differs from the source"
    cmp -s home/dot_config/nvim/init.lua "$t/dot/.config/nvim/init.lua" || fail "nvim init.lua differs from the source"

    echo "== every agent gets the same instructions, pointing at this repo"
    for f in .claude/CLAUDE.md .codex/AGENTS.md .gemini/AGENTS.md .config/opencode/AGENTS.md .pi/agent/AGENTS.md; do
        [ -f "$t/dot/$f" ] || fail "$f not created in empty home"
        cmp -s "$t/dot/.claude/CLAUDE.md" "$t/dot/$f" || fail "$f differs from the Claude instructions"
    done
    grep -q 'packages.txt' "$t/dot/.claude/CLAUDE.md" || fail "instructions do not mention packages.txt"
    grep -q './install.sh --tags=' "$t/dot/.claude/CLAUDE.md" || fail "instructions lack the Linux install command"
    if grep -q 'install.ps1' "$t/dot/.claude/CLAUDE.md"; then fail "Windows install command in Linux instructions"; fi
    grep -q "dotfiles repo at .*/$(basename "$repo")," "$t/dot/.claude/CLAUDE.md" || fail "instructions do not name this repo"
    if grep -q '{{' "$t/dot/.claude/CLAUDE.md"; then fail "unrendered template in the instructions"; fi

    echo "== chezmoi modify scripts keep existing settings"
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
    grep -q '"commit": ""' "$t/dot2/.claude/settings.json" || fail "claude commit attribution not turned off"
    grep -q '"pr": ""' "$t/dot2/.claude/settings.json" || fail "claude pr attribution not turned off"
    grep -q '"sessionUrl": false' "$t/dot2/.claude/settings.json" || fail "claude session link not turned off"
    grep -q '"cleanupPeriodDays": 90' "$t/dot2/.claude/settings.json" || fail "claude retention not set to 90 days"
    grep -q '"/work"' "$t/dot2/.gemini/antigravity-cli/settings.json" || fail "agy trustedWorkspaces lost"
    grep -q '"statusLine"' "$t/dot2/.gemini/antigravity-cli/settings.json" || fail "agy statusLine missing"
    grep -q 'model = "gpt-x"' "$t/dot2/.codex/config.toml" || fail "codex model lost"
    grep -q '\[projects."/work"\]' "$t/dot2/.codex/config.toml" || fail "codex projects lost"
    grep -q '"permissions"' "$t/dot2/.codex/config.toml" || fail "codex permissions missing"
    diff_out=$(env -i HOME="$t/dot2" PATH="$PATH" chezmoi diff --source "$repo")
    [ -z "$diff_out" ] || { printf '%s\n' "$diff_out" >&2; fail "chezmoi modify not idempotent"; }
fi

echo "All chezmoi checks passed"
