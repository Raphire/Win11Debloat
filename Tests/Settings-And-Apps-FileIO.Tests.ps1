BeforeAll {
    function Wait-ForKeyPress {}
    function Test-AppInWingetList { param($appId, $InstalledList) $false }

    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-JsonFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Add-Parameter.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Save-ToFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Windows-BuildHelpers.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-Settings.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Save-Settings.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-AppsFromFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-AppDetailsFromJson.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-AppPresetsFromJson.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Get-ValidatedAppList.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Generate-AppsList.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\GUI\MainWindow-Deployment.ps1')
    $script:JsonFixturePath = Join-Path $PSScriptRoot 'TestData\JsonFileLoading'
    $script:LanguagesPath = Join-Path $PSScriptRoot '..\Config\Languages'
    $script:Lang = Import-LanguageFile -LanguageCode 'en-US'
}

Describe 'Save-ToFile' {
    It 'creates the destination directory on first use' {
        $path = Join-Path $TestDrive 'UserData\LastUsedSettings.json'

        Save-ToFile -Config @{ Setting = $true } -FilePath $path | Should -BeTrue

        (Get-Content -LiteralPath $path -Raw | ConvertFrom-Json).Setting | Should -BeTrue
    }

    It 'writes a file with brackets in its name that can be read back' {
        $path = Join-Path $TestDrive 'cfg [1].json'

        Save-ToFile -Config @{ Version = '1.0'; Setting = $true } -FilePath $path | Should -BeTrue

        Test-Path -LiteralPath $path | Should -BeTrue
        (Import-JsonFile -filePath $path -expectedVersion '1.0').Setting | Should -BeTrue
    }

    It 'reports the write error and returns false when persistence fails' {
        Mock Set-Content { throw [System.IO.IOException]::new('Disk is full') }
        Mock Write-Error {}

        Save-ToFile -Config @{ Setting = $true } -FilePath (Join-Path $TestDrive 'settings.json') | Should -BeFalse

        Should -Invoke Write-Error -Times 1 -Exactly -ParameterFilter {
            $Message -eq "Failed to write '$TestDrive\settings.json': Disk is full"
        }
    }
}

Describe 'Import-Settings' {
    BeforeEach {
        $script:Params = @{}
        $script:ModernStandbySupported = $false
        $script:Features = @{
            Supported = [PSCustomObject]@{ FeatureId = 'Supported'; MinVersion = 22000; MaxVersion = 30000 }
            TooNew = [PSCustomObject]@{ FeatureId = 'TooNew'; MinVersion = 99999; MaxVersion = $null }
            DisableModernStandbyNetworking = [PSCustomObject]@{ FeatureId = 'DisableModernStandbyNetworking'; MinVersion = $null; MaxVersion = $null }
        }
        Mock Get-ItemPropertyValue { 22631 }
        Mock Add-Parameter {}
        Mock Write-Error {}
    }

    It 'loads enabled, known, compatible settings and skips all other entries' {
        Import-Settings -filePath (Join-Path $script:JsonFixturePath 'DefaultSettings.Valid.json')

        Should -Invoke Add-Parameter -Times 1 -Exactly -ParameterFilter { $parameterName -eq 'Supported' -and $value -eq 'configured' }
    }

    It 'throws when <Case>' -ForEach @(
        @{ Case = 'the last-used settings JSON is invalid'; FileName = 'LastUsedSettings.Invalid.json'; WriteErrorCalls = 1 }
        @{ Case = 'the default settings file has no Settings property'; FileName = 'DefaultSettings.MissingSettings.json'; WriteErrorCalls = 0 }
    ) {
        $path = Join-Path $script:JsonFixturePath $FileName

        {
            & {
                $ErrorActionPreference = 'Continue'
                Import-Settings -filePath $path
            }
        } | Should -Throw "Failed to load settings from $FileName"
        Should -Invoke Add-Parameter -Times 0 -Exactly
        Should -Invoke Write-Error -Times $WriteErrorCalls -Exactly
    }
}

