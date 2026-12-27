BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-JsonFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Windows-BuildHelpers.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-TweakAppRemovalSummary.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Get-PrimaryAppId.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Remove-SelectedApps.ps1')
    $script:AppsListFilePath = Join-Path $PSScriptRoot '..\Config\Apps.json'
    $script:Features = @{}
    foreach ($feature in (Import-JsonFile -filePath (Join-Path $PSScriptRoot '..\Config\Features.json')).Features) {
        $script:Features[$feature.FeatureId] = $feature
    }
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1')
    function Get-UserName { 'Alice' }
    function Generate-AppsList { @() }
    function Add-Parameter { param($Name, $Value) }
    function Save-Settings {}
    function Import-Settings { param($filePath, $expectedVersion) }
    function Wait-ForKeyPress { param($ExitCode) }
    function Show-AppSelectionWindow { $false }

    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-TargetUserForAppRemoval.ps1')
    function Get-QualifiedUserName { param($UserName) $UserName }
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-FriendlyTargetUserName.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\CLI\Write-CliHeader.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\CLI\Write-PendingChanges.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\CLI\Show-CliAppRemoval.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\CLI\Show-CliDefaultModeAppRemovalOptions.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\CLI\Show-CliDefaultModeOptions.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\CLI\Show-CliLastUsedSettings.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\CLI\Show-CliMenuOptions.ps1')
}

