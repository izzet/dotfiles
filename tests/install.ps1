# Checks install.ps1, installers/node.ps1 and installers/rust.ps1 against mocked
# scoop, fnm, rustup-init and PowerShell installers. Installs nothing.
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

    Write-Output '== rustup already installed is detected as present'
    $rustPresBin = Join-Path $tempRoot 'rust-present-bin'
    $rustPresHome = Join-Path $tempRoot 'rust-present-home'
    New-Item -ItemType Directory -Path $rustPresBin, $rustPresHome | Out-Null
    '@echo off' + "`r`n" + 'exit /b 0' | Set-Content -Path (Join-Path $rustPresBin 'rustup.cmd') -Encoding ASCII
    $savedPath = $env:PATH
    $savedHome = $env:HOME
    $savedUserProfile = $env:USERPROFILE
    $savedIsolated = $env:DOTFILES_TEST_ISOLATED
    try {
        $env:HOME = $rustPresHome
        $env:USERPROFILE = $rustPresHome
        $env:DOTFILES_TEST_ISOLATED = '1'
        $env:PATH = "$rustPresBin;$env:SystemRoot\System32;$env:SystemRoot"
        $rustPresOut = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'install.ps1') --dry-run --tags=rust) -join "`n"
        if ($LASTEXITCODE -ne 0) { Fail 'rust dry run failed' }
        if ($rustPresOut -notmatch 'present: rustup') { Fail "rustup not detected: $rustPresOut" }
        if ($rustPresOut -match 'would run installer: installers/rust.ps1') { Fail "rust installer scheduled despite rustup: $rustPresOut" }
    } finally {
        $env:PATH = $savedPath
        $env:HOME = $savedHome
        $env:USERPROFILE = $savedUserProfile
        $env:DOTFILES_TEST_ISOLATED = $savedIsolated
    }
    Write-Output '== cloud tools: installed ones are present, missing ones come from scoop'
    $cloudBin = Join-Path $tempRoot 'cloud-bin'
    $cloudEmpty = Join-Path $tempRoot 'cloud-empty'
    $cloudHome = Join-Path $tempRoot 'cloud-home'
    New-Item -ItemType Directory -Path $cloudBin, $cloudEmpty, $cloudHome | Out-Null
    foreach ($c in 'hcloud', 'age', 'cloudflared') {
        '@echo off' + "`r`n" + 'exit /b 0' | Set-Content -Path (Join-Path $cloudBin "$c.cmd") -Encoding ASCII
    }
    $savedPath = $env:PATH
    $savedHome = $env:HOME
    $savedUserProfile = $env:USERPROFILE
    $savedIsolated = $env:DOTFILES_TEST_ISOLATED
    try {
        $env:HOME = $cloudHome
        $env:USERPROFILE = $cloudHome
        $env:DOTFILES_TEST_ISOLATED = '1'
        $env:PATH = "$cloudBin;$env:SystemRoot\System32;$env:SystemRoot"
        $cloudOut = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'install.ps1') --dry-run --tags=cloud) -join "`n"
        if ($LASTEXITCODE -ne 0) { Fail 'cloud dry run failed' }
        foreach ($c in 'hcloud', 'age', 'cloudflared') {
            if ($cloudOut -notmatch "present: $c") { Fail "$c not detected: $cloudOut" }
        }
        if ($cloudOut -match 'would run: scoop install (extras/age|hcloud|cloudflared)\b') { Fail "scoop install planned despite the tools: $cloudOut" }

        $env:PATH = "$cloudEmpty;$env:SystemRoot\System32;$env:SystemRoot"
        $cloudOut = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'install.ps1') --dry-run --tags=cloud) -join "`n"
        if ($LASTEXITCODE -ne 0) { Fail 'cloud dry run without the tools failed' }
        foreach ($p in 'extras/age', 'hcloud', 'cloudflared') {
            if ($cloudOut -notmatch "would run: scoop install $([regex]::Escape($p))\b") { Fail "$p not planned for scoop: $cloudOut" }
        }
        if ($cloudOut -notmatch 'would ensure scoop bucket: extras') { Fail "extras bucket not planned: $cloudOut" }
        if ($cloudOut -match 'installers/(hcloud|cloudflared)\.sh') { Fail "a Linux script is planned on Windows: $cloudOut" }
    } finally {
        $env:PATH = $savedPath
        $env:HOME = $savedHome
        $env:USERPROFILE = $savedUserProfile
        $env:DOTFILES_TEST_ISOLATED = $savedIsolated
    }
    Write-Output '== rust.ps1 passes its arguments to rustup-init and its exit code back'
    Assert-PowerShellSyntax @('installers/rust.ps1')
    $rustBin = Join-Path $tempRoot 'rust-bin'
    $rustArgs = Join-Path $tempRoot 'rust-args.txt'
    New-Item -ItemType Directory -Path $rustBin | Out-Null
    $rustInit = Join-Path $rustBin 'rustup-init.cmd'
    '@echo off' + "`r`n" + 'echo %*> "%MOCK_ARGS%"' + "`r`n" + 'exit /b %MOCK_EXIT%' | Set-Content -Path $rustInit -Encoding ASCII
    $savedRustInit = $env:RUSTUP_INIT
    try {
        $env:RUSTUP_INIT = $rustInit
        $env:MOCK_ARGS = $rustArgs
        $env:MOCK_EXIT = '0'
        & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'installers\rust.ps1') -y -c rust-analyzer *> $null
        if ($LASTEXITCODE -ne 0) { Fail "rust.ps1 failed (exit $LASTEXITCODE)" }
        $seen = (Get-Content $rustArgs -Raw).Trim()
        if ($seen -ne '-y -c rust-analyzer') { Fail "rustup-init got: $seen" }

        $env:MOCK_EXIT = '3'
        & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'installers\rust.ps1') -y *> $null
        if ($LASTEXITCODE -ne 3) { Fail "rust.ps1 hid rustup-init's exit code: $LASTEXITCODE" }
    } finally {
        $env:RUSTUP_INIT = $savedRustInit
        $env:MOCK_ARGS = $null
        $env:MOCK_EXIT = $null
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
