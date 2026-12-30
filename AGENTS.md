# Working on this repo

Personal dotfiles, managed with chezmoi (`home/` maps to `~`), with macOS and native Windows support. They are applied to the owner's main development machine, so a mistake here breaks a real setup.

## Layout
- `home/`: what chezmoi applies. `modify_*` scripts merge into agent settings the agents also edit. `home/.chezmoitemplates/global-agent-instructions.md` is the one text written to every agent's global instruction file.
- `packages.txt`: every tool `install.sh` (Linux and macOS) and `install.ps1` (Windows) installs. The comment at the top explains the row format. Pins such as `NODE_VERSION` and `HCLOUD_VERSION` live there too. New tools get a row, usually with a `tag:`.
- `installers/`: scripts that rows run. Each checks for itself, so rerunning changes nothing.
- `tests/`: suites `install`, `config`, `chezmoi` and `statusline`, each as `.sh` (Linux and macOS) and `.ps1` (Windows).

## Before a PR
- Run the suite for what you changed: `./tests/<suite>.sh` on Linux, macOS or WSL, `./tests/<suite>.ps1` on Windows. They install nothing and use temporary homes. CI runs all of them on Debian trixie, macOS and Windows.
- Windows checkouts convert line endings, so run the `.sh` suites from an LF copy (for example `git archive HEAD`), or they fail on `\r`.
- A new tool needs its row in `packages.txt`, a README tag-table entry if it has a tag, and a test: detected as present, plus a stubbed run for any new installer script.
- Commit messages follow `type(scope): summary` (`feat(install): ...`, `fix(...)`, `test: ...`, `chore(...)`). Keep a PR to one change.

## Never, unless asked
- Run `chezmoi apply`, or the real `install.sh` or `install.ps1`, on this machine. Preview with `chezmoi diff` and `--dry-run`.
- Commit secrets, tokens or private hostnames. The repo is public. Do not print keys from config files either.
- Delete backups (`~/.dotfiles-backup-*`) or branches, or kill processes.
