BeforeAll {
    Add-Type -AssemblyName PresentationFramework
    function Invoke-DoEvents {}
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-JsonFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-TweakAppRemovalSummary.ps1')
    $script:Features = @{}
    foreach ($feature in (Import-JsonFile -filePath (Join-Path $PSScriptRoot '..\Config\Features.json')).Features) {
        $script:Features[$feature.FeatureId] = $feature
    }
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-AppDetailsFromJson.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Threading\Invoke-NonBlocking.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\GUI\MainWindow-AppSelection.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\GUI\MainWindow-Deployment.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\GUI\MainWindow-Navigation.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Windows-BuildHelpers.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\GUI\MainWindow-TweaksBuilder.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\GUI\Set-WindowThemeResources.ps1')
    $script:LanguagesPath = Join-Path $PSScriptRoot '..\Config\Languages'
    $script:Lang = Import-LanguageFile -LanguageCode 'en-US'
    $script:LoadAppsDetailsScriptPath = Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-AppDetailsFromJson.ps1'
    $script:TestAppInWingetListScriptPath = Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Test-AppInWingetList.ps1'
    $script:ImportLanguageFileScriptPath = Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1'
    $script:AppsListFilePath = Join-Path $PSScriptRoot '..\Config\Apps.json'

    function New-TestWindow {
        $window = New-Object System.Windows.Window
        [System.Windows.NameScope]::SetNameScope($window, [System.Windows.NameScope]::new())
        $window.Resources['ProgressActiveColor'] = [System.Windows.Media.Brushes]::Green
        $window.Resources['ProgressInactiveColor'] = [System.Windows.Media.Brushes]::Gray
        return $window
    }
}

Describe 'Invoke-AppDetailsFromJsonAsync' {
    BeforeEach { $script:GuiWindow = [PSCustomObject]@{} }

    It 'resolves translated FriendlyName and Description inside the background runspace' {
        $appCatalog = Import-JsonFile -filePath $script:AppsListFilePath
        $result = @(Invoke-AppDetailsFromJsonAsync -OnlyInstalled:$false)

        $result.Count | Should -Be @($appCatalog.Apps).Count
        $clipchamp = $result | Where-Object { $_.AppId -contains 'Clipchamp.Clipchamp' }
        $clipchamp.FriendlyName | Should -Be 'Microsoft Clipchamp'
        $clipchamp.Description | Should -Be 'Create and edit videos with trimming, captions, and audio'
    }

    It 'does not return null entries when OnlyInstalled filters the runspace results' {
        $result = Invoke-AppDetailsFromJsonAsync -OnlyInstalled:$true -InstalledList @()

        # The async helper returns $null when no installed apps match.
        if ($null -eq $result) {
            $result | Should -BeNullOrEmpty
        }
        else {
            @($result | Where-Object { -not $_ }).Count | Should -Be 0
        }
    }
}