Describe 'Save-Settings' {
    BeforeEach {
        $script:SavedSettingsFilePath = Join-Path $TestDrive 'LastUsedSettings.json'
        $script:ControlParams = @('Silent', 'WhatIf', 'User', 'Sysprep', 'AppRemovalTarget')
        $script:Features = @{ Feature = [PSCustomObject]@{ FeatureId = 'Feature' } }
        # Listed as features too, so that only the control parameter check can exclude them
        foreach ($name in $script:ControlParams) { $script:Features[$name] = [PSCustomObject]@{ FeatureId = $name } }
        Mock Save-ToFile { $true }
        Mock Write-Host {}
        Mock Write-Output {}
    }

    It 'saves only feature parameters and excludes the target user, removal scope and other control or unknown parameters' {
        $script:Params = @{ Feature = 'configured'; AppRemovalTarget = 'CurrentUser'; User = 'Alice'; Sysprep = $true; Silent = $true; Unknown = 42 }

        Save-Settings

        Should -Invoke Save-ToFile -Times 1 -Exactly -ParameterFilter {
            $FilePath -eq $script:SavedSettingsFilePath -and
            @($Config.Settings).Count -eq 1 -and
            $Config.Settings[0].Name -eq 'Feature' -and
            $Config.Settings[0].Value -eq 'configured'
        }
    }

    It 'does not persist in WhatIf mode' {
        $script:Params = @{ Feature = $true; WhatIf = $true }

        Save-Settings

        Should -Invoke Save-ToFile -Times 0 -Exactly
    }

    It 'reports a persistence failure without throwing' {
        $script:Params = @{ Feature = $true }
        Mock Save-ToFile { $false }

        { Save-Settings } | Should -Not -Throw
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like 'Error:*' }
    }
}

