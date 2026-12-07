# Compiles tests/latex/sample.tex to a PDF with the LaTeX the latex tag installs:
# latexmk with MiKTeX (and Perl, which latexmk needs), or tectonic. It needs the
# tag installed and, with MiKTeX, a network for the packages it fetches.
. (Join-Path $PSScriptRoot 'helpers.ps1')

# Run a command in $dir, killing it if it takes too long: a MiKTeX that wants to
# ask before installing a package would wait forever.
function Invoke-Timed([string]$Exe, [string[]]$CmdArgs, [string]$Dir, [int]$Seconds = 900) {
    $proc = Start-Process -FilePath $Exe -ArgumentList $CmdArgs -WorkingDirectory $Dir -NoNewWindow -PassThru `
        -RedirectStandardOutput (Join-Path $Dir 'build.out') -RedirectStandardError (Join-Path $Dir 'build.err')
    if (-not $proc.WaitForExit($Seconds * 1000)) {
        $proc.Kill($true)
        Fail "$Exe timed out after $Seconds s (waiting on a prompt?)"
    }
    return $proc.ExitCode
}

try {
    Write-Output '== PowerShell syntax'
    Assert-PowerShellSyntax @('tests/latex.ps1')

    Write-Output '== sample.tex compiles to a PDF'
    $work = Join-Path $tempRoot 'latex'
    New-Item -ItemType Directory -Path $work | Out-Null
    Copy-Item (Join-Path $repo 'tests\latex\*') $work

    $hasLatexmk = (Get-Command latexmk -ErrorAction SilentlyContinue) -and (Get-Command pdflatex -ErrorAction SilentlyContinue)
    if ($hasLatexmk) {
        $engine = 'latexmk'
        $code = Invoke-Timed 'latexmk' @('-pdf', '-interaction=nonstopmode', '-halt-on-error', 'sample.tex') $work
        if ($code -ne 0) {
            Get-Content (Join-Path $work 'build.out'), (Join-Path $work 'build.err') -Tail 30 -ErrorAction SilentlyContinue | ForEach-Object { [Console]::Error.WriteLine($_) }
            Fail "latexmk failed (exit $code); without Perl on PATH it cannot start"
        }
        $log = Get-Content (Join-Path $work 'sample.log') -Raw
        if ($log -match 'Citation .* undefined') { Fail 'citation unresolved after the last pass' }
        if ($log -match 'Reference .* undefined') { Fail 'reference unresolved after the last pass' }
    } elseif (Have-Tool 'tectonic') {
        $engine = 'tectonic'
        $code = Invoke-Timed 'tectonic' @('-X', 'compile', 'sample.tex') $work
        if ($code -ne 0) { Fail "tectonic failed (exit $code)" }
    } else {
        return
    }

    $pdf = Join-Path $work 'sample.pdf'
    if (-not (Test-Path $pdf) -or (Get-Item $pdf).Length -eq 0) { Fail "$engine produced no sample.pdf" }
    $head = [System.Text.Encoding]::ASCII.GetString([System.IO.File]::ReadAllBytes($pdf)[0..3])
    if ($head -ne '%PDF') { Fail 'sample.pdf is not a PDF' }
    Write-Output "compiled with $engine"

    Write-Output 'All latex checks passed'
} finally {
    Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
