# Checks that the nvim, git, ssh and PowerShell profile configs in home/ load
# without errors, using copies of the source files. Installs nothing.
. (Join-Path $PSScriptRoot 'helpers.ps1')

try {
    Write-Output '== PowerShell syntax'
    Assert-PowerShellSyntax @('home/Documents/PowerShell/Microsoft.PowerShell_profile.ps1', 'tests/config.ps1')

    Write-Output '== nvim config loads'
    if (Get-Command nvim -ErrorAction SilentlyContinue) {
        $nvimLocal = Join-Path $tempRoot 'nvim-local'
        $nvimCfg = Join-Path $nvimLocal 'nvim'
        New-Item -ItemType Directory -Path $nvimCfg | Out-Null
        Copy-Item (Join-Path $repo 'home\private_dot_config\nvim\init.lua') (Join-Path $nvimCfg 'init.lua')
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

    $cfgHome = Join-Path $tempRoot 'config-home'
    New-Item -ItemType Directory -Path (Join-Path $cfgHome '.ssh') | Out-Null

    Write-Output '== git config parses'
    if (Have-Tool 'git') {
        Copy-Item (Join-Path $repo 'home\dot_gitconfig') (Join-Path $cfgHome '.gitconfig')
        & git config --file (Join-Path $cfgHome '.gitconfig') --list | Out-Null
        if ($LASTEXITCODE -ne 0) { Fail '.gitconfig invalid' }
        $theme = & git config --file (Join-Path $cfgHome '.gitconfig') delta.syntax-theme
        $batTheme = Get-Content (Join-Path $repo 'home\.chezmoitemplates\bat-config')
        if ($batTheme -notcontains "--theme=`"$theme`"") { Fail "bat and delta themes differ: $theme" }
    }

    Write-Output '== ssh config parses'
    if (Have-Tool 'ssh') {
        Copy-Item (Join-Path $repo 'home\private_dot_ssh\private_config') (Join-Path $cfgHome '.ssh\config')
        & ssh -T -G -F (Join-Path $cfgHome '.ssh\config') example.invalid | Out-Null
        if ($LASTEXITCODE -ne 0) { Fail '.ssh/config invalid' }
    }

    Write-Output '== PowerShell profile runs'
    $savedHome = $env:HOME
    $savedUserProfile = $env:USERPROFILE
    $savedLocalAppData = $env:LOCALAPPDATA
    $savedAppData = $env:APPDATA
    try {
        $env:HOME = $cfgHome
        $env:USERPROFILE = $cfgHome
        $env:LOCALAPPDATA = Join-Path $cfgHome 'AppData\Local'
        $env:APPDATA = Join-Path $cfgHome 'AppData\Roaming'

        # Execute the applied PowerShell profile in a clean child process with mocked tools.
        $profBin = Join-Path $tempRoot 'prof-bin'
        New-Item -ItemType Directory -Force -Path $profBin | Out-Null
        '@echo off' + "`r`n" + 'echo $env:FNM_MOCK_RAN = "1"' | Set-Content -Path (Join-Path $profBin 'fnm.cmd') -Encoding ASCII
        '@echo off' + "`r`n" + 'echo $env:ZOXIDE_MOCK_RAN = "1"' | Set-Content -Path (Join-Path $profBin 'zoxide.cmd') -Encoding ASCII
        '@echo off' + "`r`n" + 'exit /b 0' | Set-Content -Path (Join-Path $profBin 'nvim.cmd') -Encoding ASCII
        '$env:ENV_LOCAL_RAN = "1"' | Set-Content -Path (Join-Path $cfgHome '.powershell.env.local.ps1') -Encoding UTF8
        '$env:PROFILE_LOCAL_RAN = "1"' | Set-Content -Path (Join-Path $cfgHome '.powershell.local.ps1') -Encoding UTF8

        # The profile points bat at the config chezmoi writes.
        $batCfg = Join-Path $env:APPDATA 'bat\config'
        New-Item -ItemType Directory -Force -Path (Split-Path $batCfg) | Out-Null
        '--theme="Catppuccin Mocha"' | Set-Content -Path $batCfg -Encoding ASCII

        $savedBatConfig = $env:BAT_CONFIG_PATH
        $env:BAT_CONFIG_PATH = $null
        $savedPath = $env:PATH
        try {
            $env:PATH = "$profBin;$env:SystemRoot\System32;$env:SystemRoot"
            $profCheck = @"
`$ErrorActionPreference = 'Stop'
. '$(Join-Path $repo 'home\Documents\PowerShell\Microsoft.PowerShell_profile.ps1')'
if (`$env:EDITOR -ne 'nvim') { exit 10 }
if (`$env:FNM_MOCK_RAN -ne '1') { exit 11 }
if (`$env:ZOXIDE_MOCK_RAN -ne '1') { exit 12 }
if (`$env:ENV_LOCAL_RAN -ne '1') { exit 13 }
if (`$env:PROFILE_LOCAL_RAN -ne '1') { exit 14 }
if (-not (Get-Alias vim -ErrorAction SilentlyContinue)) { exit 15 }
if (`$env:BAT_CONFIG_PATH -ne '$batCfg') { exit 16 }
"@
            $profOut = (& $psExe -NoProfile -Command $profCheck 2>&1 | Out-String).Trim()
            if ($LASTEXITCODE -ne 0) { Fail "PowerShell profile execution failed (exit $LASTEXITCODE): $profOut" }
        } finally {
            $env:PATH = $savedPath
            $env:BAT_CONFIG_PATH = $savedBatConfig
        }
    } finally {
        $env:HOME = $savedHome
        $env:USERPROFILE = $savedUserProfile
        $env:LOCALAPPDATA = $savedLocalAppData
        $env:APPDATA = $savedAppData
    }

    Write-Output 'All config checks passed'
} finally {
    Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
