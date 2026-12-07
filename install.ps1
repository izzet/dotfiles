<#
.SYNOPSIS
Install the Windows tools listed in packages.txt using scoop and PowerShell installers.

.DESCRIPTION
Mirrors install.sh on Windows. Bootstraps scoop in user space if missing and
installs missing scoop packages and ps: installers. Rerunning only installs
what is missing.
#>
$ErrorActionPreference = 'Stop'

function Show-Usage {
    @"
usage: install.ps1 [options]
  --tags=a,b   also install packages with these tags ("all" for every tag).
               Defaults to `$env:DOTFILES_TAGS.
  --dry-run    show what would happen
"@
}

$dryRun = $false
$tags = if ($env:DOTFILES_TAGS) { $env:DOTFILES_TAGS } else { '' }

for ($i = 0; $i -lt $args.Count; $i++) {
    $arg = [string]$args[$i]
    switch -Regex ($arg) {
        '^(--tags=|-Tags=)(.*)$' { $tags = $Matches[2]; break }
        '^(-Tags|--tags)$' {
            if ($i + 1 -ge $args.Count) { Show-Usage; exit 2 }
            $i++
            $tags = [string]$args[$i]
            break
        }
        '^(--dry-run|-DryRun)$' { $dryRun = $true; break }
        '^(-h|--help|-Help)$' { Show-Usage; exit 0 }
        default {
            [Console]::Error.WriteLine("unknown option: $arg")
            Show-Usage
            exit 2
        }
    }
}

$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$listPath = Join-Path $dir 'packages.txt'
$homeDir = if ($env:HOME) { $env:HOME } else { $env:USERPROFILE }
$script:scoopAnnounced = $false

function Expand-Home([string]$Value) {
    return $Value.Replace('$HOME', $homeDir)
}

function Parse-Packages([string]$Path) {
    $rows = @()
    foreach ($rawLine in Get-Content -Path $Path) {
        $line = ($rawLine -replace '#.*$', '').Trim()
        if (-not $line) { continue }
        $parts = $line -split '\s+'
        $name = $parts[0]
        $entry = [ordered]@{
            Name   = $name
            Scoop  = '-'
            Ps     = '-'
            Unless = ''
            Tag    = ''
            Env    = '-'
            Args   = '-'
            Tty    = '-'
        }
        for ($j = 1; $j -lt $parts.Count; $j++) {
            $field = $parts[$j]
            if ($field -match '^([^:]+):(.*)$') {
                $k = $Matches[1]
                $v = $Matches[2]
                switch ($k) {
                    'scoop'  { $entry.Scoop = $v }
                    'ps'     { $entry.Ps = $v }
                    'unless' { $entry.Unless = $v }
                    'tag'    { $entry.Tag = $v }
                    'env'    {
                        if ($entry.Env -ne '-') { throw "packages.txt: use one env: field for $name" }
                        $entry.Env = $v
                    }
                    'args'   { $entry.Args = $v }
                    'tty'    { $entry.Tty = $v }
                    { $_ -in 'apt', 'pixi', 'module', 'curl', 'script' } { }
                    default  { throw "packages.txt: bad field '$field' for $name" }
                }
            } else {
                throw "packages.txt: bad field '$field' for $name"
            }
        }
        $rows += [pscustomobject]$entry
    }
    return $rows
}

$allRows = Parse-Packages $listPath

# Reject misspelled tags instead of silently installing nothing for them.
$knownTags = @(
    $allRows |
        Where-Object { $_.Tag -and $_.Tag -ne '-' } |
        ForEach-Object { $_.Tag -split ',' } |
        Where-Object { $_ -and $_ -ne '-' } |
        Sort-Object -Unique
)

$requestedTags = @($tags -split ',' | Where-Object { $_ })
foreach ($t in $requestedTags) {
    if ($t -ne 'all' -and ($knownTags -notcontains $t)) {
        [Console]::Error.WriteLine("unknown tag: $t (known: $($knownTags -join ' '))")
        exit 2
    }
}

function Test-Selected([string]$RowTag) {
    if (-not $RowTag -or $RowTag -eq '-') { return $true }
    foreach ($t in $requestedTags) {
        if ($t -eq 'all') { return $true }
        if ((",$RowTag,") -like "*,$t,*") { return $true }
    }
    return $false
}

function Refresh-SessionPath {
    $extra = @(
        (Join-Path $homeDir '.local\bin'),
        (Join-Path $homeDir '.cargo\bin'),
        (Join-Path $homeDir '.opencode\bin'),
        (Join-Path $homeDir 'scoop\shims')
    )
    $regPaths = @()
    if ($env:DOTFILES_TEST_ISOLATED -ne '1') {
        foreach ($scope in @('User', 'Machine')) {
            $p = [Environment]::GetEnvironmentVariable('Path', $scope)
            if ($p) { $regPaths += ($p -split ';') }
        }
    }
    $current = @($env:PATH -split ';')
    $merged = New-Object System.Collections.Generic.List[string]
    foreach ($p in ($extra + $current + $regPaths)) {
        if ($p -and -not $merged.Contains($p)) { $merged.Add($p) }
    }
    $env:PATH = $merged -join ';'
}

function Test-WindowsAppStub([string]$Path) {
    if ($Path -notlike '*\Microsoft\WindowsApps\*') { return $false }
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        return ($item.Length -eq 0)
    } catch {
        return $false
    }
}

function Test-CommandPresent([string]$CmdSpec) {
    if (-not $CmdSpec -or $CmdSpec -eq '-') { return $false }
    foreach ($raw in ($CmdSpec -split ',')) {
        $c = $raw.Trim()
        if (-not $c) { continue }
        if ($c -match '[/\\]') {
            $expanded = Expand-Home $c
            if (Test-Path -Path $expanded -PathType Leaf) { return $true }
        } else {
            foreach ($cmd in (Get-Command $c -All -ErrorAction SilentlyContinue)) {
                if ($cmd.Source -and (Test-WindowsAppStub $cmd.Source)) { continue }
                return $true
            }
        }
    }
    return $false
}

function Ensure-Scoop {
    if (Get-Command scoop -ErrorAction SilentlyContinue) { return }
    if ($dryRun) {
        if (-not $script:scoopAnnounced) {
            Write-Output "would install scoop into $(Join-Path $homeDir 'scoop')"
            $script:scoopAnnounced = $true
        }
        return
    }
    $script = Invoke-RestMethod -Uri 'https://get.scoop.sh'
    & ([scriptblock]::Create($script))
    Refresh-SessionPath
}

function Invoke-ScoopInstall([string]$Pkg, [System.Collections.Generic.List[string]]$Failed) {
    $bucket = ''
    if ($Pkg -match '^([^/]+)/(.+)$') {
        $bucket = $Matches[1]
    }
    Ensure-Scoop
    if ($dryRun) {
        if ($bucket) { Write-Output "would ensure scoop bucket: $bucket" }
        Write-Output "would run: scoop install $Pkg"
        return
    }
    if ($bucket) {
        $buckets = (& scoop bucket list 2>$null | Out-String)
        if ($buckets -notmatch "(?m)^\s*$([regex]::Escape($bucket))\s") {
            $global:LASTEXITCODE = 0
            & scoop bucket add $bucket
            if ($LASTEXITCODE -ne 0) {
                $Failed.Add("  $Pkg`: failed to add scoop bucket $bucket")
                return
            }
        }
    }
    $global:LASTEXITCODE = 0
    & scoop install $Pkg
    if ($LASTEXITCODE -ne 0) {
        $Failed.Add("  $Pkg`: scoop install failed (exit $LASTEXITCODE)")
    }
}

