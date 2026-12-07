# Windows checks for this repo. Installs nothing; tools that are missing are
# skipped locally and are an error when CI=true.
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Set-Location $repo

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("dotfiles-test-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tempRoot | Out-Null

function Fail([string]$Message) {
    [Console]::Error.WriteLine("FAIL: $Message")
    exit 1
}

function Have-Tool([string]$Name) {
    if (Get-Command $Name -ErrorAction SilentlyContinue) { return $true }
    if ($env:CI -eq 'true') { Fail "$Name is required in CI" }
    [Console]::Out.WriteLine("skip: no $Name")
    return $false
}

function Invoke-Cmd([string]$Exe, [string[]]$CmdArgs, [string]$InputText = $null) {
    $global:LASTEXITCODE = 0
    if ($null -ne $InputText) {
        $out = ($InputText | & $Exe @CmdArgs | Out-String)
    } else {
        $out = (& $Exe @CmdArgs | Out-String)
    }
    return [pscustomobject]@{
        ExitCode = $LASTEXITCODE
        Output   = $out.Trim()
    }
}

try {
    $psCmd = Get-Command pwsh -ErrorAction SilentlyContinue
    if (-not $psCmd) { $psCmd = Get-Command powershell }
    $psExe = $psCmd.Source

    Write-Output '== PowerShell syntax'
    foreach ($script in @(
        'install.ps1',
        'installers/node.ps1',
        'tests/test.ps1',
        'home/Documents/PowerShell/Microsoft.PowerShell_profile.ps1'
    )) {
        $tokens = $null
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $repo $script), [ref]$tokens, [ref]$errors)
        if ($errors.Count -gt 0) {
            Fail "syntax errors in ${script}: $($errors[0].Message)"
        }
    }

    Write-Output '== packages.txt parses on Windows'
    $dryOut = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'install.ps1') --dry-run --tags=all) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail 'dry run failed' }
    if (([regex]::Matches($dryOut, 'would run: scoop install llvm')).Count -gt 1) {
        Fail "duplicate scoop install llvm in dry run:`n$dryOut"
    }

    $savedTags = $env:DOTFILES_TAGS
    try {
        $env:DOTFILES_TAGS = 'dev'
        $tagOut = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'install.ps1') --dry-run) -join "`n"
        if ($LASTEXITCODE -ne 0) { Fail 'DOTFILES_TAGS dry run failed' }
        if ($tagOut -notmatch 'Installing with scoop \(tags: dev\)' -or $tagOut -notmatch 'shellcheck') {
            Fail "DOTFILES_TAGS=dev not honored: $tagOut"
        }
    } finally {
        $env:DOTFILES_TAGS = $savedTags
    }

    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'install.ps1') --dry-run --tags=nope *> $null
    $nopeExit = $LASTEXITCODE
    & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'install.ps1') --bad-option *> $null
    $badOptExit = $LASTEXITCODE
    $ErrorActionPreference = $prevPref
    if ($nopeExit -eq 0) { Fail 'unknown tag accepted' }
    if ($badOptExit -ne 2) { Fail "expected exit 2 for unknown option, got $badOptExit" }

    Write-Output '== Ensure-Scoop dry-run and WindowsApps stub handling'
    $stubRepo = Join-Path $tempRoot 'stub-repo'
    $stubWinApps = Join-Path $tempRoot 'Microsoft\WindowsApps'
    $stubRealBin = Join-Path $tempRoot 'stub-bin'
    $stubHome = Join-Path $tempRoot 'stub-home'
    New-Item -ItemType Directory -Path $stubRepo, $stubWinApps, $stubRealBin, $stubHome | Out-Null
    Copy-Item (Join-Path $repo 'install.ps1') $stubRepo
    New-Item -ItemType File -Force (Join-Path $stubWinApps 'python3.exe') | Out-Null
    '@echo off' + "`r`n" + 'exit /b 0' | Set-Content -Path (Join-Path $stubRealBin 'realtool.cmd') -Encoding ASCII
    @'
