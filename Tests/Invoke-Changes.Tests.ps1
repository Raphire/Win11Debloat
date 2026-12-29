BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Backup-RegistryFeatureSelection.ps1')
    function Import-RegistryFile { param($Message, $path) }
    function Remove-SelectedApps { param($Apps, $targetUser) $true }
    function Get-TargetUserForAppRemoval { 'Bob' }
    function Invoke-ForceRemoveEdge { $true }
    function Disable-TelemetryScheduledTasks { $true }
    function Enable-TelemetryScheduledTasks { $true }
    function Generate-AppsList { @() }
    function Get-FriendlyTargetUserName { 'current user' }
    function Set-StoreSearchSuggestionsEnabledForAllUsers { $true }
    function Set-StoreSearchSuggestionsEnabled { param($StoreAppsDatabase) $true }
    function Get-StoreAppsDatabasePathForUser { param($UserName) 'store.db' }
    function Get-UserName { 'Alice' }
    function Get-AppRemovalFunction { param($appId) 'Remove-AppxApp' }
    function Disable-WindowsFeature { param($FeatureName) $true }
    function New-RegistrySettingsBackup { param($ActionableKeys, $ExtraFeatures) }
    function Invoke-SystemRestorePoint {}
    function Enable-WindowsFeature { param($FeatureName) $true }
    function Get-StartMenuBinPathForUser { param($UserName) 'start.bin' }
    function Replace-StartMenu { param($startMenuBinFile, $startMenuTemplate) $true }
    function Replace-StartMenuForAllUsers { param($startMenuTemplate) $true }
    function Set-StoreSearchSuggestionsDisabledForAllUsers { $true }
    function Set-StoreSearchSuggestionsDisabled { param($StoreAppsDatabase) $true }

    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Windows-BuildHelpers.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-TargetProfileName.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Get-PrimaryAppId.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-TweakAppRemovalSummary.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-RebootFeatureLabels.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Feature-Actions.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Invoke-Changes.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Get-CurrentTweakState.ps1')

    # Copies the shipped actions onto a fixture, so these tests cover the real Features.json declarations.
    $script:Catalog = @((Get-Content (Join-Path $PSScriptRoot '..\Config\Features.json') -Raw -Encoding UTF8 | ConvertFrom-Json).Features)
    function Add-CatalogActions {
        foreach ($featureId in $script:Features.Keys) {
            $declared = $script:Catalog | Where-Object FeatureId -eq $featureId
            foreach ($field in 'ApplyFunction', 'UndoFunction', 'RemoveApps', 'RemoveAppsForAllUsers') {
                if ($declared.$field) { $script:Features[$featureId] | Add-Member -NotePropertyName $field -NotePropertyValue $declared.$field }
            }
        }
    }

    # Builds a $script:Lang fixture whose Features section mirrors $script:Features exactly,
    # so Get-Translation resolves the same ApplyText/UndoLabel/ApplyUndoText text the fake
    # FeatureIds in this file's fixtures expect, without duplicating per-test lookup data.
    function Sync-TestLangFeatures {
        $langFeatures = @{}
        foreach ($featureId in $script:Features.Keys) {
            $feature = $script:Features[$featureId]
            $entry = @{}
            foreach ($field in 'ApplyText', 'UndoLabel', 'ApplyUndoText') {
                if ($null -ne $feature.$field) { $entry[$field] = [string]$feature.$field }
                $feature.PSObject.Properties.Remove($field)
            }
            $langFeatures[$featureId] = [PSCustomObject]$entry
        }

        $script:Lang = [PSCustomObject]@{
            LanguageCode = 'en-US'
            Chrome       = [PSCustomObject]@{}
            Features     = [PSCustomObject]$langFeatures
            UiGroups     = [PSCustomObject]@{}
            Categories   = [PSCustomObject]@{}
        }
    }
}

Describe 'Resolve-UndoRegFilePath' {
    BeforeEach {
        $script:RegfilesPath = $TestDrive
        New-Item -ItemType Directory -Path (Join-Path $TestDrive 'Undo') -Force | Out-Null
    }

    It '<Case>' -ForEach @(
        @{ Case = 'prefers an existing file in Undo'; FileName = 'feature.reg'; CreateUndoFile = $true; Expected = 'Undo\feature.reg' }
        @{ Case = 'falls back to the original file name'; FileName = 'missing.reg'; CreateUndoFile = $false; Expected = 'missing.reg' }
    ) {
        if ($CreateUndoFile) {
            '' | Set-Content -LiteralPath (Join-Path $TestDrive "Undo\$FileName")
        }

        Resolve-UndoRegFilePath -FileName $FileName | Should -Be $Expected
    }
}

