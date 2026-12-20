#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
# Pester 6: run with -STA so WPF objects work.
#   pwsh -NoProfile -STA -Command "Invoke-Pester -Path './tests/test-mumu-ui-settings-render.ps1' -Output Normal"

$ErrorActionPreference = 'Stop'

Describe 'mumu-ui.ps1 settings window renders ComboBox text' {

    BeforeAll {
        foreach ($asm in @('WindowsBase', 'PresentationCore', 'PresentationFramework')) {
            try { Add-Type -AssemblyName $asm -ErrorAction Stop } catch {
                throw "WPF assembly '$asm' not available: $($_.Exception.Message)"
            }
        }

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

        $fn = $ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Show-AppSettingsWindow'
        }, $true) | Select-Object -First 1
        if (-not $fn) { throw 'Show-AppSettingsWindow function not found' }

        $fnText = $fn.Extent.Text -replace '\[void\]\$w\.ShowDialog\(\)', '$script:__settingsWindow = $w'

        $gbFn = $ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-Brush'
        }, $true) | Select-Object -First 1
        if (-not $gbFn) { throw 'Get-Brush function not found' }

        $loadFn = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Load-UiSettings' }, $true) | Select-Object -First 1
        $saveFn = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Save-UiSettings' }, $true) | Select-Object -First 1

        $script:testRoot = Join-Path ([IO.Path]::GetTempPath()) ('mux-render-' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:testRoot -Force | Out-Null
        $settings = @{ Language = 'ru'; MuMuPath = 'C:\fake\MuMuManager.exe'; UpdateSource = 'layero'; UpdateChannel = 'beta'; GitLabUrl = 'https://gitlab.com'; GitLabProject = 'g/p'; GitLabToken = '' }
        [System.IO.File]::WriteAllText((Join-Path $script:testRoot 'mumu-ui.settings.json'), ($settings | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false)))

        $script:SettingsFile = Join-Path $script:testRoot 'mumu-ui.settings.json'
        $script:UiLogFile = Join-Path $script:testRoot 'mumu-ui.log'
        $script:CurrentLang = 'ru'
        $script:Mgr = 'C:\fake\MuMuManager.exe'
        $script:UpdateSource = 'layero'
        $script:UpdateChannel = 'beta'
        $script:GitLabUrl = 'https://gitlab.com'
        $script:GitLabProject = 'g/p'
        $script:GitLabToken = ''
        $script:LangStrings = @{}
        $script:Brush = @{}
        $script:__settingsWindow = $null

        function L { param([string]$Key) return $Key }

        . ([scriptblock]::Create($gbFn.Extent.Text))
        if ($loadFn) { . ([scriptblock]::Create($loadFn.Extent.Text)) }
        if ($saveFn) { . ([scriptblock]::Create($saveFn.Extent.Text)) }

        function Apply-Language { }
        function Update-View { }

        $script:window = New-Object System.Windows.Window
        $script:window.Width = 100; $script:window.Height = 100
        $script:window.ShowInTaskbar = $false
        $script:window.WindowState = 'Minimized'
        $script:window.Show()

        . ([scriptblock]::Create($fnText))
        Show-AppSettingsWindow

        $script:testWindow = $script:__settingsWindow
    }

    AfterAll {
        if ($script:testWindow) { try { $script:testWindow.Close() } catch { Write-Debug $_.Exception.Message } }
        if ($script:window) { try { $script:window.Close() } catch { Write-Debug $_.Exception.Message } }
        Remove-Item -LiteralPath $script:testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'settings window has 3 ComboBoxes with visible selected text' {
        $script:testWindow | Should -Not -BeNullOrEmpty
        try { $script:testWindow.Show() } catch { Write-Debug $_.Exception.Message }
        $script:testWindow.UpdateLayout()
        try { [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action] {}, [System.Windows.Threading.DispatcherPriority]::Render) } catch { Write-Debug $_.Exception.Message }

        $combos = @($script:testWindow.Content.Children | Where-Object { $_ -is [System.Windows.Controls.ComboBox] })
        $combos.Count | Should -Be 3

        # The Language ComboBox should show the selected language.
        $combos[0].Text | Should -Not -BeNullOrEmpty
        $combos[0].Text | Should -Be 'Русский'

        # The UpdateSource ComboBox should show the selected source.
        $combos[1].Text | Should -Not -BeNullOrEmpty
        $combos[1].Text | Should -Be 'mumumanager-cli-menu-main.layero.app'

        # The UpdateChannel ComboBox should show the selected channel.
        $combos[2].Text | Should -Not -BeNullOrEmpty
        $combos[2].Text | Should -Be 'Beta'

        # The DarkCombo style comes from the main window XAML resources, which
        # are not loaded in this test stub. Style application is verified
        # separately by the AST-based test in test-mumu-ui-settings.ps1.
    }
}
