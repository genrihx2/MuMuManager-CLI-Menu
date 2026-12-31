#requires -Version 5.1
<#
    Regression guard for stale control references in mumu-ui.ps1.

    A control variable that is used but never created (for example the old
    $cbTheme after the light theme was removed) throws at runtime and can
    crash a window. This test reads mumu-ui.ps1 without running it, parses
    it with the PowerShell AST and fails when a variable is used but is never
    assigned, declared as a parameter or used as a foreach loop variable.
#>
$ErrorActionPreference = 'Stop'

Describe 'mumu-ui.ps1 control variables' {

    BeforeAll {
        $candidates = @()
        if ($PSScriptRoot) { $candidates += (Join-Path (Split-Path -Parent $PSScriptRoot) 'mumu-ui.ps1') }
        $candidates += (Join-Path (Get-Location).Path 'mumu-ui.ps1')

        $script:uiPath = $null
        foreach ($cand in $candidates) {
            if ($cand -and (Test-Path -LiteralPath $cand)) {
                $script:uiPath = (Resolve-Path -LiteralPath $cand).Path
                break
            }
        }
        if (-not $script:uiPath) { throw 'mumu-ui.ps1 not found' }

        $errs = $null
        $script:uiAst = [System.Management.Automation.Language.Parser]::ParseFile($script:uiPath, [ref]$null, [ref]$errs)
        if ($errs -and $errs.Count) { throw "mumu-ui.ps1 has syntax errors: $($errs[0].Message)" }

        function Get-UiUndefinedVariable {
            param([System.Management.Automation.Language.Ast]$Ast)

            $assigned = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)

            $getTarget = {
                param($node)
                if ($node -is [System.Management.Automation.Language.ConvertExpressionAst] -or
                    $node -is [System.Management.Automation.Language.AttributedExpressionAst]) {
                    return @($node.Child)
                }
                if ($node -is [System.Management.Automation.Language.ParenExpressionAst]) {
                    return @($node.Pipeline)
                }
                if ($node -is [System.Management.Automation.Language.ArrayLiteralAst]) {
                    $list = @()
                    foreach ($el in $node.Elements) { $list += & $getTarget $el }
                    return $list
                }
                return @($node)
            }

            foreach ($a in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)) {
                foreach ($target in & $getTarget $a.Left) {
                    if ($target -is [System.Management.Automation.Language.VariableExpressionAst]) {
                        [void]$assigned.Add($target.VariablePath.UserPath)
                    }
                }
            }
            foreach ($p in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ParameterAst] }, $true)) {
                [void]$assigned.Add($p.Name.VariablePath.UserPath)
            }
            foreach ($f in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ForEachStatementAst] }, $true)) {
                [void]$assigned.Add($f.Variable.VariablePath.UserPath)
            }

            $automatic = @('_', 'PSItem', 'null', 'true', 'false', 'args', 'input', 'Matches', 'foreach', 'switch',
                'Error', 'Host', 'PSScriptRoot', 'PSCommandPath', 'MyInvocation', 'PSBoundParameters', 'PSCmdlet',
                'LASTEXITCODE', 'this')

            $found = @{}
            foreach ($v in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true)) {
                $name = $v.VariablePath.UserPath
                if ($name -match '^(env|global|using|function|variable):') { continue }
                $base = $name -replace '^(script|local|private):', ''
                if ($automatic -contains $base) { continue }
                if ($assigned.Contains($name)) { continue }
                if ($name -notmatch ':' -and ($assigned.Contains("script:$name") -or $assigned.Contains("local:$name"))) { continue }
                if (-not $found.ContainsKey($name)) { $found[$name] = @() }
                $found[$name] += $v.Extent.StartLineNumber
            }

            return @($found.Keys | Sort-Object | ForEach-Object { "$_ (line $($found[$_] -join ', '))" })
        }
    }

    It 'uses no control variable that is never created' {
        # Self-check: the scanner must flag a stale member assignment like the
        # old $cbTheme.Style line, otherwise this guard could pass by mistake.
        $sampleTokens = $null
        $sampleErrors = $null
        $sampleAst = [System.Management.Automation.Language.Parser]::ParseInput('$cbTheme.Style = $null', [ref]$sampleTokens, [ref]$sampleErrors)
        $sampleFound = @(Get-UiUndefinedVariable -Ast $sampleAst)
        ($sampleFound -join '; ') | Should -Match '^cbTheme \(line 1\)'

        $found = @(Get-UiUndefinedVariable -Ast $script:uiAst)
        ($found -join '; ') | Should -BeNullOrEmpty -Because "mumu-ui.ps1 must create every variable it uses: $($found -join '; ')"
    }
}
