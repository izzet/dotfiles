# Checks agent-statusline.cmd under Git Bash and that Windows prints the same
# status line as Linux (tests/statusline.golden, also checked by statusline.sh).
# Installs nothing.
. (Join-Path $PSScriptRoot 'helpers.ps1')

try {
    Write-Output '== PowerShell syntax'
    Assert-PowerShellSyntax @('tests/statusline.ps1')

    Write-Output '== agent-statusline.cmd via Git Bash'
    $gitBash = @(
        "$env:ProgramFiles\Git\bin\bash.exe",
        "${env:ProgramFiles(x86)}\Git\bin\bash.exe",
        "$env:LocalAppData\Programs\Git\bin\bash.exe",
        "$env:USERPROFILE\scoop\apps\git\current\bin\bash.exe"
    ) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    if ($gitBash) {
        $slDir = Join-Path $tempRoot 'sl-bin'
        New-Item -ItemType Directory -Path $slDir | Out-Null
        $cmdWrap = Join-Path $slDir 'agent-statusline.cmd'
        Copy-Item (Join-Path $repo 'home\private_dot_local\bin\agent-statusline.cmd') $slDir
        Copy-Item (Join-Path $repo 'home\private_dot_local\bin\executable_agent-statusline') (Join-Path $slDir 'agent-statusline')

        $slClaudeHome = Join-Path $tempRoot 'sl-claude'
        New-Item -ItemType Directory -Path (Join-Path $slClaudeHome '.claude') | Out-Null
        @'
{
  "effortLevel": "high",
  "modelSettings": {
    "claude-sonnet-5": {
      "effortLevel": "medium"
    }
  }
}
'@ | Set-Content (Join-Path $slClaudeHome '.claude\settings.json') -Encoding UTF8
        $slTranscript = Join-Path $slClaudeHome 'transcript.jsonl'
        '{"type":"user","message":{"content":"<local-command-stdout>Set model to `Opus 5.5` and saved as your default for new sessions with `low` effort</local-command-stdout>"}}' |
            Set-Content $slTranscript -Encoding UTF8

        $savedNoColor = $env:NO_COLOR
        $savedHome = $env:HOME
        $savedEffort = $env:CLAUDE_CODE_EFFORT_LEVEL
        $savedOutEnc = [Console]::OutputEncoding
        try {
            $env:NO_COLOR = '1'
            [Console]::OutputEncoding = [System.Text.Encoding]::UTF8

            $env:HOME = 'C:\Users\testuser'
            $res = Invoke-Cmd 'cmd' @('/c', "`"$cmdWrap`"") '{"model":{"display_name":"Sonnet 4.6"},"workspace":{"current_dir":"C:\\Users\\testuser\\projects\\app"},"context_window":{"used_percentage":24.6},"rate_limits":{"five_hour":{"used_percentage":12},"seven_day":{"used_percentage":34}},"cost":{"total_cost_usd":0.145,"total_lines_added":10,"total_lines_removed":2}}'
            if ($res.ExitCode -ne 0 -or $res.Output -ne 'Sonnet 4.6 · ~/p/app · +10/-2 · ctx 25% · 5h 12% · 7d 34% · $0.14') {
                Fail "claude basic statusline mismatch: $($res.Output)"
            }

            $res = Invoke-Cmd 'cmd' @('/c', "`"$cmdWrap`"") '{"model":{"display_name":"Sonnet 4.6"},"workspace":{"current_dir":"D:\\work\\app"},"cost":{"total_cost_usd":0.1}}'
            if ($res.ExitCode -ne 0 -or $res.Output -ne 'Sonnet 4.6 · D:/w/app · $0.10') {
                Fail "windows drive statusline mismatch: $($res.Output)"
            }

            $res = Invoke-Cmd 'cmd' @('/c', "`"$cmdWrap`"") '{"model":{"display_name":"Gemini 4 Hydrogen","effort":"medium"},"cycle_mode":"auto","workspace":{"current_dir":"C:\\Users\\testuser\\projects\\app"},"vcs":{"branch":"main","dirty":true},"context_window":{"used_percentage":14.2},"quota":{"gemini-5h":{"remaining_fraction":0.94},"gemini-weekly":{"remaining_fraction":0.90}},"sandbox":{"enabled":true},"subagents":[{"id":"a1"},{"id":"a2"}],"task_count":1,"cost":{"total_usd":0.4213}}'
            if ($res.ExitCode -ne 0 -or $res.Output -ne 'Gemini 4 Hydrogen (medium) · auto · ~/p/app · main* · ctx 14% · 5h 6% · 7d 10% · sandbox · 2 sub · 1 tasks · $0.42') {
                Fail "agy statusline mismatch: $($res.Output)"
            }

            $env:HOME = $slClaudeHome
            $projDir = (Join-Path $slClaudeHome 'proj').Replace('\', '\\')
            $res = Invoke-Cmd 'cmd' @('/c', "`"$cmdWrap`"") "{`"model`":{`"id`":`"claude-sonnet-5`",`"display_name`":`"Sonnet 5`"},`"workspace`":{`"current_dir`":`"$projDir`"},`"cost`":{`"total_cost_usd`":0.1}}"
            if ($res.ExitCode -ne 0 -or $res.Output -ne 'Sonnet 5 (medium) · ~/proj · $0.10') {
                Fail "claude modelSettings effort mismatch: $($res.Output)"
            }

            $res = Invoke-Cmd 'cmd' @('/c', "`"$cmdWrap`"") "{`"model`":{`"id`":`"claude-opus-5-5`",`"display_name`":`"Opus 5.5`"},`"workspace`":{`"current_dir`":`"$projDir`"},`"cost`":{`"total_cost_usd`":0.1}}"
            if ($res.ExitCode -ne 0 -or $res.Output -ne 'Opus 5.5 (high) · ~/proj · $0.10') {
                Fail "claude effortLevel fallback mismatch: $($res.Output)"
            }

            $trJson = $slTranscript.Replace('\', '\\')
            $res = Invoke-Cmd 'cmd' @('/c', "`"$cmdWrap`"") "{`"model`":{`"id`":`"claude-opus-5-5`",`"display_name`":`"Opus 5.5`"},`"transcript_path`":`"$trJson`",`"workspace`":{`"current_dir`":`"$projDir`"},`"cost`":{`"total_cost_usd`":0.1}}"
            if ($res.ExitCode -ne 0 -or $res.Output -ne 'Opus 5.5 (low) · ~/proj · $0.10') {
                Fail "claude transcript effort mismatch: $($res.Output)"
            }

            $env:CLAUDE_CODE_EFFORT_LEVEL = 'max'
            $res = Invoke-Cmd 'cmd' @('/c', "`"$cmdWrap`"") "{`"model`":{`"id`":`"claude-opus-5-5`",`"display_name`":`"Opus 5.5`"},`"workspace`":{`"current_dir`":`"$projDir`"},`"cost`":{`"total_cost_usd`":0.1}}"
            if ($res.ExitCode -ne 0 -or $res.Output -ne 'Opus 5.5 (max) · ~/proj · $0.10') {
                Fail "claude env effort mismatch: $($res.Output)"
            }
        } finally {
            [Console]::OutputEncoding = $savedOutEnc
            $env:NO_COLOR = $savedNoColor
            $env:HOME = $savedHome
            $env:CLAUDE_CODE_EFFORT_LEVEL = $savedEffort
        }

        # Claude, Antigravity and every platform must render the same status line:
        # statusline.sh checks the same golden file on Linux. The fixture lives outside
        # %TEMP% because MSYS shows that as /tmp, which changes a $PWD fallback.
        Write-Output '== agent-statusline output matches tests/statusline.golden'
        $golden = ((Get-Content (Join-Path $repo 'tests\statusline.golden') -Raw) -replace "`r`n", "`n").TrimEnd()
        $runner = (Join-Path $repo 'tests\statusline.sh').Replace('\', '/')
        $caseWork = Join-Path $env:USERPROFILE ".dotfiles-statusline-test-$([guid]::NewGuid().ToString('N'))"
        try {
            foreach ($variant in @(
                @{ Mode = 'winbash'; Launcher = '' },
                @{ Mode = 'wincmd'; Launcher = $cmdWrap.Replace('\', '/') }
            )) {
                $global:LASTEXITCODE = 0
                $actual = ((& $gitBash $runner render (Join-Path $slDir 'agent-statusline').Replace('\', '/') $caseWork.Replace('\', '/') $variant.Mode $variant.Launcher 2>&1 | Out-String) -replace "`r`n", "`n").TrimEnd()
                if ($actual -ne $golden) {
                    $actualFile = Join-Path $tempRoot "statusline-$($variant.Mode).out"
                    Set-Content -Path $actualFile -Value $actual -Encoding ASCII
                    Fail "statusline output ($($variant.Mode)) differs from tests/statusline.golden; compare with $actualFile"
                }
            }
        } finally {
            if (Test-Path $caseWork) { Remove-Item -LiteralPath $caseWork -Recurse -Force -ErrorAction SilentlyContinue }
        }
    } elseif ($env:CI -eq 'true') {
        Fail 'Git Bash is required in CI'
    } else {
        Write-Output 'skip: no Git Bash'
    }

    Write-Output 'All statusline checks passed'
} finally {
    Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
