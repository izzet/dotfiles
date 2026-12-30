# dotfiles

Managed with [chezmoi](https://www.chezmoi.io). Files under `home/` map to `~`.
Written for Debian and Ubuntu (including WSL and ChromeOS Linux), clusters
without root, macOS, and native Windows.

These are personal: `.gitconfig` carries my name and email, so change it if you
reuse them.

## New machine

Needs `curl`. No GitHub account or key is required.

**1. Get chezmoi and the repo.** This changes nothing in your home folder yet
beyond installing chezmoi and cloning:

    sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$HOME/.local/bin" init izzet

**2. Preview, then apply.**

    ~/.local/bin/chezmoi diff
    ~/.local/bin/chezmoi apply

Applying replaces `~/.zshrc`, `~/.gitconfig`, `~/.ssh/config`, `~/.tmux.conf`, `bat`'s config
and the Neovim and herdr configs. First move anything this machine needs into
the local files listed under "Not tracked".

**3. Install the tools.** Preview first:

    cd "$(~/.local/bin/chezmoi source-path)/.."
    ./install.sh --dry-run
    ./install.sh

**4. Use zsh.** Where you can, change the login shell, then log in again:

    chsh -s "$(command -v zsh)"

Otherwise add this to the end of `~/.bashrc`:

    export PATH="$HOME/.pixi/bin:$PATH"
    if [[ $- == *i* ]] && command -v zsh >/dev/null; then exec zsh; fi

### Windows (native)

**1. Get chezmoi and the repo:**

    scoop install chezmoi   # or: winget install twpayne.chezmoi
    chezmoi init izzet

**2. Preview, then apply:**

    chezmoi diff
    chezmoi apply

On Windows, Linux-only files (`.zshrc`, `.tmux.conf`, `~/.config/{nvim,herdr}`)
are skipped via `home/.chezmoiignore`. The Neovim config is applied to
`%LOCALAPPDATA%\nvim\init.lua` and the PowerShell profiles to
`Documents\{PowerShell,WindowsPowerShell}\Microsoft.PowerShell_profile.ps1`.
Claude / Antigravity CLI `statusLine` points to `%USERPROFILE%\.local\bin\agent-statusline.cmd`
(using Git Bash). herdr's config (`%APPDATA%\herdr\config.toml` on Windows,
`~/.config/herdr/config.toml` on Linux) is merged, not replaced: only the
shared settings in `home/.chezmoitemplates/herdr-config.toml` are set, and
everything else in that file is kept, such as your keybindings, plugins and
worktrees directory.

**3. Install the tools.** `install.ps1` uses `scoop` (installing it into
`~\scoop` if missing) and PowerShell installers for `ps:` entries:

    cd "$(chezmoi source-path)\.."
    .\install.ps1 --dry-run
    .\install.ps1

## Updating a machine

    chezmoi update    # pull and apply
    "$(chezmoi source-path)/../install.sh"    # if the package list changed

## What gets installed

`install.sh` reads `packages.txt`. It uses apt if you have root on Debian or
Ubuntu, and pixi otherwise (including on macOS and clusters); force one with
`--apt` or `--pixi`. Running it again only installs what is missing and upgrades
nothing. On macOS, Linux-only rows (`os:linux`) are skipped automatically, and
Homebrew is left for machine-specific extras (initialized in `~/.zshrc.local` if
used).