Describe 'Invoke-FeatureApply' {
    BeforeEach {
        $script:Params = @{}
        $script:Features = @{
            RegistryFeature = [PSCustomObject]@{ ApplyText = 'Apply registry feature'; RegistryKey = 'feature.reg' }
            DisableTelemetry = [PSCustomObject]@{ ApplyText = 'Disable telemetry'; RegistryKey = 'telemetry.reg' }
            DisableBing = [PSCustomObject]@{ ApplyText = 'Disable Bing'; RegistryKey = 'bing.reg' }
            DisableCopilot = [PSCustomObject]@{ ApplyText = 'Disable Copilot'; RegistryKey = 'copilot.reg' }
            RemoveApps = [PSCustomObject]@{ ApplyText = 'Remove apps'; RegistryKey = '' }
            RemoveGamingApps = [PSCustomObject]@{ ApplyText = 'Remove gaming'; RegistryKey = '' }
            RemoveHPApps = [PSCustomObject]@{ ApplyText = 'Remove HP'; RegistryKey = '' }
            ForceRemoveEdge = [PSCustomObject]@{ ApplyText = 'Force remove Edge'; RegistryKey = '' }
            DisableWidgets = [PSCustomObject]@{ ApplyText = 'Disable widgets'; RegistryKey = '' }
            EnableWindowsSandbox = [PSCustomObject]@{ ApplyText = 'Enable Sandbox'; RegistryKey = '' }
            EnableWindowsSubsystemForLinux = [PSCustomObject]@{ ApplyText = 'Enable WSL'; RegistryKey = '' }
            ClearStart = [PSCustomObject]@{ ApplyText = 'Clear Start'; RegistryKey = '' }
            ReplaceStart = [PSCustomObject]@{ ApplyText = 'Replace Start'; RegistryKey = '' }
            ClearStartAllUsers = [PSCustomObject]@{ ApplyText = 'Clear Start all users'; RegistryKey = '' }
            ReplaceStartAllUsers = [PSCustomObject]@{ ApplyText = 'Replace Start all users'; RegistryKey = '' }
            DisableStoreSearchSuggestions = [PSCustomObject]@{ ApplyText = 'Disable Store suggestions'; RegistryKey = '' }
        }
        Add-CatalogActions
        Sync-TestLangFeatures
        Mock Import-RegistryFile { $true }
        Mock Remove-SelectedApps { $true }
        Mock Invoke-ForceRemoveEdge { $true }
        Mock Disable-TelemetryScheduledTasks { $true }
        Mock Generate-AppsList { @() }
        Mock Get-FriendlyTargetUserName { 'current user' }
        Mock Enable-WindowsFeature { $true }
        Mock Get-StartMenuBinPathForUser { 'start.bin' }
        Mock Get-UserName { 'Alice' }
        Mock Replace-StartMenu { $true }
        Mock Replace-StartMenuForAllUsers { $true }
        Mock Set-StoreSearchSuggestionsDisabledForAllUsers { $true }
        Mock Set-StoreSearchSuggestionsDisabled { $true }
        Mock Get-StoreAppsDatabasePathForUser { 'store.db' }
        Mock Get-Process { @() }
        Mock Stop-Process { param($InputObject) }
        Mock Write-Host {}
        Mock Write-Warning {}
    }

    It 'imports a registry-backed feature' {
        Invoke-FeatureApply -FeatureId 'RegistryFeature'

        Should -Invoke Import-RegistryFile -Times 1 -Exactly -ParameterFilter { $path -eq 'feature.reg' -and $Message -eq '> Apply registry feature...' }
        Should -Invoke Remove-SelectedApps -Times 0 -Exactly
    }

    It 'runs the telemetry side effect after importing its registry file' {
        Invoke-FeatureApply -FeatureId 'DisableTelemetry'

        Should -Invoke Import-RegistryFile -Times 1 -Exactly
        Should -Invoke Disable-TelemetryScheduledTasks -Times 1 -Exactly
    }

    It 'returns false without side effects when a registry import fails' {
        Mock Import-RegistryFile { $false }

        Invoke-FeatureApply -FeatureId 'DisableTelemetry' | Should -BeFalse

        Should -Invoke Disable-TelemetryScheduledTasks -Times 0 -Exactly
    }

    It 'does not call app removal when the generated selection is empty' {
        Invoke-FeatureApply -FeatureId 'RemoveApps'

        Should -Invoke Generate-AppsList -Times 1 -Exactly
        Should -Invoke Remove-SelectedApps -Times 0 -Exactly
    }

    It 'keeps RemoveApps selected only when there is an app to remove (<Count> apps)' -ForEach @(
        @{ Count = 0; Apps = @() }
        @{ Count = 1; Apps = @('One.App') }
    ) {
        # $PSBoundParameters is a generic dictionary whose Remove() returns a Boolean, unlike Hashtable.Remove()
        $script:Params = [System.Collections.Generic.Dictionary[string, object]]::new()
        $script:Params['RemoveApps'] = $true
        Mock Generate-AppsList { $Apps }

        $result = @(Invoke-FeatureApply -FeatureId 'RemoveApps')

        $result | Should -Be @($true)
        $script:Params.ContainsKey('RemoveApps') | Should -Be ($Count -gt 0)
    }

    It 'passes a non-empty generated selection to app removal' {
        Mock Generate-AppsList { @('One.App', 'Two.App') }

        Invoke-FeatureApply -FeatureId 'RemoveApps'

        Should -Invoke Remove-SelectedApps -Times 1 -Exactly -ParameterFilter { @($Apps).Count -eq 2 }
    }

    It 'passes <Expected> to app removal when <FeatureId> is selected too' -ForEach @(
        @{ FeatureId = 'DisableCopilot'; Expected = 'One.App,Microsoft.BingSearch,Microsoft.GamingApp' }
        @{ FeatureId = 'DisableCopilot'; Expected = 'One.App,Microsoft.BingSearch,Microsoft.GamingApp'; WhatIf = $true }
        @{ FeatureId = 'DisableBing'; Expected = 'One.App,XP9CXNGPPJ97XX,Microsoft.GamingApp' }
        # Removes its apps for the same target as the list, so these stay in the list
        @{ FeatureId = 'RemoveGamingApps'; Expected = 'One.App,XP9CXNGPPJ97XX,Microsoft.BingSearch,Microsoft.GamingApp' }
    ) {
        $script:Params = @{ RemoveApps = $true; $FeatureId = $true }
        Mock Generate-AppsList { @('One.App', 'XP9CXNGPPJ97XX', 'Microsoft.BingSearch', 'Microsoft.GamingApp') }
        # Set after the mocks, because Mock does nothing with -WhatIf
        $WhatIfPreference = [bool]$WhatIf

        Invoke-FeatureApply -FeatureId 'RemoveApps' | Should -BeTrue

        Should -Invoke Remove-SelectedApps -Times 1 -Exactly -ParameterFilter { (@($Apps) -join ',') -eq $Expected }
    }

    It 'reports when another feature already removes every selected app for all users' {
        $script:Params = @{ RemoveApps = $true; DisableCopilot = $true }
        Mock Generate-AppsList { @('XP9CXNGPPJ97XX', 'Microsoft.Copilot') }
        Mock Write-Host {}

        Invoke-FeatureApply -FeatureId 'RemoveApps' | Should -BeTrue

        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '*already remove these apps for all users' }
        Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -like '*selected for removal' }
        Should -Invoke Remove-SelectedApps -Times 1 -Exactly -ParameterFilter { @($Apps).Count -eq 0 }
    }

    It 'runs registry-backed companion app removal for <FeatureId>' -ForEach @(
        @{ FeatureId = 'DisableBing'; ExpectedApps = @('Microsoft.BingSearch') }
        @{ FeatureId = 'DisableCopilot'; ExpectedApps = @('XP9CXNGPPJ97XX', 'Microsoft.Copilot', 'ARP\Machine\X86\Microsoft Copilot') }
    ) {
        Invoke-FeatureApply -FeatureId $FeatureId
        Should -Invoke Import-RegistryFile -Times 1 -Exactly
        Should -Invoke Remove-SelectedApps -Times 1 -Exactly -ParameterFilter { (@($Apps) -join ',') -eq ($ExpectedApps -join ',') }
    }

    It 'runs the registry import, the function and the app removal in that order' {
        $script:order = [System.Collections.Generic.List[string]]::new()
        $script:Features.RegistryFeature | Add-Member -NotePropertyMembers @{ ApplyFunction = 'Disable-TelemetryScheduledTasks'; RemoveApps = @('One.App') }
        Mock Import-RegistryFile { $script:order.Add('registry'); $true }
        Mock Disable-TelemetryScheduledTasks { $script:order.Add('function'); $true }
        Mock Remove-SelectedApps { $script:order.Add('apps'); $true }

        Invoke-FeatureApply -FeatureId 'RegistryFeature' | Should -BeTrue

        $script:order | Should -Be @('registry', 'function', 'apps')
    }

    It 'returns false and skips app removal when the function fails' {
        $script:Features.RegistryFeature | Add-Member -NotePropertyMembers @{ ApplyFunction = 'Disable-TelemetryScheduledTasks'; RemoveApps = @('One.App') }
        Mock Disable-TelemetryScheduledTasks { $false }

        Invoke-FeatureApply -FeatureId 'RegistryFeature' | Should -BeFalse

        Should -Invoke Remove-SelectedApps -Times 0 -Exactly
    }

    It 'uses the last output value as the result of an apply function' -ForEach @(
        @{ Result = $false }
        @{ Result = $true }
    ) {
        $script:functionResult = $Result
        Mock Disable-TelemetryScheduledTasks { 'stray output'; $script:functionResult }

        Invoke-FeatureApply -FeatureId 'DisableTelemetry' | Should -Be $Result
    }

    It 'treats an apply function without a result as a failure' {
        Mock Disable-TelemetryScheduledTasks {}
        Invoke-FeatureApply -FeatureId 'DisableTelemetry' | Should -BeFalse
    }

    It 'removes the apps of <FeatureId> for <Expected> when Bob is the app-removal target' -ForEach @(
        @{ FeatureId = 'DisableWidgets'; Expected = 'AllUsers' }
        @{ FeatureId = 'DisableCopilot'; Expected = 'AllUsers' }
        @{ FeatureId = 'DisableBing'; Expected = 'AllUsers' }
        @{ FeatureId = 'RemoveGamingApps'; Expected = 'Bob' }
        @{ FeatureId = 'RemoveHPApps'; Expected = 'Bob' }
    ) {
        Invoke-FeatureApply -FeatureId $FeatureId | Should -BeTrue
        Should -Invoke Remove-SelectedApps -Times 1 -Exactly
        Should -Invoke Remove-SelectedApps -Times 1 -Exactly -ParameterFilter { $targetUser -eq $Expected }
    }

    It 'returns false when the declared app removal fails' {
        Mock Remove-SelectedApps { $false }
        Invoke-FeatureApply -FeatureId 'DisableBing' | Should -BeFalse
    }

    It 'rejects a function outside the allowlist before changing anything' {
        $script:Features.RegistryFeature | Add-Member -NotePropertyName ApplyFunction -NotePropertyValue 'Get-Process'

        Invoke-FeatureApply -FeatureId 'RegistryFeature' | Should -BeFalse

        Should -Invoke Get-Process -Times 0 -Exactly
        Should -Invoke Import-RegistryFile -Times 0 -Exactly
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like "Failed to apply 'Apply registry feature'*'Get-Process' is not a supported feature function*" }
    }

    It 'writes one progress header for <FeatureId>' -ForEach @(
        @{ FeatureId = 'RemoveGamingApps'; Header = '> Remove gaming...' }
        @{ FeatureId = 'DisableWidgets'; Header = '> Disable widgets...' }
        @{ FeatureId = 'ForceRemoveEdge'; Header = '> Force remove Edge...' }
        @{ FeatureId = 'ClearStart'; Header = '> Clear Start for user Alice...' }
        @{ FeatureId = 'RemoveApps'; Header = '> Remove apps for current user...' }
    ) {
        Invoke-FeatureApply -FeatureId $FeatureId
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '> *' }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq $Header }
    }

    It 'forcefully removes Edge when requested' {
        Invoke-FeatureApply -FeatureId 'ForceRemoveEdge'

        Should -Invoke Invoke-ForceRemoveEdge -Times 1 -Exactly
        Should -Invoke Import-RegistryFile -Times 0 -Exactly
        Should -Invoke Remove-SelectedApps -Times 0 -Exactly
    }

    It 'returns false when applying a feature throws' {
        Mock Invoke-ForceRemoveEdge { throw 'access denied' }

        Invoke-FeatureApply -FeatureId 'ForceRemoveEdge' | Should -BeFalse

        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -match "Failed to apply 'Force remove Edge'.*access denied" }
    }

    It 'returns false for an unknown feature' {
        Invoke-FeatureApply -FeatureId 'Unknown' | Should -BeFalse

        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -match "Unknown feature 'Unknown'.*could not be applied" }
    }

    It 'uses the expected static app list for <FeatureId>' -ForEach @(
        @{ FeatureId = 'RemoveGamingApps'; MinimumCount = 3; ExpectedApp = 'Microsoft.GamingApp' }
        @{ FeatureId = 'RemoveHPApps'; MinimumCount = 10; ExpectedApp = 'AD2F1837.myHP' }
        @{ FeatureId = 'DisableWidgets'; MinimumCount = 3; ExpectedApp = 'MicrosoftWindows.Client.WebExperience' }
    ) {
        Invoke-FeatureApply -FeatureId $FeatureId
        Should -Invoke Remove-SelectedApps -Times 1 -Exactly -ParameterFilter { @($Apps).Count -ge $MinimumCount -and $Apps -contains $ExpectedApp }
    }

    It 'does not stop widget processes in WhatIf mode' {
        $script:Params = @{ WhatIf = $true }
        Invoke-FeatureApply -FeatureId 'DisableWidgets'
        Should -Invoke Get-Process -Times 0 -Exactly
        Should -Invoke Stop-Process -Times 0 -Exactly
    }

    It 'stops widget processes without a confirmation prompt before removing widget packages' {
        $calls = [System.Collections.Generic.List[string]]::new()
        Mock Get-Process {
            [PSCustomObject]@{ Name = 'Widgets'; Id = 1; Path = 'C:\Program Files\WindowsApps\MicrosoftWindows.Client.WebExperience_1.0_x64__cw5n1h2txyewy\Dashboard\Widgets.exe' }
            [PSCustomObject]@{ Name = 'WidgetService'; Id = 2; Path = 'C:\Program Files\WindowsApps\Microsoft.WidgetsPlatformRuntime_1.0_x64__8wekyb3d8bbwe\WidgetService\WidgetService.exe' }
            [PSCustomObject]@{ Name = 'MyWidgets'; Id = 3; Path = 'C:\Program Files\MyWidgets\MyWidgets.exe' }
            [PSCustomObject]@{ Name = 'WidgetLauncher'; Id = 4; Path = 'C:\Program Files\WindowsApps\Contoso.WidgetLauncher_1.0_x64__abc\WidgetLauncher.exe' }
            [PSCustomObject]@{ Name = 'WidgetProtected'; Id = 5; Path = $null }
        }
        Mock Stop-Process { $calls.Add("Stop $Id") }
        Mock Remove-SelectedApps { $calls.Add('Remove'); $true }

        Invoke-FeatureApply -FeatureId 'DisableWidgets'

        Should -Invoke Stop-Process -Times 2 -Exactly -ParameterFilter { $Force -and $ErrorAction -eq 'SilentlyContinue' }
        @($calls) | Should -Be @('Stop 1', 'Stop 2', 'Remove')
    }

    It 'enables the expected optional Windows features' {
        Invoke-FeatureApply -FeatureId 'EnableWindowsSandbox'
        Invoke-FeatureApply -FeatureId 'EnableWindowsSubsystemForLinux'
        Should -Invoke Enable-WindowsFeature -Times 1 -Exactly -ParameterFilter { $FeatureName -eq 'Containers-DisposableClientVM' }
        Should -Invoke Enable-WindowsFeature -Times 1 -Exactly -ParameterFilter { $FeatureName -eq 'VirtualMachinePlatform' }
        Should -Invoke Enable-WindowsFeature -Times 1 -Exactly -ParameterFilter { $FeatureName -eq 'Microsoft-Windows-Subsystem-Linux' }
    }

    It 'applies current-user Start layouts only when a target path resolves' {
        $script:Params = @{ ReplaceStart = 'template.bin' }
        Invoke-FeatureApply -FeatureId 'ClearStart'
        Invoke-FeatureApply -FeatureId 'ReplaceStart'
        Should -Invoke Replace-StartMenu -Times 1 -Exactly -ParameterFilter { $startMenuBinFile -eq 'start.bin' -and -not $startMenuTemplate }
        Should -Invoke Replace-StartMenu -Times 1 -Exactly -ParameterFilter { $startMenuBinFile -eq 'start.bin' -and $startMenuTemplate -eq 'template.bin' }

        Mock Get-StartMenuBinPathForUser { throw 'Unable to find user directory path' }
        Invoke-FeatureApply -FeatureId 'ClearStart' | Should -BeFalse
        Should -Invoke Replace-StartMenu -Times 2 -Exactly
    }

    It 'applies all-user Start templates correctly' {
        $script:Params = @{ ReplaceStartAllUsers = 'all-users.bin' }
        Invoke-FeatureApply -FeatureId 'ClearStartAllUsers'
        Invoke-FeatureApply -FeatureId 'ReplaceStartAllUsers'
        Should -Invoke Replace-StartMenuForAllUsers -Times 2 -Exactly
        Should -Invoke Replace-StartMenuForAllUsers -Times 1 -Exactly -ParameterFilter { $null -eq $startMenuTemplate }
        Should -Invoke Replace-StartMenuForAllUsers -Times 1 -Exactly -ParameterFilter { $startMenuTemplate -eq 'all-users.bin' }
    }

    It 'applies Store-search scope to all users during Sysprep' {
        $script:Params = @{ Sysprep = $true }
        Invoke-FeatureApply -FeatureId 'DisableStoreSearchSuggestions'

        Should -Invoke Set-StoreSearchSuggestionsDisabledForAllUsers -Times 1 -Exactly
        Should -Invoke Set-StoreSearchSuggestionsDisabled -Times 0 -Exactly
    }

    It 'reports a failure when the Store database of the target user cannot be resolved' {
        $script:Params = @{ User = 'Alice' }
        Mock Get-StoreAppsDatabasePathForUser { throw 'Unable to find user directory path' }

        Invoke-FeatureApply -FeatureId 'DisableStoreSearchSuggestions' | Should -BeFalse

        Should -Invoke Set-StoreSearchSuggestionsDisabled -Times 0 -Exactly
    }
}

