# dotfiles

Managed with [chezmoi](https://www.chezmoi.io). Files under `home/` map to `~`.

## New machine with root (Debian, Ubuntu, WSL)

Install chezmoi (not in Debian trixie's repositories; use the `.deb` from its
GitHub releases or the one-line installer below), then:

    chezmoi init --apply git@github.com:<user>/dotfiles.git
    xargs sudo apt-get install -y < "$(chezmoi source-path)/../packages.txt"

## New machine without root (clusters)

    sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$HOME/.local/bin" init --apply <repo-url>
    "$(~/.local/bin/chezmoi source-path)/../bootstrap-tools.sh"

If `chsh` is not allowed, add this to the end of `~/.bashrc`:

    if [[ $- == *i* ]] && command -v zsh >/dev/null; then exec zsh; fi

zsh must be on `PATH` at that point (for pixi, `~/.pixi/bin`).

## Not tracked

Per-machine settings: `~/.zshrc.local`, `~/.gitconfig.local`,
`~/.ssh/config.local`. Never add private keys or tokens.

## Daily use

    chezmoi edit ~/.zshrc
    chezmoi diff
    chezmoi apply
    chezmoi update    # pull and apply on another machine