Describe 'Saving and replaying the last used settings' {
    BeforeEach {
        $script:SavedSettingsFilePath = Join-Path $TestDrive 'LastUsedSettings.json'
        Remove-Item -LiteralPath $script:SavedSettingsFilePath -ErrorAction Ignore
        $script:ControlParams = @('Silent', 'WhatIf', 'User', 'Sysprep', 'RunSavedSettings', 'AppRemovalTarget')
        $script:Features = @{}
        foreach ($featureId in 'RemoveApps', 'Apps', 'CreateRestorePoint', 'DisableBing') {
            $script:Features[$featureId] = [PSCustomObject]@{ FeatureId = $featureId; MinVersion = $null; MaxVersion = $null }
        }
        $script:UndoParams = @{}
        Mock Get-ItemPropertyValue { 22631 }
        Mock Write-Host {}

        function Save-TestRun {
            param([hashtable]$Run)

            $script:Params = $Run
            Save-Settings
        }
    }

    It 'leaves the file unchanged after an undo-only run <Case>' -ForEach @(
        @{ Case = 'without a restore point'; Run = @{} }
        @{ Case = 'with a restore point'; Run = @{ CreateRestorePoint = $true } }
        @{ Case = 'for another user'; Run = @{ CreateRestorePoint = $true; User = 'Bob' } }
    ) {
        Save-TestRun -Run @{ DisableBing = $true; RemoveApps = $true; Apps = 'One.App'; AppRemovalTarget = 'CurrentUser' }
        $before = Get-Content -LiteralPath $script:SavedSettingsFilePath -Raw
        $script:UndoParams = @{ DisableBing = $true }

        Save-TestRun -Run $Run.Clone()

        Get-Content -LiteralPath $script:SavedSettingsFilePath -Raw | Should -Be $before
    }

    It 'creates no file for an undo-only run' {
        $script:UndoParams = @{ DisableBing = $true }

        Save-TestRun -Run @{ CreateRestorePoint = $true }

        Test-Path -LiteralPath $script:SavedSettingsFilePath | Should -BeFalse
    }

    It 'still saves just the applied tweak when a run also undoes one' {
        Save-TestRun -Run @{ RemoveApps = $true; Apps = 'One.App'; AppRemovalTarget = 'CurrentUser' }
        $script:UndoParams = @{ DisableTelemetry = $true }

        Save-TestRun -Run @{ DisableBing = $true }

        $saved = Get-Content -LiteralPath $script:SavedSettingsFilePath -Raw | ConvertFrom-Json
        @($saved.Settings).Name | Should -Be 'DisableBing'
    }

    It 'does not save an app list that the run did not use' {
        Save-TestRun -Run @{ DisableBing = $true; Apps = 'One.App' }

        $saved = Get-Content -LiteralPath $script:SavedSettingsFilePath -Raw | ConvertFrom-Json
        @($saved.Settings).Name | Should -Be 'DisableBing'
    }

    It 'saves switches as booleans' {
        Save-TestRun -Run @{ DisableBing = [switch]$true; CreateRestorePoint = [switch]$true }

        $saved = Get-Content -LiteralPath $script:SavedSettingsFilePath -Raw | ConvertFrom-Json
        @($saved.Settings) | Should -HaveCount 2
        foreach ($setting in $saved.Settings) {
            $setting.Value | Should -BeOfType [bool]
            $setting.Value | Should -BeTrue
        }
    }

    It 'includes a saved switch in the GUI tweak preset' {
        Add-Type -AssemblyName PresentationFramework
        $window = [System.Windows.Markup.XamlReader]::Parse('<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"><CheckBox x:Name="BingCheckBox"/></Window>')
        $script:UiControlMappings = @{ BingCheckBox = @{ Type = 'feature'; FeatureId = 'DisableBing' } }
        Save-TestRun -Run @{ DisableBing = [switch]$true }

        $preset = Get-TweakPresetControlMap -Window $window -SettingsJson (Import-JsonFile -filePath $script:SavedSettingsFilePath -expectedVersion '1.0')

        $preset['BingCheckBox'].DesiredValue | Should -BeTrue
    }

    It 'saves the default app list as app IDs' {
        $script:AppsListFilePath = Join-Path $TestDrive 'DefaultApps.json'
        '{"Apps":[{"AppId":"One.App","SelectedByDefault":true},{"AppId":["Two.App","Two.Alias"],"SelectedByDefault":true},{"AppId":"Other.App","SelectedByDefault":false}]}' |
            Set-Content -LiteralPath $script:AppsListFilePath -Encoding UTF8

        Save-TestRun -Run @{ RemoveApps = $true; Apps = 'Default' }

        $saved = Get-Content -LiteralPath $script:SavedSettingsFilePath -Raw | ConvertFrom-Json
        ($saved.Settings | Where-Object { $_.Name -eq 'Apps' }).Value | Should -Be 'One.App,Two.App,Two.Alias'
        # The run itself keeps using the parameter as it was passed
        $script:Params['Apps'] | Should -Be 'Default'
    }

    It 'replays the saved default apps in the CLI and the GUI preset' {
        $script:AppsListFilePath = Join-Path $PSScriptRoot '..\Config\Apps.json'
        $defaultApps = @(Import-AppsFromFile $script:AppsListFilePath)
        Save-TestRun -Run @{ RemoveApps = $true; Apps = 'Default' }
        $script:Params = @{}

        Import-Settings -filePath $script:SavedSettingsFilePath

        $defaultApps | Should -Not -BeNullOrEmpty
        $script:Params['RemoveApps'] | Should -BeTrue
        @(Generate-AppsList) | Should -Be $defaultApps
        @(Get-SavedAppIdsFromSettingsJson -SettingsJson (Import-JsonFile -filePath $script:SavedSettingsFilePath -expectedVersion '1.0')) | Should -Be $defaultApps
    }

    It 'still replays switches saved as objects by older versions' {
        '{"Version":"1.0","Settings":[{"Name":"DisableBing","Value":{"IsPresent":true}}]}' |
            Set-Content -LiteralPath $script:SavedSettingsFilePath -Encoding UTF8
        $script:Params = @{}

        Import-Settings -filePath $script:SavedSettingsFilePath

        $script:Params.ContainsKey('DisableBing') | Should -BeTrue
    }
}