Describe 'ConvertTo-NormalizedCheckboxState' {
    It 'normalizes indeterminate tri-state checkboxes to checked' {
        $checkBox = New-Object System.Windows.Controls.CheckBox
        $checkBox.IsThreeState = $true
        $checkBox.IsChecked = $null
        Add-Member -InputObject $checkBox -MemberType NoteProperty -Name 'WasIndeterminateBeforeClick' -Value $true

        ConvertTo-NormalizedCheckboxState -CheckBox $checkBox | Should -BeTrue
        $checkBox.IsChecked | Should -BeTrue
        $checkBox.WasIndeterminateBeforeClick | Should -BeFalse
    }

    It 'sets tri-state preset checkboxes for empty, partial, and complete selections' {
        $checkBox = New-Object System.Windows.Controls.CheckBox
        $checkBox.IsThreeState = $true

        Set-TriStatePresetCheckBoxState -CheckBox $checkBox -Total 0 -Selected 0
        $checkBox.IsEnabled | Should -BeFalse
        Set-TriStatePresetCheckBoxState -CheckBox $checkBox -Total 3 -Selected 1
        $checkBox.IsChecked.HasValue | Should -BeFalse
        Set-TriStatePresetCheckBoxState -CheckBox $checkBox -Total 3 -Selected 3
        $checkBox.IsChecked | Should -BeTrue
    }

    It 'rebuilds highlighted-search indexes and sorts app controls' {
        $panel = New-Object System.Windows.Controls.StackPanel
        $first = New-Object System.Windows.Controls.CheckBox
        $first.Content = 'Zeta'
        $first | Add-Member NoteProperty AppName 'Zeta'
        $first | Add-Member NoteProperty AppDescription 'Last'
        $first | Add-Member NoteProperty AppIdDisplay 'Zeta.App'
        $first.Background = [System.Windows.Media.Brushes]::Yellow
        $second = New-Object System.Windows.Controls.CheckBox
        $second.Content = 'Alpha'
        $second | Add-Member NoteProperty AppName 'Alpha'
        $second | Add-Member NoteProperty AppDescription 'First'
        $second | Add-Member NoteProperty AppIdDisplay 'Alpha.App'
        $second.Background = [System.Windows.Media.Brushes]::Yellow
        $null = $panel.Children.Add($first)
        $null = $panel.Children.Add($second)
        $script:AppSearchMatches = @()
        $script:AppSearchMatchIndex = -1
        $script:SortColumn = 'Name'
        $script:SortAscending = $true
        $nameArrow = New-Object System.Windows.Controls.TextBlock
        $descriptionArrow = New-Object System.Windows.Controls.TextBlock
        $appIdArrow = New-Object System.Windows.Controls.TextBlock
        $nameArrow.RenderTransform = New-Object System.Windows.Media.RotateTransform
        $descriptionArrow.RenderTransform = New-Object System.Windows.Media.RotateTransform
        $appIdArrow.RenderTransform = New-Object System.Windows.Media.RotateTransform

        Update-AppsPanelRebuildSearchIndex -AppsPanel $panel -ActiveMatch $second
        Update-AppsPanelSort -AppsPanel $panel -SortArrowName $nameArrow -SortArrowDescription $descriptionArrow -SortArrowAppId $appIdArrow

        $panel.Children[0].AppName | Should -Be 'Alpha'
        $script:AppSearchMatches.Count | Should -Be 2
        $script:AppSearchMatches[$script:AppSearchMatchIndex] | Should -Be $second
        $nameArrow.Opacity | Should -Be 1
    }

    It 'finds matching combo-box content case-insensitively' {
        $comboBox = New-Object System.Windows.Controls.ComboBox
        $null = $comboBox.Items.Add('Disable telemetry')
        $null = $comboBox.Items.Add((New-Object System.Windows.Controls.ComboBoxItem -Property @{ Content = 'Enable widgets' }))

        Test-ComboBoxContainsMatch -ComboBox $comboBox -SearchText 'telemetry' | Should -BeTrue
        Test-ComboBoxContainsMatch -ComboBox $comboBox -SearchText 'missing' | Should -BeFalse
    }
}