Describe 'Invoke-ApplyFeatures' {
    BeforeEach {
        $script:CompletedFeatures = [ordered]@{}
        $script:CancelRequested = $false
        $script:Features = @{
            One = [PSCustomObject]@{ ApplyText = 'Apply one' }
            Two = [PSCustomObject]@{ ApplyText = 'Apply two' }
        }
        Sync-TestLangFeatures
        $script:progressCalls = New-Object System.Collections.Generic.List[object]
        $script:ApplyProgressCallback = { param($Step, $Total, $Text) $script:progressCalls.Add(@($Step, $Total, $Text)) }
        Mock Invoke-FeatureApply { $true }
    }

    It 'reports progress and applies each feature in order' {
        Invoke-ApplyFeatures -FeatureIds @('One', 'Two') -StartStep 3 -TotalSteps 5

        Should -Invoke Invoke-FeatureApply -Times 2 -Exactly
        $script:progressCalls | Should -HaveCount 2
        $script:progressCalls[0] | Should -Be @(3, 5, 'Apply one')
        $script:progressCalls[1] | Should -Be @(4, 5, 'Apply two')
    }

    It 'stops before processing work when cancellation was requested' {
        $script:CancelRequested = $true

        Invoke-ApplyFeatures -FeatureIds @('One', 'Two') -StartStep 1 -TotalSteps 2

        Should -Invoke Invoke-FeatureApply -Times 0 -Exactly
        $script:progressCalls | Should -HaveCount 0
    }

    It 'does not count an interrupted application as a failed feature' {
        $script:FeatureFailures = 0
        Mock Invoke-FeatureApply { $script:CancelRequested = $true; $false }

        Invoke-ApplyFeatures -FeatureIds @('One', 'Two') -StartStep 1 -TotalSteps 2

        $script:FeatureFailures | Should -Be 0
        Should -Invoke Invoke-FeatureApply -Times 1 -Exactly
    }

    It 'does not count a failed app removal as a failed feature too' {
        $script:FeatureFailures = 0
        $script:AppRemovalFailures = 0
        Mock Invoke-FeatureApply { $script:AppRemovalFailures++; $false }

        Invoke-ApplyFeatures -FeatureIds @('One') -StartStep 1 -TotalSteps 1

        $script:FeatureFailures | Should -Be 0
        $script:AppRemovalFailures | Should -Be 1
    }

    It 'counts a failed feature application and continues with later features' {
        $script:FeatureFailures = 0
        Mock Invoke-FeatureApply {
            param($FeatureId)
            return ($FeatureId -ne 'One')
        }

        Invoke-ApplyFeatures -FeatureIds @('One', 'Two') -StartStep 1 -TotalSteps 2

        $script:FeatureFailures | Should -Be 1
        $script:CompletedFeatures.Contains('One') | Should -BeFalse
        $script:CompletedFeatures['Two'] | Should -Be 'Label'
        Should -Invoke Invoke-FeatureApply -Times 2 -Exactly
    }
}

