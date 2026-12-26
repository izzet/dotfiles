# Machine-specific variables needed below (not tracked)
$homeDir = if ($env:HOME) { $env:HOME } else { $env:USERPROFILE }
$envLocal = Join-Path $homeDir '.powershell.env.local.ps1'
if (Test-Path $envLocal) { . $envLocal }

# Environment
$extraPaths = @(
    (Join-Path $homeDir '.local\bin'),
    (Join-Path $homeDir '.cargo\bin'),
    (Join-Path $homeDir '.opencode\bin')
)
$pnpmHome = if ($env:PNPM_HOME) { $env:PNPM_HOME } elseif ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'pnpm' } else { '' }
if ($pnpmHome -and (Test-Path $pnpmHome)) {
    $env:PNPM_HOME = $pnpmHome
    $extraPaths += @(
        (Join-Path $pnpmHome 'bin'),
        $pnpmHome
    )
}
$currentPaths = @($env:PATH -split ';')
$toAdd = @($extraPaths | Where-Object { $_ -and (Test-Path $_) -and ($currentPaths -notcontains $_) })
if ($toAdd.Count -gt 0) {
    $env:PATH = ($toAdd + $currentPaths) -join ';'
}

if (Get-Command nvim -ErrorAction SilentlyContinue) {
    $env:EDITOR = 'nvim'
    $env:VISUAL = 'nvim'
    Set-Alias -Name vim -Value nvim
    Set-Alias -Name vi -Value nvim
}

# Scoop points bat at its own copy of the config; read the one chezmoi writes.
if (-not $env:BAT_CONFIG_PATH -and $env:APPDATA) {
    $batConfig = Join-Path $env:APPDATA 'bat\config'
    if (Test-Path $batConfig) { $env:BAT_CONFIG_PATH = $batConfig }
}

# Node versions and directory jumping, where installed
if (Get-Command fnm -ErrorAction SilentlyContinue) {
    fnm env --use-on-cd --shell powershell | Out-String | Invoke-Expression
}
if (Get-Command zoxide -ErrorAction SilentlyContinue) {
    zoxide init powershell | Out-String | Invoke-Expression
}

# Machine-specific settings (not tracked)
$localProfile = Join-Path $homeDir '.powershell.local.ps1'
if (Test-Path $localProfile) { . $localProfile }
