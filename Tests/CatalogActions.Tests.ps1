BeforeAll {
    $repoRoot = Join-Path $PSScriptRoot '..'
    function Get-CatalogJson([string]$Name) {
        Get-Content -LiteralPath (Join-Path $repoRoot "Config\$Name") -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    $script:Features = @((Get-CatalogJson 'Features.json').Features)
    $script:Apps = @((Get-CatalogJson 'Apps.json').Apps)
    # A package name or WinGet ID, or the local ID that WinGet gives a program without one
    $script:AppIdRule = '^([\w.-]+|ARP\\(Machine|User)\\(X86|X64|Arm64)\\[\w. -]+)$'

    . (Join-Path $repoRoot 'Scripts\AppRemoval\Get-PrimaryAppId.ps1')
    . (Join-Path $repoRoot 'Scripts\AppRemoval\Remove-SelectedApps.ps1')
    . (Join-Path $repoRoot 'Scripts\AppRemoval\Test-AppInWingetList.ps1')
    . (Join-Path $repoRoot 'Scripts\Features\Feature-Actions.ps1')
    . (Join-Path $repoRoot 'Scripts\Features\Get-CurrentTweakState.ps1')

    # The CLI and the GUI run changes in the session that dot-sources these files, so a function
    # defined in one of them is available to both.
    $mainScript = Get-Content -LiteralPath (Join-Path $repoRoot 'Win11Debloat.ps1') -Raw
    $script:ImportedFunctions = @{}
    foreach ($import in [regex]::Matches($mainScript, '(?m)^\. "\$PSScriptRoot/(Scripts/[^"]+)"')) {
        $path = (Resolve-Path (Join-Path $repoRoot $import.Groups[1].Value)).Path
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$null)
        foreach ($function in $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
            $script:ImportedFunctions[$function.Name] = $function
        }
    }
}

Describe 'Catalog version check at startup' {
    BeforeAll {
        # Run the real check from Win11Debloat.ps1, with its key press and exit replaced.
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($mainScript, [ref]$null, [ref]$null)
        $loop = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.ForEachStatementAst] -and $node.Variable.VariablePath.UserPath -eq 'catalog' }, $true)
        $script:VersionCheck = [scriptblock]::Create($loop.Extent.Text.Replace('[System.Console]::ReadKey()', '$null').Replace('Exit 1', "throw 'exit 1'"))
    }

    BeforeEach {
        $script:FeaturesFilePath = Join-Path $TestDrive 'Features.json'
        $script:AppsListFilePath = Join-Path $TestDrive 'Apps.json'
        Copy-Item (Join-Path $repoRoot 'Config\Features.json') $script:FeaturesFilePath
        Copy-Item (Join-Path $repoRoot 'Config\Apps.json') $script:AppsListFilePath
        Mock Write-Error {}
    }

    It 'accepts the shipped catalogs' {
        { & $script:VersionCheck } | Should -Not -Throw
        Should -Invoke Write-Error -Times 0 -Exactly
    }

    It 'stops when <File> <Case>' -ForEach @(
        foreach ($file in 'Features.json', 'Apps.json') {
            @{ File = $file; Case = 'has an old version'; Content = '{"Version":"1.1"}' }
            @{ File = $file; Case = 'has no version'; Content = '{}' }
            @{ File = $file; Case = 'is not valid JSON'; Content = 'not json' }
            @{ File = $file; Case = 'has true as its version'; Content = '{"Version":true}' }
            @{ File = $file; Case = 'has an empty list as its version'; Content = '{"Version":[]}' }
            @{ File = $file; Case = 'has a list as its version'; Content = '{"Version":["2.0"]}' }
        }
    ) {
        $Content | Set-Content -LiteralPath (Join-Path $TestDrive $File)

        { & $script:VersionCheck } | Should -Throw 'exit 1'

        Should -Invoke Write-Error -Times 1 -Exactly -ParameterFilter { $Message -like "$File is not compatible*" }
    }
}

