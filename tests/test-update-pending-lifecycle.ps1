#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

<#
    Pester tests for the .update-pending marker lifecycle.

    1. The marker is written in the update completion paths of mumu-menu.ps1
       and bootstrap-update.ps1, after the .version marker is advanced.
    2. mumu-ui.ps1 clears the marker only in the window ContentRendered
       handler, not in Add_Loaded and not at UI restart.
    3. mumu-ui.cmd runs `mumu-menu.ps1 -Rollback` and deletes the marker when
       the marker is still present at launch.

    Run from the repo root:
      powershell.exe -NoProfile -STA -Command "Invoke-Pester -Path 'tests/test-update-pending-lifecycle.ps1' -Output Normal"
#>
$ErrorActionPreference = 'Stop'

Describe '.update-pending marker lifecycle' {

    BeforeAll {
        $root = if ($PSScriptRoot) { Split-Path -Parent $PSScriptRoot } else { (Get-Location).Path }
        $script:menuPath = Join-Path $root 'mumu-menu.ps1'
        $script:uiPath = Join-Path $root 'mumu-ui.ps1'
        $script:bootPath = Join-Path $root 'bootstrap-update.ps1'
        $script:cmdPath = Join-Path $root 'mumu-ui.cmd'
        foreach ($p in @($script:menuPath, $script:uiPath, $script:bootPath, $script:cmdPath)) {
            if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "Not found: $p" }
        }
        $script:menuText = Get-Content -LiteralPath $script:menuPath -Raw
        $script:uiText = Get-Content -LiteralPath $script:uiPath -Raw
        $script:bootText = Get-Content -LiteralPath $script:bootPath -Raw
        $script:cmdText = Get-Content -LiteralPath $script:cmdPath -Raw

        $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:uiPath, [ref]$null, [ref]$errs)
        if ($errs -and $errs.Count) { throw "mumu-ui.ps1 has syntax errors: $($errs[0].Message)" }

        $call = $ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
            $node.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
            $node.Member.Value -eq 'Add_ContentRendered' -and
            $node.Expression.Extent.Text -eq '$window'
        }, $true) | Select-Object -First 1
        if (-not $call -or -not $call.Arguments -or $call.Arguments.Count -lt 1) {
            throw 'Add_ContentRendered handler for $window not found in mumu-ui.ps1'
        }
        $script:contentRendered = $call.Arguments[0].ScriptBlock.Extent.Text
    }

    It 'writes the marker after .version in the mumu-menu.ps1 update success path' {
        $verAt = $script:menuText.IndexOf('[System.IO.File]::WriteAllText($VersionFile, $tag,')
        $markerAt = $script:menuText.IndexOf("WriteAllText((Join-Path `$ScriptDir '.update-pending'), `$tag")
        $integrityAt = $script:menuText.IndexOf('$ic = Test-PostUpdateIntegrity')
        $verAt | Should -BeGreaterThan -1
        $markerAt | Should -BeGreaterThan $verAt
        $markerAt | Should -BeLessThan $integrityAt
    }

    It 'removes the marker when the integrity auto-rollback succeeds' {
        $m = [regex]::Match($script:menuText, 'if \(\$ar\.RolledBack\) \{.*?Remove-Item -LiteralPath \(Join-Path \$ScriptDir ''\.update-pending''\).*?\}')
        $m.Success | Should -Be $true
    }

    It 'writes the marker in every bootstrap-update.ps1 success path after .version' {
        foreach ($tag in @('layeroTag', 'gitlabTag', 'gitflicTag', 'remoteTag')) {
            $verPattern = "WriteAllText\((?:\`$versionPath|\`$versionFile), \`$$tag,"
            $markerPattern = "WriteAllText\(\(Join-Path \`$TargetDir '\.update-pending'\), \`$$tag,"
            $ver = [regex]::Match($script:bootText, $verPattern)
            $marker = [regex]::Match($script:bootText, $markerPattern)
            $ver.Success | Should -Be $true -Because "missing .version write for $tag"
            $marker.Success | Should -Be $true -Because "missing marker write for $tag"
            $marker.Index | Should -BeGreaterThan $ver.Index
        }
    }

    It 'does not clear the marker in Add_Loaded' {
        $loaded = [regex]::Match($script:uiText, '\$window\.Add_Loaded\(\{([\s\S]*?)\n\s*\}\)')
        $loaded.Success | Should -Be $true
        $loaded.Groups[1].Value | Should -Not -Match 'update-pending'
    }

    It 'does not write the marker at the UI restart' {
        $script:uiText | Should -Not -Match "WriteAllText\(\(Join-Path \`$PSScriptRoot '\.update-pending'\)"
    }

    It 'clears the marker in the real ContentRendered handler' {
        $script:contentRendered | Should -Match "Remove-Item -LiteralPath \(Join-Path \`$PSScriptRoot '\.update-pending'\)"
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("mumu-pending-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        try {
            $markerPath = Join-Path $tmp '.update-pending'
            [System.IO.File]::WriteAllText($markerPath, 'v10.4.195')
            $code = $script:contentRendered.Replace(
                "Join-Path `$PSScriptRoot '.update-pending'",
                "'" + $markerPath.Replace("'", "''") + "'")
            function Write-UiError { param($m) }
            $body = $code.Trim()
            if ($body.StartsWith('{') -and $body.EndsWith('}')) { $body = $body.Substring(1, $body.Length - 2) }
            try { & ([scriptblock]::Create($body)) } finally { Remove-Item Function:\Write-UiError -ErrorAction SilentlyContinue }
            Test-Path -LiteralPath $markerPath | Should -Be $false
        } finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'mumu-ui.cmd rolls back and deletes the marker when it is left behind' {
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("mumu-cmd-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        try {
            Copy-Item -LiteralPath $script:cmdPath -Destination (Join-Path $tmp 'mumu-ui.cmd') -Force
            [System.IO.File]::WriteAllText((Join-Path $tmp 'mumu-ui.ps1'), "Set-Content -LiteralPath (Join-Path `$PSScriptRoot 'ui-ran') -Value 'yes'")
            $stub = @'
param([switch]$Rollback)
if ($Rollback) { Set-Content -LiteralPath (Join-Path $PSScriptRoot 'rollback-ran') -Value 'yes' }
'@
            [System.IO.File]::WriteAllText((Join-Path $tmp 'mumu-menu.ps1'), $stub)
            [System.IO.File]::WriteAllText((Join-Path $tmp '.update-pending'), 'v10.4.195')

            $cmdFile = Join-Path $tmp 'mumu-ui.cmd'
            $p = Start-Process -FilePath 'cmd.exe' -ArgumentList "/c `"$cmdFile`"" -WorkingDirectory $tmp -WindowStyle Hidden -Wait -PassThru
            $p.ExitCode | Should -Be 0

            Test-Path -LiteralPath (Join-Path $tmp '.update-pending') | Should -Be $false
            Test-Path -LiteralPath (Join-Path $tmp 'rollback-ran') | Should -Be $true
            Test-Path -LiteralPath (Join-Path $tmp 'ui-ran') | Should -Be $true

            Remove-Item -LiteralPath (Join-Path $tmp 'rollback-ran') -Force -ErrorAction SilentlyContinue
            $p = Start-Process -FilePath 'cmd.exe' -ArgumentList "/c `"$cmdFile`"" -WorkingDirectory $tmp -WindowStyle Hidden -Wait -PassThru
            $p.ExitCode | Should -Be 0
            Test-Path -LiteralPath (Join-Path $tmp 'rollback-ran') | Should -Be $false
        } finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