Describe 'Import-AppsFromFile' {
    It 'preserves selected non-ASCII IDs from BOM-less UTF-8 JSON' {
        $path = Join-Path $TestDrive 'apps-utf8.json'
        $appId = 'Test.' + [char]0x00E9 + [char]0x4E2D + [char]0x0416
        $json = @{ Apps = @(@{ AppId = $appId; SelectedByDefault = $true }) } | ConvertTo-Json -Depth 4
        [System.IO.File]::WriteAllText($path, $json, [System.Text.UTF8Encoding]::new($false))

        @(Import-AppsFromFile -appsFilePath $path) | Should -Be @($appId)
    }

    It 'returns selected IDs, trims whitespace, and supports scalar and array AppId values' {
        $path = Join-Path $TestDrive 'apps.json'
        '{"Apps":[{"AppId":" One.App ","SelectedByDefault":true},{"AppId":["Two.App","  "],"SelectedByDefault":true},{"AppId":"Ignored.App","SelectedByDefault":false}]}' |
            Set-Content -LiteralPath $path -Encoding UTF8

        @(Import-AppsFromFile -appsFilePath $path) | Should -Be @('One.App', 'Two.App')
    }

    It 'returns an empty collection for a missing file' {
        @(Import-AppsFromFile -appsFilePath (Join-Path $TestDrive 'missing.json')) | Should -HaveCount 0
    }

    It 'reports invalid JSON and invokes the CLI acknowledgement hook' {
        $path = Join-Path $TestDrive 'invalid-apps.json'
        'not json' | Set-Content -LiteralPath $path
        Mock Write-Error {}
        Mock Wait-ForKeyPress {}

        @(Import-AppsFromFile -appsFilePath $path) | Should -HaveCount 0
        Should -Invoke Write-Error -Times 1 -Exactly
        Should -Invoke Wait-ForKeyPress -Times 1 -Exactly
    }
}

Describe 'Get-ValidatedAppList' {
    It 'normalizes wildcard selections and skips unsupported applications' {
        Mock Import-AppDetailsFromJson { @([PSCustomObject]@{ AppId = @('One.App', 'Two.App') }) }
        Mock Write-Host {}

        @(Get-ValidatedAppList -appsList @('*One.App*', ' Missing.App ', 'Two.App')) | Should -Be @('One.App', 'Two.App')
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like "*Missing.App*" }
    }

    It 'returns every ID of an app that was selected by one of them' {
        $script:AppsListFilePath = Join-Path $PSScriptRoot '..\Config\Apps.json'

        @(Get-ValidatedAppList -appsList @('hiddencity', 'flaregamesGmbH.RoyalRevolt', 'Flipboard')) |
            Should -Be @('HiddenCity', 'HiddenCityMysteryofShadows', 'flaregamesGmbH.RoyalRevolt', 'flaregamesGmbH.RoyalRevolt2', 'Flipboard')
    }

    It 'returns every Copilot ID for <AppId>' -ForEach @(@{ AppId = 'XP9CXNGPPJ97XX' }, @{ AppId = 'Microsoft.Copilot' }, @{ AppId = 'arp\machine\x86\microsoft copilot' }) {
        $script:AppsListFilePath = Join-Path $PSScriptRoot '..\Config\Apps.json'

        @(Get-ValidatedAppList -appsList @($AppId)) | Should -Be @('XP9CXNGPPJ97XX', 'Microsoft.Copilot', 'ARP\Machine\X86\Microsoft Copilot')
    }
}

