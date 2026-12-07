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

try {
    $psCmd = Get-Command pwsh -ErrorAction SilentlyContinue
    if (-not $psCmd) { $psCmd = Get-Command powershell }
    $psExe = $psCmd.Source

    Write-Output '== PowerShell syntax'
    foreach ($script in @('install.ps1', 'installers/node.ps1', 'tests/test.ps1')) {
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
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'install.ps1') --dry-run --tags=nope *> $null
    $nopeExit = $LASTEXITCODE
    $ErrorActionPreference = $prevPref
    if ($nopeExit -eq 0) { Fail 'unknown tag accepted' }

    Write-Output '== install.ps1 installs missing scoop packages and runs ps: once'
    $mockRepo = Join-Path $tempRoot 'mock-repo'
    $mockBin = Join-Path $tempRoot 'mock-bin'
    $mockHome = Join-Path $tempRoot 'mock-home'
    New-Item -ItemType Directory -Path $mockRepo, $mockBin, $mockHome | Out-Null
    Copy-Item (Join-Path $repo 'install.ps1') $mockRepo

    @'
# stub scoop
$pkg = $args[1]
Write-Output "fake scoop install $pkg"
if ($pkg -eq 'missingtool') {
    New-Item -ItemType File -Force (Join-Path $env:MOCK_BIN 'missingtool.cmd') | Out-Null
}
'@ | Set-Content -Path (Join-Path $mockBin 'scoop.ps1') -Encoding UTF8
    '@echo off' + "`r`n" + 'powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scoop.ps1" %*' |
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
heretool   scoop:heretool
missing    scoop:missingtool  unless:missingtool
faketool   ps:local.ps1  env:A=1  args:--x,$HOME\done.txt  unless:$HOME\done.txt
'@ | Set-Content -Path (Join-Path $mockRepo 'packages.txt') -Encoding UTF8

    $savedPath = $env:PATH
    $savedHome = $env:HOME
    $savedUserProfile = $env:USERPROFILE
    $savedMockBin = $env:MOCK_BIN
    try {
        $env:HOME = $mockHome
        $env:USERPROFILE = $mockHome
        $env:MOCK_BIN = $mockBin
        $env:PATH = "$mockBin;$env:SystemRoot\System32;$env:SystemRoot"

        $firstOut = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $mockRepo 'install.ps1')) -join "`n"
        if ($LASTEXITCODE -ne 0) { Fail "mock install first run failed" }
        $secondOut = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $mockRepo 'install.ps1')) -join "`n"
        if ($LASTEXITCODE -ne 0) { Fail "mock install second run failed" }

        if ($firstOut -notmatch 'present: heretool') { Fail "present tool not skipped: $firstOut" }
        if ($firstOut -notmatch 'fake scoop install missingtool') { Fail "missing tool not installed: $firstOut" }
        if ($firstOut -notmatch 'installer ran: A=1 flag=--x') { Fail "ps installer did not run: $firstOut" }
        if ($secondOut -notmatch 'present: missing') { Fail "second run did not skip installed scoop tool: $secondOut" }
        if ($secondOut -notmatch 'present: faketool') { Fail "second run did not skip ps tool: $secondOut" }
        if ($secondOut -match 'fake scoop install') { Fail "second run reinstalled scoop tool: $secondOut" }
    } finally {
        $env:PATH = $savedPath
        $env:HOME = $savedHome
        $env:USERPROFILE = $savedUserProfile
        $env:MOCK_BIN = $savedMockBin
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
            $tokens = $null
            $parseErrors = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $emptyHome 'Documents\PowerShell\Microsoft.PowerShell_profile.ps1'), [ref]$tokens, [ref]$parseErrors)
            if ($parseErrors.Count -gt 0) { Fail "PowerShell profile syntax error: $($parseErrors[0].Message)" }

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

            $agyCfg = Get-Content (Join-Path $popHome '.gemini\antigravity-cli\settings.json') -Raw | ConvertFrom-Json
            if ($agyCfg.trustedWorkspaces[0] -ne 'C:\work') { Fail 'agy trustedWorkspaces lost' }
            if ($agyCfg.statusLine.command -notlike '*agent-statusline.cmd') { Fail "unexpected agy statusLine command: $($agyCfg.statusLine.command)" }
            if (-not $agyCfg.statusLine.enabled) { Fail 'agy statusLine.enabled missing' }

            $codexRaw = Get-Content (Join-Path $popHome '.codex\config.toml') -Raw
            if ($codexRaw -notmatch 'model = "gpt-x"') { Fail 'codex model lost' }
            if ($codexRaw -notmatch 'status_line_use_colors = true') { Fail 'codex status_line_use_colors missing' }
            if ($codexRaw -notmatch 'trust_level = "trusted"') { Fail 'codex projects lost' }

            $diffOut = (& chezmoi diff --source $repo | Out-String).Trim()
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
        $cmdWrap = Join-Path $tempRoot 'agent-statusline.cmd'
        Copy-Item (Join-Path $repo 'home\dot_local\bin\agent-statusline.cmd') $tempRoot
        Copy-Item (Join-Path $repo 'home\dot_local\bin\executable_agent-statusline') (Join-Path $tempRoot 'agent-statusline')
        $savedNoColor = $env:NO_COLOR
        $savedHome = $env:HOME
        $savedOutEnc = [Console]::OutputEncoding
        try {
            $env:NO_COLOR = '1'
            $env:HOME = 'C:\Users\testuser'
            [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
            $payload = '{"model":{"display_name":"Sonnet 4.6"},"workspace":{"current_dir":"C:\\Users\\testuser\\projects\\app"},"cost":{"total_cost_usd":0.1}}'
            $statusOut = ($payload | & cmd /c "`"$cmdWrap`"" | Out-String).Trim()
            if ($statusOut -ne 'Sonnet 4.6 · ~/p/app · $0.10') {
                Fail "agent-statusline.cmd output mismatch: $statusOut"
            }
        } finally {
            [Console]::OutputEncoding = $savedOutEnc
            $env:NO_COLOR = $savedNoColor
            $env:HOME = $savedHome
        }
    } elseif ($env:CI -eq 'true') {
        Fail 'Git Bash is required in CI'
    } else {
        Write-Output 'skip: no Git Bash'
    }

    Write-Output 'All Windows checks passed'
} finally {
    Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
