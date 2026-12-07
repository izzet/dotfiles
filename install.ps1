<#
.SYNOPSIS
Install the Windows tools listed in packages.txt using scoop, winget, or PowerShell installers.

.DESCRIPTION
Mirrors install.sh on Windows. Prefers scoop when available, otherwise winget;
force one with --scoop or --winget. Running it again only installs what is missing.
#>
$ErrorActionPreference = 'Stop'

function Show-Usage {
    @"
usage: install.ps1 [options]
  --tags=a,b   also install packages with these tags ("all" for every tag).
               Defaults to `$env:DOTFILES_TAGS.
  --scoop      force scoop
  --winget     force winget
  --dry-run    show what would happen
"@
}

$mode = ''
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
        '^(--scoop|-Scoop)$' { $mode = 'scoop'; break }
        '^(--winget|-Winget)$' { $mode = 'winget'; break }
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
            Name      = $name
            Scoop     = '-'
            Winget    = '-'
            Ps        = '-'
            Unless    = ''
            WinUnless = ''
            Tag       = ''
            Env       = '-'
            Args      = '-'
        }
        for ($j = 1; $j -lt $parts.Count; $j++) {
            $field = $parts[$j]
            if ($field -match '^([^:]+):(.*)$') {
                $k = $Matches[1]
                $v = $Matches[2]
                switch ($k) {
                    'scoop'      { $entry.Scoop = $v }
                    'winget'     { $entry.Winget = $v }
                    'ps'         { $entry.Ps = $v }
                    'unless'     { $entry.Unless = $v }
                    'win-unless' { $entry.WinUnless = $v }
                    'tag'        { $entry.Tag = $v }
                    'env'        {
                        if ($entry.Env -ne '-') { throw "packages.txt: use one env: field for $name" }
                        $entry.Env = $v
                    }
                    'args'       { $entry.Args = $v }
                    { $_ -in 'apt', 'pixi', 'module', 'curl', 'script', 'tty' } { }
                    default      { throw "packages.txt: bad field '$field' for $name" }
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
    foreach ($scope in @('User', 'Machine')) {
        $p = [Environment]::GetEnvironmentVariable('Path', $scope)
        if ($p) { $regPaths += ($p -split ';') }
    }
    $current = @($env:PATH -split ';')
    $merged = New-Object System.Collections.Generic.List[string]
    foreach ($p in ($extra + $current + $regPaths)) {
        if ($p -and -not $merged.Contains($p)) { $merged.Add($p) }
    }
    $env:PATH = $merged -join ';'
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
            if (Get-Command $c -ErrorAction SilentlyContinue) { return $true }
        }
    }
    return $false
}

function Invoke-ScoopInstall([string]$Pkg, [System.Collections.Generic.List[string]]$Failed) {
    $bucket = ''
    if ($Pkg -match '^([^/]+)/(.+)$') {
        $bucket = $Matches[1]
    }
    if ($dryRun) {
        if ($bucket) { Write-Output "would ensure scoop bucket: $bucket" }
        Write-Output "would run: scoop install $Pkg"
        return
    }
    if ($bucket) {
        $buckets = (& scoop bucket list 2>$null | Out-String)
        if ($buckets -notmatch "(?m)^\s*$([regex]::Escape($bucket))\s") {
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

function Invoke-WingetInstall([string]$Id, [System.Collections.Generic.List[string]]$Failed) {
    if ($dryRun) {
        Write-Output "would run: winget install --id $Id --exact"
        return
    }
    $global:LASTEXITCODE = 0
    & winget install --id $Id --exact --accept-package-agreements --accept-source-agreements
    if ($LASTEXITCODE -ne 0) {
        $Failed.Add("  $Id`: winget install failed (exit $LASTEXITCODE)")
    }
}

function Invoke-PsInstaller([string]$Name, [string]$Url, [string]$Vars, [string]$InstArgs, [System.Collections.Generic.List[string]]$Failed) {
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
            & $psExe -NoProfile -ExecutionPolicy Bypass -File $scriptPath @argList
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

$hasScoop = [bool](Get-Command scoop -ErrorAction SilentlyContinue)
$hasWinget = [bool](Get-Command winget -ErrorAction SilentlyContinue)

if (-not $mode) {
    if ($hasScoop) { $mode = 'scoop' }
    elseif ($hasWinget) { $mode = 'winget' }
    else { $mode = 'ps' }
}

if ($mode -eq 'scoop' -and -not $hasScoop -and -not $dryRun) {
    throw 'scoop is not installed; pass --winget or install scoop first'
}
if ($mode -eq 'winget' -and -not $hasWinget -and -not $dryRun) {
    throw 'winget is not installed; pass --scoop or install winget first'
}

$tagDisplay = if ($tags) { " (tags: $tags)" } else { '' }
Write-Output "Installing with $mode$tagDisplay"

Refresh-SessionPath

$installers = New-Object System.Collections.Generic.List[object]
$skipped = New-Object System.Collections.Generic.List[string]
$failed = New-Object System.Collections.Generic.List[string]

foreach ($row in $allRows) {
    if (-not (Test-Selected $row.Tag)) { continue }
    if ($row.Scoop -eq '-' -and $row.Winget -eq '-' -and $row.Ps -eq '-') { continue }

    $cmds = if ($row.WinUnless) {
        $row.WinUnless
    } elseif ($row.Unless) {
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

    if ($mode -eq 'scoop') {
        if ($row.Scoop -ne '-') {
            Invoke-ScoopInstall $row.Scoop $failed
        } elseif ($row.Ps -ne '-') {
            $installers.Add($row)
        } elseif ($row.Winget -ne '-' -and $hasWinget) {
            Invoke-WingetInstall $row.Winget $failed
        } else {
            $skipped.Add("  $($row.Name): no scoop package")
        }
    } elseif ($mode -eq 'winget') {
        if ($row.Winget -ne '-') {
            Invoke-WingetInstall $row.Winget $failed
        } elseif ($row.Ps -ne '-') {
            $installers.Add($row)
        } else {
            $skipped.Add("  $($row.Name): no winget package")
        }
    } else {
        if ($row.Ps -ne '-') {
            $installers.Add($row)
        } else {
            $skipped.Add("  $($row.Name): no scoop or winget installed")
        }
    }
}

Refresh-SessionPath

foreach ($row in $installers) {
    Invoke-PsInstaller $row.Name $row.Ps $row.Env $row.Args $failed
}

if ($skipped.Count -gt 0) {
    Write-Output "`nSkipped:`n$($skipped -join "`n")"
}
if ($failed.Count -gt 0) {
    [Console]::Error.WriteLine("`nFailed:`n$($failed -join "`n")")
    exit 1
}
