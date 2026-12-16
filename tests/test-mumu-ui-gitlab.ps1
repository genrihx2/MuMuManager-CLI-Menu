#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

<#
    Pester tests for the self-hosted GitLab update source and git proxy
    settings in mumu-ui.ps1 (settings window, update chain, About window).
#>
$ErrorActionPreference = 'Stop'

Describe 'mumu-ui.ps1 GitLab source and proxy settings' {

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

        foreach ($fname in @('Get-UpdateCommand', 'Get-UpdateFallbackChain', 'Load-UiSettings', 'Save-UiSettings')) {
            $fn = $ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $fname
                }, $true) | Select-Object -First 1
            if (-not $fn) { throw "$fname function not found" }
            . ([scriptblock]::Create($fn.Extent.Text))
        }

        $script:tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("mux-ui-gl-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $script:tempRoot -Force | Out-Null
        $script:menuPath = Join-Path $script:tempRoot 'mumu-menu.ps1'
        $script:bootstrapPath = Join-Path $script:tempRoot 'bootstrap-update.ps1'
        Set-Content -LiteralPath $script:menuPath -Value '# menu' -Encoding UTF8
        Set-Content -LiteralPath $script:bootstrapPath -Value '# bootstrap' -Encoding UTF8
    }

    AfterAll {
        Remove-Item -LiteralPath $script:tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'gitlab source runs bootstrap-update.ps1 -Source gitlab -Force' {
        $cmd = Get-UpdateCommand -UpdateSource 'gitlab' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath
        $cmd.Updater | Should -Be $script:bootstrapPath
        ($cmd.Args -join ' ') | Should -Match '-Source\s+gitlab'
        ($cmd.Args -join ' ') | Should -Match '-Force'
    }

    It 'gitlab fallback chain starts with gitlab, then cdn, then github' {
        $chain = @(Get-UpdateFallbackChain -UpdateSource 'gitlab' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath)
        $chain[0].Source | Should -Be 'gitlab'
        ($chain | ForEach-Object { $_.Source }) | Should -Contain 'cdn'
        ($chain | ForEach-Object { $_.Source }) | Should -Contain 'github'
    }

    It 'Save-UiSettings persists GitLab fields and proxy' {
        $settingsFile = Join-Path $script:tempRoot 'save-gl.json'
        $script:SettingsFile = $settingsFile
        Save-UiSettings -Language 'ru' -MuMuPath 'C:\x\MuMuManager.exe' -UpdateSource 'gitlab' -GitLabUrl 'https://gitlab.example.com' -GitLabProject 'group/project' -GitLabToken 'tok' -ProxyUrl 'http://proxy:3128' # DevSkim: ignore DS137138
        $obj = Get-Content -LiteralPath $settingsFile -Raw | ConvertFrom-Json
        $obj.UpdateSource | Should -Be 'gitlab'
        $obj.GitLabUrl | Should -Be 'https://gitlab.example.com'
        $obj.GitLabProject | Should -Be 'group/project'
        $obj.GitLabToken | Should -Be 'tok'
        $obj.ProxyUrl | Should -Be 'http://proxy:3128' # DevSkim: ignore DS137138
    }

    It 'Load-UiSettings reads GitLab fields and proxy' {
        $settingsFile = Join-Path $script:tempRoot 'load-gl.json'
        $script:SettingsFile = $settingsFile
        $script:CurrentLang = 'ru'; $script:Mgr = 'C:/old'; $script:UpdateSource = 'github'
        $script:UpdateChannel = 'stable'; $script:GitLabUrl = ''; $script:GitLabProject = ''; $script:GitLabToken = ''; $script:ProxyUrl = ''
        Set-Content -LiteralPath $settingsFile -Value '{"UpdateSource":"gitlab","GitLabUrl":"https://gl.local","GitLabProject":"a/b","GitLabToken":"t","ProxyUrl":"http://p:1"}' -Encoding UTF8 -NoNewline # DevSkim: ignore DS137138
        Load-UiSettings
        $script:UpdateSource | Should -Be 'gitlab'
        $script:GitLabUrl | Should -Be 'https://gl.local'
        $script:GitLabProject | Should -Be 'a/b'
        $script:GitLabToken | Should -Be 't'
        $script:ProxyUrl | Should -Be 'http://p:1' # DevSkim: ignore DS137138
    }

    It 'settings window has GitLab and proxy fields' {
        $raw = [System.IO.File]::ReadAllText($script:uiPath)
        $raw | Should -Match 'GitLab \(self-hosted\)'
        $raw | Should -Match 'tbGlUrl'
        $raw | Should -Match 'tbGlProj'
        $raw | Should -Match 'tbGlToken'
        $raw | Should -Match 'tbProxy'
    }

    It 'About window shows the GitLab source and has a primary update button' {
        $raw = [System.IO.File]::ReadAllText($script:uiPath)
        $raw | Should -Match "UpdateSource -eq 'gitlab'"
        $raw | Should -Match 'PrimaryButton'
        $raw | Should -Match 'AboutLink" Content="Обновить" Style="\{StaticResource PrimaryButton\}"'
    }

    It 'Save-UiSettings keeps GitLab and proxy values on a partial save and always writes the keys' {
        $settingsFile = Join-Path $script:tempRoot 'keep-gl.json'
        $script:SettingsFile = $settingsFile
        Save-UiSettings -Language 'ru' -MuMuPath 'C:\x\MuMuManager.exe' -UpdateSource 'gitlab' -GitLabUrl 'https://gl.example.com' -GitLabProject 'g/p' -GitLabToken 'tok' -ProxyUrl 'http://p:1' # DevSkim: ignore DS137138
        Save-UiSettings -Language 'en' -MuMuPath 'C:\x\MuMuManager.exe' -UpdateSource 'gitlab' -UpdateChannel 'stable'
        $obj = Get-Content -LiteralPath $settingsFile -Raw | ConvertFrom-Json
        $obj.Language | Should -Be 'en'
        $obj.GitLabUrl | Should -Be 'https://gl.example.com'
        $obj.GitLabProject | Should -Be 'g/p'
        $obj.GitLabToken | Should -Be 'tok'
        $obj.ProxyUrl | Should -Be 'http://p:1' # DevSkim: ignore DS137138
        $fresh = Join-Path $script:tempRoot 'fresh-gl.json'
        $script:SettingsFile = $fresh
        Save-UiSettings -Language 'ru' -MuMuPath 'C:\x\MuMuManager.exe' -UpdateSource 'github'
        $f = Get-Content -LiteralPath $fresh -Raw | ConvertFrom-Json
        foreach ($k in @('GitLabUrl', 'GitLabProject', 'GitLabToken', 'ProxyUrl')) {
            $f.PSObject.Properties.Name | Should -Contain $k
        }
    }

    It 'language change saves every GitLab and proxy setting too' {
        $raw = [System.IO.File]::ReadAllText($script:uiPath)
        $raw | Should -Match "Apply-Language"
        $m = [regex]::Match($raw, '\$ui\.LanguageBox\.Add_SelectionChanged\(\{[\s\S]*?\}\)')
        $m.Success | Should -BeTrue
        $m.Value | Should -Match '-GitLabUrl'
        $m.Value | Should -Match '-GitLabProject'
        $m.Value | Should -Match '-GitLabToken'
        $m.Value | Should -Match '-ProxyUrl'
    }
}