Describe 'Get-PendingTweakActions' {
    BeforeEach {
        $script:FeatureLabelLookup = @{ DisableTelemetry = 'Disable telemetry'; EnableWidgets = 'Enable widgets' }
        $script:UndoFeatureLabelLookup = @{ DisableTelemetry = 'Enable telemetry' }
    }

    It 'builds pending apply and undo actions from mapped checkbox state' {
        $window = New-TestWindow
        $applyCheckBox = New-Object System.Windows.Controls.CheckBox
        $applyCheckBox.IsChecked = $true
        $applyCheckBox | Add-Member NoteProperty InitialState $false
        $undoCheckBox = New-Object System.Windows.Controls.CheckBox
        $undoCheckBox.IsChecked = $false
        $undoCheckBox | Add-Member NoteProperty InitialState $true
        $window.RegisterName('ApplyTelemetry', $applyCheckBox)
        $window.RegisterName('UndoTelemetry', $undoCheckBox)
        $script:UiControlMappings = @{
            ApplyTelemetry = [PSCustomObject]@{ Type = 'feature'; FeatureId = 'DisableTelemetry' }
            UndoTelemetry = [PSCustomObject]@{ Type = 'feature'; FeatureId = 'DisableTelemetry' }
        }

        $actions = @(Get-PendingTweakActions -Window $window | Sort-Object Action)

        $actions.Action | Should -Be @('Apply', 'Undo')
        $actions.Label | Should -Be @('Disable telemetry', 'Enable telemetry')
    }

    It 'keeps the box checked and queues no undo when a preset is switched on and off over an applied tweak that cannot be undone' {
        Mock Update-TweakPresetStates { }
        $window = New-TestWindow
        $checkBox = New-Object System.Windows.Controls.CheckBox
        $checkBox | Add-Member -NotePropertyMembers @{ SystemState = $true; DisableWhenApplied = $true }
        $window.RegisterName('WidgetsCheckBox', $checkBox)
        $script:UiControlMappings = @{ WidgetsCheckBox = [PSCustomObject]@{ Type = 'feature'; FeatureId = 'DisableWidgets'; CategoryId = 'Taskbar' } }
        Reset-TweaksToSystemState -Window $window -LoadSystemState $true
        $checkBox.IsEnabled | Should -BeFalse

        $preset = Get-CategoryTweakPresetMap -Window $window -CategoryId 'Taskbar'
        Invoke-ApplyTweakPresetMap -PresetMap $preset -Check $true
        Invoke-ApplyTweakPresetMap -PresetMap $preset -Check $false

        $checkBox.IsChecked | Should -BeTrue
        Get-PendingTweakActions -Window $window | Should -BeNullOrEmpty
    }

    It 'builds a category preset map for visible mapped controls' {
        $window = New-TestWindow
        $checkBox = New-Object System.Windows.Controls.CheckBox
        $checkBox.Visibility = 'Visible'
        $window.RegisterName('DisableTelemetryCheckBox', $checkBox)
        $script:UiControlMappings = @{ DisableTelemetryCheckBox = [PSCustomObject]@{ CategoryId = 'PrivacyAds'; Type = 'feature'; FeatureId = 'DisableTelemetry' } }

        $map = Get-CategoryTweakPresetMap -Window $window -CategoryId 'PrivacyAds'

        $map['DisableTelemetryCheckBox'].ControlType | Should -Be 'CheckBox'
        $map['DisableTelemetryCheckBox'].DesiredValue | Should -BeTrue
    }

    It 'includes controls from other categories that list the preset in PresetCategoryIds' {
        $window = New-TestWindow
        foreach ($name in @('EdgeAICombo', 'BraveCombo')) {
            $checkBox = New-Object System.Windows.Controls.CheckBox
            $checkBox.Visibility = 'Visible'
            $window.RegisterName($name, $checkBox)
        }
        $script:UiControlMappings = @{
            EdgeAICombo = [PSCustomObject]@{ CategoryId = 'Browsers'; PresetCategoryIds = @('AI'); Type = 'feature'; FeatureId = 'DisableEdgeAI' }
            BraveCombo = [PSCustomObject]@{ CategoryId = 'Browsers'; PresetCategoryIds = @(); Type = 'feature'; FeatureId = 'DisableBraveBloat' }
        }

        $aiMap = Get-CategoryTweakPresetMap -Window $window -CategoryId 'AI'
        $browserMap = Get-CategoryTweakPresetMap -Window $window -CategoryId 'Browsers'

        @($aiMap.Keys) | Should -Be @('EdgeAICombo')
        @($browserMap.Keys | Sort-Object) | Should -Be @('BraveCombo', 'EdgeAICombo')
    }

    It 'updates navigation visibility and progress indicators for an interior tab' {
        $window = New-TestWindow
        $tabControl = New-Object System.Windows.Controls.TabControl
        0..3 | ForEach-Object { $null = $tabControl.Items.Add((New-Object System.Windows.Controls.TabItem)) }
        $tabControl.SelectedIndex = 2
        foreach ($name in @('PreviousBtn', 'NextBtn', 'BottomNavGrid')) { $window.RegisterName($name, (New-Object System.Windows.Controls.Border)) }
        foreach ($name in @('ProgressIndicator1', 'ProgressIndicator2', 'ProgressIndicator3')) { $window.RegisterName($name, (New-Object System.Windows.Shapes.Rectangle)) }

        Update-NavigationButtons -Window $window -TabControl $tabControl

        $window.FindName('PreviousBtn').Visibility | Should -Be 'Visible'
        $window.FindName('NextBtn').Visibility | Should -Be 'Visible'
        $window.FindName('ProgressIndicator1').Fill | Should -Be $window.Resources['ProgressActiveColor']
        $window.FindName('ProgressIndicator3').Fill | Should -Be $window.Resources['ProgressInactiveColor']
    }
}