Describe 'Features.json actions' {
    It 'only names allowed functions, and uses every allowed function' {
        $referenced = @($script:Features.ApplyFunction) + @($script:Features.UndoFunction) | Where-Object { $_ } | Sort-Object -Unique
        $referenced | Should -Be @(Get-FeatureFunctionNames | Sort-Object)
    }

    It 'imports every allowed function, callable without parameters' {
        foreach ($name in Get-FeatureFunctionNames) {
            $script:ImportedFunctions.ContainsKey($name) | Should -BeTrue -Because "Win11Debloat.ps1 must import $name"
            $script:ImportedFunctions[$name].Extent.Text | Should -Not -Match '\[Parameter\(Mandatory' -Because $name
        }
    }

    It 'gives every feature an action, except those handled by Invoke-AllChanges' {
        $withoutAction = @($script:Features | Where-Object { -not ($_.RegistryKey -or $_.ApplyFunction -or $_.RemoveApps) })
        $withoutAction.FeatureId | Should -Be @('Apps', 'CreateRestorePoint')
    }

    It 'declares RemoveApps as a list of unique app IDs' {
        foreach ($feature in $script:Features | Where-Object { $_.PSObject.Properties['RemoveApps'] }) {
            $feature.RemoveApps -is [array] | Should -BeTrue -Because $feature.FeatureId
            $feature.RemoveApps.Count | Should -BeGreaterThan 0 -Because $feature.FeatureId
            foreach ($id in $feature.RemoveApps) {
                $id | Should -BeOfType [string]
                $id | Should -Match $script:AppIdRule -Because $feature.FeatureId
            }
            @($feature.RemoveApps | Sort-Object -Unique).Count | Should -Be $feature.RemoveApps.Count -Because $feature.FeatureId
        }
    }

    It 'lists every ID of an app that a feature removes for all users' {
        # Remove-UserSelectedApps compares single IDs, and would otherwise remove the others for another target
        foreach ($feature in $script:Features | Where-Object RemoveAppsForAllUsers) {
            foreach ($app in $script:Apps | Where-Object { @($_.AppId | Where-Object { $feature.RemoveApps -contains $_ }).Count }) {
                foreach ($id in $app.AppId) { $feature.RemoveApps | Should -Contain $id -Because $feature.FeatureId }
            }
        }
    }

    It 'removes every Copilot ID in Apps.json with DisableCopilot, and nothing else' {
        ($script:Features | Where-Object FeatureId -eq 'DisableCopilot').RemoveApps |
            Should -Be ($script:Apps | Where-Object { $_.AppId -contains 'XP9CXNGPPJ97XX' }).AppId
    }

    It 'removes the same widget packages that applied-state detection checks' {
        ($script:Features | Where-Object FeatureId -eq 'DisableWidgets').RemoveApps | Should -Be (Get-WidgetsAppIds)
    }
}

