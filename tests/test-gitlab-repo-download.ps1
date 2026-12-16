# PSScriptAnalyzer -Disable PSAvoidGlobalVars
#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

<#
    Pester tests for the GitLab repository download source in the
    [DL] Download repository menu of mumu-menu.ps1.
#>
$ErrorActionPreference = 'Stop'

Describe 'mumu-menu.ps1 GitLab repository download' {

    BeforeAll {
        $root = Split-Path -Parent $PSScriptRoot
        $script:menuPath = Join-Path $root 'mumu-menu.ps1'
        if (-not (Test-Path -LiteralPath $script:menuPath -PathType Leaf)) { throw 'mumu-menu.ps1 not found' }

        $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:menuPath, [ref]$null, [ref]$errs)
        if ($errs -and $errs.Count) { throw "mumu-menu.ps1 has syntax errors: $($errs[0].Message)" }

        foreach ($fname in @('Get-GitLabRepoDownloadSettings', 'Get-GitLabGitAuthEnv', 'Download-Repository')) {
            $fn = $ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $fname
                }, $true) | Select-Object -First 1
            if (-not $fn) { throw "$fname function not found in mumu-menu.ps1" }
            . ([scriptblock]::Create($fn.Extent.Text))
        }

        $script:tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("mumu-glrepodl-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $script:tempRoot -Force | Out-Null
        $script:settingsFile = Join-Path $script:tempRoot 'mumu-ui.settings.json'
    }

    AfterAll {
        Remove-Item -LiteralPath $script:tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'reads GitLab URL, project, token and proxy from the settings file' {
        [System.IO.File]::WriteAllText($script:settingsFile, '{"UpdateSource":"gitlab","GitLabUrl":"https://gitlab.example.com/","GitLabProject":"group/sub/repo","GitLabToken":"tok","ProxyUrl":"http://proxy:3128"}')
        $cfg = Get-GitLabRepoDownloadSettings -SettingsPath $script:settingsFile
        $cfg.BaseUrl | Should -Be 'https://gitlab.example.com'
        $cfg.Project | Should -Be 'group/sub/repo'
        $cfg.Token | Should -Be 'tok'
        $cfg.ProxyUrl | Should -Be 'http://proxy:3128'
    }

    It 'accepts loopback http and rejects remote http, ftp, bad project and bad proxy' {
        [System.IO.File]::WriteAllText($script:settingsFile, '{"GitLabUrl":"http://127.0.0.1:8080","GitLabProject":"a/b","ProxyUrl":"socks5://127.0.0.1:1080"}')
        $ok = Get-GitLabRepoDownloadSettings -SettingsPath $script:settingsFile
        $ok.BaseUrl | Should -Be 'http://127.0.0.1:8080'
        $ok.Project | Should -Be 'a/b'
        $ok.ProxyUrl | Should -Be 'socks5://127.0.0.1:1080'

        [System.IO.File]::WriteAllText($script:settingsFile, '{"GitLabUrl":"http://gitlab.example.com","GitLabProject":"../evil","ProxyUrl":"not a proxy"}')
        $bad = Get-GitLabRepoDownloadSettings -SettingsPath $script:settingsFile
        $bad.BaseUrl | Should -Be ''
        $bad.Project | Should -Be ''
        $bad.ProxyUrl | Should -Be ''
    }

    It 'uses the project GitLab mirror when the file or fields are missing' {
        $cfg = Get-GitLabRepoDownloadSettings -SettingsPath (Join-Path $script:tempRoot 'missing.json')
        $cfg.BaseUrl | Should -Be 'https://gitlab.com'
        $cfg.Project | Should -Be 'mumumanager-cli/mumu-manager-cli-menu'
        $cfg.Token | Should -Be ''
        [System.IO.File]::WriteAllText($script:settingsFile, '{"GitLabUrl":"","GitLabProject":""}')
        $empty = Get-GitLabRepoDownloadSettings -SettingsPath $script:settingsFile
        $empty.BaseUrl | Should -Be 'https://gitlab.com'
        $empty.Project | Should -Be 'mumumanager-cli/mumu-manager-cli-menu'
    }

    It 'passes the token to git through process environment, not the command line' {
        $envVars = Get-GitLabGitAuthEnv -Token 'secret-token'
        $envVars['GIT_CONFIG_COUNT'] | Should -Be '1'
        $envVars['GIT_CONFIG_KEY_0'] | Should -Be 'http.extraHeader'
        $expected = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes('oauth2:secret-token'))
        $envVars['GIT_CONFIG_VALUE_0'] | Should -Be "Authorization: Basic $expected"
        $envVars['GIT_CONFIG_VALUE_0'] | Should -Not -Match 'secret-token'
        (Get-GitLabGitAuthEnv -Token '').Count | Should -Be 0
    }

    It 'Download-Repository offers the GitLab source and uses the shared proxy and auth' {
        $raw = [System.IO.File]::ReadAllText($script:menuPath)
        $start = $raw.IndexOf('function Download-Repository')
        $end = $raw.IndexOf('function Fix-ReleaseEncoding', $start)
        ($start -gt 0 -and $end -gt $start) | Should -BeTrue
        $fn = $raw.Substring($start, $end - $start)
        $fn | Should -Match 'L=GitLab self-hosted'
        $fn | Should -Match 'Get-GitLabRepoDownloadSettings'
        $fn | Should -Match 'Get-GitLabGitAuthEnv'
        $fn | Should -Match 'ls-remote --heads \$cloneBaseUrl'
    }
}

