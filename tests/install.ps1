# Checks install.ps1 and installers/node.ps1 against mocked scoop, fnm and
# PowerShell installers. Installs nothing.
. (Join-Path $PSScriptRoot 'helpers.ps1')

try {
    Write-Output '== PowerShell syntax'
    Assert-PowerShellSyntax @('install.ps1', 'installers/node.ps1', 'tests/install.ps1', 'tests/helpers.ps1')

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

    Write-Output '== latex tools already installed are detected as present'
    Assert-PowerShellSyntax @('installers/miktex.ps1', 'tests/latex.ps1')
    $latexBin = Join-Path $tempRoot 'latex-bin'
    $latexHome = Join-Path $tempRoot 'latex-home'
    New-Item -ItemType Directory -Path $latexBin, $latexHome | Out-Null
    '@echo off' + "`r`n" + 'exit /b 0' | Set-Content -Path (Join-Path $latexBin 'pdflatex.cmd') -Encoding ASCII
    $savedPath = $env:PATH
    $savedHome = $env:HOME
    $savedUserProfile = $env:USERPROFILE
    $savedIsolated = $env:DOTFILES_TEST_ISOLATED
    try {
        $env:HOME = $latexHome
        $env:USERPROFILE = $latexHome
        $env:DOTFILES_TEST_ISOLATED = '1'
        $env:PATH = "$latexBin;$env:SystemRoot\System32;$env:SystemRoot"
        $latexOut = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'install.ps1') --dry-run --tags=latex) -join "`n"
        if ($LASTEXITCODE -ne 0) { Fail 'latex dry run failed' }
        # An existing MiKTeX is kept, but its latexmk needs Perl, which scoop supplies.
        foreach ($want in 'present: texlive-latex-recommended', 'would run: scoop install perl') {
            if ($latexOut -notmatch [regex]::Escape($want)) { Fail "missing '$want' in: $latexOut" }
        }
        if ($latexOut -match 'would run: scoop install miktex') { Fail "reinstalled an existing MiKTeX: $latexOut" }
    } finally {
        $env:PATH = $savedPath
        $env:HOME = $savedHome
        $env:USERPROFILE = $savedUserProfile
        $env:DOTFILES_TEST_ISOLATED = $savedIsolated
    }
    Write-Output '== miktex.ps1 turns on installing missing packages'
    $mikBin = Join-Path $tempRoot 'miktex-bin'
    $mikArgs = Join-Path $tempRoot 'miktex-args.txt'
    New-Item -ItemType Directory -Path $mikBin | Out-Null
    # The space keeps the trailing 1 of the argument from reading as a "1>" redirect.
    '@echo off' + "`r`n" + 'echo %* > "%MOCK_ARGS%"' + "`r`n" + 'exit /b 0' | Set-Content -Path (Join-Path $mikBin 'initexmf.cmd') -Encoding ASCII
    $savedPath = $env:PATH
    try {
        $env:MOCK_ARGS = $mikArgs
        $env:PATH = "$mikBin;$env:PATH"
        & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'installers\miktex.ps1') *> $null
        if ($LASTEXITCODE -ne 0) { Fail "miktex.ps1 failed (exit $LASTEXITCODE)" }
        $seen = (Get-Content $mikArgs -Raw).Trim()
        if ($seen -ne '--set-config-value=[MPM]AutoInstall=1') { Fail "initexmf got: $seen" }
    } finally {
        $env:PATH = $savedPath
        $env:MOCK_ARGS = $null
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
} elseif ($pkg -eq 'setuppkg') {
    New-Item -ItemType File -Force (Join-Path $env:MOCK_BIN 'setuptool.cmd') | Out-Null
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

    # Appends, so a second run would show up as a second line.
    @'
$seen = [bool](Get-Command setuptool -ErrorAction SilentlyContinue)
Add-Content -Path $args[0] -Value "setup ran, scoop package present=$seen"
'@ | Set-Content -Path (Join-Path $mockRepo 'setup.ps1') -Encoding UTF8

    @'
heretool   scoop:heretool
missing    scoop:missingtool       unless:missingtool
bucketed   scoop:extras/bucketpkg  unless:bucketpkg
shareda    scoop:sharedpkg         unless:shareda
sharedb    scoop:sharedpkg         unless:sharedb
faketool   ps:local.ps1            env:A=1  args:--x,$HOME\done.txt  unless:$HOME\done.txt
quiettool  ps:quiet.ps1            args:$HOME\quiet.txt  tty:no  unless:$HOME\quiet.txt
setup      scoop:setuppkg  ps:setup.ps1  args:$HOME\setup.txt  unless:setuptool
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

        # A row with scoop: and ps: runs the script once, after the package is there.
        $setupLog = @(Get-Content (Join-Path $mockHome 'setup.txt'))
        if ($setupLog.Count -ne 1) { Fail "ps: after scoop: ran $($setupLog.Count) times: $($setupLog -join '; ')" }
        if ($setupLog[0] -notmatch 'present=True') { Fail "ps: ran before the scoop package was installed: $($setupLog[0])" }
    } finally {
        $env:PATH = $savedPath
        $env:HOME = $savedHome
        $env:USERPROFILE = $savedUserProfile
        $env:MOCK_BIN = $savedMockBin
        $env:MOCK_BUCKETS = $savedBuckets
        $env:DOTFILES_TEST_ISOLATED = $savedIsolated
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

    Write-Output 'All install checks passed'
} finally {
    Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