Describe 'Invoke-UndoFeatures' {
    BeforeEach {
        $script:CompletedFeatures = [ordered]@{}
        $script:CancelRequested = $false
        $script:ApplyProgressCallback = $null
        $script:Features = @{
            RegistryUndo = [PSCustomObject]@{ UndoLabel = 'Undo registry'; ApplyUndoText = 'Restoring registry'; RegistryUndoKey = 'undo.reg' }
            CustomUndo = [PSCustomObject]@{ UndoLabel = 'Undo custom'; ApplyUndoText = ''; RegistryUndoKey = '' }
        }
        Sync-TestLangFeatures
        Mock Resolve-UndoRegFilePath { param($FileName) "Undo\$FileName" }
        Mock Import-RegistryFile { $true }
        Mock Invoke-FeatureUndo { $true }
    }

    It 'delegates registry-backed undo work to the feature undo handler' {
        Invoke-UndoFeatures -FeatureIds @('RegistryUndo') -StartStep 1 -TotalSteps 1

        Should -Invoke Invoke-FeatureUndo -Times 1 -Exactly -ParameterFilter { $FeatureId -eq 'RegistryUndo' }
        $script:CompletedFeatures['RegistryUndo'] | Should -Be 'UndoLabel'
    }

    It 'handles unknown and custom features without attempting a registry import' {
        Invoke-UndoFeatures -FeatureIds @('CustomUndo', 'Unknown') -StartStep 1 -TotalSteps 2

        Should -Invoke Import-RegistryFile -Times 0 -Exactly
        Should -Invoke Invoke-FeatureUndo -Times 2 -Exactly
    }

    It 'counts one failure when a feature undo fails' {
        $script:FeatureFailures = 0
        $script:CompletedFeatures['RegistryUndo'] = 'Label'
        Mock Invoke-FeatureUndo { $false }

        Invoke-UndoFeatures -FeatureIds @('RegistryUndo') -StartStep 1 -TotalSteps 1

        $script:FeatureFailures | Should -Be 1
        $script:CompletedFeatures['RegistryUndo'] | Should -Be 'Label'
        Should -Invoke Invoke-FeatureUndo -Times 1 -Exactly
    }

    It 'does not count an interrupted undo as a failed feature' {
        $script:FeatureFailures = 0
        Mock Invoke-FeatureUndo { $script:CancelRequested = $true; $false }

        Invoke-UndoFeatures -FeatureIds @('RegistryUndo') -StartStep 1 -TotalSteps 1

        $script:FeatureFailures | Should -Be 0
        $script:CompletedFeatures.Count | Should -Be 0
    }

    It 'stops before undoing when cancellation is requested' {
        $script:CancelRequested = $true

        Invoke-UndoFeatures -FeatureIds @('RegistryUndo') -StartStep 1 -TotalSteps 1

        Should -Invoke Import-RegistryFile -Times 0 -Exactly
        Should -Invoke Invoke-FeatureUndo -Times 0 -Exactly
    }
}

