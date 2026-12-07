# Install Rust with rustup, into ~\.rustup and ~\.cargo as on Linux. The
# arguments go to rustup-init, so packages.txt chooses the options. install.ps1
# only runs this when rustup is missing.
$ErrorActionPreference = 'Stop'

# The default MSVC target links with the Visual C++ build tools. Say so now
# rather than at the first cargo build, but do not stop: the GNU target works
# without them.
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$msvc = if (Test-Path $vswhere) {
    (& $vswhere -products '*' -latest -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Out-String).Trim()
}
if (-not $msvc) {
    Write-Warning ('The Visual C++ build tools were not found, and cargo needs them to link. Install them with: ' +
        'winget install Microsoft.VisualStudio.2022.BuildTools --override "--wait --passive --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"')
}

# RUSTUP_INIT names an existing rustup-init.exe to use instead of downloading one.
$init = $env:RUSTUP_INIT
$downloaded = $false
if (-not $init) {
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'aarch64' } else { 'x86_64' }
    $init = Join-Path ([IO.Path]::GetTempPath()) "rustup-init-$([guid]::NewGuid().ToString('N')).exe"
    $downloaded = $true
    Invoke-WebRequest -Uri "https://win.rustup.rs/$arch" -OutFile $init
}

try {
    & $init @args
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} finally {
    if ($downloaded) { Remove-Item -Path $init -Force -ErrorAction SilentlyContinue }
}

# Put cargo on the User PATH, for GUI apps and agents that do not run the
# PowerShell profile. rustup would do this itself without --no-modify-path.
if ($env:DOTFILES_NO_PATH_UPDATE -ne '1') {
    $cargoBin = Join-Path $env:USERPROFILE '.cargo\bin'
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = if ($userPath) { @($userPath -split ';' | Where-Object { $_ }) } else { @() }
    if ($parts -notcontains $cargoBin) {
        [Environment]::SetEnvironmentVariable('Path', (($parts + $cargoBin) -join ';'), 'User')
    }
}