`bat` (files) and `delta` (diffs, and Git's pager) share the Catppuccin Mocha
theme. Linux and macOS take both from pixi at a pinned version, even where apt
has them.

    ./install.sh                      # untagged packages only
    ./install.sh --tags=hpc,perf      # plus tagged groups
    ./install.sh --tags=all

| Tag | Adds |
|---|---|
| `python` | pipx, IPython, uv, ruff, ty, Python headers |
| `hpc` | MPI (apt or site modules), HDF5 tools, hwloc, numactl |
| `perf` | perf, valgrind, strace, hyperfine, sysstat, fio, iperf3 |
| `dev` | shellcheck, tree-sitter CLI, Graphviz (`dot`) |
| `cpp` | SQLite3/zlib headers, ccache, clang-format, clang-tidy, cppcheck, lld, mold, lldb, bear, doxygen |
| `rust` | rustup, with clippy, rustfmt and rust-analyzer |
| `cloud` | hcloud (Hetzner), age, cloudflared |
| `node` | fnm, Node.js, and pnpm |
| `agents` | claude, codex, agy, herdr |
| `agents-extra` | pi, opencode, and Node.js for pi |

Each agent also has its own tag, such as `--tags=claude`. Set `DOTFILES_TAGS` to
avoid repeating tags on a machine.

- **Pinned versions:** Neovim, shellcheck (0.10.0, what CI uses) and the
  tree-sitter CLI come from pixi on every machine, and Node.js is set by
  `NODE_VERSION`. To upgrade,
  change `packages.txt` and rerun. Projects can still pick their own Node with
  `.nvmrc`. On Linux and macOS, `HCLOUD_VERSION` and
  `CLOUDFLARED_VERSION` set what a machine without them installs; one that
  already has the tool keeps it (delete `~/.local/bin/hcloud` to move it).
  hcloud's contexts hold API tokens in `~/.config/hcloud/cli.toml`, which is
  never tracked here.
- **pixi mode:** anything the system or an environment module already provides
  is not installed (`--all` overrides this). Modules are matched by name, so
  check the report. The report suggests `module load` lines; use them per
  project or script, not from your shell startup, so PATH and library paths
  stay clean.
- **Small home quota:** put `export PIXI_HOME=/path` in `~/.zshrc.env.local`,
  and export it before running `install.sh`.
- **Agents:** their installers may edit shell files. Check `chezmoi status`;
  `chezmoi apply --force ~/.zshrc` restores the tracked file. Sign in to each
  agent separately.
- **Agent instructions:** `chezmoi apply` writes one text, from
  `home/.chezmoitemplates/global-agent-instructions.md`, to each agent's global file
  (`~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md`, `~/.gemini/AGENTS.md`,
  `~/.config/opencode/AGENTS.md`, `~/.pi/agent/AGENTS.md`). It tells agents to
  install tools through this repo instead of by hand. Edit the template, not the
  copies. Claude Code's user-level file is still `CLAUDE.md` (its docs list no
  user-level `AGENTS.md`). `AGENTS.md` in this repo's root is for agents working
  on the repo; Claude Code reads it directly from v2.1.277. If the machine has a
  `~/AGENTS.md` (a hosting platform's notes about itself, say), the text also
  points agents to it. Apply replaces a symlink at an agent's global path with
  the file, so without that line the platform's notes would drop out of sight.

## Not tracked

Per-machine settings go in `~/.zshrc.env.local`, `~/.zshrc.local`,
`~/.powershell.env.local.ps1`, `~/.powershell.local.ps1`,
`~/.gitconfig.local`, `~/.ssh/config.local`, `~/.tmux.conf.local` and
`~/.config/nvim/local.lua`. This repo is public: never add private keys, tokens
or work hostnames.

## Daily use

    chezmoi edit ~/.zshrc
    chezmoi diff
    chezmoi apply

## Neovim and the clipboard

One file, no plugins. Space is the leader key, and `Space y` copies.

Copying uses OSC 52, which the terminal must support. On a local Linux machine,
herdr uses `wl-copy`, `xclip` or `xsel` instead when one is installed; under
ChromeOS that kept copies inside Linux, and removing `xclip` fixed it.

## Tests

Four suites, each a `.sh` for Linux and macOS and a `.ps1` for Windows. They
install nothing; tools that are missing are skipped locally and are an error
when `CI=true`.

    ./tests/install.sh      # install.sh and installers/, against stubbed apt, pixi and curl
    ./tests/config.sh       # the zsh, tmux, nvim, ssh and git configs load
    ./tests/chezmoi.sh      # what chezmoi apply writes, merges and leaves alone
    ./tests/statusline.sh   # the agent statusline renders the same everywhere

CI runs the `.sh` suites on Debian trixie and macOS, and the `.ps1` ones on
Windows, each as its own step. `tests/helpers.*` is shared setup, and
`tests/statusline.golden` is the output every platform must print.
- **AI attribution:** `chezmoi apply` sets Claude Code's `attribution` in
  `~/.claude/settings.json` so commits and pull requests carry no
  `Co-Authored-By` trailer, "Generated with Claude Code" footer or session link.
  Other settings in that file are kept.
- **Claude retention:** `chezmoi apply` sets `cleanupPeriodDays` to 90 in
  `~/.claude/settings.json`, so Claude Code deletes session transcripts and file
  history after 90 days (its default is 30).
