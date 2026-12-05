# dotfiles

Managed with [chezmoi](https://www.chezmoi.io). Files under `home/` map to `~`.

## New machine

Install chezmoi. Without root, this also fetches the repo and applies it:

    sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$HOME/.local/bin" init <repo-url>
    ~/.local/bin/chezmoi diff
    ~/.local/bin/chezmoi apply

Then install the tools:

    "$(~/.local/bin/chezmoi source-path)/../install.sh"

`install.sh` uses apt if you have root on Debian, Ubuntu or WSL, and pixi
otherwise. Both read `packages.txt`.

    install.sh                      # untagged packages only
    install.sh --tags=hpc,perf      # plus these groups (python, hpc, perf, node, agents,
                                    # agents-extra, dev, all)
    install.sh --dry-run            # preview

Set `DOTFILES_TAGS` to avoid repeating the tags on a machine. With pixi,
anything the system or an environment module already provides is not installed;
`--all` overrides that. Modules are matched by name, so check the report.

Running it again only installs what is missing; it does not upgrade. A package
that apt or pixi lacks can name a `curl:` installer and `env:` variables for it
(see the top of `packages.txt`). Update those tools with their own commands.

`agents` is claude, codex, agy and herdr. `agents-extra` is pi and opencode,
plus fnm and Node.js for pi. Each also has its own tag, such as `--tags=claude`.

Agent installers may edit shell files, so run `chezmoi status` after installing
them. Sign in to each agent separately; credentials are not tracked.

Node is pinned the same way, by `NODE_VERSION` in `packages.txt`; projects can
still choose their own with `.nvmrc`. Neovim comes from pixi on every machine, pinned in `packages.txt`, so all of
them run the same version. To upgrade, change the pin and rerun `install.sh`.

If your home quota is small, put `export PIXI_HOME=/path` in
`~/.zshrc.env.local`, and export it before running `install.sh`.

If `chsh` is not allowed, add this to the end of `~/.bashrc`:

    if [[ $- == *i* ]] && command -v zsh >/dev/null; then exec zsh; fi

zsh must be on `PATH` at that point (for pixi, `~/.pixi/bin`).

## Not tracked

Per-machine settings: `~/.zshrc.env.local`, `~/.zshrc.local`, `~/.gitconfig.local`,
`~/.ssh/config.local`, `~/.tmux.conf.local`. Never add private keys or tokens.

## Daily use

    chezmoi edit ~/.zshrc
    chezmoi diff
    chezmoi apply
    chezmoi update    # pull and apply on another machine

## Neovim

One file, no plugins. Space is the leader key. Machine-specific settings go in
`~/.config/nvim/local.lua` (not tracked).

## Tests

    ./tests/test.sh

Installs nothing. CI runs the same script on Debian trixie.
