#!/usr/bin/env bash
# Checks agent-statusline, the one script Claude Code and Antigravity run, and
# that every platform renders it identically.
#
#   statusline.sh                 check the script on this machine
#   statusline.sh render <agent-statusline> <workdir> <posix|winbash|wincmd> [launcher.cmd]
#                                 print the raw result for a fixed set of Claude
#                                 Code and Antigravity payloads (escape codes
#                                 visible); statusline.ps1 runs this under Git Bash
#
# Linux, WSL and Windows must all print tests/statusline.golden byte for byte, so
# the agents show the same status line everywhere. render modes: posix runs the
# script with bash, winbash runs it under Git Bash, wincmd runs it through
# agent-statusline.cmd as Claude Code does on Windows. On Windows keep <workdir>
# out of %TEMP%: MSYS shows that as /tmp, which changes how a $PWD fallback is
# shortened.
set -u

render() {
# The body is not indented: it contains heredocs.
set +e
script=$1 work=$2 mode=$3 launcher=${4:-}
unset CLAUDECODE CLAUDE_CODE_EFFORT_LEVEL NO_COLOR
export HOME="$work/home"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

rm -rf "$work"
mkdir -p "$HOME/.claude" "$HOME/Projects/plain" "$HOME/Projects/with space/.hidden/deep" \
    "$HOME/.config/some-app/x" "$HOME/Projects/ünï/日本"

# name branch: a one-commit repository on that branch. The dates are fixed so a
# detached HEAD shows the same commit everywhere.
mkrepo() {
    mkdir -p "$HOME/Projects/$1"
    (
        cd "$HOME/Projects/$1" || exit 1
        export GIT_AUTHOR_DATE='2026-01-01T00:00:00Z' GIT_COMMITTER_DATE='2026-01-01T00:00:00Z'
        git init -q -b "$2" &&
            git config user.email a@b.c && git config user.name n && git config core.autocrlf false &&
            printf 'a\n' >f && git add f && git commit -q -m c
    ) >/dev/null 2>&1
}
mkrepo demo feat/x
mkrepo dirty main
printf 'b\n' >>"$HOME/Projects/dirty/f"
mkrepo uni "feat/ünï-é"
mkrepo detached main
git -C "$HOME/Projects/detached" checkout -q --detach
mkrepo detached-dirty main
git -C "$HOME/Projects/detached-dirty" checkout -q --detach
printf 'b\n' >>"$HOME/Projects/detached-dirty/f"
mkrepo staged main
printf 'b\n' >"$HOME/Projects/staged/g"
git -C "$HOME/Projects/staged" add g

cat >"$HOME/.claude/settings.json" <<'EOF'
{"effortLevel":"high","modelSettings":{"claude-sonnet-5-5":{"effortLevel":"medium"},"claude-opus-5":{"effortLevel":"low"}}}
EOF
printf '%s\n' '{"type":"user","message":"x"}' \
    '{"type":"system","content":"<local-command-stdout>Set model to `Opus 5.5` with `max` effort</local-command-stdout>"}' \
    >"$HOME/t1.jsonl"

# The path as the host would put it in a JSON payload.
pj() {
    if [ "$mode" = posix ]; then printf '%s' "$1"; else cygpath -w "$1" | sed 's/\\/\\\\/g'; fi
}

run_sl() {
    case $mode in
        posix | winbash) bash "$script" ;;
        wincmd) cmd.exe //c "$(cygpath -w "$launcher")" ;;
    esac
}

sha256_16() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum | cut -c1-16
    else
        shasum -a 256 | cut -c1-16
    fi
}

# name "ENV=1 ..." payload
case_() {
    local name=$1 envs=$2 payload=$3 out
    # shellcheck disable=SC2086
    out=$(printf '%s' "$payload" | env $envs bash -c "$(declare -f run_sl); script='$script'; mode='$mode'; launcher='$launcher'; run_sl" 2>&1
        echo "[exit=$?]")
    printf '== %s\n%s\n--hash-- %s\n' "$name" "$(printf '%s' "$out" | LC_ALL=C cat -v)" "$(printf '%s' "$out" | sha256_16)"
}

D=$(pj "$HOME/Projects/demo") Y=$(pj "$HOME/Projects/dirty") U=$(pj "$HOME/Projects/uni")
P=$(pj "$HOME/Projects/plain") T=$(pj "$HOME/t1.jsonl") H=$(pj "$HOME")
SP=$(pj "$HOME/Projects/with space/.hidden/deep") DOT=$(pj "$HOME/.config/some-app/x")
UD=$(pj "$HOME/Projects/ünï/日本")
DT=$(pj "$HOME/Projects/detached") DTD=$(pj "$HOME/Projects/detached-dirty") ST=$(pj "$HOME/Projects/staged")
OPUS='"model":{"id":"claude-opus-5-5","display_name":"Opus 5.5"}'

