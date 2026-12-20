#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

<#
    Pester tests for the layero.ru update source.

    A loopback TcpListener serves the built static-site file set (the same
    layout scripts/build-layero.mjs puts into dist/). Nothing here touches
    the network.
#>
$ErrorActionPreference = 'Stop'

Describe 'bootstrap-update.ps1 Layero source' {

    BeforeAll {
        $root = Split-Path -Parent $PSScriptRoot
        $script:bootstrapPath = Join-Path $root 'bootstrap-update.ps1'
        if (-not (Test-Path -LiteralPath $script:bootstrapPath -PathType Leaf)) { throw 'bootstrap-update.ps1 not found' }

        $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:bootstrapPath, [ref]$null, [ref]$errs)
        if ($errs -and $errs.Count) { throw "bootstrap-update.ps1 has syntax errors: $($errs[0].Message)" }

        foreach ($fname in @('Get-LayeroBaseUrl', 'Get-LayeroUpdateBundle', 'Get-FileSha256')) {
            $fn = $ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $fname
                }, $true) | Select-Object -First 1
            if (-not $fn) { throw "$fname function not found in bootstrap-update.ps1" }
            . ([scriptblock]::Create($fn.Extent.Text))
        }

        $script:CurlExe = if (Get-Command curl.exe -ErrorAction SilentlyContinue) { 'curl.exe' } elseif (Get-Command curl -CommandType Application -ErrorAction SilentlyContinue) { 'curl' } else { throw 'curl not found' }
        $script:CurlRetryArgs = @('--retry', '1', '--retry-delay', '1')
        $script:LayeroBaseUrl = 'https://mumumanager-cli-menu-main.layero.app'

        # Fake built site content.
        $script:siteDir = Join-Path ([IO.Path]::GetTempPath()) ("mumu-mocklayero-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $script:siteDir -Force | Out-Null
        $goodMenu = "# test menu`n`$scriptVer = '1.2.3'`n"
        [System.IO.File]::WriteAllText((Join-Path $script:siteDir 'mumu-menu.ps1'), $goodMenu)
        [System.IO.File]::WriteAllText((Join-Path $script:siteDir 'notes.txt'), 'ok')
        [System.IO.File]::WriteAllText((Join-Path $script:siteDir '.version'), 'v1.2.3')
        $h1 = Get-FileSha256 -Path (Join-Path $script:siteDir 'mumu-menu.ps1')
        $h2 = Get-FileSha256 -Path (Join-Path $script:siteDir 'notes.txt')
        $hv = Get-FileSha256 -Path (Join-Path $script:siteDir '.version')
        $manifest = "$h1  mumu-menu.ps1`n$h2  notes.txt`n$hv  .version`n"
        [System.IO.File]::WriteAllText((Join-Path $script:siteDir 'update-bundle.sha256'), $manifest)

        # Tampered copy: notes.txt changed, manifest still the original one.
        $script:siteDirBad = Join-Path ([IO.Path]::GetTempPath()) ("mumu-mocklayero-bad-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
        Copy-Item -LiteralPath $script:siteDir -Destination $script:siteDirBad -Recurse -Force
        [System.IO.File]::WriteAllText((Join-Path $script:siteDirBad 'notes.txt'), 'tampered')

        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $script:port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
        $script:listener = $listener
        $server = [System.Management.Automation.PowerShell]::Create()
        $null = $server.AddScript({
                param($listener, $goodDir, $badDir)
                try {
                    while ($true) {
                        $client = $listener.AcceptTcpClient()
                        try {
                            $stream = $client.GetStream()
                            $reader = New-Object System.IO.StreamReader($stream)
                            $line = $reader.ReadLine()
                            while ($true) { $h = $reader.ReadLine(); if (-not $h) { break } }
                            $path = '/'
                            if ($line -match '^GET\s+(\S+)') { $path = $Matches[1] }
                            $path = $path.Split('?')[0].TrimStart('/')
                            $path = [Uri]::UnescapeDataString($path)
                            $dir = $goodDir
                            if ($path.StartsWith('bad/')) { $dir = $badDir; $path = $path.Substring(4) }
                            $file = Join-Path $dir $path
                            if ($path -and (Test-Path -LiteralPath $file -PathType Leaf)) {
                                $bytes = [System.IO.File]::ReadAllBytes($file)
                                $head = "HTTP/1.1 200 OK`r`nContent-Length: $($bytes.Length)`r`nConnection: close`r`n`r`n"
                                $hb = [System.Text.Encoding]::ASCII.GetBytes($head)
                                $stream.Write($hb, 0, $hb.Length)
                                $stream.Write($bytes, 0, $bytes.Length)
                            } else {
                                $resp = "HTTP/1.1 404 Not Found`r`nContent-Length: 0`r`nConnection: close`r`n`r`n"
                                $rb = [System.Text.Encoding]::ASCII.GetBytes($resp)
                                $stream.Write($rb, 0, $rb.Length)
                            }
                            $stream.Flush()
                        } finally { $client.Close() }
                    }
                } catch {
                    Write-Verbose 'mock layero listener stopped'
                }
            }).AddArgument($listener).AddArgument($script:siteDir).AddArgument($script:siteDirBad)
        $script:serverHandle = $server.BeginInvoke()
        $script:server = $server
        $script:base = "http://127.0.0.1:$($script:port)"
        Start-Sleep -Milliseconds 120
    }

    AfterAll {
        try { $script:listener.Stop() } catch { $null = $_ }
        try { $null = $script:serverHandle.AsyncWaitHandle.WaitOne(3000) } catch { $null = $_ }
        try { $script:server.Dispose() } catch { $null = $_ }
        Remove-Item -LiteralPath $script:siteDir -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $script:siteDirBad -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'accepts https URLs and loopback http, rejects remote http' {
        Get-LayeroBaseUrl -BaseUrl 'https://mumumanager-cli-menu-main.layero.app/' | Should -Be 'https://mumumanager-cli-menu-main.layero.app'
        Get-LayeroBaseUrl -BaseUrl 'http://127.0.0.1:8080' | Should -Be 'http://127.0.0.1:8080'
        Get-LayeroBaseUrl -BaseUrl 'http://layero.example.com' | Should -Be ''
        Get-LayeroBaseUrl -BaseUrl 'ftp://layero.example.com' | Should -Be ''
        Get-LayeroBaseUrl -BaseUrl '' | Should -Be ''
    }

    It 'downloads a verified bundle from the Layero site' {
        $bundle = Get-LayeroUpdateBundle -Files @('mumu-menu.ps1', 'notes.txt') -BaseUrl $script:base
        try {
            $bundle | Should -Not -BeNullOrEmpty
            $bundle.Version | Should -Be 'v1.2.3'
            Test-Path -LiteralPath (Join-Path $bundle.Dir 'mumu-menu.ps1') | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $bundle.Dir 'notes.txt') | Should -BeTrue
        } finally {
            if ($bundle -and $bundle.Dir) { Remove-Item -LiteralPath $bundle.Dir -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'rejects an incomplete bundle' {
        $r = Get-LayeroUpdateBundle -Files @('mumu-menu.ps1', 'missing.txt') -BaseUrl $script:base
        $r | Should -BeNullOrEmpty
    }

    It 'rejects a bundle whose files do not match update-bundle.sha256' {
        $r = Get-LayeroUpdateBundle -Files @('mumu-menu.ps1', 'notes.txt') -BaseUrl "$($script:base)/bad"
        $r | Should -BeNullOrEmpty
    }

    It 'rejects a non-https remote URL without calling the network' {
        $r = Get-LayeroUpdateBundle -Files @('mumu-menu.ps1') -BaseUrl 'http://layero.example.com' # DevSkim: ignore DS137138
        $r | Should -BeNullOrEmpty
    }

    It 'bootstrap settings parser accepts the layero source' {
        $raw = [System.IO.File]::ReadAllText($script:bootstrapPath)
        $raw | Should -Match "UpdateSource -eq 'layero'"
        $raw | Should -Match "PreferredSource -eq 'layero'"
        $raw | Should -Match 'mumumanager-cli-menu-main\.layero\.app'
        $raw | Should -Match 'function Get-LayeroUpdateBundle'
    }
}

Describe 'mumu-ui.ps1 Layero source settings' {

    BeforeAll {
        $candidates = @()
        if ($PSScriptRoot) { $candidates += (Join-Path (Split-Path -Parent $PSScriptRoot) 'mumu-ui.ps1') }
        $candidates += (Join-Path (Get-Location).Path 'mumu-ui.ps1')
        $script:uiPath = $null
        foreach ($cand in $candidates) {
            if ($cand -and (Test-Path -LiteralPath $cand)) { $script:uiPath = (Resolve-Path -LiteralPath $cand).Path; break }
        }
        if (-not $script:uiPath) { throw 'mumu-ui.ps1 not found' }
        $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:uiPath, [ref]$null, [ref]$errs)
        if ($errs -and $errs.Count) { throw "mumu-ui.ps1 has syntax errors: $($errs[0].Message)" }

        foreach ($fname in @('Get-UpdateCommand', 'Get-UpdateFallbackChain', 'Get-UpdateSourceLabel', 'Get-UpdateStage', 'Load-UiSettings')) {
            $fn = $ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $fname
                }, $true) | Select-Object -First 1
            if (-not $fn) { throw "$fname function not found in mumu-ui.ps1" }
            . ([scriptblock]::Create($fn.Extent.Text))
        }

        $script:tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("mux-ui-layero-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $script:tempRoot -Force | Out-Null
        $script:menuPath = Join-Path $script:tempRoot 'mumu-menu.ps1'
        $script:bootstrapPath = Join-Path $script:tempRoot 'bootstrap-update.ps1'
        Set-Content -LiteralPath $script:menuPath -Value '# menu' -Encoding UTF8
        Set-Content -LiteralPath $script:bootstrapPath -Value '# bootstrap' -Encoding UTF8
    }

    AfterAll {
        Remove-Item -LiteralPath $script:tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'layero source runs bootstrap-update.ps1 -Source layero -Force' {
        $cmd = Get-UpdateCommand -UpdateSource 'layero' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath
        $cmd.Updater | Should -Be $script:bootstrapPath
        ($cmd.Args -join ' ') | Should -Match '-Source\s+layero'
        ($cmd.Args -join ' ') | Should -Match '-Force'
    }

    It 'layero fallback chain starts with layero, then cdn, then github' {
        $chain = @(Get-UpdateFallbackChain -UpdateSource 'layero' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath)
        $chain.Count | Should -Be 3
        $chain[0].Source | Should -Be 'layero'
        $chain[1].Source | Should -Be 'cdn'
        $chain[2].Source | Should -Be 'github'
    }

    It 'Load-UiSettings reads the layero source' {
        $settingsFile = Join-Path $script:tempRoot 'load-layero.json'
        $script:SettingsFile = $settingsFile
        $script:CurrentLang = 'ru'; $script:Mgr = 'C:/old'; $script:UpdateSource = 'github'
        $script:UpdateChannel = 'stable'; $script:GitLabUrl = ''; $script:GitLabProject = ''; $script:GitLabToken = ''
        Set-Content -LiteralPath $settingsFile -Value '{"UpdateSource":"layero"}' -Encoding UTF8 -NoNewline
        Load-UiSettings
        $script:UpdateSource | Should -Be 'layero'
    }

    It 'Get-UpdateSourceLabel names mumumanager-cli-menu-main.layero.app' {
        Get-UpdateSourceLabel -Source 'layero' | Should -Be 'mumumanager-cli-menu-main.layero.app'
    }

    It 'settings window offers mumumanager-cli-menu-main.layero.app and Get-UpdateStage knows Layero downloads' {
        $raw = [System.IO.File]::ReadAllText($script:uiPath)
        $raw | Should -Match "cbSrc\.Items\.Add\('mumumanager-cli-menu-main\.layero\.app'\)"
        $raw | Should -Match "\`$script:UpdateSource -eq 'layero'"
        (Get-UpdateStage -Lines @('  Downloading from Layero (https://mumumanager-cli-menu-main.layero.app) ...')).Stage | Should -Be 'Загрузка с Layero'
    }
}