python3   unless:python3   scoop:python
realtool  unless:realtool  scoop:realtool
'@ | Set-Content -Path (Join-Path $stubRepo 'packages.txt') -Encoding UTF8

    $savedPath = $env:PATH
    $savedHome = $env:HOME
    $savedUserProfile = $env:USERPROFILE
    $savedIsolated = $env:DOTFILES_TEST_ISOLATED
    try {
        $env:HOME = $stubHome
        $env:USERPROFILE = $stubHome
        $env:DOTFILES_TEST_ISOLATED = '1'
        $env:PATH = "$stubWinApps;$stubRealBin;$env:SystemRoot\System32;$env:SystemRoot"
        $stubOut = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $stubRepo 'install.ps1') --dry-run) -join "`n"
        if ($LASTEXITCODE -ne 0) { Fail 'stub dry-run failed' }
        if ($stubOut -notmatch 'would install scoop into') { Fail "Ensure-Scoop did not announce install: $stubOut" }
        if ($stubOut -notmatch 'would run: scoop install python') { Fail "0-byte WindowsApps stub treated as present: $stubOut" }
        if ($stubOut -notmatch 'present: realtool') { Fail "real tool not detected as present: $stubOut" }
    } finally {
        $env:PATH = $savedPath
        $env:HOME = $savedHome
        $env:USERPROFILE = $savedUserProfile
        $env:DOTFILES_TEST_ISOLATED = $savedIsolated
    }

    Write-Output '== node script installs the pinned version once'
    $nodeBin = Join-Path $tempRoot 'node-bin'
    $nodeFnmDir = Join-Path $tempRoot 'fnm-dir'
    $nodeState = Join-Path $tempRoot 'node-default.txt'
    New-Item -ItemType Directory -Path $nodeBin, $nodeFnmDir | Out-Null
    @'
$sub = $args[0]
switch ($sub) {
    'env'     { }
    'default' {
        if ($args.Count -gt 1) {
            Set-Content -Path $env:MOCK_FNM_STATE -Value "v$($args[1])"
        } elseif (Test-Path $env:MOCK_FNM_STATE) {
            Get-Content $env:MOCK_FNM_STATE
        }
    }
    'install' { Write-Output "fake install $($args[1])" }
}
'@ | Set-Content -Path (Join-Path $nodeBin '_fnm.ps1') -Encoding UTF8
    '@echo off' + "`r`n" + "`"$psExe`" -NoProfile -ExecutionPolicy Bypass -File `"%~dp0_fnm.ps1`" %*" |
        Set-Content -Path (Join-Path $nodeBin 'fnm.cmd') -Encoding ASCII

    $savedPath = $env:PATH
    $savedNodeVer = $env:NODE_VERSION
    $savedFnmDir = $env:FNM_DIR
    $savedFnmState = $env:MOCK_FNM_STATE
    $savedNoPath = $env:DOTFILES_NO_PATH_UPDATE
    try {
        $env:PATH = "$nodeBin;$env:PATH"
        $env:NODE_VERSION = '1.2.3'
        $env:FNM_DIR = $nodeFnmDir
        $env:MOCK_FNM_STATE = $nodeState
        $env:DOTFILES_NO_PATH_UPDATE = '1'

        $nodeFirst = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'installers\node.ps1')) -join "`n"
        if ($LASTEXITCODE -ne 0) { Fail 'node.ps1 first run failed' }
        $nodeSecond = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'installers\node.ps1')) -join "`n"
        if ($LASTEXITCODE -ne 0) { Fail 'node.ps1 second run failed' }

        if ($nodeFirst -notmatch 'fake install 1\.2\.3') { Fail "node.ps1 did not install 1.2.3: $nodeFirst" }
        if ($nodeSecond -notmatch 'present: node 1\.2\.3') { Fail "node.ps1 reinstalled on second run: $nodeSecond" }
    } finally {
        $env:PATH = $savedPath
        $env:NODE_VERSION = $savedNodeVer
        $env:FNM_DIR = $savedFnmDir
        $env:MOCK_FNM_STATE = $savedFnmState
        $env:DOTFILES_NO_PATH_UPDATE = $savedNoPath
    }

    Write-Output '== install.ps1 installs missing scoop packages, buckets, and ps: once'
    $mockRepo = Join-Path $tempRoot 'mock-repo'
    $mockBin = Join-Path $tempRoot 'mock-bin'
    $mockHome = Join-Path $tempRoot 'mock-home'
    $mockBuckets = Join-Path $tempRoot 'mock-buckets.txt'
    New-Item -ItemType Directory -Path $mockRepo, $mockBin, $mockHome | Out-Null
    Copy-Item (Join-Path $repo 'install.ps1') $mockRepo
    Set-Content -Path $mockBuckets -Value 'main'

    @'
