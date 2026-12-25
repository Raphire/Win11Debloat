BeforeAll {
    Add-Type -AssemblyName PresentationFramework
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-JsonFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Import-ConfigToParams.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Test-ConfigConsistency.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\GUI\Apply-SettingsToUiControls.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\GUI\MainWindow-AppSelection.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\GUI\MainWindow-Deployment.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\GUI\MainWindow-TweaksBuilder.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\GUI\Show-ImportExportConfigWindow.ps1')

    # Returns the key, followed by the format arguments, so tests can see which options a description lists.
    function Get-Translation {
        param($Key, $FormatArgs)
        if ($FormatArgs) { return "$Key $($FormatArgs -join '|')" }
        return $Key
    }

    function New-DeploymentTestControls {
        $window = New-Object System.Windows.Window
        [System.Windows.NameScope]::SetNameScope($window, [System.Windows.NameScope]::new())

        $controls = @{ Window = $window }
        # Start from the opposite of what the tests expect to be written, so a control that was left alone shows up.
        foreach ($entry in @(
                @{ Name = 'RestorePointCheckBox'; Initial = $true }
                @{ Name = 'RegistryBackupCheckBox'; Initial = $false }
                @{ Name = 'RestartExplorerCheckBox'; Initial = $true }
            )) {
            $checkBox = New-Object System.Windows.Controls.CheckBox
            $checkBox.IsChecked = $entry.Initial
            $window.RegisterName($entry.Name, $checkBox)
            $controls[$entry.Name] = $checkBox
        }

        $combo = New-Object System.Windows.Controls.ComboBox
        'Current User', 'Other User', 'Windows Default User (Sysprep)' | ForEach-Object {
            $combo.Items.Add((New-Object System.Windows.Controls.ComboBoxItem -Property @{ Content = $_ })) | Out-Null
        }
        $combo.SelectedIndex = 0
        $controls['UserCombo'] = $combo
        $controls['OtherUserBox'] = New-Object System.Windows.Controls.TextBox

        return $controls
    }

    function Invoke-ImportedDeploymentSettings {
        param($Controls, [hashtable]$Values)

        $settings = @($Values.GetEnumerator() | ForEach-Object { [PSCustomObject]@{ Name = $_.Key; Value = $_.Value } })
        Set-ImportedDeploymentSettings -Owner $Controls.Window -UserSelectionCombo $Controls.UserCombo `
            -OtherUsernameTextBox $Controls.OtherUserBox -DeploymentSettings $settings
    }
}

Describe 'Set-ImportedDeploymentSettings' {
    BeforeEach {
        $warnings = [System.Collections.Generic.List[string]]::new()
        Mock Write-Warning { $warnings.Add([string]$Message) }
    }

    It 'checks the boxes for real booleans' {
        $controls = New-DeploymentTestControls
        $controls.RestorePointCheckBox.IsChecked = $false
        $controls.RegistryBackupCheckBox.IsChecked = $true
        $controls.RestartExplorerCheckBox.IsChecked = $false

        Invoke-ImportedDeploymentSettings -Controls $controls -Values @{ CreateRestorePoint = $true; SkipRegistryBackup = $false; RestartExplorer = $true }

        $controls.RestorePointCheckBox.IsChecked | Should -BeTrue
        $controls.RegistryBackupCheckBox.IsChecked | Should -BeTrue
        $controls.RestartExplorerCheckBox.IsChecked | Should -BeTrue
    }

    It 'reads the text false as false, not as true' {
        $controls = New-DeploymentTestControls

        Invoke-ImportedDeploymentSettings -Controls $controls -Values @{ CreateRestorePoint = 'false'; SkipRegistryBackup = 'false'; RestartExplorer = 'False' }

        $controls.RestorePointCheckBox.IsChecked | Should -BeFalse
        $controls.RegistryBackupCheckBox.IsChecked | Should -BeTrue
        $controls.RestartExplorerCheckBox.IsChecked | Should -BeFalse
    }

    It 'reads the text true as true' {
        $controls = New-DeploymentTestControls
        $controls.RestorePointCheckBox.IsChecked = $false
        $controls.RegistryBackupCheckBox.IsChecked = $true
        $controls.RestartExplorerCheckBox.IsChecked = $false

        Invoke-ImportedDeploymentSettings -Controls $controls -Values @{ CreateRestorePoint = 'true'; SkipRegistryBackup = 'true'; RestartExplorer = 'TRUE' }

        $controls.RestorePointCheckBox.IsChecked | Should -BeTrue
        $controls.RegistryBackupCheckBox.IsChecked | Should -BeFalse
        $controls.RestartExplorerCheckBox.IsChecked | Should -BeTrue
    }

    It 'leaves a box alone when the value is not a boolean (<Text>)' -ForEach @(
        @{ Text = 'the text yes'; Value = 'yes' }
        @{ Text = 'the text 0'; Value = '0' }
        @{ Text = 'the number 2'; Value = 2 }
    ) {
        $controls = New-DeploymentTestControls

        Invoke-ImportedDeploymentSettings -Controls $controls -Values @{ CreateRestorePoint = $Value; SkipRegistryBackup = $Value; RestartExplorer = $Value }

        $controls.RestorePointCheckBox.IsChecked | Should -BeTrue
        $controls.RegistryBackupCheckBox.IsChecked | Should -BeFalse
        $controls.RestartExplorerCheckBox.IsChecked | Should -BeTrue
        $warnings | Should -HaveCount 3
        foreach ($name in 'CreateRestorePoint', 'SkipRegistryBackup', 'RestartExplorer') {
            $warnings | Where-Object { $_ -like "*'$name'*expected true or false, found '$Value'*" } | Should -HaveCount 1
        }
    }

    It 'leaves a box alone when its setting is missing' {
        $controls = New-DeploymentTestControls

        Invoke-ImportedDeploymentSettings -Controls $controls -Values @{ UserSelectionIndex = 1 }

        $controls.UserCombo.SelectedIndex | Should -Be 1
        $controls.RestorePointCheckBox.IsChecked | Should -BeTrue
        $controls.RegistryBackupCheckBox.IsChecked | Should -BeFalse
        $controls.RestartExplorerCheckBox.IsChecked | Should -BeTrue
        $warnings | Should -HaveCount 0
    }
}

Describe 'Set-ImportedApplications' {
    It 'selects an app with several IDs when the file holds <Name>' -ForEach @(
        @{ Name = 'the joined IDs of the current export'; AppIds = 'Other.App', 'Microsoft.Edge, XPFFTQ037JWMHS' }
        @{ Name = 'only one of its IDs'; AppIds = 'Other.App', 'Microsoft.Edge' }
        @{ Name = 'its IDs separately'; AppIds = 'Other.App', 'Microsoft.Edge', 'XPFFTQ037JWMHS' }
    ) {
        $appsPanel = [System.Windows.Controls.StackPanel]::new()
        foreach ($ids in @(, @('Microsoft.Edge', 'XPFFTQ037JWMHS')), @(, @('Other.App')), @(, @('Unlisted.App'))) {
            $app = [System.Windows.Controls.CheckBox]::new()
            $app.Tag = $ids[0] -join ', '
            $app | Add-Member -NotePropertyName AppIds -NotePropertyValue $ids[0]
            $app.IsChecked = $app.Tag -eq 'Unlisted.App'
            $appsPanel.Children.Add($app) | Out-Null
        }

        Set-ImportedApplications -AppsPanel $appsPanel -AppIds $AppIds

        @($appsPanel.Children | ForEach-Object { $_.IsChecked }) | Should -Be @($true, $true, $false)
    }
}

Describe 'Get-DeploymentCategoryDetailString' {
    BeforeEach {
        $warnings = [System.Collections.Generic.List[string]]::new()
        Mock Write-Warning { $warnings.Add([string]$Message) }
    }

    It 'lists the options a config really turns on when values are written as text' {
        $settings = @(
            [PSCustomObject]@{ Name = 'CreateRestorePoint'; Value = 'false' }
            [PSCustomObject]@{ Name = 'SkipRegistryBackup'; Value = 'false' }
            [PSCustomObject]@{ Name = 'RestartExplorer'; Value = 'false' }
        )

        $text = Get-DeploymentCategoryDetailString -DeploymentSettings $settings

        $text | Should -Match 'ImportExportOptionRegistryBackup'
        $text | Should -Not -Match 'ImportExportOptionRestorePoint'
        $text | Should -Not -Match 'ImportExportOptionRestartExplorer'
    }

    It 'lists every option for real booleans and the text true' -ForEach @(
        @{ Create = $true; Skip = $false; Restart = $true }
        @{ Create = 'true'; Skip = 'false'; Restart = 'True' }
    ) {
        $settings = @(
            [PSCustomObject]@{ Name = 'CreateRestorePoint'; Value = $Create }
            [PSCustomObject]@{ Name = 'SkipRegistryBackup'; Value = $Skip }
            [PSCustomObject]@{ Name = 'RestartExplorer'; Value = $Restart }
        )

        $text = Get-DeploymentCategoryDetailString -DeploymentSettings $settings

        $text | Should -Match 'ImportExportOptionRestorePoint'
        $text | Should -Match 'ImportExportOptionRegistryBackup'
        $text | Should -Match 'ImportExportOptionRestartExplorer'
    }

    It 'leaves out the registry backup when it is skipped, including when written as text' -ForEach @(
        @{ Skip = $true }
        @{ Skip = 'true' }
    ) {
        $settings = @([PSCustomObject]@{ Name = 'SkipRegistryBackup'; Value = $Skip })

        Get-DeploymentCategoryDetailString -DeploymentSettings $settings | Should -Not -Match 'ImportExportOptionRegistryBackup'
    }
    It 'does not list the registry backup for an unsupported SkipRegistryBackup value, and does not warn' {
        $settings = @([PSCustomObject]@{ Name = 'SkipRegistryBackup'; Value = 'yes' })

        Get-DeploymentCategoryDetailString -DeploymentSettings $settings | Should -Not -Match 'ImportExportOptionRegistryBackup'
        $warnings | Should -HaveCount 0
    }

    It 'lists the registry backup when SkipRegistryBackup is missing' {
        $settings = @([PSCustomObject]@{ Name = 'RestartExplorer'; Value = $true })

        Get-DeploymentCategoryDetailString -DeploymentSettings $settings | Should -Match 'ImportExportOptionRegistryBackup'
    }
}

Describe 'Import-Configuration in the main window' {
    BeforeAll {
        function Get-UserName { 'admin' }
        function Test-TargetUserName { param($UserName) [PSCustomObject]@{ IsValid = $true; Message = '' } }
        function Show-MessageBox { param($Message, $Title, $Button, $Icon) }

        # The handlers are script blocks inside Show-MainWindow.ps1, so take the real ones from its source, together
        # with the FindName lookups they depend on. This way the test follows any change to the window's behavior.
        $mainWindowPath = Join-Path $PSScriptRoot '..\Scripts\GUI\Show-MainWindow.ps1'
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($mainWindowPath, [ref]$null, [ref]$null)
        $lookups = @($ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                    $node.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
                    $node.Right.Extent.Text -match '^\$window\.FindName\(''\w+''\)$'
                }, $true))
        $script:Handlers = @($ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
                    "$($node.Expression).$($node.Member)" -in @(
                        '$userSelectionCombo.Add_SelectionChanged'
                        '$ShowCurrentlyAppliedTweaksCheckBox.Add_Checked'
                        '$ShowCurrentlyAppliedTweaksCheckBox.Add_Unchecked'
                    )
                }, $true))
        $script:MainWindowWiring = [scriptblock]::Create((@($lookups) + $script:Handlers | ForEach-Object { $_.Extent.Text }) -join "`n")
        $script:MainWindowXaml = (Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\Schemas\MainWindow.xaml') -Raw) -replace '%LANG:\w+%', 'text'

        function Import-TestConfig {
            param([hashtable]$Config, [string[]]$Categories)

            $script:PickedCategories = $Categories
            $Config['Version'] = '1.0'
            $Config | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $script:ImportPath -Encoding UTF8
            Import-Configuration -Owner $window -AppsPanel $appsPanel -UiControlMappings $script:UiControlMappings `
                -UserSelectionCombo $userSelectionCombo -OtherUsernameTextBox $otherUsernameTextBox
        }

        function Get-PendingActionNames {
            return @(Get-PendingTweakActions -Window $window | ForEach-Object { "$($_.Action):$($_.FeatureId)" } | Sort-Object)
        }

        function New-DeploymentConfig {
            param([int]$UserIndex)

            $deployment = @(@{ Name = 'UserSelectionIndex'; Value = $UserIndex }, @{ Name = 'AppRemovalScopeIndex'; Value = 0 })
            if ($UserIndex -eq 1) { $deployment += @{ Name = 'OtherUsername'; Value = 'jdoe' } }
            return $deployment
        }
    }

    BeforeEach {
        $script:Params = @{}
        $script:FeatureLabelLookup = @{}
        $script:UndoFeatureLabelLookup = @{}
        $script:ImportPath = Join-Path $TestDrive 'import.json'
        $script:UiControlMappings = @{
            Feature_DisableBing      = @{ Type = 'feature'; FeatureId = 'DisableBing' }
            Feature_ShowKnownFileExt = @{ Type = 'feature'; FeatureId = 'ShowKnownFileExt' }
            Group_SearchCombo        = @{ Type = 'group'; Values = @(@{ FeatureIds = @('HideSearchTb') }, @{ FeatureIds = @('ShowSearchIconTb') }) }
        }

        Mock Show-MessageBox { }
        Mock Write-Warning { }
        Mock Show-ImportExportConfigWindow { $script:PickedCategories }
        Mock New-Object -ParameterFilter { $TypeName -eq 'Microsoft.Win32.OpenFileDialog' } -MockWith {
            [PSCustomObject]@{ Title = ''; Filter = ''; DefaultExt = ''; FileName = $script:ImportPath } |
                Add-Member -MemberType ScriptMethod -Name ShowDialog -Value { $true } -PassThru
        }

        # The window is loaded but never shown
        $window = [System.Windows.Markup.XamlReader]::Parse($script:MainWindowXaml)

        # On this system file extensions are already shown and the search icon is already set
        $bingCheckBox = [System.Windows.Controls.CheckBox]::new()
        $bingCheckBox | Add-Member -NotePropertyName SystemState -NotePropertyValue $false
        $fileExtCheckBox = [System.Windows.Controls.CheckBox]::new()
        $fileExtCheckBox | Add-Member -NotePropertyName SystemState -NotePropertyValue $true
        $searchCombo = [System.Windows.Controls.ComboBox]::new()
        'No Change', 'Hide', 'Icon' | ForEach-Object { $searchCombo.Items.Add($_) | Out-Null }
        $searchCombo | Add-Member -NotePropertyName SystemIndex -NotePropertyValue 2
        $window.RegisterName('Feature_DisableBing', $bingCheckBox)
        $window.RegisterName('Feature_ShowKnownFileExt', $fileExtCheckBox)
        $window.RegisterName('Group_SearchCombo', $searchCombo)

        . $script:MainWindowWiring
        Reset-TweaksToSystemState -Window $window -LoadSystemState $true
    }

    It 'attaches the real user selection and detect-tweaks handlers' {
        $script:Handlers | Should -HaveCount 3

        $userSelectionCombo.SelectedIndex = 1
        $ShowCurrentlyAppliedTweaksCheckBox.IsChecked | Should -BeFalse
        $fileExtCheckBox.IsChecked | Should -BeFalse

        $userSelectionCombo.SelectedIndex = 0
        $ShowCurrentlyAppliedTweaksCheckBox.IsChecked | Should -BeTrue
        $fileExtCheckBox.IsChecked | Should -BeTrue
    }

    It 'keeps the imported tweaks and queues no undo when going from user mode <From> to <To>' -ForEach @(
        foreach ($from in 0..2) { foreach ($to in 0..2) { @{ From = $from; To = $to } } }
    ) {
        $userSelectionCombo.SelectedIndex = $From

        Import-TestConfig -Categories 'System Tweaks', 'Deployment Settings' -Config @{
            Tweaks     = @(@{ Name = 'DisableBing'; Value = $true }, @{ Name = 'HideSearchTb'; Value = $true })
            Deployment = New-DeploymentConfig -UserIndex $To
        }

        $userSelectionCombo.SelectedIndex | Should -Be $To
        if ($To -eq 1) { $otherUsernameTextBox.Text | Should -Be 'jdoe' }
        $bingCheckBox.IsChecked | Should -BeTrue
        $searchCombo.SelectedIndex | Should -Be 1
        Get-PendingActionNames | Should -Be @('Apply:DisableBing', 'Apply:HideSearchTb')
        Should -Invoke Show-MessageBox -Times 1 -Exactly -ParameterFilter { $Message -eq 'ImportExportImportSuccessMessage' }
    }

    It 'leaves checkboxes that are locked by a parameter as they are' {
        foreach ($name in 'RegistryBackupCheckBox', 'RestartExplorerCheckBox') {
            $window.FindName($name).IsChecked = $false
            $window.FindName($name).IsEnabled = $false
        }

        Import-TestConfig -Categories 'Deployment Settings' -Config @{
            Deployment = @(@{ Name = 'SkipRegistryBackup'; Value = $false }, @{ Name = 'RestartExplorer'; Value = $true })
        }

        $window.FindName('RegistryBackupCheckBox').IsChecked | Should -BeFalse
        $window.FindName('RestartExplorerCheckBox').IsChecked | Should -BeFalse
    }

    Context 'when the current user is hidden, as when running as SYSTEM' {
        BeforeEach {
            $userSelectionCombo.Items[0].Visibility = 'Collapsed'
            $userSelectionCombo.SelectedIndex = 1
        }

        It 'stops before changing anything when the deployment settings are for the current user' {
            Import-TestConfig -Categories 'System Tweaks', 'Deployment Settings' -Config @{
                Tweaks     = @(@{ Name = 'DisableBing'; Value = $true })
                Deployment = @(@{ Name = 'UserSelectionIndex'; Value = 0 }, @{ Name = 'AppRemovalScopeIndex'; Value = 1 })
            }

            $userSelectionCombo.SelectedIndex | Should -Be 1
            $appRemovalScopeCombo.SelectedIndex | Should -Be 0
            Get-PendingActionNames | Should -BeNullOrEmpty
            Should -Invoke Show-MessageBox -Times 1 -Exactly
            Should -Invoke Show-MessageBox -Times 1 -Exactly -ParameterFilter {
                $Icon -eq 'Warning' -and $Message -eq 'ImportExportCurrentUserUnavailableMessage ImportExportCategoryDeploymentSettings'
            }
        }

        It 'imports <Name>' -ForEach @(
            @{ Name = 'the other settings of that file'; Categories = @('System Tweaks'); UserIndex = 0 }
            @{ Name = 'deployment settings for another user'; Categories = 'System Tweaks', 'Deployment Settings'; UserIndex = 1 }
            @{ Name = 'deployment settings for Sysprep'; Categories = 'System Tweaks', 'Deployment Settings'; UserIndex = 2 }
        ) {
            Import-TestConfig -Categories $Categories -Config @{
                Tweaks     = @(@{ Name = 'DisableBing'; Value = $true })
                Deployment = New-DeploymentConfig -UserIndex $UserIndex
            }

            $expectedIndex = if ($UserIndex -eq 0) { 1 } else { $UserIndex }
            $userSelectionCombo.SelectedIndex | Should -Be $expectedIndex
            Get-PendingActionNames | Should -Be @('Apply:DisableBing')
            Should -Invoke Show-MessageBox -Times 1 -Exactly -ParameterFilter { $Message -eq 'ImportExportImportSuccessMessage' }
        }
    }
    It 'imports the target user removal scope together with the other user' {
        Import-TestConfig -Categories 'Deployment Settings' -Config @{
            Deployment = @(@{ Name = 'UserSelectionIndex'; Value = 1 }, @{ Name = 'OtherUsername'; Value = 'jdoe' }, @{ Name = 'AppRemovalScopeIndex'; Value = 2 })
        }

        $userSelectionCombo.SelectedIndex | Should -Be 1
        $appRemovalScopeCombo.SelectedIndex | Should -Be 2
    }

    It 'queues no undo when only tweaks are imported' {
        Import-TestConfig -Categories 'System Tweaks' -Config @{
            Tweaks     = @(@{ Name = 'DisableBing'; Value = $true })
            Deployment = New-DeploymentConfig -UserIndex 1
        }

        $userSelectionCombo.SelectedIndex | Should -Be 0
        Get-PendingActionNames | Should -Be @('Apply:DisableBing')
    }

    It 'imports tweaks when detecting applied tweaks is already turned off' {
        $ShowCurrentlyAppliedTweaksCheckBox.IsChecked = $false

        Import-TestConfig -Categories 'System Tweaks' -Config @{ Tweaks = @(@{ Name = 'DisableBing'; Value = $true }) }

        $ShowCurrentlyAppliedTweaksCheckBox.IsChecked | Should -BeFalse
        Get-PendingActionNames | Should -Be @('Apply:DisableBing')
    }

    It 'applies imported tweaks again when the system already has them, like Default Mode' {
        Import-TestConfig -Categories 'System Tweaks' -Config @{
            Tweaks = @(@{ Name = 'ShowKnownFileExt'; Value = $true }, @{ Name = 'ShowSearchIconTb'; Value = $true })
        }

        Get-PendingActionNames | Should -Be @('Apply:ShowKnownFileExt', 'Apply:ShowSearchIconTb')
    }

    It 'refuses a config for another user without a username before asking what to import' {
        Mock Write-Error { }
        $bingCheckBox.IsChecked = $true

        Import-TestConfig -Categories 'System Tweaks', 'Deployment Settings' -Config @{
            Tweaks     = @(@{ Name = 'HideSearchTb'; Value = $true })
            Deployment = @(@{ Name = 'UserSelectionIndex'; Value = 1 }, @{ Name = 'OtherUsername'; Value = '' })
        }

        Should -Invoke Show-MessageBox -Times 1 -Exactly -ParameterFilter { $Message -eq 'ImportExportInvalidConfigMessage ConfigOtherUserRequiresUsername' }
        Should -Invoke Show-ImportExportConfigWindow -Times 0 -Exactly
        $userSelectionCombo.SelectedIndex | Should -Be 0
        Get-PendingActionNames | Should -Be @('Apply:DisableBing')
    }

    It 'leaves the tweak selections alone when only <Category> are imported' -ForEach @(
        @{ Category = 'Applications' }
        @{ Category = 'Deployment Settings' }
    ) {
        $bingCheckBox.IsChecked = $true

        Import-TestConfig -Categories $Category -Config @{
            Apps       = @('Some.App')
            Tweaks     = @(@{ Name = 'HideSearchTb'; Value = $true })
            Deployment = New-DeploymentConfig -UserIndex 0
        }

        $ShowCurrentlyAppliedTweaksCheckBox.IsChecked | Should -BeTrue
        $fileExtCheckBox.IsChecked | Should -BeTrue
        Get-PendingActionNames | Should -Be @('Apply:DisableBing')
    }
}

Describe 'Export-Configuration username check' {
    BeforeAll {
        function Show-MessageBox { param($Message, $Title, $Button, $Icon) }
        function Save-ToFile { param($Config, $FilePath) }
    }

    BeforeEach {
        $script:Params = @{}
        $script:SavedConfig = $null
        Mock Show-MessageBox { }
        Mock Save-ToFile { $script:SavedConfig = $Config; $true }
        Mock Show-ImportExportConfigWindow { $script:PickedCategories }
        Mock New-Object -ParameterFilter { $TypeName -eq 'Microsoft.Win32.SaveFileDialog' } -MockWith {
            [PSCustomObject]@{ Title = ''; Filter = ''; DefaultExt = ''; FileName = '' } |
                Add-Member -MemberType ScriptMethod -Name ShowDialog -Value { $true } -PassThru
        }

        $controls = New-DeploymentTestControls
        $controls.UserCombo.SelectedIndex = 1
        $appsPanel = [System.Windows.Controls.StackPanel]::new()
        $app = [System.Windows.Controls.CheckBox]::new()
        $app.Tag = 'Some.App'
        $app | Add-Member -NotePropertyName AppIds -NotePropertyValue @('Some.App')
        $app.IsChecked = $true
        $appsPanel.Children.Add($app) | Out-Null
        $exportArguments = @{
            Owner = $controls.Window; AppsPanel = $appsPanel; UiControlMappings = @{}
            UserSelectionCombo = $controls.UserCombo; OtherUsernameTextBox = $controls.OtherUserBox
        }
    }

    It 'asks for a username instead of writing deployment settings the import would refuse' {
        $script:PickedCategories = 'Applications', 'Deployment Settings'
        $controls.OtherUserBox.Text = '  '

        Export-Configuration @exportArguments

        Should -Invoke Save-ToFile -Times 0 -Exactly
        Should -Invoke Show-MessageBox -Times 1 -Exactly -ParameterFilter { $Message -eq 'UsernameValidationEmpty' }
    }

    It 'counts <Count> selected tweak(s) correctly' -ForEach @(@{ Count = 0 }, @{ Count = 1 }, @{ Count = 2 }) {
        $script:PickedCategories = $null
        foreach ($name in 'TweakOne', 'TweakTwo') {
            $checkBox = [System.Windows.Controls.CheckBox]::new()
            $checkBox.IsChecked = $exportArguments.UiControlMappings.Count -lt $Count
            $controls.Window.RegisterName($name, $checkBox)
            $exportArguments.UiControlMappings[$name] = @{ Type = 'feature'; FeatureId = $name }
        }
        $expected = if ($Count) { "ImportExportTweaksSelected $Count" } else { 'ImportExportNoTweaksSelected' }

        Export-Configuration @exportArguments

        Should -Invoke Show-ImportExportConfigWindow -Times 1 -Exactly -ParameterFilter {
            $CategoryDetails['System Tweaks'] -eq $expected -and ($DisabledCategories -contains 'System Tweaks') -eq ($Count -eq 0)
        }
    }

    It 'exports without a username when deployment settings are not included' {
        $script:PickedCategories = 'Applications'

        Export-Configuration @exportArguments

        $script:SavedConfig.ContainsKey('Deployment') | Should -BeFalse
        Test-ConfigConsistency -Config $script:SavedConfig | Should -BeNullOrEmpty
    }

    It 'does not ask for a username when exporting deployment settings for user mode <Index>' -ForEach @(@{ Index = 0 }, @{ Index = 2 }) {
        $script:PickedCategories = 'Deployment Settings'
        $controls.UserCombo.SelectedIndex = $Index

        Export-Configuration @exportArguments

        Should -Invoke Show-MessageBox -Times 0 -Exactly -ParameterFilter { $Message -eq 'UsernameValidationEmpty' }
        Should -Invoke Save-ToFile -Times 1 -Exactly
        ($script:SavedConfig.Deployment | Where-Object { $_.Name -eq 'UserSelectionIndex' }).Value | Should -Be $Index
        Test-ConfigConsistency -Config $script:SavedConfig | Should -BeNullOrEmpty
    }

    It 'exports deployment settings that pass the import check when a username is entered' {
        $script:PickedCategories = 'Deployment Settings'
        $controls.OtherUserBox.Text = 'jdoe'

        Export-Configuration @exportArguments

        $script:SavedConfig.Deployment.Name | Should -Contain 'OtherUsername'
        Test-ConfigConsistency -Config $script:SavedConfig | Should -BeNullOrEmpty
    }
}
