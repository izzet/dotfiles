# Make Node.js $env:NODE_VERSION, installed through fnm, the default. Checks for
# itself, so rerunning changes nothing.
$ErrorActionPreference = 'Stop'

if (-not $env:NODE_VERSION) {
    throw 'set NODE_VERSION in packages.txt'
}

$fnmEnv = & fnm env --shell powershell | Out-String
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
Invoke-Expression $fnmEnv

$prev = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$current = (& fnm default 2>$null | Out-String).Trim()
$ErrorActionPreference = $prev

if ($current -eq "v$($env:NODE_VERSION)") {
    Write-Output "present: node $($env:NODE_VERSION)"
    exit 0
}

& fnm install $env:NODE_VERSION
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& fnm default $env:NODE_VERSION
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