$sub = $args[0]
if ($sub -eq 'bucket') {
    if ($args[1] -eq 'list') {
        Get-Content $env:MOCK_BUCKETS
    } elseif ($args[1] -eq 'add') {
        Add-Content -Path $env:MOCK_BUCKETS -Value $args[2]
        Write-Output "fake scoop bucket add $($args[2])"
    }
    exit 0
}
$pkg = $args[1]
Write-Output "fake scoop install $pkg"
if ($pkg -eq 'missingtool') {
    New-Item -ItemType File -Force (Join-Path $env:MOCK_BIN 'missingtool.cmd') | Out-Null
} elseif ($pkg -eq 'extras/bucketpkg') {
    New-Item -ItemType File -Force (Join-Path $env:MOCK_BIN 'bucketpkg.cmd') | Out-Null
} elseif ($pkg -eq 'sharedpkg') {
    New-Item -ItemType File -Force (Join-Path $env:MOCK_BIN 'shareda.cmd') | Out-Null
    New-Item -ItemType File -Force (Join-Path $env:MOCK_BIN 'sharedb.cmd') | Out-Null
}
'@ | Set-Content -Path (Join-Path $mockBin '_scoop.ps1') -Encoding UTF8
    '@echo off' + "`r`n" + "`"$psExe`" -NoProfile -ExecutionPolicy Bypass -File `"%~dp0_scoop.ps1`" %*" |
        Set-Content -Path (Join-Path $mockBin 'scoop.cmd') -Encoding ASCII
    '@echo off' + "`r`n" + 'exit /b 0' |
        Set-Content -Path (Join-Path $mockBin 'heretool.cmd') -Encoding ASCII

    @'
$Flag = $args[0]
$OutPath = $args[1]
Write-Output "installer ran: A=$($env:A) flag=$Flag out=$OutPath"
New-Item -ItemType Directory -Force (Split-Path -Parent $OutPath) | Out-Null
Set-Content -Path $OutPath -Value 'ok'
'@ | Set-Content -Path (Join-Path $mockRepo 'local.ps1') -Encoding UTF8

    @'
Write-Output "quiet installer: stdin redirected=$([Console]::IsInputRedirected)"
Set-Content -Path $args[0] -Value 'ok'
'@ | Set-Content -Path (Join-Path $mockRepo 'quiet.ps1') -Encoding UTF8

    @'