Describe 'Invoke-FeatureUndo' {
    BeforeEach {
        $script:Params = @{}
        $script:Features = @{
            EnableWindowsSandbox = [PSCustomObject]@{ ApplyUndoText = 'Disable Sandbox' }
            EnableWindowsSubsystemForLinux = [PSCustomObject]@{ ApplyUndoText = 'Disable WSL' }
            DisableTelemetry = [PSCustomObject]@{}
            DisableStoreSearchSuggestions = [PSCustomObject]@{}
        }
        Add-CatalogActions
        Sync-TestLangFeatures
        Mock Set-StoreSearchSuggestionsEnabledForAllUsers { $true }
        Mock Set-StoreSearchSuggestionsEnabled { $true }
        Mock Get-StoreAppsDatabasePathForUser { 'store.db' }
        Mock Get-UserName { 'Alice' }
        Mock Disable-WindowsFeature { $true }
        Mock Enable-TelemetryScheduledTasks { $true }
        Mock Import-RegistryFile { $true }
        Mock Resolve-UndoRegFilePath { param($FileName) "Undo\$FileName" }
        Mock Write-Host {}
    }

    It 'undoes Store search suggestions for the selected target scope' -ForEach @(
        @{ Params = @{ Sysprep = $true }; AllUsers = 1; CurrentUser = 0 }
        @{ Params = @{}; AllUsers = 0; CurrentUser = 1 }
    ) {
        $script:Params = $Params
        Invoke-FeatureUndo -FeatureId 'DisableStoreSearchSuggestions'
        Should -Invoke Set-StoreSearchSuggestionsEnabledForAllUsers -Times $AllUsers -Exactly
        Should -Invoke Set-StoreSearchSuggestionsEnabled -Times $CurrentUser -Exactly -ParameterFilter { $StoreAppsDatabase -eq 'store.db' }
    }

    It 'disables both WSL optional features in dependency-safe order' {
        $script:disabledFeatures = [System.Collections.Generic.List[string]]::new()
        Mock Disable-WindowsFeature { param($FeatureName) $script:disabledFeatures.Add($FeatureName); $true }
        Invoke-FeatureUndo -FeatureId 'EnableWindowsSubsystemForLinux'
        $script:disabledFeatures | Should -Be @('Microsoft-Windows-Subsystem-Linux', 'VirtualMachinePlatform')
    }

    It 'uses the language catalog for undo messages without display metadata' {
        Invoke-FeatureUndo -FeatureId 'EnableWindowsSandbox' | Should -BeTrue

        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '> Disable Sandbox...' }
    }

    It 'disables Sandbox and re-enables telemetry tasks' {
        $script:Features.DisableTelemetry = [PSCustomObject]@{ ApplyUndoText = 'Enable telemetry'; RegistryUndoKey = 'enable-telemetry.reg'; UndoFunction = 'Enable-TelemetryScheduledTasks' }
        Invoke-FeatureUndo -FeatureId 'EnableWindowsSandbox'
        Invoke-FeatureUndo -FeatureId 'DisableTelemetry'
        Should -Invoke Disable-WindowsFeature -Times 1 -Exactly -ParameterFilter { $FeatureName -eq 'Containers-DisposableClientVM' }
        Should -Invoke Enable-TelemetryScheduledTasks -Times 1 -Exactly
        Should -Invoke Import-RegistryFile -Times 1 -Exactly -ParameterFilter { $path -eq 'Undo\enable-telemetry.reg' }
    }

    It 'returns false without side effects when a registry undo import fails' {
        $script:Features.DisableTelemetry = [PSCustomObject]@{ ApplyUndoText = 'Enable telemetry'; RegistryUndoKey = 'enable-telemetry.reg'; UndoFunction = 'Enable-TelemetryScheduledTasks' }
        Mock Import-RegistryFile { $false }

        Invoke-FeatureUndo -FeatureId 'DisableTelemetry' | Should -BeFalse

        Should -Invoke Enable-TelemetryScheduledTasks -Times 0 -Exactly
    }

    It 'uses the last output value as the result of an undo function' {
        Mock Disable-WindowsFeature { 'stray output'; $false }
        Invoke-FeatureUndo -FeatureId 'EnableWindowsSandbox' | Should -Be $false
    }

    It 'rejects an undo function outside the allowlist before changing anything' {
        $script:Features.DisableTelemetry = [PSCustomObject]@{ RegistryUndoKey = 'enable-telemetry.reg'; UndoFunction = 'Get-Process' }
        Mock Get-Process {}
        Mock Write-Warning {}

        Invoke-FeatureUndo -FeatureId 'DisableTelemetry' | Should -BeFalse

        Should -Invoke Get-Process -Times 0 -Exactly
        Should -Invoke Import-RegistryFile -Times 0 -Exactly
    }

    It 'does not reinstall removed apps, and needs a registry file or undo function to undo' {
        $script:Features.DisableBing = [PSCustomObject]@{ RegistryUndoKey = 'bing.reg'; RemoveApps = @('Microsoft.BingSearch') }
        $script:Features.DisableWidgets = [PSCustomObject]@{ ApplyFunction = 'Stop-WidgetProcesses'; RemoveApps = @('One.App') }
        Mock Remove-SelectedApps {}
        Mock Write-Warning {}

        Invoke-FeatureUndo -FeatureId 'DisableBing' | Should -BeTrue
        Invoke-FeatureUndo -FeatureId 'DisableWidgets' | Should -BeFalse

        Should -Invoke Remove-SelectedApps -Times 0 -Exactly
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -eq "Feature 'DisableWidgets' does not support undo." }
    }

    It 'warns and returns false for an unknown feature' {
        Mock Write-Warning {}

        Invoke-FeatureUndo -FeatureId 'Unknown' | Should -BeFalse

        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -match "Unknown feature 'Unknown'.*could not be undone" }
    }
}