cd "$HOME/Projects/plain" || exit 1

case_ claude-basic X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$D"'"},"cost":{"total_cost_usd":1.2345,"total_lines_added":120,"total_lines_removed":7},"context_window":{"used_percentage":62.4},"rate_limits":{"five_hour":{"used_percentage":42.5},"seven_day":{"used_percentage":71}}}'
case_ claude-dirty X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$Y"'"},"context_window":{"used_percentage":88}}'
case_ claude-transcript-effort X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$D"'"},"transcript_path":"'"$T"'"}'
case_ claude-settings-model-effort X=1 '{"model":{"id":"claude-sonnet-5-5","display_name":"Sonnet 5.5"},"workspace":{"current_dir":"'"$P"'"},"cost":{"total_cost_usd":0.004}}'
case_ claude-dated-id X=1 '{"model":{"id":"claude-sonnet-5-5-20260101","display_name":"Sonnet 5.5"},"workspace":{"current_dir":"'"$P"'"},"cost":{"total_cost_usd":0.5}}'
case_ claude-1m-suffix X=1 '{"model":{"id":"claude-opus-5[1m]","display_name":"Opus 5"},"workspace":{"current_dir":"'"$P"'"},"cost":{"total_cost_usd":3}}'
case_ claude-env-effort CLAUDE_CODE_EFFORT_LEVEL=xhigh '{'"$OPUS"',"workspace":{"current_dir":"'"$P"'"},"cost":{"total_cost_usd":3}}'
case_ claude-unicode-branch X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$U"'"},"cost":{"total_cost_usd":0.01}}'
# A detached HEAD shows the short commit; staged changes alone mark the branch dirty.
case_ claude-detached-head X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$DT"'"},"cost":{"total_cost_usd":0.01}}'
case_ claude-detached-head-dirty X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$DTD"'"},"cost":{"total_cost_usd":0.01}}'
case_ claude-staged-only X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$ST"'"},"cost":{"total_cost_usd":0.01}}'
# A cost with a backslash goes through awk -v, which expands \t: shown as $5.00.
case_ claude-cost-backslash X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$P"'"},"cost":{"total_cost_usd":"\\t5"}}'
# Blank lines or a CRLF after the payload change nothing.
case_ claude-trailing-newlines X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$P"'"},"cost":{"total_cost_usd":0.5}}'$'\n\n\n'
case_ claude-trailing-crlf X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$P"'"},"cost":{"total_cost_usd":0.5}}'$'\r\n'
case_ claude-home X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$H"'"},"cost":{"total_cost_usd":0.01}}'
case_ claude-no-color NO_COLOR=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$D"'"},"cost":{"total_cost_usd":9.999}}'
case_ claude-rate-high X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$D"'"},"rate_limits":{"five_hour":{"used_percentage":91.5},"seven_day":{"used_percentage":60}},"context_window":{"used_percentage":59.5}}'
case_ claude-cwd-spaces-dotdir X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$SP"'"},"cost":{"total_cost_usd":0.1}}'
case_ claude-cwd-dot-config X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$DOT"'"},"cost":{"total_cost_usd":0.1}}'
# Non-ASCII directories must come out the same whatever locale the shell has:
# the inherited one (UTF-8 in WSL, C in Git Bash and bare containers), C, UTF-8.
utf8_locale=C.UTF-8
case "${OSTYPE:-}" in darwin*) utf8_locale=en_US.UTF-8 ;; esac
case_ claude-cwd-unicode-dir-default-locale X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$UD"'"},"cost":{"total_cost_usd":0.1}}'
case_ claude-cwd-unicode-dir-c-locale LC_ALL=C '{'"$OPUS"',"workspace":{"current_dir":"'"$UD"'"},"cost":{"total_cost_usd":0.1}}'
case_ claude-cwd-unicode-dir-utf8-locale "LC_ALL=$utf8_locale" '{'"$OPUS"',"workspace":{"current_dir":"'"$UD"'"},"cost":{"total_cost_usd":0.1}}'
case_ claude-flag-claudecode CLAUDECODE=1 '{"model":{"display_name":"Opus 5.5"},"workspace":{"current_dir":"'"$P"'"}}'
case_ claude-no-workspace-uses-pwd CLAUDECODE=1 '{'"$OPUS"',"cost":{"total_cost_usd":0.2}}'
case_ agy-basic X=1 '{"model":{"display_name":"Gemini 3 Pro"},"cycle_mode":"plan","workspace":{"current_dir":"'"$D"'"},"sandbox":{"enabled":true},"subagents":[{"a":1},{"b":2}],"task_count":3,"cost":{"total_usd":0.5},"quota":{"gemini_5h":{"remaining_fraction":0.8},"gemini_weekly":{"remaining_fraction":0.35}}}'
case_ agy-multi-5h X=1 '{"model":{"display_name":"Gemini 3 Pro"},"cycle_mode":"auto","workspace":{"current_dir":"'"$D"'"},"quota":{"gemini_5h":{"remaining_fraction":0.9},"claude_5h":{"remaining_fraction":0.2},"other_5h":{"remaining_fraction":0.55},"gemini_weekly":{"remaining_fraction":0.4},"claude_weekly":{"remaining_fraction":0.1}}}'
case_ agy-disabled-bucket X=1 '{"model":{"display_name":"G"},"workspace":{"current_dir":"'"$D"'"},"quota":{"a_5h":{"remaining_fraction":0.1,"disabled":true},"b_5h":{"remaining_fraction":0.7}}}'
# Agy keeps separate limits for Gemini and for Claude and GPT models: use the active model's.
case_ agy-gemini-model-gemini-limits X=1 '{"model":{"display_name":"Gemini 4 Neon (High)"},"workspace":{"current_dir":"'"$D"'"},"quota":{"3p-weekly":{"remaining_fraction":1},"3p-5h":{"remaining_fraction":1},"gemini-weekly":{"remaining_fraction":0.2},"gemini-5h":{"remaining_fraction":0.73}}}'
case_ agy-claude-model-3p-limits X=1 '{"model":{"display_name":"Claude Opus 5.5"},"workspace":{"current_dir":"'"$D"'"},"quota":{"gemini-weekly":{"remaining_fraction":0.2},"gemini-5h":{"remaining_fraction":0.73},"3p-weekly":{"remaining_fraction":0.9},"3p-5h":{"remaining_fraction":0.6}}}'
case_ agy-model-without-its-limits X=1 '{"model":{"display_name":"Gemini 4 Neon (High)"},"workspace":{"current_dir":"'"$D"'"},"quota":{"3p-weekly":{"remaining_fraction":1},"3p-5h":{"remaining_fraction":1}}}'
case_ agy-unknown-bucket-ids X=1 '{"model":{"display_name":"Gemini 4 Neon (High)"},"workspace":{"current_dir":"'"$D"'"},"quota":{"pro-5h":{"remaining_fraction":0.5}}}'
case_ agy-vcs-given X=1 '{"model":{"display_name":"G"},"workspace":{"current_dir":"'"$P"'"},"vcs":{"branch":"given-branch","dirty":true},"cost":{"total_usd":2}}'
case_ empty-input X=1 ''
case_ garbage-input X=1 'not json'
}

