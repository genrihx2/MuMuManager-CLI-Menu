#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

<#
    Pester tests for the self-hosted GitLab update source and the git proxy
    helpers in bootstrap-update.ps1.

    A local mock GitLab API server (tests/mock-gitlab.ps1, TcpListener on
    127.0.0.1) serves tags and raw files. Nothing here touches the network.
#>
$ErrorActionPreference = 'Stop'

Describe 'bootstrap-update.ps1 GitLab source and git proxy' {

    BeforeAll {
        $root = Split-Path -Parent $PSScriptRoot
        $script:bootstrapPath = Join-Path $root 'bootstrap-update.ps1'
        if (-not (Test-Path -LiteralPath $script:bootstrapPath -PathType Leaf)) { throw 'bootstrap-update.ps1 not found' }

        $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:bootstrapPath, [ref]$null, [ref]$errs)
        if ($errs -and $errs.Count) { throw "bootstrap-update.ps1 has syntax errors: $($errs[0].Message)" }

        foreach ($fname in @('Get-GitProxyUrl', 'Get-CurlProxyArgs', 'Get-GitProxyArgs', 'Get-GitLabApiBase', 'Invoke-GitLabApiGet', 'Get-GitLabUpdateBundle', 'Get-FileSha256')) {
            $fn = $ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $fname
                }, $true) | Select-Object -First 1
            if (-not $fn) { throw "$fname function not found in bootstrap-update.ps1" }
            . ([scriptblock]::Create($fn.Extent.Text))
        }

        $script:CurlExe = if (Get-Command curl.exe -ErrorAction SilentlyContinue) { 'curl.exe' } elseif (Get-Command curl -CommandType Application -ErrorAction SilentlyContinue) { 'curl' } else { throw 'curl not found' }
        $script:CurlRetryArgs = @('--retry', '1', '--retry-delay', '1')
        $script:GitProxyUrl = ''
        $script:GitLabToken = ''

        # Fake repository content served by the mock GitLab API.
        $script:repoDir = Join-Path ([IO.Path]::GetTempPath()) ("mumu-mockgl-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $filesDir = Join-Path $script:repoDir 'files'
        New-Item -ItemType Directory -Path $filesDir -Force | Out-Null
        $menuText = "# test menu`n`$scriptVer = '1.2.3'`n"
        [System.IO.File]::WriteAllText((Join-Path $filesDir 'mumu-menu.ps1'), $menuText)
        [System.IO.File]::WriteAllText((Join-Path $filesDir 'notes.txt'), 'ok')
        [System.IO.File]::WriteAllText((Join-Path $filesDir '.version'), 'v1.2.3')
        $h1 = (Get-FileSha256 -Path (Join-Path $filesDir 'mumu-menu.ps1'))
        $h2 = (Get-FileSha256 -Path (Join-Path $filesDir 'notes.txt'))
        $hv = (Get-FileSha256 -Path (Join-Path $filesDir '.version'))
        [System.IO.File]::WriteAllText((Join-Path $filesDir 'update-bundle.sha256'), "$h1  mumu-menu.ps1`n$h2  notes.txt`n$hv  .version`n")
        [System.IO.File]::WriteAllText((Join-Path $script:repoDir 'tags.txt'), "v1.2.3`nv1.2.2`n")

        # Start the mock server with a required token.
        $script:glToken = 'gl-test-token'
        $script:portFile = Join-Path ([IO.Path]::GetTempPath()) ("mumu-mockgl-port-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $exe = if ($PSVersionTable.PSEdition -eq 'Core') { (Get-Process -Id $PID).Path } else { 'powershell.exe' }
        $mockScript = Join-Path $PSScriptRoot 'mock-gitlab.ps1'
        $script:mockProc = Start-Process -FilePath $exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $mockScript, '-RepoDir', $script:repoDir, '-PortFile', $script:portFile, '-Token', $script:glToken, '-Project', 'group/project') -PassThru -WindowStyle Hidden
        $deadline = (Get-Date).AddSeconds(15)
        while (-not (Test-Path -LiteralPath $script:portFile -PathType Leaf) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 100 }
        if (-not (Test-Path -LiteralPath $script:portFile -PathType Leaf)) {
            try { $script:mockProc.Kill() } catch { $null = $_ }
            throw 'mock GitLab server did not start'
        }
        Start-Sleep -Milliseconds 120
        $script:glPort = [int](Get-Content -LiteralPath $script:portFile -Raw).Trim()
        $script:glBase = "http://127.0.0.1:$($script:glPort)"
        $script:bundle = $null
        $script:bundle = Get-GitLabUpdateBundle -Files @('mumu-menu.ps1', 'notes.txt') -BaseUrl $script:glBase -Project 'group/project' -Token $script:glToken -ProxyUrl ''
    }

    AfterAll {
        if ($script:mockProc) { try { $script:mockProc.Kill() } catch { $null = $_ } }
        Remove-Item -LiteralPath $script:repoDir -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $script:portFile -Force -ErrorAction SilentlyContinue
        if ($script:bundle -and $script:bundle.Dir) { Remove-Item -LiteralPath $script:bundle.Dir -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'accepts https URLs and loopback http, rejects remote http' {
        Get-GitLabApiBase -BaseUrl 'https://gitlab.example.com/' | Should -Be 'https://gitlab.example.com'
        Get-GitLabApiBase -BaseUrl 'http://127.0.0.1:8080' | Should -Be 'http://127.0.0.1:8080'
        Get-GitLabApiBase -BaseUrl 'http://localhost:9000' | Should -Be 'http://localhost:9000'
        Get-GitLabApiBase -BaseUrl 'http://gitlab.example.com' | Should -Be ''
        Get-GitLabApiBase -BaseUrl 'ftp://gitlab.example.com' | Should -Be ''
        Get-GitLabApiBase -BaseUrl '' | Should -Be ''
    }

    It 'builds git and curl proxy arguments, rejects bad proxy values' {
        (Get-GitProxyArgs -ProxyUrl 'http://proxy.local:3128') -join ' ' | Should -Be '-c http.proxy=http://proxy.local:3128' # DevSkim: ignore DS137138
        (Get-CurlProxyArgs -ProxyUrl 'socks5://127.0.0.1:1080') -join ' ' | Should -Be '--proxy socks5://127.0.0.1:1080' # DevSkim: ignore DS162092
        (Get-GitProxyArgs -ProxyUrl 'not a proxy') | Should -BeNullOrEmpty
        (Get-CurlProxyArgs -ProxyUrl '') | Should -BeNullOrEmpty
    }

    It 'downloads a verified bundle from the GitLab API' {
        $script:bundle | Should -Not -BeNullOrEmpty
        $script:bundle.Version | Should -Be 'v1.2.3'
        Test-Path -LiteralPath (Join-Path $script:bundle.Dir 'mumu-menu.ps1') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:bundle.Dir 'notes.txt') | Should -BeTrue
    }

    It 'rejects a wrong token' {
        $r = Get-GitLabUpdateBundle -Files @('mumu-menu.ps1', 'notes.txt') -BaseUrl $script:glBase -Project 'group/project' -Token 'wrong' -ProxyUrl ''
        $r | Should -BeNullOrEmpty
    }

    It 'rejects an incomplete bundle' {
        $r = Get-GitLabUpdateBundle -Files @('mumu-menu.ps1', 'missing.txt') -BaseUrl $script:glBase -Project 'group/project' -Token $script:glToken -ProxyUrl ''
        $r | Should -BeNullOrEmpty
    }

    It 'rejects a non-https remote URL without calling the network' {
        $r = Get-GitLabUpdateBundle -Files @('mumu-menu.ps1') -BaseUrl 'http://gitlab.example.com' -Project 'group/project' -Token '' -ProxyUrl '' # DevSkim: ignore DS137138
        $r | Should -BeNullOrEmpty
    }

    It 'bootstrap settings parser accepts the gitlab source' {
        $raw = [System.IO.File]::ReadAllText($script:bootstrapPath)
        $raw | Should -Match "UpdateSource -eq 'gitlab'"
        $raw | Should -Match '\$sj\.GitLabUrl'
        $raw | Should -Match '\$sj\.ProxyUrl'
        $raw | Should -Match "PreferredSource -eq 'gitlab'"
        $raw | Should -Match "https://gitlab\.com"
        $raw | Should -Match 'mumumanager-cli/mumu-manager-cli-menu'
    }
}
