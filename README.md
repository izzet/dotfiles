# dotfiles

Managed with [chezmoi](https://www.chezmoi.io). Files under `home/` map to `~`.

## New machine

Install chezmoi. Without root, this also fetches the repo and applies it:

    sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$HOME/.local/bin" init <repo-url>
    ~/.local/bin/chezmoi diff
    ~/.local/bin/chezmoi apply

Then install the tools:

    "$(~/.local/bin/chezmoi source-path)/../install.sh"

`install.sh` uses apt (`packages.txt`) if you have root on Debian, Ubuntu or
WSL, and pixi (`packages-pixi.txt`) otherwise. Force one with `--apt` or
`--pixi`, and preview with `--dry-run`. Set `PIXI_HOME` first if your home
quota is small, and set it in `~/.zshrc.local` too.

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