Describe 'New-Overview' {
    It 'lists all-user removals once for pending tweaks and excludes undo actions' {
        Mock Get-PendingTweakActions {
            [PSCustomObject]@{ Action = 'Apply'; FeatureId = 'DisableWidgets'; Label = 'Disable widgets' }
            [PSCustomObject]@{ Action = 'Undo'; FeatureId = 'DisableCopilot'; Label = 'Enable Copilot' }
        }
        $panel = New-Object System.Windows.Controls.StackPanel
        $lines = @(New-Overview -Window (New-TestWindow) -AppsPanel $panel)
        $lines.Count | Should -Be 3
        $lines[-1] | Should -Match 'for all users: .*Windows Widgets'
        $lines[-1] | Should -Not -Match 'Copilot'
    }

    It 'counts each selected app once, without apps that a tweak removes for all users (WhatIf: <WhatIf>)' -ForEach @(@{ WhatIf = $false }, @{ WhatIf = $true }) {
        Mock Get-PendingTweakActions { [PSCustomObject]@{ Action = $Action; FeatureId = 'DisableCopilot'; Label = 'Copilot tweak' } }
        $panel = New-Object System.Windows.Controls.StackPanel
        foreach ($ids in @('XP9CXNGPPJ97XX', 'Microsoft.Copilot'), @('Microsoft.Edge', 'XPFFTQ037JWMHS')) {
            $checkbox = New-Object System.Windows.Controls.CheckBox
            $checkbox.IsChecked = $true
            Add-Member -InputObject $checkbox -MemberType NoteProperty -Name AppIds -Value $ids
            [void]$panel.Children.Add($checkbox)
        }

        # Set after the mocks, because Mock does nothing with -WhatIf
        $WhatIfPreference = $WhatIf
        $Action = 'Apply'
        @(New-Overview -Window (New-TestWindow) -AppsPanel $panel)[0] | Should -Be 'Remove 1 application'
        $Action = 'Undo'
        @(New-Overview -Window (New-TestWindow) -AppsPanel $panel)[0] | Should -Be 'Remove 2 applications'

        $panel.Children.RemoveAt(1)
        $Action = 'Apply'
        $lines = @(New-Overview -Window (New-TestWindow) -AppsPanel $panel)
        $lines[0] | Should -Be 'Copilot tweak'
        $lines[-1] | Should -BeLike '*for all users: Microsoft Copilot'
    }
}

Describe 'Update-AppRemovalScopeDescription' {
    It 'matches on the ComboBoxItem Name rather than its (translatable) Content for <Name>' -ForEach @(
        @{ Name = 'AppRemovalScopeAllUsers'; ExpectedText = 'Apps will be removed for all users and from the Windows image to prevent reinstallation for new users.' }
        @{ Name = 'AppRemovalScopeCurrentUser'; ExpectedText = 'Apps selected on the App Removal tab will be removed only for the current user.' }
        @{ Name = 'AppRemovalScopeTargetUser'; ExpectedText = 'Apps selected on the App Removal tab will be removed only for the specified user.' }
    ) {
        $combo = New-Object System.Windows.Controls.ComboBox
        $item = New-Object System.Windows.Controls.ComboBoxItem
        $item.Name = $Name
        $item.Content = 'Texto traducido'
        $combo.Items.Add($item) | Out-Null
        $combo.SelectedItem = $item
        $description = New-Object System.Windows.Controls.TextBlock

        Update-AppRemovalScopeDescription -AppRemovalScopeCombo $combo -AppRemovalScopeDescription $description

        $description.Text | Should -Be $ExpectedText
    }
}

Describe 'Update-MainWindowAppSelectionStatus' {
    It 'counts the checked apps in the given app list, and shows zero for an empty list' {
        $window = New-TestWindow
        $panel = New-Object System.Windows.Controls.StackPanel
        $status = New-Object System.Windows.Controls.TextBlock
        $section = New-Object System.Windows.Controls.Border
        $section.Visibility = 'Visible'
        $controls = @{
            AppSelectionStatus         = $status
            AppRemovalScopeCombo       = New-Object System.Windows.Controls.ComboBox
            AppRemovalScopeSection     = $section
            AppRemovalScopeDescription = New-Object System.Windows.Controls.TextBlock
            UserSelectionCombo         = New-Object System.Windows.Controls.ComboBox
        }
        foreach ($name in $controls.Keys) { $window.RegisterName($name, $controls[$name]) }
        foreach ($checked in $true, $true, $false) {
            $checkBox = New-Object System.Windows.Controls.CheckBox
            $checkBox.IsChecked = $checked
            $panel.Children.Add($checkBox) | Out-Null
        }

        Update-MainWindowAppSelectionStatus -Window $window -AppsPanel $panel
        $status.Text | Should -Be '2 apps selected for removal'

        $panel.Children.Clear()
        Update-MainWindowAppSelectionStatus -Window $window -AppsPanel $panel
        $status.Text | Should -Be '0 apps selected for removal'
        $section.Visibility | Should -Be 'Collapsed'
    }
}

