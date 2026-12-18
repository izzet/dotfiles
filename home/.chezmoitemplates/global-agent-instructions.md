{{- $repo := .chezmoi.workingTree | default "`chezmoi source-path`, one level up" -}}
<!-- Managed by chezmoi from home/.chezmoitemplates/global-agent-instructions.md in the dotfiles repo. Changes made here are overwritten. -->

# This machine

Its tools and shell setup come from a dotfiles repo at {{ $repo }}, managed with chezmoi. Install tools through it instead of by hand.

- Dev tools are declared in `packages.txt` in that repo. The README's tag table lists the groups (rust, latex, node, cloud and so on).
- When a task needs a tool, first check whether a tag or row covers it. If so, run from the repo
{{- if eq .chezmoi.os "windows" }} `.\install.ps1 --tags=<tag>` (in PowerShell, quote a list: `'--tags=a,b'`).
{{- else }} `./install.sh --tags=<tag>`.
{{- end }} It skips what is installed and upgrades nothing, so rerunning is safe, and `--dry-run` previews it.
- Do not install dev tools on your own with `curl | sh`, `winget`, `scoop`, `apt`, `pip` or `npm -g`. If nothing covers a tool, say so and suggest a `packages.txt` row; ask before installing it some other way.
- A project's own toolchain pins (`rust-toolchain.toml`, `.node-version`, `.nvmrc`) are followed by rustup and fnm. Only the managers come from the repo.
- Files chezmoi manages (`~/.zshrc`, `~/.gitconfig`, this file and others) are overwritten by `chezmoi apply`. Change them in the repo, not in place. The repo is public: never put keys, tokens or private hostnames in it, and do not print them from config files such as `~/.config/hcloud/cli.toml`.
{{- if stat (joinPath .chezmoi.homeDir "AGENTS.md") }}
- This machine also has notes of its own in `~/AGENTS.md`, from whoever set it up. Read them when you need to know about this machine, such as where to work or what it keeps across a restart.
{{- end }}
