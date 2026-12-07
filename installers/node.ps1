# Make Node.js $env:NODE_VERSION, installed through fnm, the default. Checks for
# itself, so rerunning changes nothing.
$ErrorActionPreference = 'Stop'

if (-not $env:NODE_VERSION) {
    throw 'set NODE_VERSION in packages.txt'
}

# Scoop's fnm sets FNM_DIR for new shells only. A terminal opened earlier lacks
# it, and fnm would silently fall back to %APPDATA%\fnm, installing Node where
# new shells never look. Adopt the persisted value first.
if (-not $env:FNM_DIR) {
    foreach ($scope in @('User', 'Machine')) {
        $fnmDir = [Environment]::GetEnvironmentVariable('FNM_DIR', $scope)
        if ($fnmDir) { $env:FNM_DIR = $fnmDir; break }
    }
}

$fnmEnv = & fnm env --shell powershell | Out-String
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
if ($fnmEnv -and $fnmEnv.Trim()) { Invoke-Expression $fnmEnv }

$prev = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$current = (& fnm default 2>$null | Out-String).Trim()
$ErrorActionPreference = $prev

$alreadySet = ($current -eq "v$($env:NODE_VERSION)")
if ($alreadySet) {
    Write-Output "present: node $($env:NODE_VERSION)"
} else {
    & fnm install $env:NODE_VERSION
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    & fnm default $env:NODE_VERSION
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

# Expose fnm's default Node on User PATH for GUI apps and non-interactive tools (e.g. npx MCP servers).
if ($env:DOTFILES_NO_PATH_UPDATE -ne '1') {
    $fnmDir = if ($env:FNM_DIR) { $env:FNM_DIR } else { Join-Path $env:APPDATA 'fnm' }
    $fnmDefault = Join-Path $fnmDir 'aliases\default'
    if (Test-Path $fnmDefault) {
        $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
        $parts = if ($userPath) { @($userPath -split ';' | Where-Object { $_ }) } else { @() }
        if ($parts -notcontains $fnmDefault) {
            [Environment]::SetEnvironmentVariable('Path', (($parts + $fnmDefault) -join ';'), 'User')
        }
    }
}