Describe 'Initialize-MainWindowApps' {
    It 'forgets a Default Mode click when the app list fails to load' {
        Mock Update-MainWindowAppSelectionStatus {}
        Mock Update-NavigationButtons {}
        Mock Write-Warning {}
        # The click comes in while the list is loading
        Mock Add-AppsToMainWindow { $script:PendingDefaultMode = $true; throw 'Simulated load failure' }
        $window = New-TestWindow
        $window.RegisterName('DeploymentApplyBtn', (New-Object System.Windows.Controls.Button))
        $appsPanel = New-Object System.Windows.Controls.StackPanel
        $onlyInstalledAppsBox = New-Object System.Windows.Controls.CheckBox
        $loadingAppsIndicator = New-Object System.Windows.Controls.Border
        $script:IsLoadingApps = $false

        Initialize-MainWindowApps -Window $window -AppsPanel $appsPanel -OnlyInstalledAppsBox $onlyInstalledAppsBox -LoadingAppsIndicator $loadingAppsIndicator
        # Runs the load, which is queued on the dispatcher
        $window.Dispatcher.Invoke([System.Windows.Threading.DispatcherPriority]::Background, [action] {})

        Should -Invoke Add-AppsToMainWindow -Times 1 -Exactly
        $script:IsLoadingApps | Should -BeFalse
        $script:PendingDefaultMode | Should -BeFalse
    }
}

Describe 'Get-AppRemovalScopeTarget' {
    It 'matches on the ComboBoxItem Name rather than its (translatable) Content for <Name>' -ForEach @(
        @{ Name = 'AppRemovalScopeAllUsers'; ExpectedTarget = 'AllUsers' }
        @{ Name = 'AppRemovalScopeCurrentUser'; ExpectedTarget = 'CurrentUser' }
    ) {
        $combo = New-Object System.Windows.Controls.ComboBox
        $item = New-Object System.Windows.Controls.ComboBoxItem
        $item.Name = $Name
        $item.Content = 'Texto traducido'
        $combo.Items.Add($item) | Out-Null
        $combo.SelectedItem = $item
        $usernameBox = New-Object System.Windows.Controls.TextBox

        Get-AppRemovalScopeTarget -AppRemovalScopeCombo $combo -OtherUsernameTextBox $usernameBox | Should -Be $ExpectedTarget
    }

    It 'returns the trimmed username for the target-user scope' {
        $combo = New-Object System.Windows.Controls.ComboBox
        $item = New-Object System.Windows.Controls.ComboBoxItem
        $item.Name = 'AppRemovalScopeTargetUser'
        $item.Content = 'Texto traducido'
        $combo.Items.Add($item) | Out-Null
        $combo.SelectedItem = $item
        $usernameBox = New-Object System.Windows.Controls.TextBox
        $usernameBox.Text = '  jdoe  '

        Get-AppRemovalScopeTarget -AppRemovalScopeCombo $combo -OtherUsernameTextBox $usernameBox | Should -Be 'jdoe'
    }

    It 'returns null when nothing is selected' {
        $combo = New-Object System.Windows.Controls.ComboBox
        $usernameBox = New-Object System.Windows.Controls.TextBox

        Get-AppRemovalScopeTarget -AppRemovalScopeCombo $combo -OtherUsernameTextBox $usernameBox | Should -BeNullOrEmpty
    }

    It 'returns null for an unrecognized ComboBoxItem Name' {
        Mock Write-Warning {}
        $combo = New-Object System.Windows.Controls.ComboBox
        $item = New-Object System.Windows.Controls.ComboBoxItem
        $item.Name = 'SomeUnrelatedControl'
        $combo.Items.Add($item) | Out-Null
        $combo.SelectedItem = $item
        $usernameBox = New-Object System.Windows.Controls.TextBox

        Get-AppRemovalScopeTarget -AppRemovalScopeCombo $combo -OtherUsernameTextBox $usernameBox | Should -BeNullOrEmpty
    }

    It 'returns an empty string for the target-user scope when the username is blank' {
        $combo = New-Object System.Windows.Controls.ComboBox
        $item = New-Object System.Windows.Controls.ComboBoxItem
        $item.Name = 'AppRemovalScopeTargetUser'
        $combo.Items.Add($item) | Out-Null
        $combo.SelectedItem = $item
        $usernameBox = New-Object System.Windows.Controls.TextBox
        $usernameBox.Text = '   '

        Get-AppRemovalScopeTarget -AppRemovalScopeCombo $combo -OtherUsernameTextBox $usernameBox | Should -BeExactly ''
    }
}

Describe 'Set-WindowThemeResources' {
    It 'populates themed resources and selects the Windows 11 icon font' {
        $window = New-TestWindow
        $script:SharedStylesSchema = $null
        Mock Get-ItemPropertyValue { 22631 }

        Set-WindowThemeResources -window $window -usesDarkMode:$true

        $window.Resources['AppBgColor'] | Should -Not -BeNullOrEmpty
        $window.Resources['AppIconFontFamily'].Source | Should -Be 'Segoe Fluent Icons'
    }
}