Describe 'Invoke-AllChanges' {
    BeforeEach {
        $script:AppRemovalAliases = $null
        $script:Params = @{ RegistryApply = $true; CustomApply = $true }
        $script:UndoParams = @{ RegistryUndo = $true }
        $script:ControlParams = @('WhatIf', 'Silent', 'User', 'Sysprep')
        $script:Features = @{
            RegistryApply = [PSCustomObject]@{ RegistryKey = 'apply.reg' }
            CustomApply = [PSCustomObject]@{ RegistryKey = '' }
            RegistryUndo = [PSCustomObject]@{ RegistryUndoKey = 'undo.reg' }
        }
        $script:CancelRequested = $false
        $script:ApplyProgressCallback = $null
        Mock Test-RunningAsSystem { $false }
        Mock Get-CurrentWindowsBuild { 26100 }
        Mock Resolve-UndoRegFilePath { param($FileName) "Undo\$FileName" }
        Mock New-RegistrySettingsBackup {}
        Mock Invoke-SystemRestorePoint { $true }
        Mock Invoke-ApplyFeatures {}
        Mock Invoke-UndoFeatures {}
        Mock Write-Host {}
        Mock Write-Warning {}
    }

    It 'backs up registry work before applying and undoing selected features' {
        $script:order = [System.Collections.Generic.List[string]]::new()
        Mock New-RegistrySettingsBackup { $script:order.Add('backup') }
        Mock Invoke-ApplyFeatures { $script:order.Add('apply') }
        Mock Invoke-UndoFeatures { $script:order.Add('undo') }

        Invoke-AllChanges

        $script:order | Should -Be @('backup', 'apply', 'undo')
        Should -Invoke New-RegistrySettingsBackup -Times 1 -Exactly -ParameterFilter {
            $ActionableKeys -contains 'RegistryApply' -and @($ExtraFeatures).Count -eq 1 -and $ExtraFeatures[0].RegistryUndoKey -eq 'undo.reg'
        }
    }

    It 'backs up a value-only undo without an apply selection' {
        $script:Params = @{}
        $script:Features.RegistryUndo = [PSCustomObject]@{
            UndoFunction = 'Enable-StickyKeysShortcut'
            RegistryValues = @(@{ Path = 'HKEY_CURRENT_USER\Control Panel\Accessibility\StickyKeys'; Name = 'Flags' })
        }

        Invoke-AllChanges

        Should -Invoke New-RegistrySettingsBackup -Times 1 -Exactly -ParameterFilter {
            $ActionableKeys.Count -eq 0 -and $ExtraFeatures[0].RegistryValues[0].Name -eq 'Flags'
        }
    }

    It 'backs up a custom feature with declared values when it is the only selection' {
        $script:Params = @{ CustomApply = $true }
        $script:UndoParams = @{}
        $script:Features.CustomApply = [PSCustomObject]@{
            RegistryValues = @(@{ Path = 'HKEY_CURRENT_USER\Software\Example'; Name = 'Value' })
        }

        Invoke-AllChanges

        Should -Invoke New-RegistrySettingsBackup -Times 1 -Exactly -ParameterFilter { $ActionableKeys -contains 'CustomApply' }
        Should -Invoke Invoke-ApplyFeatures -Times 1 -Exactly
    }

    It 'prevents every mutation when registry backup creation fails' {
        Mock New-RegistrySettingsBackup { throw 'disk full' }
        { Invoke-AllChanges } | Should -Throw 'Registry backup failed before applying changes.*disk full'
        Should -Invoke Invoke-ApplyFeatures -Times 0 -Exactly
        Should -Invoke Invoke-UndoFeatures -Times 0 -Exactly
        Should -Invoke Invoke-SystemRestorePoint -Times 0 -Exactly
    }

    It 'does not create a registry backup when explicitly skipped' {
        $script:Params['SkipRegistryBackup'] = $true

        Invoke-AllChanges

        Should -Invoke New-RegistrySettingsBackup -Times 0 -Exactly
        Should -Invoke Invoke-ApplyFeatures -Times 1 -Exactly
        Should -Invoke Invoke-UndoFeatures -Times 1 -Exactly
    }

    It 'does not run when cancellation was already requested' {
        $script:CancelRequested = $true
        Invoke-AllChanges
        Should -Invoke New-RegistrySettingsBackup -Times 0 -Exactly
        Should -Invoke Invoke-ApplyFeatures -Times 0 -Exactly
        Should -Invoke Invoke-UndoFeatures -Times 0 -Exactly
    }

    It 'reports earlier app failures but skips undo when cancelled during apply' {
        Mock Invoke-ApplyFeatures {
            $script:AppRemovalIssues['One.App'] = 'Failed'
            $script:CancelRequested = $true
        }
        Invoke-AllChanges
        Should -Invoke Invoke-ApplyFeatures -Times 1 -Exactly
        Should -Invoke Invoke-UndoFeatures -Times 0 -Exactly
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*One.App*' }
    }

    It 'prevents every change when the account for the app removal can not be looked up' {
        Mock Get-TargetUserForAppRemoval { throw 'Unable to look up the account' }
        $script:Params['CreateRestorePoint'] = $true

        { Invoke-AllChanges } | Should -Throw '*Unable to look up the account*'

        foreach ($command in 'New-RegistrySettingsBackup', 'Invoke-SystemRestorePoint', 'Invoke-ApplyFeatures', 'Invoke-UndoFeatures') {
            Should -Invoke $command -Times 0 -Exactly
        }
    }

    It 'rejects SYSTEM execution without an explicit user target' {
        Mock Test-RunningAsSystem { $true }
        { Invoke-AllChanges } | Should -Throw "Win11Debloat is running as the SYSTEM account*"
        Should -Invoke New-RegistrySettingsBackup -Times 0 -Exactly
    }

    It 'allows SYSTEM execution with an explicit target and filters control parameters from features' {
        Mock Test-RunningAsSystem { $true }
        $script:Params = @{ User = 'Alice'; WhatIf = $true; CustomApply = $true }
        Invoke-AllChanges
        Should -Invoke New-RegistrySettingsBackup -Times 0 -Exactly
        Should -Invoke Invoke-ApplyFeatures -Times 1 -Exactly -ParameterFilter {
            @($FeatureIds).Count -eq 1 -and $FeatureIds[0] -eq 'CustomApply'
        }
    }

    It 'sequences an optional restore point before feature application' {
        $script:Params = @{ CreateRestorePoint = $true; CustomApply = $true }
        $script:UndoParams = @{}
        $script:order = [System.Collections.Generic.List[string]]::new()
        Mock Invoke-SystemRestorePoint { $script:order.Add('restore-point'); $true }
        Mock Invoke-ApplyFeatures { $script:order.Add('apply') }
        Invoke-AllChanges
        $script:order | Should -Be @('restore-point', 'apply')
    }

    It 'counts a restore point failure as a feature failure when the user chooses to continue' {
        $script:Params = @{ CreateRestorePoint = $true; CustomApply = $true }
        $script:UndoParams = @{}
        Mock Invoke-SystemRestorePoint { $false }

        Invoke-AllChanges

        $script:FeatureFailures | Should -Be 1
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -match '1 feature change\(s\) failed\.' }
    }

    It 'lists each app once and counts only failures when the <First> Edge ID is processed first' -ForEach @(
        @{ First = 'failed'; Issues = [ordered]@{ 'XPFFTQ037JWMHS' = 'Failed'; 'Microsoft.Edge' = 'Unverified'; 'XP9CXNGPPJ97XX' = 'Failed'; 'Other.App' = 'Unverified' } }
        @{ First = 'unverified'; Issues = [ordered]@{ 'Microsoft.Edge' = 'Unverified'; 'XPFFTQ037JWMHS' = 'Failed'; 'XP9CXNGPPJ97XX' = 'Failed'; 'Other.App' = 'Unverified' } }
    ) {
        $script:Params = @{ CustomApply = $true }
        $script:UndoParams = @{}
        $script:issues = $Issues
        Mock Invoke-ApplyFeatures {
            $script:AppRemovalAliases = @{ 'XPFFTQ037JWMHS' = 'Microsoft.Edge' }
            $script:AppRemovalFailures = 4
            $script:AppRemovalIssues = $script:issues
        }
        Mock Get-Translation { 'Microsoft Copilot' } -ParameterFilter { $Key -eq 'XP9CXNGPPJ97XX' }

        Invoke-AllChanges

        $script:AppRemovalFailures | Should -Be 2
        $script:AppRemovalVerificationUnavailable | Should -BeTrue
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter {
            $Message -eq "2 app removal(s) failed:`n  - Microsoft.Edge`n  - Microsoft Copilot"
        }
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter {
            $Message -eq "Unable to verify removal of the following apps:`n  - Other.App"
        }
    }

    It 'suppresses an unverified alias of a deferred app but retains a real failure' {
        $script:Params = @{ CustomApply = $true }
        $script:UndoParams = @{}
        Mock Invoke-ApplyFeatures {
            $script:AppRemovalAliases = @{ 'XPFFTQ037JWMHS' = 'Microsoft.Edge' }
            $script:WingetDeferredRemovals = @{ 'Microsoft.Edge' = 'Alice'; 'Microsoft.OneDrive' = 'Alice' }
            $script:AppRemovalIssues = @{ 'XPFFTQ037JWMHS' = 'Unverified'; 'Microsoft.OneDrive' = 'Failed' }
        }

        Invoke-AllChanges

        $script:AppRemovalFailures | Should -Be 1
        $script:AppRemovalVerificationUnavailable | Should -BeFalse
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*Microsoft.OneDrive*' }
    }

    It 'keeps an unverified removal when the uninstall is only scheduled for other users' {
        $script:Params = @{ CustomApply = $true }
        $script:UndoParams = @{}
        Mock Invoke-ApplyFeatures {
            $script:WingetDeferredRemovals = @{ 'Microsoft.OneDrive' = 'OtherUsers' }
            $script:AppRemovalIssues = @{ 'Microsoft.OneDrive' = 'Unverified' }
        }

        Invoke-AllChanges

        $script:AppRemovalVerificationUnavailable | Should -BeTrue
    }

    It 'warns when app removals could not be verified' {
        $script:Params = @{ CustomApply = $true }
        $script:UndoParams = @{}
        Mock Invoke-ApplyFeatures { $script:AppRemovalIssues['One.App'] = 'Unverified' }

        Invoke-AllChanges

        $script:AppRemovalFailures | Should -Be 0
        $script:AppRemovalVerificationUnavailable | Should -BeTrue
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like 'Unable to verify*One.App' }
        Should -Invoke Write-Warning -Times 0 -Exactly -ParameterFilter { $Message -like '*app removal(s) failed*' }
    }

}

