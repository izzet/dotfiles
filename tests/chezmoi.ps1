# Checks what chezmoi apply writes from this repo on Windows: into an empty home,
# over existing agent settings (the modify scripts), and again (idempotence).
# Installs nothing.
. (Join-Path $PSScriptRoot 'helpers.ps1')

try {
    Write-Output '== PowerShell syntax'
    Assert-PowerShellSyntax @('tests/chezmoi.ps1')

    Write-Output '== chezmoi apply on Windows'
    if (Have-Tool 'chezmoi') {
        $emptyHome = Join-Path $tempRoot 'chezmoi-empty'
        New-Item -ItemType Directory -Path $emptyHome | Out-Null

        $savedHome = $env:HOME
        $savedUserProfile = $env:USERPROFILE
        $savedLocalAppData = $env:LOCALAPPDATA
        $savedAppData = $env:APPDATA
        try {
            $env:HOME = $emptyHome
            $env:USERPROFILE = $emptyHome
            $env:LOCALAPPDATA = Join-Path $emptyHome 'AppData\Local'
            $env:APPDATA = Join-Path $emptyHome 'AppData\Roaming'

            & chezmoi apply --source $repo
            if ($LASTEXITCODE -ne 0) { Fail 'chezmoi apply into empty Windows home failed' }

            foreach ($ignored in @('.zshrc', '.tmux.conf', '.config\nvim', '.config\herdr')) {
                if (Test-Path (Join-Path $emptyHome $ignored)) { Fail "$ignored should be ignored on Windows" }
            }
            foreach ($expected in @(
                '.gitconfig',
                '.ssh\config',
                'AppData\Local\nvim\init.lua',
                'AppData\Roaming\herdr\config.toml',
                'Documents\PowerShell\Microsoft.PowerShell_profile.ps1',
                'Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1',
                '.local\bin\agent-statusline',
                '.local\bin\agent-statusline.cmd',
                '.claude\settings.json',
                '.gemini\antigravity-cli\settings.json',
                '.codex\config.toml'
            )) {
                if (-not (Test-Path (Join-Path $emptyHome $expected))) { Fail "missing $expected after chezmoi apply" }
            }

            if ((Get-Content (Join-Path $emptyHome 'AppData\Local\nvim\init.lua') -Raw) -ne (Get-Content (Join-Path $repo 'home\private_dot_config\nvim\init.lua') -Raw)) {
                Fail 'Windows nvim init.lua does not match canonical private_dot_config/nvim/init.lua'
            }
            $herdrPath = Join-Path $emptyHome 'AppData\Roaming\herdr\config.toml'
            $herdrApplied = Get-Content $herdrPath -Raw
            if ($herdrApplied -notmatch 'name = "catppuccin"' -or $herdrApplied -notmatch 'onboarding = false') {
                Fail 'Windows herdr config.toml missing the shared settings'
            }
            $batCfg = Join-Path $emptyHome 'AppData\Roaming\bat\config'
            if (-not (Test-Path $batCfg) -or (Get-Content $batCfg) -notcontains '--theme="Catppuccin Mocha"') {
                Fail 'Windows bat config missing the shared theme'
            }
            if ($herdrApplied -match 'keys\.command') {
                Fail 'machine-specific herdr keybindings must not be tracked'
            }
            # A local plugin keybinding must survive the next apply.
            Add-Content -Path $herdrPath -Value "`n[[keys.command]]`nkey = `"prefix+o`"`ntype = `"plugin_action`"`ncommand = `"local.plugin`"`n"
            & chezmoi apply --force --source $repo
            if ($LASTEXITCODE -ne 0) { Fail 'second chezmoi apply failed' }
            $herdrAgain = Get-Content $herdrPath -Raw
            if ($herdrAgain -notmatch 'local\.plugin' -or $herdrAgain -notmatch 'name = "catppuccin"') {
                Fail "chezmoi apply dropped local herdr keybindings or the shared theme:`n$herdrAgain"
            }
            if ((Get-Content (Join-Path $emptyHome 'Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1') -Raw) -ne (Get-Content (Join-Path $emptyHome 'Documents\PowerShell\Microsoft.PowerShell_profile.ps1') -Raw)) {
                Fail 'WindowsPowerShell profile does not match PowerShell profile'
            }
            # Plain files are applied byte for byte.
            foreach ($same in @(@('.gitconfig', 'home\dot_gitconfig'), @('.ssh\config', 'home\private_dot_ssh\private_config'))) {
                if ((Get-FileHash (Join-Path $emptyHome $same[0])).Hash -ne (Get-FileHash (Join-Path $repo $same[1])).Hash) {
                    Fail "$($same[0]) differs from $($same[1])"
                }
            }

            Write-Output '== every agent gets the same instructions, pointing at this repo'
            $agentFiles = @('.claude\CLAUDE.md', '.codex\AGENTS.md', '.gemini\AGENTS.md', '.config\opencode\AGENTS.md', '.pi\agent\AGENTS.md')
            $claudeHash = $null
            foreach ($f in $agentFiles) {
                $p = Join-Path $emptyHome $f
                if (-not (Test-Path $p)) { Fail "$f not created in empty home" }
                if (-not $claudeHash) { $claudeHash = (Get-FileHash $p).Hash }
                elseif ((Get-FileHash $p).Hash -ne $claudeHash) { Fail "$f differs from the Claude instructions" }
            }
            $instr = Get-Content (Join-Path $emptyHome '.claude\CLAUDE.md') -Raw
            if ($instr -notmatch 'packages\.txt') { Fail 'instructions do not mention packages.txt' }
            if ($instr -notmatch [regex]::Escape('.\install.ps1 --tags=')) { Fail 'instructions lack the Windows install command' }
            if ($instr -match [regex]::Escape('./install.sh')) { Fail 'Linux install command in Windows instructions' }
            if ($instr -notmatch ('dotfiles repo at .*[/\\]' + [regex]::Escape((Split-Path $repo -Leaf)) + ',')) { Fail "instructions do not name this repo: $instr" }
            if ($instr -match '\{\{') { Fail 'unrendered template in the instructions' }

            Write-Output '== chezmoi modify scripts keep existing settings'
            $popHome = Join-Path $tempRoot 'chezmoi-pop'
            New-Item -ItemType Directory -Path (Join-Path $popHome '.claude'), (Join-Path $popHome '.codex'), (Join-Path $popHome '.gemini\antigravity-cli') | Out-Null
            '{"theme":"dark"}' | Set-Content (Join-Path $popHome '.claude\settings.json') -Encoding UTF8
            '{"trustedWorkspaces":["C:\\work"]}' | Set-Content (Join-Path $popHome '.gemini\antigravity-cli\settings.json') -Encoding UTF8
            @"
model = "gpt-x"

[tui]
screen_reader_detection_done = true

[projects."C:\\work"]
trust_level = "trusted"
"@ | Set-Content (Join-Path $popHome '.codex\config.toml') -Encoding UTF8

            $env:HOME = $popHome
            $env:USERPROFILE = $popHome
            $env:LOCALAPPDATA = Join-Path $popHome 'AppData\Local'
            $env:APPDATA = Join-Path $popHome 'AppData\Roaming'

            & chezmoi apply --source $repo
            if ($LASTEXITCODE -ne 0) { Fail 'chezmoi apply into populated Windows home failed' }

            $claudeCfg = Get-Content (Join-Path $popHome '.claude\settings.json') -Raw | ConvertFrom-Json
            if ($claudeCfg.theme -ne 'dark') { Fail 'claude theme lost' }
            if ($claudeCfg.attribution.commit -ne '') { Fail 'claude commit attribution not turned off' }
            if ($claudeCfg.attribution.pr -ne '') { Fail 'claude pr attribution not turned off' }
            if ($claudeCfg.attribution.sessionUrl -ne $false) { Fail 'claude session link not turned off' }
            if ($claudeCfg.cleanupPeriodDays -ne 90) { Fail 'claude retention not set to 90 days' }
            if ($claudeCfg.statusLine.command -notlike '*agent-statusline.cmd') { Fail "unexpected claude statusLine command: $($claudeCfg.statusLine.command)" }
            if ($claudeCfg.statusLine.command.Contains('\')) { Fail "claude statusLine command has backslashes, which Git Bash eats: $($claudeCfg.statusLine.command)" }
            # Run the command string the way Claude Code does, through Git Bash.
            $slBash = "$env:ProgramFiles\Git\bin\bash.exe"
            if (Test-Path $slBash) {
                $slOut = ('{"model":{"display_name":"Opus"}}' | & $slBash -c $claudeCfg.statusLine.command 2>&1 | Out-String)
                if ($LASTEXITCODE -ne 0 -or $slOut -notmatch 'Opus') { Fail "applied statusLine command does not run under Git Bash (exit $LASTEXITCODE): $slOut" }
            } elseif ($env:CI -eq 'true') {
                Fail 'Git Bash is required in CI'
            }

            $agyCfg = Get-Content (Join-Path $popHome '.gemini\antigravity-cli\settings.json') -Raw | ConvertFrom-Json
            if ($agyCfg.trustedWorkspaces[0] -ne 'C:\work') { Fail 'agy trustedWorkspaces lost' }
            if ($agyCfg.statusLine.command -notlike '*agent-statusline.cmd') { Fail "unexpected agy statusLine command: $($agyCfg.statusLine.command)" }
            if ($agyCfg.statusLine.command.Contains('\')) { Fail "agy statusLine command has backslashes: $($agyCfg.statusLine.command)" }
            if (-not $agyCfg.statusLine.enabled) { Fail 'agy statusLine.enabled missing' }

            $codexRaw = Get-Content (Join-Path $popHome '.codex\config.toml') -Raw
            if ($codexRaw -notmatch 'model = "gpt-x"') { Fail 'codex model lost' }
            if ($codexRaw -notmatch 'status_line_use_colors = true') { Fail 'codex status_line_use_colors missing' }
            if ($codexRaw -notmatch 'trust_level = "trusted"') { Fail 'codex projects lost' }

            $diffOut = (& chezmoi diff --no-pager --source $repo | Out-String).Trim()
            if ($diffOut) { Fail "chezmoi diff not empty after apply:`n$diffOut" }
        } finally {
            $env:HOME = $savedHome
            $env:USERPROFILE = $savedUserProfile
            $env:LOCALAPPDATA = $savedLocalAppData
            $env:APPDATA = $savedAppData
        }
    }

    Write-Output 'All chezmoi checks passed'
} finally {
    Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