Describe 'Import-AppDetailsFromJson' {
    BeforeEach {
        # The installed-package lookup is cached for the session, so each case starts
        # from a clean enumeration.
        Reset-InstalledAppxNameCache

        $script:AppsListFilePath = Join-Path $TestDrive 'Apps.json'
        '{"Apps":[{"AppId":["One.App","Alias.App"],"FriendlyName":"One","SelectedByDefault":true},{"AppId":"Two.App","SelectedByDefault":false},{"AppId":"  ","SelectedByDefault":true}],"Presets":[{"Name":"Minimal","AppIds":["One.App"]}]}' |
            Set-Content -LiteralPath $script:AppsListFilePath -Encoding UTF8
    }

    It 'projects app metadata and honors initial checked state' {
        $apps = @(Import-AppDetailsFromJson -InitialCheckedFromJson)

        $apps | Should -HaveCount 2
        # 'One.App' has no en-US Apps.json entry, so Get-Translation falls back to the raw key.
        $apps[0].DisplayName | Should -Be 'One.App (One.App, Alias.App)'
        $apps[0].IsChecked | Should -BeTrue
        $apps[1].FriendlyName | Should -Be 'Two.App'
        $apps[1].AppId -is [array] | Should -BeTrue
        @($apps[1].AppId) | Should -HaveCount 1
    }

    It 'resolves FriendlyName and Description from Config/Languages/en-US/Apps.json for a real AppId' {
        '{"Apps":[{"AppId":"Clipchamp.Clipchamp","FriendlyName":"stale JSON name, should not appear","Description":"stale JSON description, should not appear"}]}' |
            Set-Content -LiteralPath $script:AppsListFilePath -Encoding UTF8

        $apps = @(Import-AppDetailsFromJson)

        $apps | Should -HaveCount 1
        $apps[0].FriendlyName | Should -Be 'Microsoft Clipchamp'
        $apps[0].Description | Should -Be 'Create and edit videos with trimming, captions, and audio'
        $apps[0].DisplayName | Should -Be 'Microsoft Clipchamp (Clipchamp.Clipchamp)'
    }

    It 'skips missing, blank, and non-string app IDs without failing the complete catalog' {
        '{"Apps":[{"AppId":null},{"FriendlyName":"Missing"},{"AppId":42},{"AppId":[" Valid.App ",null,{},""]}]}' |
            Set-Content -LiteralPath $script:AppsListFilePath -Encoding UTF8

        $apps = @(Import-AppDetailsFromJson)

        $apps | Should -HaveCount 1
        $apps[0].AppId -is [array] | Should -BeTrue
        $apps[0].AppId | Should -Be @('Valid.App')
    }

    It 'filters to installed apps using Appx and winget detection' {
        Mock Get-AppxPackage { [PSCustomObject]@{ Name = 'Two.App' } }
        Mock Test-AppInWingetList { $false }

        $apps = @(Import-AppDetailsFromJson -OnlyInstalled -InstalledList @())

        $apps | Should -HaveCount 1
        $apps[0].AppId | Should -Be 'Two.App'
        Should -Invoke Get-AppxPackage -Times 1 -Exactly
    }

    It 'detects the current PC Manager package while retaining its legacy ID' {
        $script:AppsListFilePath = Join-Path $PSScriptRoot '..\Config\Apps.json'
        Mock Get-AppxPackage { [PSCustomObject]@{ Name = 'Microsoft.MicrosoftPCManager' } }
        Mock Test-AppInWingetList { $false }

        $apps = @(Import-AppDetailsFromJson -OnlyInstalled -InstalledList @())

        $apps | Should -HaveCount 1
        $apps[0].FriendlyName | Should -Be 'PC Manager'
        $apps[0].AppId | Should -Be @('Microsoft.PCManager', 'Microsoft.MicrosoftPCManager')
    }

    It 'lists Copilot as installed (<Expected>) for <Case>' -ForEach @(
        @{ Case = 'the Store package'; Appx = 'Microsoft.Copilot'; Winget = @(); Expected = $true }
        @{ Case = 'the Store package in the WinGet list'; Appx = 'Other.App'; Winget = 'MSIX\Microsoft.Copilot_0.25061.2.0_'; Expected = $true }
        @{ Case = 'the desktop version'; Appx = 'Other.App'; Winget = 'ARP\Machine\X86\Microsoft Copilot'; Expected = $true }
        @{ Case = 'the desktop version installed by WinGet'; Appx = 'Other.App'; Winget = 'XP9CXNGPPJ97XX'; Expected = $true }
        @{ Case = 'only Microsoft 365 Copilot'; Appx = 'Microsoft.MicrosoftOfficeHub'; Winget = 'Microsoft.365Copilot'; Expected = $false }
        @{ Case = 'only Microsoft 365 Copilot without a source'; Appx = 'Microsoft.MicrosoftOfficeHub'; Winget = 'MSIX\Microsoft.MicrosoftOfficeHub_19.2506.56051.0_'; Expected = $false }
    ) {
        $script:AppsListFilePath = Join-Path $PSScriptRoot '..\Config\Apps.json'
        . (Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Test-AppInWingetList.ps1')
        Mock Get-AppxPackage { [PSCustomObject]@{ Name = $Appx } }

        $apps = @(Import-AppDetailsFromJson -OnlyInstalled -InstalledList @($Winget | ForEach-Object { [PSCustomObject]@{ Id = $_ } }))

        @($apps | Where-Object FriendlyName -eq 'Microsoft Copilot').Count | Should -Be ([int]$Expected)
    }

    It 'loads presets and preserves their ID arrays' {
        $presets = @(Import-AppPresetsFromJson)

        $presets | Should -HaveCount 1
        $presets[0].Name | Should -Be 'Minimal'
        $presets[0].AppIds -is [array] | Should -BeTrue
        $presets[0].AppIds | Should -Be 'One.App'
    }

    It 'preserves non-ASCII app IDs and fallback names from BOM-less UTF-8 JSON' {
        $appId = 'Test.' + [char]0x00E9 + [char]0x4E2D + [char]0x0416
        $json = @{ Apps = @(@{ AppId = $appId }) } | ConvertTo-Json -Depth 4
        [System.IO.File]::WriteAllText($script:AppsListFilePath, $json, [System.Text.UTF8Encoding]::new($false))

        $apps = @(Import-AppDetailsFromJson)

        $apps | Should -HaveCount 1
        $apps[0].AppId | Should -Be @($appId)
        $apps[0].FriendlyName | Should -Be $appId
        $apps[0].DisplayName | Should -Be "$appId ($appId)"
    }

    It 'preserves non-ASCII preset names and IDs from BOM-less UTF-8 JSON' {
        $presetName = 'Preset ' + [char]0x00E9 + [char]0x4E2D + [char]0x0416
        $appId = 'Test.' + [char]0x4E2D
        $json = @{ Presets = @(@{ Name = $presetName; AppIds = @($appId) }) } | ConvertTo-Json -Depth 4
        [System.IO.File]::WriteAllText($script:AppsListFilePath, $json, [System.Text.UTF8Encoding]::new($false))

        $presets = @(Import-AppPresetsFromJson)

        $presets | Should -HaveCount 1
        $presets[0].Name | Should -Be $presetName
        $presets[0].AppIds | Should -Be @($appId)
    }

    It 'returns empty collections and reports malformed JSON' {
        'not json' | Set-Content -LiteralPath $script:AppsListFilePath
        Mock Write-Error {}
        Mock Write-Warning {}

        @(Import-AppDetailsFromJson) | Should -HaveCount 0
        @(Import-AppPresetsFromJson) | Should -HaveCount 0
        Should -Invoke Write-Error -Times 1 -Exactly
        Should -Invoke Write-Warning -Times 1 -Exactly
    }
}