Describe 'Invoke-AllChanges build gate' {
    BeforeEach {
        $script:Params = @{ Modern = $true; Legacy = $true; Anyone = $true }
        $script:UndoParams = @{ ModernUndo = $true }
        $script:ControlParams = @('WhatIf', 'Silent', 'User', 'Sysprep')
        $script:Features = @{
            Modern     = [PSCustomObject]@{ RegistryKey = 'modern.reg'; MinVersion = 22621; MaxVersion = $null }
            Legacy     = [PSCustomObject]@{ RegistryKey = 'legacy.reg'; MinVersion = $null; MaxVersion = 21999 }
            Anyone     = [PSCustomObject]@{ RegistryKey = 'anyone.reg' }
            ModernUndo = [PSCustomObject]@{ RegistryUndoKey = 'undo.reg'; MinVersion = 22621; MaxVersion = $null }
        }
        $script:CancelRequested = $false
        $script:ApplyProgressCallback = $null
        $warnings = [System.Collections.Generic.List[string]]::new()
        Mock Test-RunningAsSystem { $false }
        Mock Resolve-UndoRegFilePath { param($FileName) "Undo\$FileName" }
        Mock New-RegistrySettingsBackup {}
        Mock Invoke-SystemRestorePoint { $true }
        Mock Invoke-ApplyFeatures {}
        Mock Invoke-UndoFeatures {}
        Mock Write-Host {}
        Mock Write-Warning { $warnings.Add([string]$Message) }
    }

    It 'skips features that need a newer build and keeps the rest' {
        Mock Get-CurrentWindowsBuild { 19045 }

        Invoke-AllChanges

        Should -Invoke Invoke-ApplyFeatures -Times 1 -Exactly -ParameterFilter {
            @($FeatureIds).Count -eq 2 -and $FeatureIds -contains 'Legacy' -and $FeatureIds -contains 'Anyone'
        }
        $warnings | Should -HaveCount 1
        $warnings[0] | Should -BeLike 'Skipping Modern: * build 22621 or newer*build 19045*'
    }

    It 'skips features that are only supported on an older build' {
        Mock Get-CurrentWindowsBuild { 26100 }

        Invoke-AllChanges

        Should -Invoke Invoke-ApplyFeatures -Times 1 -Exactly -ParameterFilter {
            @($FeatureIds).Count -eq 2 -and $FeatureIds -contains 'Modern' -and $FeatureIds -contains 'Anyone'
        }
        $warnings | Should -HaveCount 1
        $warnings[0] | Should -BeLike 'Skipping Legacy: * build 21999 or older*build 26100*'
    }

    It 'does not back up the registry keys of skipped features' {
        Mock Get-CurrentWindowsBuild { 19045 }

        Invoke-AllChanges

        Should -Invoke New-RegistrySettingsBackup -Times 1 -Exactly -ParameterFilter {
            $ActionableKeys -notcontains 'Modern' -and $ActionableKeys -contains 'Legacy'
        }
    }

    It 'does not apply anything gated when every selected feature is skipped' {
        Mock Get-CurrentWindowsBuild { 19045 }
        $script:Params = @{ Modern = $true }
        $script:UndoParams = @{}

        Invoke-AllChanges

        Should -Invoke Invoke-ApplyFeatures -Times 0 -Exactly
        Should -Invoke New-RegistrySettingsBackup -Times 0 -Exactly
        $warnings | Should -HaveCount 1
    }

    It 'applies every feature when the build cannot be read' {
        Mock Get-CurrentWindowsBuild { $null }

        Invoke-AllChanges

        Should -Invoke Invoke-ApplyFeatures -Times 1 -Exactly -ParameterFilter { @($FeatureIds).Count -eq 3 }
        $warnings | Should -HaveCount 0
    }

    It 'drops skipped features from the parameters and leaves them out of the reboot advice' {
        Mock Invoke-ApplyFeatures { foreach ($id in $FeatureIds) { $script:CompletedFeatures[$id] = 'Label' } }
        Mock Get-CurrentWindowsBuild { 19045 }
        Mock Get-Translation { $Key }
        $script:Features['Modern'] | Add-Member -NotePropertyName RequiresReboot -NotePropertyValue $true
        $script:Features['Legacy'] | Add-Member -NotePropertyName RequiresReboot -NotePropertyValue $true

        Invoke-AllChanges

        $script:Params.ContainsKey('Modern') | Should -BeFalse
        $script:Params.ContainsKey('Legacy') | Should -BeTrue
        $labels = @(Get-RebootFeatureLabels)
        $labels | Should -Contain 'Legacy'
        $labels | Should -Not -Contain 'Modern'
    }

    It 'lists the features that require a reboot once for <Target>' -ForEach @(
        @{ Target = 'the current user'; Extra = @{} }
        @{ Target = 'another user'; Extra = @{ User = 'Alice' } }
        @{ Target = 'Sysprep'; Extra = @{ Sysprep = $true } }
    ) {
        Mock Invoke-ApplyFeatures { foreach ($id in $FeatureIds) { $script:CompletedFeatures[$id] = 'Label' } }
        Mock Get-CurrentWindowsBuild { 26200 }
        Mock Get-Translation { $Key }
        Mock Write-Host {}
        $script:ControlParams = @('User', 'Sysprep')
        $script:Params = @{ Legacy = $true; Anyone = $true } + $Extra
        $script:Features['Legacy'].MaxVersion = $null
        $script:Features['Legacy'] | Add-Member -NotePropertyName RequiresReboot -NotePropertyValue $true

        Invoke-AllChanges

        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '*requires a reboot*' }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq "Warning: 'Legacy' requires a reboot to take full effect" }
    }

    It 'does not write anything to the output when it skips a feature' {
        Mock Get-CurrentWindowsBuild { 19045 }
        # $PSBoundParameters is a generic dictionary whose Remove() returns a Boolean, unlike Hashtable.Remove()
        $script:Params = [System.Collections.Generic.Dictionary[string, object]]::new()
        $script:Params['Modern'] = $true
        $script:Params['Anyone'] = $true

        @(Invoke-AllChanges) | Should -HaveCount 0
        $script:Params.ContainsKey('Modern') | Should -BeFalse
    }

    It 'leaves undo selections alone' {
        Mock Get-CurrentWindowsBuild { 19045 }

        Invoke-AllChanges

        Should -Invoke Invoke-UndoFeatures -Times 1 -Exactly -ParameterFilter {
            @($FeatureIds).Count -eq 1 -and $FeatureIds[0] -eq 'ModernUndo'
        }
    }
}
