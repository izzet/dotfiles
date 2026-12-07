# Shared setup for the tests in this folder. Dot-source it from a test:
#   . (Join-Path $PSScriptRoot 'helpers.ps1')
# It moves to the repository root, sets $repo, $tempRoot (remove it in a finally
# block) and $psExe, and defines Fail, Have-Tool, Invoke-Cmd and
# Assert-PowerShellSyntax. Tools that are missing are skipped locally and are an
# error when CI=true.
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent $PSScriptRoot
Set-Location $repo

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("dotfiles-test-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tempRoot | Out-Null

$psCmd = Get-Command pwsh -ErrorAction SilentlyContinue
if (-not $psCmd) { $psCmd = Get-Command powershell }
$psExe = $psCmd.Source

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

function Invoke-Cmd([string]$Exe, [string[]]$CmdArgs, [string]$InputText = $null) {
    $global:LASTEXITCODE = 0
    if ($null -ne $InputText) {
        $out = ($InputText | & $Exe @CmdArgs | Out-String)
    } else {
        $out = (& $Exe @CmdArgs | Out-String)
    }
    return [pscustomobject]@{
        ExitCode = $LASTEXITCODE
        Output   = $out.Trim()
    }
}

# Fail if any of these files (paths relative to the repository) does not parse.
function Assert-PowerShellSyntax([string[]]$Paths) {
    foreach ($script in $Paths) {
        $tokens = $null
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $repo $script), [ref]$tokens, [ref]$errors)
        if ($errors.Count -gt 0) {
            Fail "syntax errors in ${script}: $($errors[0].Message)"
        }
    }
}