Describe 'Apps.json removal functions' {
    It 'has no blank or wildcard app IDs' {
        foreach ($id in $script:Apps | ForEach-Object { $_.AppId }) {
            $id | Should -Match $script:AppIdRule
        }
    }

    It 'matches the package <PackageName>' -ForEach @(@(
        # Packages whose name is longer than the ID in Apps.json
        '41038Axilesoft.ACGMediaPlayer', 'ActiproSoftwareLLC.562882FEEB491', 'GAMELOFTSA.Asphalt8Airborne', 'A278AB0D.Asphalt8AirborneWP', '89006A2E.AutodeskSketchBook'
        'Playtika.CaesarsSlotsFreeCasino', 'Nordcurrent.CookingFever', 'DB6EA5DB.CyberLinkMediaSuiteEssentials', 'A278AB0D.DisneyMagicKingdoms'
        'Drawboard.DrawboardPDF', 'D5EA27B7.Duolingo-LearnLanguagesforFree', 'D52A8D61.FarmVille2CountryEscape', 'Facebook.InstagramBeta', 'Flipboard.Flipboard'
        '828B5831.HiddenCityMysteryofShadows', 'ClearChannelRadioDigital.iHeartRadio', '7EE7776C.LinkedInforWindows', 'A278AB0D.MarchofEmpires'
        'TheNewYorkTimes.NYTCrossword', '64885BlueEdge.OneCalendar', 'PandoraMediaInc.29680B314EFC2', 'ThumbmunkeysLtd.PhototasticCollage'
        '2FE3CB00.PicsArt-PhotoStudio', '613EBCEA.PolarrPhotoEditorAcademicEdition', 'flaregamesGmbH.RoyalRevolt2', 'SlingTVLLC.SlingTV'
        'TuneIn.TuneInRadio', 'WinZipComputing.WinZipUniversal'
    ) | ForEach-Object { @{ PackageName = $_ } }) {
        @($script:Apps.AppId | Where-Object { $PackageName -match (Get-AppIdPattern $_) }).Count | Should -Be 1
    }

    It 'gives every entry one allowed RemovalFunction' {
        foreach ($app in $script:Apps) {
            $app.RemovalFunction | Should -BeOfType [string] -Because "$($app.AppId)"
            Get-AppRemovalFunctionNames | Should -Contain $app.RemovalFunction -Because "$($app.AppId)"
            $app.PSObject.Properties.Name | Should -Not -Contain 'RemovalMethod'
        }
    }

    It 'imports every allowed function with an app and a targetUser parameter' {
        foreach ($name in Get-AppRemovalFunctionNames) {
            $script:ImportedFunctions.ContainsKey($name) | Should -BeTrue -Because "Win11Debloat.ps1 must import $name"
            foreach ($parameter in 'app', 'targetUser') {
                $script:ImportedFunctions[$name].Body.ParamBlock.Parameters.Name.VariablePath.UserPath | Should -Contain $parameter -Because $name
            }
        }
        $script:ImportedFunctions.ContainsKey('Request-EdgeForceRemove') | Should -BeTrue
    }

    It 'resolves <AppId> to <Expected>' -ForEach @(
        @{ AppId = 'Microsoft.OneDrive'; Expected = 'Remove-OneDrive' }
        @{ AppId = 'Microsoft.Edge'; Expected = 'Remove-Edge' }
        @{ AppId = 'XPFFTQ037JWMHS'; Expected = 'Remove-Edge' }
        @{ AppId = 'XP9CXNGPPJ97XX'; Expected = 'Remove-Copilot' }
        @{ AppId = 'Microsoft.BingSearch'; Expected = 'Remove-AppxApp' }
        @{ AppId = 'Microsoft.MicrosoftPCManager'; Expected = 'Remove-AppxApp' }
        @{ AppId = '5319275A.WhatsAppDesktop'; Expected = 'Remove-AppxApp' }
        @{ AppId = 'Microsoft.Copilot'; Expected = 'Remove-Copilot' }
        @{ AppId = 'ARP\Machine\X86\Microsoft Copilot'; Expected = 'Remove-Copilot' }
    ) {
        $script:AppRemovalFunctionCache = $null
        $script:AppsListFilePath = Join-Path $repoRoot 'Config\Apps.json'
        Get-AppRemovalFunction -appId $AppId | Should -Be $Expected
    }

    It 'reports every app that DisableCopilot removes as Microsoft Copilot' {
        $script:AppRemovalFunctionCache = $null
        $script:AppsListFilePath = Join-Path $repoRoot 'Config\Apps.json'
        $null = Get-AppRemovalFunction -appId 'Microsoft.Copilot'

        foreach ($id in ($script:Features | Where-Object FeatureId -eq 'DisableCopilot').RemoveApps) {
            Get-PrimaryAppId $id | Should -Be 'XP9CXNGPPJ97XX' -Because $id
        }
    }
}
