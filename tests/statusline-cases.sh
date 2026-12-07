#!/usr/bin/env bash
# Renders agent-statusline for a fixed set of Claude Code and Antigravity
# payloads and prints the raw result (escape codes visible). Linux, WSL and
# Windows must all produce tests/statusline.golden byte for byte, so the three
# agents show the same status line on every platform.
#
#   statusline-cases.sh <agent-statusline> <workdir> <posix|winbash|wincmd> [launcher.cmd]
#
# posix: run the script with bash. winbash: the same, under Git Bash.
# wincmd: run it through agent-statusline.cmd, as Claude Code does on Windows.
# On Windows keep <workdir> out of %TEMP%: MSYS shows that as /tmp, which
# changes how a $PWD fallback is shortened.
set -u
script=$1 work=$2 mode=$3 launcher=${4:-}
unset CLAUDECODE CLAUDE_CODE_EFFORT_LEVEL NO_COLOR
export HOME="$work/home"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

rm -rf "$work"
mkdir -p "$HOME/.claude" "$HOME/Projects/plain" "$HOME/Projects/with space/.hidden/deep" \
    "$HOME/.config/some-app/x" "$HOME/Projects/ünï/日本"

# name branch: a one-commit repository on that branch.
mkrepo() {
    mkdir -p "$HOME/Projects/$1"
    (
        cd "$HOME/Projects/$1" || exit 1
        git init -q -b "$2" &&
            git config user.email a@b.c && git config user.name n && git config core.autocrlf false &&
            printf 'a\n' >f && git add f && git commit -q -m c
    ) >/dev/null 2>&1
}
mkrepo demo feat/x
mkrepo dirty main
printf 'b\n' >>"$HOME/Projects/dirty/f"
mkrepo uni "feat/ünï-é"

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

# name "ENV=1 ..." payload
case_() {
    local name=$1 envs=$2 payload=$3 out
    # shellcheck disable=SC2086
    out=$(printf '%s' "$payload" | env $envs bash -c "$(declare -f run_sl); script='$script'; mode='$mode'; launcher='$launcher'; run_sl" 2>&1
        echo "[exit=$?]")
    printf '== %s\n%s\n--hash-- %s\n' "$name" "$(printf '%s' "$out" | cat -v)" "$(printf '%s' "$out" | sha256sum | cut -c1-16)"
}

D=$(pj "$HOME/Projects/demo") Y=$(pj "$HOME/Projects/dirty") U=$(pj "$HOME/Projects/uni")
P=$(pj "$HOME/Projects/plain") T=$(pj "$HOME/t1.jsonl") H=$(pj "$HOME")
SP=$(pj "$HOME/Projects/with space/.hidden/deep") DOT=$(pj "$HOME/.config/some-app/x")
UD=$(pj "$HOME/Projects/ünï/日本")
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
case_ claude-home X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$H"'"},"cost":{"total_cost_usd":0.01}}'
case_ claude-no-color NO_COLOR=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$D"'"},"cost":{"total_cost_usd":9.999}}'
case_ claude-rate-high X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$D"'"},"rate_limits":{"five_hour":{"used_percentage":91.5},"seven_day":{"used_percentage":60}},"context_window":{"used_percentage":59.5}}'
case_ claude-cwd-spaces-dotdir X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$SP"'"},"cost":{"total_cost_usd":0.1}}'
case_ claude-cwd-dot-config X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$DOT"'"},"cost":{"total_cost_usd":0.1}}'
# Non-ASCII directories must come out the same whatever locale the shell has:
# the inherited one (UTF-8 in WSL, C in Git Bash and bare containers), C, UTF-8.
case_ claude-cwd-unicode-dir-default-locale X=1 '{'"$OPUS"',"workspace":{"current_dir":"'"$UD"'"},"cost":{"total_cost_usd":0.1}}'
case_ claude-cwd-unicode-dir-c-locale LC_ALL=C '{'"$OPUS"',"workspace":{"current_dir":"'"$UD"'"},"cost":{"total_cost_usd":0.1}}'
case_ claude-cwd-unicode-dir-utf8-locale LC_ALL=C.UTF-8 '{'"$OPUS"',"workspace":{"current_dir":"'"$UD"'"},"cost":{"total_cost_usd":0.1}}'
case_ claude-flag-claudecode CLAUDECODE=1 '{"model":{"display_name":"Opus 5.5"},"workspace":{"current_dir":"'"$P"'"}}'
case_ claude-no-workspace-uses-pwd CLAUDECODE=1 '{'"$OPUS"',"cost":{"total_cost_usd":0.2}}'
case_ agy-basic X=1 '{"model":{"display_name":"Gemini 3 Pro"},"cycle_mode":"plan","workspace":{"current_dir":"'"$D"'"},"sandbox":{"enabled":true},"subagents":[{"a":1},{"b":2}],"task_count":3,"cost":{"total_usd":0.5},"quota":{"gemini_5h":{"remaining_fraction":0.8},"gemini_weekly":{"remaining_fraction":0.35}}}'
case_ agy-multi-5h X=1 '{"model":{"display_name":"Gemini 3 Pro"},"cycle_mode":"auto","workspace":{"current_dir":"'"$D"'"},"quota":{"gemini_5h":{"remaining_fraction":0.9},"claude_5h":{"remaining_fraction":0.2},"other_5h":{"remaining_fraction":0.55},"gemini_weekly":{"remaining_fraction":0.4},"claude_weekly":{"remaining_fraction":0.1}}}'
case_ agy-disabled-bucket X=1 '{"model":{"display_name":"G"},"workspace":{"current_dir":"'"$D"'"},"quota":{"a_5h":{"remaining_fraction":0.1,"disabled":true},"b_5h":{"remaining_fraction":0.7}}}'
case_ agy-vcs-given X=1 '{"model":{"display_name":"G"},"workspace":{"current_dir":"'"$P"'"},"vcs":{"branch":"given-branch","dirty":true},"cost":{"total_usd":2}}'
case_ empty-input X=1 ''
case_ garbage-input X=1 'not json'
