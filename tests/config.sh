#!/bin/sh
# Checks that the zsh, tmux, nvim, ssh and git configs in home/ load without
# errors, using copies of the source files. Installs nothing.
set -eu
# shellcheck source-path=SCRIPTDIR source=helpers.sh
. "$(dirname "$0")/helpers.sh"

echo "== syntax"
sh -n tests/config.sh
if have shellcheck; then
    shellcheck -x --severity=warning tests/config.sh
fi

echo "== nvim config loads"
if have nvim; then
    mkdir -p "$t/vim/config"
    cp -r "$repo/home/private_dot_config/nvim" "$t/vim/config/"
    env HOME="$t/vim" XDG_CONFIG_HOME="$t/vim/config" XDG_DATA_HOME="$t/vim/data" \
        XDG_STATE_HOME="$t/vim/state" nvim --headless +qa >"$t/vim.out" 2>&1 ||
        fail "nvim exited with an error"
    [ ! -s "$t/vim.out" ] || { cat "$t/vim.out" >&2; fail "nvim config"; }
fi

echo "== zsh config loads"
if have zsh; then
    mkdir -p "$t/dot"
    cp home/dot_zshrc "$t/dot/.zshrc"
    env -i HOME="$t/dot" PATH="$PATH" TERM=dumb zsh -ic "bindkey '^H'" 2>/dev/null |
        grep -q ' backward-kill-word$' || fail "Ctrl-Backspace binding"
    env -i HOME="$t/dot" PATH="$PATH" TERM=dumb zsh -ic true 2>"$t/err" || fail "zsh did not start"
    [ ! -s "$t/err" ] || { cat "$t/err" >&2; fail "zsh printed errors"; }
    # Key bindings need a terminal; script provides one.
    if have fzf && have script; then
        if [ "$(uname -s)" = Darwin ]; then
            env -i HOME="$t/dot" PATH="$PATH" TERM=xterm SHELL=/bin/sh \
                script -q /dev/null zsh -ic 'bindkey "^R"' </dev/null
        else
            env -i HOME="$t/dot" PATH="$PATH" TERM=xterm SHELL=/bin/sh \
                script -qec "zsh -ic 'bindkey \"^R\"'" /dev/null </dev/null
        fi | grep -q fzf-history-widget || fail "fzf not bound to Ctrl-R"
    fi
    env -i HOME="$t/dot" PATH="$PATH" TERM=dumb zsh -ic "bindkey '^[[1;5D'; bindkey '^[[1;5C'; bindkey '^[[1;3D'; bindkey '^[[1;3C'" >"$t/keys" 2>/dev/null
    [ "$(grep -c ' backward-word$' "$t/keys")" -eq 2 ] && [ "$(grep -c ' forward-word$' "$t/keys")" -eq 2 ] || fail "Ctrl/Option-arrow bindings"
    env -i HOME="$t/dot" PATH="$PATH" TERM=dumb zsh -ic "bindkey '^[[3~'; bindkey '^[[3;5~'; bindkey '^[[H'; bindkey '^[[F'" >"$t/nav" 2>/dev/null
    grep -q ' delete-char$' "$t/nav" && grep -q ' kill-word$' "$t/nav" &&
        grep -q ' beginning-of-line$' "$t/nav" && grep -q ' end-of-line$' "$t/nav" ||
        fail "Delete/Home/End bindings"
    mkdir -p "$t/pnpm-mac/Library/pnpm"
    cp home/dot_zshrc "$t/pnpm-mac/.zshrc"
    pnpm_out=$(env -i HOME="$t/pnpm-mac" PATH="$PATH" TERM=dumb zsh -ic 'printf "%s\n%s\n" "$PNPM_HOME" "$PATH"' 2>/dev/null)
    printf '%s\n' "$pnpm_out" | grep -qxF "$t/pnpm-mac/Library/pnpm" || fail "zsh macOS PNPM_HOME not detected"
    printf '%s\n' "$pnpm_out" | grep -qF "$t/pnpm-mac/Library/pnpm:" || fail "zsh macOS PNPM_HOME not on PATH"
    mkdir -p "$t/lmod/init"
    printf 'module() { echo "mod:$*"; }\n' >"$t/lmod/init/zsh"
    mod_out=$(env -i HOME="$t/dot" PATH="$PATH" LMOD_PKG="$t/lmod" TERM=dumb zsh -ic "module avail" 2>/dev/null)
    [ "$mod_out" = "mod:avail" ] || fail "zsh lmod init: $mod_out"
fi

echo "== ssh config parses"
if have ssh; then
    mkdir -p "$t/dot/.ssh"
    cp home/private_dot_ssh/private_config "$t/dot/.ssh/config"
    chmod 600 "$t/dot/.ssh/config"
    ssh -T -G -F "$t/dot/.ssh/config" example.invalid >/dev/null || fail "ssh config"
fi

echo "== git config parses"
if have git; then
    mkdir -p "$t/dot"
    cp home/dot_gitconfig "$t/dot/.gitconfig"
    git config --file "$t/dot/.gitconfig" --list >/dev/null || fail "git config"

    echo "== delta and bat share a theme, and git works without delta"
    theme=$(git config --file home/dot_gitconfig delta.syntax-theme)
    grep -qxF -- "--theme=\"$theme\"" home/.chezmoitemplates/bat-config || fail "bat and delta themes differ"
    # A PATH with sh, cat and less stand-ins but no delta.
    mkdir "$t/nodelta"
    printf '#!/bin/sh\nexec /bin/cat\n' >"$t/nodelta/less"
    printf '#!/bin/sh\nexec /bin/cat "$@"\n' >"$t/nodelta/cat"
    chmod +x "$t/nodelta/less" "$t/nodelta/cat"
    for key in core.pager interactive.diffFilter; do
        got=$(echo through | PATH="$t/nodelta" /bin/sh -c "$(git config --file home/dot_gitconfig "$key")")
        [ "$got" = through ] || fail "$key without delta: $got"
    done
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

echo "All config checks passed"