Describe 'Download-Repository [DL] git clone source L with a fake git' {

    BeforeAll {
        $root = Split-Path -Parent $PSScriptRoot
        $script:menuPath = Join-Path $root 'mumu-menu.ps1'
        $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:menuPath, [ref]$null, [ref]$errs)
        if ($errs -and $errs.Count) { throw "mumu-menu.ps1 has syntax errors: $($errs[0].Message)" }
        foreach ($fname in @('Get-GitLabRepoDownloadSettings', 'Get-GitLabGitAuthEnv', 'Download-Repository')) {
            $fn = $ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $fname
                }, $true) | Select-Object -First 1
            if (-not $fn) { throw "$fname function not found in mumu-menu.ps1" }
            . ([scriptblock]::Create($fn.Extent.Text))
        }

        $script:dlRoot = Join-Path ([IO.Path]::GetTempPath()) ("mumu-gldl-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $script:dlRoot -Force | Out-Null
        $script:settingsFile = Join-Path $script:dlRoot 'mumu-ui.settings.json'
        $GitHubRepo = 'genrihx2/MuMuManager-CLI-Menu'
        $GitHubToken = ''
        $global:gitCalls = @()
        $global:gitEnvSnapshots = @()
        $global:readHostQueue = [System.Collections.Generic.Queue[string]]::new()
        $global:readPrompts = @()

        function global:git {
            param([Parameter(ValueFromRemainingArguments = $true)][object[]]$GitArgs)
            $list = @($GitArgs | ForEach-Object { [string]$_ })
            $global:gitCalls += ,$list
            $global:gitEnvSnapshots += @{
                Count = $env:GIT_CONFIG_COUNT
                Key   = $env:GIT_CONFIG_KEY_0
                Value = $env:GIT_CONFIG_VALUE_0
            }
            if ($list -contains 'ls-remote') {
                "1111111111111111111111111111111111111111`trefs/heads/main"
                "2222222222222222222222222222222222222222`trefs/heads/dev"
                return
            }
            if ($list -contains 'clone') {
                $dest = $list[-1]
                New-Item -ItemType Directory -Path $dest -Force | Out-Null
                Set-Content -LiteralPath (Join-Path $dest 'mumu-menu.ps1') -Value '# fake clone' -Encoding UTF8
                return
            }
        }
        function global:Read-Host {
            param([Parameter(Position = 0)][string]$Prompt)
            if ($Prompt) { $global:readPrompts += $Prompt }
            if ($global:readHostQueue.Count -eq 0) { throw "unexpected Read-Host prompt: $Prompt" }
            return $global:readHostQueue.Dequeue()
        }
    }

    AfterAll {
        Remove-Item Function:\git -ErrorAction SilentlyContinue
        Remove-Item Function:\Read-Host -ErrorAction SilentlyContinue
        foreach ($name in @('GIT_CONFIG_COUNT', 'GIT_CONFIG_KEY_0', 'GIT_CONFIG_VALUE_0')) {
            [Environment]::SetEnvironmentVariable($name, $null)
        }
        Remove-Item -LiteralPath $script:dlRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    BeforeEach {
        $global:gitCalls = @()
        $global:gitEnvSnapshots = @()
        $global:readHostQueue.Clear()
        $global:readPrompts = @()
        foreach ($name in @('GIT_CONFIG_COUNT', 'GIT_CONFIG_KEY_0', 'GIT_CONFIG_VALUE_0')) {
            [Environment]::SetEnvironmentVariable($name, $null)
        }
        Remove-Item -LiteralPath $script:settingsFile -Force -ErrorAction SilentlyContinue
        $script:targetDir = Join-Path $script:dlRoot 'target'
        Remove-Item -LiteralPath $script:targetDir -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Path $script:targetDir -Force | Out-Null
        Push-Location $script:dlRoot
    }

    AfterEach {
        Pop-Location
    }

    It 'clones from GitLab with proxy, selected branch and token only in git env' {
        $token = 'secret-token-123'
        [System.IO.File]::WriteAllText($script:settingsFile, '{"UpdateSource":"gitlab","GitLabUrl":"https://gitlab.example.com","GitLabProject":"group/sub/repo","GitLabToken":"' + $token + '","ProxyUrl":"http://proxy:3128"}')
        foreach ($r in @('1', $script:targetDir, 'L', 'dev')) { $global:readHostQueue.Enqueue($r) }

        $out = (Download-Repository 6>&1 | Out-String)

        $cloneUrl = 'https://gitlab.example.com/group/sub/repo.git'
        $proxyArg = 'http.proxy=http://proxy:3128'
        $clonePath = Join-Path $script:targetDir 'repo'

        $global:gitCalls.Count | Should -Be 2
        $lsArgs = $global:gitCalls[0] -join ' '
        $lsArgs | Should -Match '-c http\.proxy=http://proxy:3128'
        $lsArgs | Should -Match 'ls-remote --heads https://gitlab\.example\.com/group/sub/repo\.git'

        $cloneArgs = $global:gitCalls[1] -join ' '
        $cloneArgs | Should -Match '-c http\.proxy=http://proxy:3128'
        $cloneArgs | Should -Match ('clone -b dev ' + [regex]::Escape($cloneUrl) + ' ' + [regex]::Escape($clonePath))
        $global:gitCalls | ForEach-Object { ($_ -join ' ') | Should -Not -Match [regex]::Escape($token) }

        $expected = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes('oauth2:' + $token))
        foreach ($snap in $global:gitEnvSnapshots) {
            $snap.Count | Should -Be '1'
            $snap.Key | Should -Be 'http.extraHeader'
            $snap.Value | Should -Be "Authorization: Basic $expected"
        }
        [Environment]::GetEnvironmentVariable('GIT_CONFIG_COUNT') | Should -BeNullOrEmpty
        [Environment]::GetEnvironmentVariable('GIT_CONFIG_KEY_0') | Should -BeNullOrEmpty
        [Environment]::GetEnvironmentVariable('GIT_CONFIG_VALUE_0') | Should -BeNullOrEmpty

        $out | Should -Match 'dev'
        $out | Should -Match 'main'
        $out | Should -Not -Match [regex]::Escape($token)
        Test-Path -LiteralPath (Join-Path $clonePath 'mumu-menu.ps1') | Should -BeTrue
    }

    It 'stops before git when the GitLab URL is missing or not https' {
        [System.IO.File]::WriteAllText($script:settingsFile, '{"GitLabUrl":"http://gitlab.example.com","GitLabProject":"group/repo"}') # DevSkim: ignore DS137138
        foreach ($r in @('1', $script:targetDir, 'L')) { $global:readHostQueue.Enqueue($r) }
        $out = (Download-Repository 6>&1 | Out-String)
        $out | Should -Match 'GitLab URL is missing or not https'
        $global:gitCalls.Count | Should -Be 0
    }

    It 'stops before git when the GitLab project is missing or invalid' {
        [System.IO.File]::WriteAllText($script:settingsFile, '{"GitLabUrl":"https://gitlab.example.com","GitLabProject":"../evil"}')
        foreach ($r in @('1', $script:targetDir, 'L')) { $global:readHostQueue.Enqueue($r) }
        $out = (Download-Repository 6>&1 | Out-String)
        $out | Should -Match 'GitLab project is not set'
        $global:gitCalls.Count | Should -Be 0
    }
}