function Invoke-PsInstaller([string]$Name, [string]$Url, [string]$Vars, [string]$InstArgs, [string]$Tty, [System.Collections.Generic.List[string]]$Failed) {
    if ($dryRun) {
        $note = ''
        if ($Vars -ne '-') { $note += " with $(Expand-Home $Vars)" }
        if ($InstArgs -ne '-') { $note += " args $(Expand-Home $InstArgs)" }
        Write-Output "would run installer: $Url$note"
        return
    }

    $downloaded = $false
    $scriptPath = ''
    try {
        if ($Url -match '^[a-zA-Z]+://') {
            $scriptPath = [System.IO.Path]::Combine([System.IO.Path]::GetTempPath(), "dotfiles-$([guid]::NewGuid().ToString('N')).ps1")
            $downloaded = $true
            Invoke-RestMethod -Uri $Url -OutFile $scriptPath
        } else {
            $scriptPath = Join-Path $dir ($Url -replace '/', '\')
        }

        $argList = @()
        if ($InstArgs -ne '-') {
            foreach ($a in ($InstArgs -split ',')) {
                if ($a -and $a -ne '-') { $argList += (Expand-Home $a) }
            }
        }

        $savedEnv = @{}
        if ($Vars -ne '-') {
            foreach ($pair in ($Vars -split ',')) {
                if ($pair -eq '-') { continue }
                if ($pair -match '^([A-Za-z_][A-Za-z0-9_]*)=(.*)$') {
                    $varName = $Matches[1]
                    $savedEnv[$varName] = [Environment]::GetEnvironmentVariable($varName, 'Process')
                    [Environment]::SetEnvironmentVariable($varName, (Expand-Home $Matches[2]), 'Process')
                } else {
                    $Failed.Add("  $Name`: bad env entry: $pair")
                    return
                }
            }
        }

        try {
            $psCmd = Get-Command pwsh -ErrorAction SilentlyContinue
            if (-not $psCmd) { $psCmd = Get-Command powershell -ErrorAction SilentlyContinue }
            $psExe = if ($psCmd) { $psCmd.Source } else { Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' }
            $global:LASTEXITCODE = 0
            if ($Tty -eq 'no') {
                # Redirected stdin, so the installer cannot prompt and takes its defaults.
                '' | & $psExe -NoProfile -ExecutionPolicy Bypass -File $scriptPath @argList
            } else {
                & $psExe -NoProfile -ExecutionPolicy Bypass -File $scriptPath @argList
            }
            if ($LASTEXITCODE -ne 0) {
                $Failed.Add("  $Name`: installer failed (exit $LASTEXITCODE)")
            }
        } finally {
            foreach ($k in $savedEnv.Keys) {
                [Environment]::SetEnvironmentVariable($k, $savedEnv[$k], 'Process')
            }
        }
    } finally {
        if ($downloaded -and $scriptPath -and (Test-Path $scriptPath)) {
            Remove-Item -Path $scriptPath -Force -ErrorAction SilentlyContinue
        }
    }
}

$tagDisplay = if ($tags) { " (tags: $tags)" } else { '' }
Write-Output "Installing with scoop$tagDisplay"

Refresh-SessionPath

$installers = New-Object System.Collections.Generic.List[object]
$failed = New-Object System.Collections.Generic.List[string]
$seenScoop = @{}

foreach ($row in $allRows) {
    if (-not (Test-Selected $row.Tag)) { continue }
    if ($row.Scoop -eq '-' -and $row.Ps -eq '-') { continue }

    $cmds = if ($row.Unless) {
        $row.Unless
    } elseif ($row.Scoop -ne '-') {
        ($row.Scoop -split '/')[-1]
    } else {
        $row.Name
    }

    if (Test-CommandPresent $cmds) {
        Write-Output "present: $($row.Name)"
        continue
    }

    if ($row.Scoop -ne '-') {
        if (-not $seenScoop.ContainsKey($row.Scoop)) {
            $seenScoop[$row.Scoop] = $true
            Invoke-ScoopInstall $row.Scoop $failed
            # A row with both runs its ps: script after the scoop package, for setup that package needs.
            if ($row.Ps -ne '-') { $installers.Add($row) }
        }
    } elseif ($row.Ps -ne '-') {
        $installers.Add($row)
    }
}

Refresh-SessionPath

foreach ($row in $installers) {
    Invoke-PsInstaller $row.Name $row.Ps $row.Env $row.Args $row.Tty $failed
    # Later installers need what this one put on PATH (pi needs node).
    Refresh-SessionPath
}

if ($failed.Count -gt 0) {
    [Console]::Error.WriteLine("`nFailed:`n$($failed -join "`n")")
    exit 1
}