Describe 'Show-CliMenuOptions' {
    BeforeEach {
        $script:Params = @{}
        $script:ControlParams = @('WhatIf', 'Silent')
        $script:Lang = Import-LanguageFile -LanguageCode 'en-US' -LanguagesPath (Join-Path $PSScriptRoot '..\Config\Languages')
        $script:SelectedApps = @('One.App', 'Two.App')
        $script:SavedSettingsFilePath = 'C:\Settings\LastUsedSettings.json'
        $script:DefaultSettingsFilePath = 'C:\Settings\DefaultSettings.json'
        $script:InputQueue = @()
        $script:InputIndex = 0
        $script:Silent = $false
        $script:RunDefaults = $false
        $script:RunDefaultsLite = $false
        Mock Clear-Host {}
        Mock Write-Host {}
        Mock Write-Output {}
        Mock Read-Host { $script:InputQueue[$script:InputIndex++] }
        Mock Get-UserName { 'Alice' }
        Mock Generate-AppsList { @('One.App', 'Two.App') }
        Mock Add-Parameter {}
        Mock Save-Settings {}
        Mock Import-Settings {}
        Mock Show-AppSelectionWindow { $true }
        Mock Test-Path { $true }
        Mock Get-CurrentWindowsBuild { 26100 }
        $script:AppRemovalFunctionCache = $null
    }

    It 'prints user or Sysprep context in the CLI header' {
        $script:Params = @{}
        Write-CliHeader -title 'Menu'
        $script:Params = @{ Sysprep = $true }
        Write-CliHeader -title 'Menu'

        Should -Invoke Write-Host -Times 6 -Exactly
        Should -Invoke Get-UserName -Times 1 -Exactly
    }

    It 'summarizes selected features and app removal before confirmation' {
        $script:Params = @{ DisableTelemetry = $true; CreateRestorePoint = $true; RemoveApps = $true; Apps = 'Default' }
        $script:ControlParams = @('WhatIf', 'Silent', 'Apps')
        $script:InputQueue = @('')

        Write-PendingChanges

        Should -Invoke Write-Output -Times 0 -Exactly -ParameterFilter { $InputObject -like '*for all users:*' -and $InputObject -notlike '- Remove *' }
        Should -Invoke Generate-AppsList -Times 1 -Exactly
        Should -Invoke Read-Host -Times 1 -Exactly
        Should -Invoke Write-Output -Times 3 -ParameterFilter { $InputObject -like '- *' }
        Should -Invoke Write-Output -Times 1 -Exactly -ParameterFilter {
            $InputObject -eq "- $(Get-Translation -Key 'CreateRestorePoint' -Field 'Label' -Section 'Features')"
        }
        Should -Invoke Write-Output -Times 1 -Exactly -ParameterFilter {
            $InputObject -eq "- $(Get-Translation -Key 'DisableTelemetry' -Field 'Label' -Section 'Features')"
        }
    }

    It 'names the app removal scope before confirmation: <Expected>' -ForEach @(
        @{ Target = $null; Expected = 'all users' }
        @{ Target = 'AllUsers'; Expected = 'all users' }
        @{ Target = 'CurrentUser'; Expected = 'the current user' }
        @{ Target = 'Bob'; Expected = 'user Bob' }
    ) {
        $script:Params = @{ RemoveApps = $true; Apps = 'Default' }
        if ($Target) { $script:Params['AppRemovalTarget'] = $Target }
        $script:ControlParams = @('WhatIf', 'Silent', 'AppRemovalTarget')
        $script:InputQueue = @('')

        Write-PendingChanges

        Should -Invoke Write-Output -Times 1 -Exactly -ParameterFilter { $InputObject -eq "- Remove 2 apps for ${Expected}:" }
    }

    It 'names the app removal scope when asking which apps to remove: <Expected>' -ForEach @(
        @{ Target = $null; Expected = 'all users' }
        @{ Target = 'CurrentUser'; Expected = 'the current user' }
    ) {
        if ($Target) { $script:Params['AppRemovalTarget'] = $Target }
        $script:InputQueue = @('n')

        Show-CliDefaultModeAppRemovalOptions | Should -Be 'n'

        Should -Invoke Read-Host -Times 1 -Exactly -ParameterFilter { $Prompt -like "Select additional apps to remove for $Expected (n/1/2)" }
    }

    It 'summarizes tweak removals once with <Mode> and retains one confirmation' -ForEach @(
        @{ Mode = 'RunDefaults'; Target = 'CurrentUser' }
        @{ Mode = 'RunDefaultsLite'; Target = 'Bob' }
    ) {
        $script:RunDefaults = $Mode -eq 'RunDefaults'
        $script:RunDefaultsLite = $Mode -eq 'RunDefaultsLite'
        $script:Params = @{ AppRemovalTarget = $Target }
        $script:ControlParams += 'AppRemovalTarget'
        $script:DefaultSettingsFilePath = Join-Path $PSScriptRoot '..\Config\DefaultSettings.json'
        Mock Import-Settings {
            foreach ($setting in (Import-JsonFile -filePath $filePath).Settings) {
                if ($setting.Value) { $script:Params[$setting.Name] = $setting.Value }
            }
        }
        Mock Add-Parameter { $script:Params[$Name] = $true }

        Show-CliDefaultModeOptions

        Should -Invoke Write-Output -Times 1 -Exactly -ParameterFilter {
            $InputObject -like '*for all users:*' -and $InputObject -match 'Microsoft Bing' -and
            $InputObject -match 'Windows Widgets' -and $InputObject -match 'Microsoft Copilot' -and
            $InputObject -notmatch 'Microsoft Copilot.*Microsoft Copilot|ARP\\'
        }
        Should -Invoke Generate-AppsList -Times ([int]$script:RunDefaults) -Exactly
        Should -Invoke Read-Host -Times 1 -Exactly
    }

    It 'lists each app once and leaves out apps that a tweak removes for all users (<Expected>)' -ForEach @(
        @{ Apps = @('XP9CXNGPPJ97XX', 'Microsoft.Copilot', 'ARP\Machine\X86\Microsoft Copilot'); Tweak = 'DisableTelemetry'; Expected = '- Remove 1 app for *'; Names = 'Microsoft Copilot' }
        @{ Apps = @('Microsoft.Edge', 'XPFFTQ037JWMHS'); Tweak = 'DisableCopilot'; Expected = '- Remove 1 app for *'; Names = 'Microsoft Edge' }
        @{ Apps = @('XP9CXNGPPJ97XX', 'Microsoft.Copilot', 'ARP\Machine\X86\Microsoft Copilot', 'One.App', 'Two.App'); Tweak = 'DisableCopilot'; Expected = '- Remove 2 apps for *'; Names = 'One.App, Two.App' }
        @{ Apps = @('XP9CXNGPPJ97XX', 'Microsoft.Copilot', 'ARP\Machine\X86\Microsoft Copilot'); Tweak = 'DisableCopilot'; Expected = $null }
    ) {
        $script:Params = @{ RemoveApps = $true; $Tweak = $true }
        Mock Generate-AppsList { $Apps }

        Write-PendingChanges

        Should -Invoke Write-Output -Times ([int][bool]$Expected) -Exactly -ParameterFilter { $InputObject -like '- Remove * for *:' }
        if ($Expected) {
            Should -Invoke Write-Output -Times 1 -Exactly -ParameterFilter { $InputObject -like $Expected }
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq $Names }
        }
    }

    It 'leaves out a tweak that this Windows build skips, and the apps it would remove for all users' {
        $script:Params = @{ RemoveApps = $true; DisableCopilot = $true; DisableTelemetry = $true }
        Mock Get-CurrentWindowsBuild { 19045 }
        Mock Generate-AppsList { @('XP9CXNGPPJ97XX', 'Microsoft.Copilot', 'Microsoft.Edge', 'XPFFTQ037JWMHS') }

        Write-PendingChanges

        Should -Invoke Write-Output -Times 1 -Exactly -ParameterFilter { $InputObject -like '- Remove 2 apps for *' }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq 'Microsoft Copilot, Microsoft Edge' }
        Should -Invoke Write-Output -Times 0 -Exactly -ParameterFilter { $InputObject -like '*tweaks remove these apps*' }
        foreach ($case in @{ Id = 'DisableCopilot'; Times = 0 }, @{ Id = 'DisableTelemetry'; Times = 1 }) {
            $label = Get-Translation -Key $case.Id -Field 'Label' -Section 'Features'
            Should -Invoke Write-Output -Times $case.Times -Exactly -ParameterFilter { $InputObject -eq "- $label" }
        }
    }

    It 'exits without asking for confirmation when nothing can be applied' {
        $script:Params = @{ DisableCopilot = $true; Silent = $false; Apps = 'One.App' }
        Mock Get-CurrentWindowsBuild { 19045 }
        Mock Wait-ForKeyPress { throw "exit $ExitCode" }
        Mock Write-Warning {}

        { Write-PendingChanges } | Should -Throw 'exit 1'

        Should -Invoke Write-Output -Times 1 -Exactly
        Should -Invoke Write-Output -Times 1 -Exactly -ParameterFilter { $InputObject -like 'There are no changes to apply.*' }
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*not supported*: DisableCopilot' }
        Should -Invoke Read-Host -Times 0 -Exactly
    }

    It 'still asks for confirmation when only a restore point is created' {
        $script:Params = @{ CreateRestorePoint = $true }
        Mock Wait-ForKeyPress {}

        Write-PendingChanges

        Should -Invoke Wait-ForKeyPress -Times 0 -Exactly
        Should -Invoke Read-Host -Times 1 -Exactly
    }

    It 'separates the app names in the all-users notice as usual for <Language>' -ForEach @(
        @{ Language = 'de-DE'; Separator = ', ' }
        @{ Language = 'ja-JP'; Separator = [string][char]0x3001 }
        @{ Language = 'zh-CN'; Separator = [string][char]0x3001 }
        @{ Language = 'zh-TW'; Separator = [string][char]0x3001 }
    ) {
        $script:Lang = Import-LanguageFile -LanguageCode $Language -LanguagesPath (Join-Path $PSScriptRoot '..\Config\Languages')
        $names = $script:Features.DisableWidgets.RemoveApps | ForEach-Object { Get-Translation -Section Apps -Key $_ -Field FriendlyName }

        $names.Count | Should -BeGreaterThan 1
        (Get-TweakAppRemovalSummary -FeatureIds 'DisableWidgets').Contains($names -join $Separator) | Should -BeTrue
    }

    It 'counts an app with several IDs once after manual selection' {
        $script:SelectedApps = @('Microsoft.Edge', 'XPFFTQ037JWMHS')

        Show-CliAppRemoval

        Should -Invoke Write-Output -Times 1 -Exactly -ParameterFilter { $InputObject -like 'You have selected 1 app for removal*' }
        Should -Invoke Add-Parameter -Times 1 -Exactly -ParameterFilter { $Name -eq 'Apps' -and $Value -eq 'Microsoft.Edge,XPFFTQ037JWMHS' }
    }

    It 'returns the saved-settings menu option only when the file is available' {
        $script:InputQueue = @('3')

        Show-CliMenuOptions | Should -Be '3'
        Should -Invoke Test-Path -Times 2 -Exactly
    }

    It 'shows <Menu> again after an empty answer, but exits when there is no input at all' -ForEach @(
        @{ Menu = 'the main menu'; Command = 'Show-CliMenuOptions' }
        @{ Menu = 'the app removal question'; Command = 'Show-CliDefaultModeAppRemovalOptions' }
    ) {
        Mock Read-Host { if ($script:InputIndex -ge 5) { throw 'The menu loops forever.' }; $script:InputQueue[$script:InputIndex++] }
        Mock Wait-ForKeyPress { throw "exit $ExitCode" }
        $script:InputQueue = @('')

        { & $Command } | Should -Throw 'exit 1'

        Should -Invoke Read-Host -Times 2 -Exactly
    }

    It 're-prompts after a cancelled manual app selection and accepts no removal' {
        Mock Show-AppSelectionWindow { $false }
        $script:InputQueue = @('2', 'n')

        Show-CliDefaultModeAppRemovalOptions | Should -Be 'n'
        Should -Invoke Show-AppSelectionWindow -Times 1 -Exactly
        Should -Invoke Read-Host -Times 2 -Exactly
    }

    It 'records selected app removal and skips confirmation in silent mode' {
        $script:Silent = $true

        Show-CliAppRemoval

        Should -Invoke Add-Parameter -Times 1 -Exactly -ParameterFilter { $Name -eq 'RemoveApps' }
        Should -Invoke Add-Parameter -Times 1 -Exactly -ParameterFilter { $Name -eq 'Apps' -and $Value -eq 'One.App,Two.App' }
        Should -Invoke Save-Settings -Times 1 -Exactly
        Should -Invoke Read-Host -Times 0 -Exactly
    }

    It 'names the app removal scope for the selected apps: <Expected>' -ForEach @(
        @{ Target = $null; Expected = 'all users' }
        @{ Target = 'CurrentUser'; Expected = 'the current user' }
    ) {
        if ($Target) { $script:Params['AppRemovalTarget'] = $Target }
        $script:Silent = $true

        Show-CliAppRemoval

        Should -Invoke Write-Output -Times 1 -Exactly -ParameterFilter { $InputObject -eq "You have selected 2 apps for removal for $Expected" }
    }

    It 'saves the settings of <Command> only after the confirmation' -ForEach @(
        @{ Command = 'Show-CliDefaultModeOptions' }
        @{ Command = 'Show-CliAppRemoval' }
    ) {
        $script:RunDefaults = $true
        Mock Read-Host { Should -Invoke Save-Settings -Times 0 -Exactly -Scope It }

        & $Command

        Should -Invoke Read-Host -Times 1 -Exactly
        Should -Invoke Save-Settings -Times 1 -Exactly
    }

    It 'loads saved settings without prompting in silent mode' {
        $script:Silent = $true

        Show-CliLastUsedSettings

        Should -Invoke Import-Settings -Times 1 -Exactly -ParameterFilter { $filePath -eq $script:SavedSettingsFilePath -and $expectedVersion -eq '1.0' }
        Should -Invoke Read-Host -Times 0 -Exactly
    }

    It 'applies default app-removal parameters for the RunDefaults switch' {
        $script:RunDefaults = $true
        $script:Silent = $true

        Show-CliDefaultModeOptions

        Should -Invoke Add-Parameter -Times 1 -Exactly -ParameterFilter { $Name -eq 'RemoveApps' }
        Should -Invoke Add-Parameter -Times 1 -Exactly -ParameterFilter { $Name -eq 'Apps' -and $Value -eq 'Default' }
        Should -Invoke Import-Settings -Times 1 -Exactly
        Should -Invoke Save-Settings -Times 1 -Exactly
        Should -Invoke Read-Host -Times 0 -Exactly
    }
}