heretool   scoop:heretool
missing    scoop:missingtool       unless:missingtool
bucketed   scoop:extras/bucketpkg  unless:bucketpkg
shareda    scoop:sharedpkg         unless:shareda
sharedb    scoop:sharedpkg         unless:sharedb
faketool   ps:local.ps1            env:A=1  args:--x,$HOME\done.txt  unless:$HOME\done.txt
quiettool  ps:quiet.ps1            args:$HOME\quiet.txt  tty:no  unless:$HOME\quiet.txt
'@ | Set-Content -Path (Join-Path $mockRepo 'packages.txt') -Encoding UTF8

    $savedPath = $env:PATH
    $savedHome = $env:HOME
    $savedUserProfile = $env:USERPROFILE
    $savedMockBin = $env:MOCK_BIN
    $savedBuckets = $env:MOCK_BUCKETS
    $savedIsolated = $env:DOTFILES_TEST_ISOLATED
    try {
        $env:HOME = $mockHome
        $env:USERPROFILE = $mockHome
        $env:MOCK_BIN = $mockBin
        $env:MOCK_BUCKETS = $mockBuckets
        $env:DOTFILES_TEST_ISOLATED = '1'
        $env:PATH = "$mockBin;$env:SystemRoot\System32;$env:SystemRoot"

        $firstOut = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $mockRepo 'install.ps1')) -join "`n"
        if ($LASTEXITCODE -ne 0) { Fail 'mock install first run failed' }
        $secondOut = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $mockRepo 'install.ps1')) -join "`n"
        if ($LASTEXITCODE -ne 0) { Fail 'mock install second run failed' }

        if ($firstOut -notmatch 'present: heretool') { Fail "present tool not skipped: $firstOut" }
        if ($firstOut -notmatch 'fake scoop bucket add extras') { Fail "missing scoop bucket not added: $firstOut" }
        if ($firstOut -notmatch 'fake scoop install missingtool') { Fail "missing tool not installed: $firstOut" }
        if (([regex]::Matches($firstOut, 'fake scoop install sharedpkg')).Count -ne 1) {
            Fail "shared scoop package was not deduplicated in live run: $firstOut"
        }
        if ($firstOut -notmatch 'installer ran: A=1 flag=--x') { Fail "ps installer did not run: $firstOut" }
        if ($firstOut -notmatch 'quiet installer: stdin redirected=True') { Fail "tty:no installer could still prompt: $firstOut" }
        if ($secondOut -notmatch 'present: missing' -or $secondOut -notmatch 'present: bucketed' -or $secondOut -notmatch 'present: faketool' -or $secondOut -notmatch 'present: quiettool') {
            Fail "second run did not skip installed tools: $secondOut"
        }
        if ($secondOut -match 'fake scoop install') { Fail "second run reinstalled scoop tool: $secondOut" }
    } finally {
        $env:PATH = $savedPath
        $env:HOME = $savedHome
        $env:USERPROFILE = $savedUserProfile
        $env:MOCK_BIN = $savedMockBin
        $env:MOCK_BUCKETS = $savedBuckets
        $env:DOTFILES_TEST_ISOLATED = $savedIsolated
    }

    Write-Output '== nvim config loads'
    if (Get-Command nvim -ErrorAction SilentlyContinue) {
        $nvimLocal = Join-Path $tempRoot 'nvim-local'
        $nvimCfg = Join-Path $nvimLocal 'nvim'
        New-Item -ItemType Directory -Path $nvimCfg | Out-Null
        Copy-Item (Join-Path $repo 'home\dot_config\nvim\init.lua') (Join-Path $nvimCfg 'init.lua')
        $savedLocalApp = $env:LOCALAPPDATA
        try {
            $env:LOCALAPPDATA = $nvimLocal
            $nvimOut = (& nvim --headless +qa 2>&1 | Out-String).Trim()
            if ($LASTEXITCODE -ne 0) { Fail "nvim exited with error: $nvimOut" }
            if ($nvimOut) { Fail "nvim printed output: $nvimOut" }
        } finally {
            $env:LOCALAPPDATA = $savedLocalApp
        }
    } else {
        Write-Output 'skip: no nvim'
    }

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

            if ((Get-Content (Join-Path $emptyHome 'AppData\Local\nvim\init.lua') -Raw) -ne (Get-Content (Join-Path $repo 'home\dot_config\nvim\init.lua') -Raw)) {
                Fail 'Windows nvim init.lua does not match canonical dot_config/nvim/init.lua'
            }
            $herdrPath = Join-Path $emptyHome 'AppData\Roaming\herdr\config.toml'
            $herdrApplied = Get-Content $herdrPath -Raw
            if ($herdrApplied -notmatch 'name = "catppuccin"' -or $herdrApplied -notmatch 'show_agent_labels_on_pane_borders = false') {
                Fail 'Windows herdr config.toml missing shared theme or ui setting'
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

            if (Have-Tool 'git') {
                & git config --file (Join-Path $emptyHome '.gitconfig') --list | Out-Null
                if ($LASTEXITCODE -ne 0) { Fail 'applied .gitconfig invalid' }
            }
            if (Have-Tool 'ssh') {
                & ssh -T -G -F (Join-Path $emptyHome '.ssh\config') example.invalid | Out-Null
                if ($LASTEXITCODE -ne 0) { Fail 'applied .ssh/config invalid' }
            }

            # Execute the applied PowerShell profile in a clean child process with mocked tools.
            $profBin = Join-Path $tempRoot 'prof-bin'
            New-Item -ItemType Directory -Force -Path $profBin | Out-Null
            '@echo off' + "`r`n" + 'echo $env:FNM_MOCK_RAN = "1"' | Set-Content -Path (Join-Path $profBin 'fnm.cmd') -Encoding ASCII
            '@echo off' + "`r`n" + 'echo $env:ZOXIDE_MOCK_RAN = "1"' | Set-Content -Path (Join-Path $profBin 'zoxide.cmd') -Encoding ASCII
            '@echo off' + "`r`n" + 'exit /b 0' | Set-Content -Path (Join-Path $profBin 'nvim.cmd') -Encoding ASCII
            '$env:ENV_LOCAL_RAN = "1"' | Set-Content -Path (Join-Path $emptyHome '.powershell.env.local.ps1') -Encoding UTF8
            '$env:PROFILE_LOCAL_RAN = "1"' | Set-Content -Path (Join-Path $emptyHome '.powershell.local.ps1') -Encoding UTF8

            $savedPath = $env:PATH
            try {
                $env:PATH = "$profBin;$env:SystemRoot\System32;$env:SystemRoot"
                $profCheck = @"
`$ErrorActionPreference = 'Stop'
. '$(Join-Path $emptyHome 'Documents\PowerShell\Microsoft.PowerShell_profile.ps1')'
if (`$env:EDITOR -ne 'nvim') { exit 10 }
if (`$env:FNM_MOCK_RAN -ne '1') { exit 11 }
if (`$env:ZOXIDE_MOCK_RAN -ne '1') { exit 12 }
if (`$env:ENV_LOCAL_RAN -ne '1') { exit 13 }
if (`$env:PROFILE_LOCAL_RAN -ne '1') { exit 14 }
if (-not (Get-Alias vim -ErrorAction SilentlyContinue)) { exit 15 }
"@
                $profOut = (& $psExe -NoProfile -Command $profCheck 2>&1 | Out-String).Trim()
                if ($LASTEXITCODE -ne 0) { Fail "PowerShell profile execution failed (exit $LASTEXITCODE): $profOut" }
            } finally {
                $env:PATH = $savedPath
            }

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

    Write-Output '== agent-statusline.cmd via Git Bash'
    $gitBash = @(
        "$env:ProgramFiles\Git\bin\bash.exe",
        "${env:ProgramFiles(x86)}\Git\bin\bash.exe",
        "$env:LocalAppData\Programs\Git\bin\bash.exe",
        "$env:USERPROFILE\scoop\apps\git\current\bin\bash.exe"
    ) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    if ($gitBash) {
        $slDir = Join-Path $tempRoot 'sl-bin'
        New-Item -ItemType Directory -Path $slDir | Out-Null
        $cmdWrap = Join-Path $slDir 'agent-statusline.cmd'
        Copy-Item (Join-Path $repo 'home\dot_local\bin\agent-statusline.cmd') $slDir
        Copy-Item (Join-Path $repo 'home\dot_local\bin\executable_agent-statusline') (Join-Path $slDir 'agent-statusline')

        $slClaudeHome = Join-Path $tempRoot 'sl-claude'
        New-Item -ItemType Directory -Path (Join-Path $slClaudeHome '.claude') | Out-Null
        @'
{
  "effortLevel": "high",
  "modelSettings": {
    "claude-sonnet-5": {
      "effortLevel": "medium"
    }
  }
}
'@ | Set-Content (Join-Path $slClaudeHome '.claude\settings.json') -Encoding UTF8
        $slTranscript = Join-Path $slClaudeHome 'transcript.jsonl'
        '{"type":"user","message":{"content":"<local-command-stdout>Set model to `Opus 5.5` and saved as your default for new sessions with `low` effort</local-command-stdout>"}}' |
            Set-Content $slTranscript -Encoding UTF8

        $savedNoColor = $env:NO_COLOR
        $savedHome = $env:HOME
        $savedEffort = $env:CLAUDE_CODE_EFFORT_LEVEL
        $savedOutEnc = [Console]::OutputEncoding
        try {
            $env:NO_COLOR = '1'
            [Console]::OutputEncoding = [System.Text.Encoding]::UTF8

            $env:HOME = 'C:\Users\testuser'
            $res = Invoke-Cmd 'cmd' @('/c', "`"$cmdWrap`"") '{"model":{"display_name":"Sonnet 4.6"},"workspace":{"current_dir":"C:\\Users\\testuser\\projects\\app"},"context_window":{"used_percentage":24.6},"rate_limits":{"five_hour":{"used_percentage":12},"seven_day":{"used_percentage":34}},"cost":{"total_cost_usd":0.145,"total_lines_added":10,"total_lines_removed":2}}'
            if ($res.ExitCode -ne 0 -or $res.Output -ne 'Sonnet 4.6 · ~/p/app · +10/-2 · ctx 25% · 5h 12% · 7d 34% · $0.14') {
                Fail "claude basic statusline mismatch: $($res.Output)"
            }

            $res = Invoke-Cmd 'cmd' @('/c', "`"$cmdWrap`"") '{"model":{"display_name":"Sonnet 4.6"},"workspace":{"current_dir":"D:\\work\\app"},"cost":{"total_cost_usd":0.1}}'
            if ($res.ExitCode -ne 0 -or $res.Output -ne 'Sonnet 4.6 · D:/w/app · $0.10') {
                Fail "windows drive statusline mismatch: $($res.Output)"
            }

            $res = Invoke-Cmd 'cmd' @('/c', "`"$cmdWrap`"") '{"model":{"display_name":"Gemini 4 Hydrogen","effort":"medium"},"cycle_mode":"auto","workspace":{"current_dir":"C:\\Users\\testuser\\projects\\app"},"vcs":{"branch":"main","dirty":true},"context_window":{"used_percentage":14.2},"quota":{"gemini-5h":{"remaining_fraction":0.94},"gemini-weekly":{"remaining_fraction":0.90}},"sandbox":{"enabled":true},"subagents":[{"id":"a1"},{"id":"a2"}],"task_count":1,"cost":{"total_usd":0.4213}}'
            if ($res.ExitCode -ne 0 -or $res.Output -ne 'Gemini 4 Hydrogen (medium) · auto · ~/p/app · main* · ctx 14% · 5h 6% · 7d 10% · sandbox · 2 sub · 1 tasks · $0.42') {
                Fail "agy statusline mismatch: $($res.Output)"
            }

            $env:HOME = $slClaudeHome
            $projDir = (Join-Path $slClaudeHome 'proj').Replace('\', '\\')
            $res = Invoke-Cmd 'cmd' @('/c', "`"$cmdWrap`"") "{`"model`":{`"id`":`"claude-sonnet-5`",`"display_name`":`"Sonnet 5`"},`"workspace`":{`"current_dir`":`"$projDir`"},`"cost`":{`"total_cost_usd`":0.1}}"
            if ($res.ExitCode -ne 0 -or $res.Output -ne 'Sonnet 5 (medium) · ~/proj · $0.10') {
                Fail "claude modelSettings effort mismatch: $($res.Output)"
            }

            $res = Invoke-Cmd 'cmd' @('/c', "`"$cmdWrap`"") "{`"model`":{`"id`":`"claude-opus-5-5`",`"display_name`":`"Opus 5.5`"},`"workspace`":{`"current_dir`":`"$projDir`"},`"cost`":{`"total_cost_usd`":0.1}}"
            if ($res.ExitCode -ne 0 -or $res.Output -ne 'Opus 5.5 (high) · ~/proj · $0.10') {
                Fail "claude effortLevel fallback mismatch: $($res.Output)"
            }

            $trJson = $slTranscript.Replace('\', '\\')
            $res = Invoke-Cmd 'cmd' @('/c', "`"$cmdWrap`"") "{`"model`":{`"id`":`"claude-opus-5-5`",`"display_name`":`"Opus 5.5`"},`"transcript_path`":`"$trJson`",`"workspace`":{`"current_dir`":`"$projDir`"},`"cost`":{`"total_cost_usd`":0.1}}"
            if ($res.ExitCode -ne 0 -or $res.Output -ne 'Opus 5.5 (low) · ~/proj · $0.10') {
                Fail "claude transcript effort mismatch: $($res.Output)"
            }

            $env:CLAUDE_CODE_EFFORT_LEVEL = 'max'
            $res = Invoke-Cmd 'cmd' @('/c', "`"$cmdWrap`"") "{`"model`":{`"id`":`"claude-opus-5-5`",`"display_name`":`"Opus 5.5`"},`"workspace`":{`"current_dir`":`"$projDir`"},`"cost`":{`"total_cost_usd`":0.1}}"
            if ($res.ExitCode -ne 0 -or $res.Output -ne 'Opus 5.5 (max) · ~/proj · $0.10') {
                Fail "claude env effort mismatch: $($res.Output)"
            }
        } finally {
            [Console]::OutputEncoding = $savedOutEnc
            $env:NO_COLOR = $savedNoColor
            $env:HOME = $savedHome
            $env:CLAUDE_CODE_EFFORT_LEVEL = $savedEffort
        }

        # Claude, Antigravity and every platform must render the same status line:
        # test.sh checks the same golden file on Linux. The fixture lives outside
        # %TEMP% because MSYS shows that as /tmp, which changes a $PWD fallback.
        Write-Output '== agent-statusline output matches tests/statusline.golden'
        $golden = ((Get-Content (Join-Path $repo 'tests\statusline.golden') -Raw) -replace "`r`n", "`n").TrimEnd()
        $runner = (Join-Path $repo 'tests\statusline-cases.sh').Replace('\', '/')
        $caseWork = Join-Path $env:USERPROFILE ".dotfiles-statusline-test-$([guid]::NewGuid().ToString('N'))"
        try {
            foreach ($variant in @(
                @{ Mode = 'winbash'; Launcher = '' },
                @{ Mode = 'wincmd'; Launcher = $cmdWrap.Replace('\', '/') }
            )) {
                $global:LASTEXITCODE = 0
                $actual = ((& $gitBash $runner (Join-Path $slDir 'agent-statusline').Replace('\', '/') $caseWork.Replace('\', '/') $variant.Mode $variant.Launcher 2>&1 | Out-String) -replace "`r`n", "`n").TrimEnd()
                if ($actual -ne $golden) {
                    $actualFile = Join-Path $tempRoot "statusline-$($variant.Mode).out"
                    Set-Content -Path $actualFile -Value $actual -Encoding ASCII
                    Fail "statusline output ($($variant.Mode)) differs from tests/statusline.golden; compare with $actualFile"
                }
            }
        } finally {
            if (Test-Path $caseWork) { Remove-Item -LiteralPath $caseWork -Recurse -Force -ErrorAction SilentlyContinue }
        }
    } elseif ($env:CI -eq 'true') {
        Fail 'Git Bash is required in CI'
    } else {
        Write-Output 'skip: no Git Bash'
    }

    if ($env:CHECK_SCOOP_NAMES -eq '1') {
        Write-Output '== scoop package names exist'
        $scoopHome = if ($env:SCOOP) { $env:SCOOP } else { Join-Path $env:USERPROFILE 'scoop' }
        $missing = New-Object System.Collections.Generic.List[string]
        foreach ($rawLine in Get-Content (Join-Path $repo 'packages.txt')) {
            $line = ($rawLine -replace '#.*$', '').Trim()
            if (-not $line) { continue }
            foreach ($field in ($line -split '\s+')) {
                if ($field -match '^scoop:(.+)$' -and $Matches[1] -ne '-') {
                    $spec = $Matches[1]
                    $bucket = 'main'
                    $pkg = $spec
                    if ($spec -match '^([^/]+)/(.+)$') {
                        $bucket = $Matches[1]
                        $pkg = $Matches[2]
                    }
                    $manifest = Join-Path $scoopHome "buckets\$bucket\bucket\$pkg.json"
                    if (-not (Test-Path $manifest)) { $missing.Add($spec) }
                }
            }
        }
        if ($missing.Count -gt 0) { Fail "missing scoop manifests: $($missing -join ', ')" }
    }

    Write-Output 'All Windows checks passed'
} finally {
    Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