if [ "${1:-}" = render ]; then
    shift
    render "$@"
    exit 0
fi

set -e
# shellcheck source-path=SCRIPTDIR source=helpers.sh
. "$(dirname "$0")/helpers.sh"

echo "== syntax"
bash -n tests/statusline.sh home/private_dot_local/bin/executable_agent-statusline
if have shellcheck; then
    shellcheck -x --severity=warning tests/statusline.sh home/private_dot_local/bin/executable_agent-statusline
fi

echo "== agent statusline"
claude_out=$(NO_COLOR=1 HOME=/home/testuser "$repo/home/private_dot_local/bin/executable_agent-statusline" <<'EOF'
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
claude_model_eff=$(NO_COLOR=1 HOME="$t/claude" "$repo/home/private_dot_local/bin/executable_agent-statusline" <<EOF
{"model":{"id":"claude-sonnet-5","display_name":"Sonnet 5"},"workspace":{"current_dir":"$t/claude/proj"},"cost":{"total_cost_usd":0.1}}
EOF
)
[ "$claude_model_eff" = "Sonnet 5 (medium) · ~/proj · \$0.10" ] || fail "claude modelSettings effort: $claude_model_eff"

claude_def_eff=$(NO_COLOR=1 HOME="$t/claude" "$repo/home/private_dot_local/bin/executable_agent-statusline" <<EOF
{"model":{"id":"claude-opus-5-5","display_name":"Opus 5.5"},"workspace":{"current_dir":"$t/claude/proj"},"cost":{"total_cost_usd":0.1}}
EOF
)
[ "$claude_def_eff" = "Opus 5.5 (high) · ~/proj · \$0.10" ] || fail "claude effortLevel fallback: $claude_def_eff"

claude_env_eff=$(NO_COLOR=1 HOME="$t/claude" CLAUDE_CODE_EFFORT_LEVEL=max "$repo/home/private_dot_local/bin/executable_agent-statusline" <<EOF
{"model":{"id":"claude-opus-5-5","display_name":"Opus 5.5"},"workspace":{"current_dir":"$t/claude/proj"},"cost":{"total_cost_usd":0.1}}
EOF
)
[ "$claude_env_eff" = "Opus 5.5 (max) · ~/proj · \$0.10" ] || fail "claude env effort: $claude_env_eff"

cat >"$t/claude/transcript.jsonl" <<'EOF'
{"type":"user","message":{"content":"<local-command-stdout>Set model to `Opus 5.5` and saved as your default for new sessions with `low` effort</local-command-stdout>"}}
EOF
claude_tr_eff=$(NO_COLOR=1 HOME="$t/claude" "$repo/home/private_dot_local/bin/executable_agent-statusline" <<EOF
{"model":{"id":"claude-opus-5-5","display_name":"Opus 5.5"},"transcript_path":"$t/claude/transcript.jsonl","workspace":{"current_dir":"$t/claude/proj"},"cost":{"total_cost_usd":0.1}}
EOF
)
[ "$claude_tr_eff" = "Opus 5.5 (low) · ~/proj · \$0.10" ] || fail "claude transcript effort: $claude_tr_eff"

# The level in the payload is the one in use, so it beats every fallback.
claude_in_eff=$(NO_COLOR=1 HOME="$t/claude" CLAUDE_CODE_EFFORT_LEVEL=max "$repo/home/private_dot_local/bin/executable_agent-statusline" <<EOF
{"model":{"id":"claude-opus-5-5","display_name":"Opus 5.5"},"effort":{"level":"medium"},"transcript_path":"$t/claude/transcript.jsonl","workspace":{"current_dir":"$t/claude/proj"},"cost":{"total_cost_usd":0.1}}
EOF
)
[ "$claude_in_eff" = "Opus 5.5 (medium) · ~/proj · \$0.10" ] || fail "claude effort.level: $claude_in_eff"

agy_out=$(NO_COLOR=1 HOME=/home/testuser "$repo/home/private_dot_local/bin/executable_agent-statusline" <<'EOF'
{"model":{"display_name":"Gemini 4 Hydrogen","effort":"medium"},"cycle_mode":"auto","workspace":{"current_dir":"/home/testuser/projects/app"},"vcs":{"branch":"main","dirty":true},"context_window":{"used_percentage":14.2},"quota":{"gemini-5h":{"remaining_fraction":0.94},"gemini-weekly":{"remaining_fraction":0.90}},"sandbox":{"enabled":true},"subagents":[{"id":"a1"},{"id":"a2"}],"task_count":1,"cost":{"total_usd":0.4213}}
EOF
)
[ "$agy_out" = "Gemini 4 Hydrogen (medium) · auto · ~/p/app · main* · ctx 14% · 5h 6% · 7d 10% · sandbox · 2 sub · 1 tasks · \$0.42" ] || fail "agy statusline: $agy_out"

win_home_out=$(NO_COLOR=1 HOME=/c/Users/testuser "$repo/home/private_dot_local/bin/executable_agent-statusline" <<'EOF'
{"model":{"display_name":"Sonnet 4.6"},"workspace":{"current_dir":"C:\\Users\\testuser\\projects\\app"},"cost":{"total_cost_usd":0.1}}
EOF
)
[ "$win_home_out" = "Sonnet 4.6 · ~/p/app · \$0.10" ] || fail "windows home path statusline: $win_home_out"

win_drive_out=$(NO_COLOR=1 HOME=/c/Users/testuser "$repo/home/private_dot_local/bin/executable_agent-statusline" <<'EOF'
{"model":{"display_name":"Sonnet 4.6"},"workspace":{"current_dir":"D:\\work\\app"},"cost":{"total_cost_usd":0.1}}
EOF
)
[ "$win_drive_out" = "Sonnet 4.6 · D:/w/app · \$0.10" ] || fail "windows drive path statusline: $win_drive_out"

echo "== agent statusline output matches tests/statusline.golden"
# The Windows suite (tests/statusline.ps1) compares the same golden file.
if have git; then
    bash "$repo/tests/statusline.sh" render "$repo/home/private_dot_local/bin/executable_agent-statusline" "$t/statusline" posix >"$t/statusline.out" 2>&1
    diff -u "$repo/tests/statusline.golden" "$t/statusline.out" >&2 || fail "statusline output differs from tests/statusline.golden"
fi

echo "All statusline checks passed"
