<#
    .SYNOPSIS
        Creates and displays the main Win11Debloat window.

    .DESCRIPTION
        Starts the slow tweak-state queries (DISM, all-user Appx) first so they run while the
        window is built; the window's Load handler collects them through
        Update-CurrentTweakSystemState. However the window ends, including a failure while it
        is built, the queries are stopped so they do not outlive it.
#>
function Show-MainWindow {
    if (-not $script:Lang) { throw 'Unable to load UI language.' }

    Stop-TweakStateProbe -Probe $script:PendingTweakStateProbe
    $script:PendingTweakStateProbe = Start-TweakStateProbe

    try {
        return (Invoke-MainWindowSession)
    }
    finally {
        Stop-TweakStateWait
        Stop-TweakStateProbe -Probe $script:PendingTweakStateProbe
        $script:PendingTweakStateProbe = $null
    }
}

<#
    .SYNOPSIS
        Builds the main window and runs its message loop until it closes.
        Called by Show-MainWindow, which owns the tweak-state probe.
#>
function Invoke-MainWindowSession {
    $script:CancelRequested = $false

    Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Windows.Forms | Out-Null

    $WinVersion = Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' CurrentBuild
    $usesDarkMode = Get-AppUsesDarkMode

    # ---- Load XAML ----
    $xaml = Get-Content -Path $script:MainWindowSchema -Raw
    $xaml = ConvertTo-LocalizedXaml -Xaml $xaml -DynamicResources
    $reader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($xaml))
    try {
        $window = [System.Windows.Markup.XamlReader]::Load($reader)
    }
    finally {
        $reader.Close()
    }

    Set-WindowThemeResources -window $window -usesDarkMode $usesDarkMode
    Update-WindowLanguageResources -Window $window

    $mainBorder = $window.FindName('MainBorder')
    $titleBarBackground = $window.FindName('TitleBarBackground')
    $kofiBtn = $window.FindName('KofiBtn')
    $menuBtn = $window.FindName('MenuBtn')
    $closeBtn = $window.FindName('CloseBtn')
    $menuDocumentation = $window.FindName('MenuDocumentation')
    $menuReportBug = $window.FindName('MenuReportBug')
    $menuLogs = $window.FindName('MenuLogs')
    $menuAbout = $window.FindName('MenuAbout')
    $importConfigBtn = $window.FindName('ImportConfigBtn')
    $exportConfigBtn = $window.FindName('ExportConfigBtn')
    $restoreBackupBtn = $window.FindName('RestoreBackupBtn')
    $homeContentPanel = $window.FindName('HomeContentPanel')
    $contentGrid = $window.FindName('ContentGrid')
    $maxContentWidth = 1600.0

    $normalWindowShadow = $mainBorder.Effect
    $initialNormalMaxWidth = 1400.0

    $script:MainWindow = $window
    $script:GuiWindow = $window

    # ---- Handle unhandled exceptions on the dispatcher thread ----
    $dispatcherErrorHandler = [System.Windows.Threading.DispatcherUnhandledExceptionEventHandler]{
        param($sender, $e)
        Write-Warning "Unhandled exception in GUI: $($e.Exception.Message)"
        Write-Warning "Stack trace: $($e.Exception.StackTrace)"
        $e.Handled = $true
    }
    [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Add_UnhandledException($dispatcherErrorHandler)

    # ---- Window chrome helpers ----
    $updateWindowChrome = { Update-MainWindowChrome -Window $window -MainBorder $mainBorder -TitleBarBackground $titleBarBackground -NormalWindowShadow $normalWindowShadow }
    $applyInitialWindowSize = { Set-MainWindowInitialSize -Window $window -InitialNormalMaxWidth $initialNormalMaxWidth }
    $updateContentMargin = { Update-MainWindowContentMargin -Window $window -ContentGrid $contentGrid -MaxContentWidth $maxContentWidth }
    $updateHomeContentPosition = { Update-MainWindowHomeContentPosition -Window $window -HomeContentPanel $homeContentPanel }

    # ---- Window chrome event wiring ----
    $window.Add_SourceInitialized({
        & $applyInitialWindowSize
        & $updateWindowChrome
    })

    $window.Add_SizeChanged({
        & $updateContentMargin
        & $updateHomeContentPosition
        Update-TweaksResponsiveColumns -Window $window
    })

    $window.Add_StateChanged({ & $updateWindowChrome })

    $window.Add_LocationChanged({
        if ($script:BubblePopup -and $script:BubblePopup.IsOpen) {
            $script:BubblePopup.HorizontalOffset += 1
            $script:BubblePopup.HorizontalOffset -= 1
        }
    })

    # ---- Menu/button event wiring ----
    $kofiBtn.Add_Click({ Start-Process (Get-SupportLinkUrl) })
    $window.FindName('SettingsBtn').Add_Click({ Open-MainWindowSettings -Window $window })

    $menuBtn.Add_Click({
        $menuBtn.ContextMenu.PlacementTarget = $menuBtn
        $menuBtn.ContextMenu.Placement = [System.Windows.Controls.Primitives.PlacementMode]::Bottom
        $menuBtn.ContextMenu.IsOpen = $true
    })

    $menuDocumentation.Add_Click({ Start-Process "https://github.com/Raphire/Win11Debloat/wiki" })
    $menuReportBug.Add_Click({ Start-Process "https://github.com/Raphire/Win11Debloat/issues" })

    $menuLogs.Add_Click({
        $logsFolder = Split-Path -Parent $script:DefaultLogPath
        if (Test-Path $logsFolder) {
            Start-Process "explorer.exe" -ArgumentList $logsFolder
        }
        else {
            Show-MessageBox -Message (Get-Translation -Key 'LogsFolderNotFoundMessage' -FormatArgs @($logsFolder)) -Title (Get-Translation -Key 'LogsMenuTitle') -Button 'OK' -Icon 'Information'
        }
    })

    $menuAbout.Add_Click({ Show-AboutDialog -Owner $window })

    $closeBtn.Add_Click({ $window.Close() })
    $window.Add_Closing({ $script:CancelRequested = $true })

    # ---- App Selection panel elements ----
    $appsPanel = $window.FindName('AppSelectionPanel')
    $onlyInstalledAppsBox = $window.FindName('OnlyInstalledAppsBox')
    $loadingAppsIndicator = $window.FindName('LoadingAppsIndicator')
    $appSelectionStatus = $window.FindName('AppSelectionStatus')
    $headerNameBtn = $window.FindName('HeaderNameBtn')
    $headerDescriptionBtn = $window.FindName('HeaderDescriptionBtn')
    $headerAppIdBtn = $window.FindName('HeaderAppIdBtn')
    $sortArrowName = $window.FindName('SortArrowName')
    $sortArrowDescription = $window.FindName('SortArrowDescription')
    $sortArrowAppId = $window.FindName('SortArrowAppId')
    $presetsBtn = $window.FindName('PresetsBtn')
    $presetsPopup = $window.FindName('PresetsPopup')
    $presetDefaultApps = $window.FindName('PresetDefaultApps')
    $presetLastUsed = $window.FindName('PresetLastUsed')
    $jsonPresetsPanel = $window.FindName('JsonPresetsPanel')
    $presetsArrow = $window.FindName('PresetsArrow')
    $clearAppSelectionBtn = $window.FindName('ClearAppSelectionBtn')
    $tweaksPresetsBtn = $window.FindName('TweaksPresetsBtn')
    $tweaksPresetsPopup = $window.FindName('TweaksPresetsPopup')
    $presetDefaultTweaksBtn = $window.FindName('PresetDefaultTweaksBtn')
    $presetLastUsedTweaksBtn = $window.FindName('PresetLastUsedTweaksBtn')
    $presetPrivacyTweaksBtn = $window.FindName('PresetPrivacyTweaksBtn')
    $presetAITweaksBtn = $window.FindName('PresetAITweaksBtn')
    $tweaksPresetsArrow = $window.FindName('TweaksPresetsArrow')

    # ---- Navigation elements ----
    $tabControl = $window.FindName('MainTabControl')
    $previousBtn = $window.FindName('PreviousBtn')
    $nextBtn = $window.FindName('NextBtn')
    $userSelectionCombo = $window.FindName('UserSelectionCombo')
    $userSelectionDescription = $window.FindName('UserSelectionDescription')
    $otherUserPanel = $window.FindName('OtherUserPanel')
    $otherUsernameTextBox = $window.FindName('OtherUsernameTextBox')
    $usernameTextBoxPlaceholder = $window.FindName('UsernameTextBoxPlaceholder')
    $usernameValidationMessage = $window.FindName('UsernameValidationMessage')
    $appRemovalScopeCombo = $window.FindName('AppRemovalScopeCombo')
    $appRemovalScopeDescription = $window.FindName('AppRemovalScopeDescription')
    $appRemovalScopeSection = $window.FindName('AppRemovalScopeSection')
    $appRemovalScopeCurrentUser = $window.FindName('AppRemovalScopeCurrentUser')
    $appRemovalScopeTargetUser = $window.FindName('AppRemovalScopeTargetUser')

    # ---- Tweak search elements ----
    $tweakSearchBox = $window.FindName('TweakSearchBox')
    $tweakSearchPlaceholder = $window.FindName('TweakSearchPlaceholder')
    $tweakSearchBorder = $window.FindName('TweakSearchBorder')
    $tweaksScrollViewer = $window.FindName('TweaksScrollViewer')
    $tweaksGrid = $window.FindName('TweaksGrid')
    $ShowCurrentlyAppliedTweaksCheckBox = $window.FindName('ShowCurrentlyAppliedTweaksCheckBox')
    $clearAllTweaksBtn = $window.FindName('ClearAllTweaksBtn')

    # ---- Deployment elements ----
    $reviewChangesBtn = $window.FindName('ReviewChangesBtn')
    $deploymentApplyBtn = $window.FindName('DeploymentApplyBtn')
    $homeStartBtn = $window.FindName('HomeStartBtn')
    $homeDefaultModeBtn = $window.FindName('HomeDefaultModeBtn')

    # ---- Wire export/import ----
    $exportConfigBtn.Add_Click({
        try {
            Export-Configuration -Owner $window -UsesDarkMode (Get-AppUsesDarkMode) -AppsPanel $appsPanel -UiControlMappings $script:UiControlMappings -UserSelectionCombo $userSelectionCombo -OtherUsernameTextBox $otherUsernameTextBox
        }
        catch {
            Write-Warning "Export configuration failed: $($_.Exception.Message)"
            Show-MessageBox -Owner $window -Message (Get-Translation -Key 'ExportConfigFailedMessage' -FormatArgs @($_.Exception.Message)) -Title (Get-Translation -Key 'ExportConfigFailedTitle') -Button 'OK' -Icon 'Error' | Out-Null
        }
    })

    $importConfigBtn.Add_Click({
        try {
            Import-Configuration -Owner $window -UsesDarkMode (Get-AppUsesDarkMode) -AppsPanel $appsPanel -UiControlMappings $script:UiControlMappings -UserSelectionCombo $userSelectionCombo -OtherUsernameTextBox $otherUsernameTextBox -OnAppsImported { Update-AppSelectionStatus -AppsPanel $appsPanel -AppSelectionStatus $appSelectionStatus -AppRemovalScopeCombo $appRemovalScopeCombo -AppRemovalScopeSection $appRemovalScopeSection -AppRemovalScopeDescription $appRemovalScopeDescription -UserSelectionCombo $userSelectionCombo; Update-AppPresetStates -AppsPanel $appsPanel } -OnImportCompleted {
                $tabControl.SelectedIndex = 3
                Update-NavigationButtons -Window $window -TabControl $tabControl
                $window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Loaded, [action]{
                    Show-Bubble -TargetControl $reviewChangesBtn -Message (Get-Translation -Key 'BubbleViewChanges')
                }) | Out-Null
            }
        }
        catch {
            Write-Warning "Import configuration failed: $($_.Exception.Message)"
            Show-MessageBox -Owner $window -Message (Get-Translation -Key 'ImportConfigFailedMessage' -FormatArgs @($_.Exception.Message)) -Title (Get-Translation -Key 'ImportConfigFailedTitle') -Button 'OK' -Icon 'Error' | Out-Null
        }
    })

    # ---- Restore backup ----
    if ($restoreBackupBtn) {
        $restoreBackupBtn.Add_Click({
            try {
                $restoreResult = Show-RestoreBackupWindow -Owner $window
                if ($restoreResult -and $restoreResult.RestoredRegistry -eq $true) {
                    Update-CurrentTweakSystemState -Window $window -ApplyToUi:$false

                    if ($ShowCurrentlyAppliedTweaksCheckBox -and $ShowCurrentlyAppliedTweaksCheckBox.IsChecked -eq $true) {
                        Reset-TweaksToSystemState -Window $window -LoadSystemState $true
                        Update-TweakPresetStates -Window $window
                    }
                }
            }
            catch {
                Write-Warning "Restore backup action failed: $($_.Exception.Message)"
                Show-MessageBox -Owner $window -Message (Get-Translation -Key 'RestoreBackupFailedMessage' -FormatArgs @($_.Exception.Message)) -Title (Get-Translation -Key 'RestoreBackupFailedTitle') -Button 'OK' -Icon 'Error' | Out-Null
            }
        })
    }

    # ---- Script-level state initialization ----
    $script:MainWindowLastSelectedCheckbox = $null
    $script:IsLoadingApps = $false
    $script:PendingDefaultMode = $false
    $script:PreloadedAppData = $null
    $script:UpdatingPresets = $false
    $script:UpdatingTweakPresets = $false
    $script:SortColumn = 'Name'
    $script:SortAscending = $true
    $script:AppSearchMatches = @()
    $script:AppSearchMatchIndex = -1
    $script:JsonPresetCheckboxes = @()

    if ($importConfigBtn) { $importConfigBtn.IsEnabled = $false }

    # ---- Build JSON-defined app presets ----
    foreach ($preset in (Import-AppPresetsFromJson)) {
        $checkbox = New-Object System.Windows.Controls.CheckBox
        $checkbox.Content = $preset.Name
        $checkbox.IsThreeState = $true
        $checkbox.Style = $window.Resources['PresetCheckBoxStyle']
        $checkbox.ToolTip = Get-Translation -Key 'AppPresetSelectTooltip' -FormatArgs @($preset.Name)
        $checkbox.SetValue([System.Windows.Automation.AutomationProperties]::NameProperty, $preset.Name)
        Add-TriStateClickBehavior -CheckBox $checkbox
        Add-Member -InputObject $checkbox -MemberType NoteProperty -Name 'PresetAppIds' -Value $preset.AppIds
        $jsonPresetsPanel.Children.Add($checkbox) | Out-Null
        $script:JsonPresetCheckboxes += $checkbox

        $checkbox.Add_Click({
            if ($script:UpdatingPresets) { return }
            $presetIds = $this.PresetAppIds
            $check = ConvertTo-NormalizedCheckboxState -CheckBox $this
            Invoke-AppPreset -AppsPanel $appsPanel -MatchFilter { param($c) (@($c.AppIds) | Where-Object { $presetIds -contains $_ }).Count -gt 0 }.GetNewClosure() -Check $check
        })
    }

    # ---- App sort helpers ----
    $updateSortArrows = {
        Update-SortArrows `
            -SortArrowName $sortArrowName -SortArrowDescription $sortArrowDescription -SortArrowAppId $sortArrowAppId
    }

    $rebuildAppSearchIndex = {
        param($activeMatch = $null)
        Update-AppsPanelRebuildSearchIndex -AppsPanel $appsPanel -ActiveMatch $activeMatch
    }

    $sortApps = {
        Update-AppsPanelSort -AppsPanel $appsPanel `
            -SortArrowName $sortArrowName -SortArrowDescription $sortArrowDescription -SortArrowAppId $sortArrowAppId
        if ($script:AppSearchMatches.Count -gt 0) {
            $activeMatch = if ($script:AppSearchMatchIndex -ge 0 -and $script:AppSearchMatchIndex -lt $script:AppSearchMatches.Count) {
                $script:AppSearchMatches[$script:AppSearchMatchIndex]
            } else { $null }
            & $rebuildAppSearchIndex -activeMatch $activeMatch
        }
    }

    $setSortColumn = {
        param($column)
        if ($script:SortColumn -eq $column) {
            $script:SortAscending = -not $script:SortAscending
        }
        else {
            $script:SortColumn = $column
            $script:SortAscending = $true
        }
        & $sortApps
    }

    # ---- Tri-state preset wiring for app presets ----
    foreach ($presetCheckBox in @($presetDefaultApps, $presetLastUsed)) {
        Add-TriStateClickBehavior -CheckBox $presetCheckBox
    }

    # ---- Preset: Default selection ----
    $presetDefaultApps.Add_Click({
        if ($script:UpdatingPresets) { return }
        $check = ConvertTo-NormalizedCheckboxState -CheckBox $this
        Invoke-AppPreset -AppsPanel $appsPanel -MatchFilter { param($c) $c.SelectedByDefault -eq $true } -Check $check
    })

    # ---- Clear selection button ----
    $clearAppSelectionBtn.Add_Click({
        Invoke-AppPreset -AppsPanel $appsPanel -MatchFilter { param($c) $true } -Check $false
    })

    # ---- Column header sort handlers ----
    $headerNameBtn.Add_MouseLeftButtonUp({ & $setSortColumn 'Name' })
    $headerDescriptionBtn.Add_MouseLeftButtonUp({ & $setSortColumn 'Description' })
    $headerAppIdBtn.Add_MouseLeftButtonUp({ & $setSortColumn 'AppId' })

    # ---- Load apps ----
    $onlyInstalledAppsBox.Add_Checked({ Initialize-MainWindowApps -Window $window -AppsPanel $appsPanel -OnlyInstalledAppsBox $onlyInstalledAppsBox -LoadingAppsIndicator $loadingAppsIndicator -ImportConfigBtn $importConfigBtn })
    $onlyInstalledAppsBox.Add_Unchecked({ Initialize-MainWindowApps -Window $window -AppsPanel $appsPanel -OnlyInstalledAppsBox $onlyInstalledAppsBox -LoadingAppsIndicator $loadingAppsIndicator -ImportConfigBtn $importConfigBtn })

    # ---- App presets popup ----
    $presetsPopup.Add_Opened({
        Update-AppPresetStates -AppsPanel $appsPanel
        Start-DropdownArrowAnimation -Arrow $presetsArrow -Angle 180
    })
    $presetsPopup.Add_Closed({
        Start-DropdownArrowAnimation -Arrow $presetsArrow -Angle 0
        $presetsBtn.IsChecked = $false
    })

    $tweaksPresetsPopup.Add_Opened({
        Update-TweakPresetStates -Window $window
        Start-DropdownArrowAnimation -Arrow $tweaksPresetsArrow -Angle 180
    })
    $tweaksPresetsPopup.Add_Closed({
        Start-DropdownArrowAnimation -Arrow $tweaksPresetsArrow -Angle 0
        $tweaksPresetsBtn.IsChecked = $false
    })

    # ---- Popup dismiss on outside click ----
    $window.Add_PreviewMouseDown({
        $isAppPopupOpen = $presetsPopup.IsOpen
        $isTweaksPopupOpen = $tweaksPresetsPopup.IsOpen
        if (-not $isAppPopupOpen -and -not $isTweaksPopupOpen) { return }

        if ($isAppPopupOpen -and $null -ne $presetsPopup.Child -and $presetsPopup.Child.IsMouseOver) { return }
        if ($isTweaksPopupOpen -and $null -ne $tweaksPresetsPopup.Child -and $tweaksPresetsPopup.Child.IsMouseOver) { return }

        $src = $_.OriginalSource -as [System.Windows.DependencyObject]
        if ($null -ne $src) {
            $inAppBtn = $presetsBtn.IsAncestorOf($src) -or [System.Object]::ReferenceEquals($presetsBtn, $src)
            $inTweaksBtn = $tweaksPresetsBtn.IsAncestorOf($src) -or [System.Object]::ReferenceEquals($tweaksPresetsBtn, $src)

            if ($isAppPopupOpen -and -not $inAppBtn) { $presetsPopup.IsOpen = $false }
            if ($isTweaksPopupOpen -and -not $inTweaksBtn) { $tweaksPresetsPopup.IsOpen = $false }
        }
    })

    $window.Add_Deactivated({
        if ($presetsPopup.IsOpen) { $presetsPopup.IsOpen = $false }
        if ($tweaksPresetsPopup.IsOpen) { $tweaksPresetsPopup.IsOpen = $false }
    })

    # ---- Toggle popup on button click ----
    $presetsBtn.Add_Click({
        $presetsPopup.IsOpen = -not $presetsPopup.IsOpen
        $presetsBtn.IsChecked = $presetsPopup.IsOpen
    })

    $tweaksPresetsBtn.Add_Click({
        $tweaksPresetsPopup.IsOpen = -not $tweaksPresetsPopup.IsOpen
        $tweaksPresetsBtn.IsChecked = $tweaksPresetsPopup.IsOpen
    })

    # ---- App Search Box ----
    $appSearchBox = $window.FindName('AppSearchBox')
    $appSearchPlaceholder = $window.FindName('AppSearchPlaceholder')

    $appSearchBox.Add_TextChanged({
        $searchText = $appSearchBox.Text.ToLower().Trim()
        $appSearchPlaceholder.Visibility = if ([string]::IsNullOrWhiteSpace($appSearchBox.Text)) { 'Visible' } else { 'Collapsed' }

        foreach ($child in $appsPanel.Children) {
            if ($child -is [System.Windows.Controls.CheckBox]) {
                $child.Background = [System.Windows.Media.Brushes]::Transparent
            }
        }

        $script:AppSearchMatches = @()
        $script:AppSearchMatchIndex = -1

        if ([string]::IsNullOrWhiteSpace($searchText)) { return }

        # Keep existing highlights in sync when Auto changes the window's theme resources.
        foreach ($child in $appsPanel.Children) {
            if ($child -is [System.Windows.Controls.CheckBox] -and $child.Visibility -eq 'Visible') {
                $appName = if ($child.AppName) { $child.AppName } else { '' }
                $appId = if ($child.Tag) { $child.Tag.ToString() } else { '' }
                $appDesc = if ($child.AppDescription) { $child.AppDescription } else { '' }
                if ($appName.ToLower().Contains($searchText) -or $appId.ToLower().Contains($searchText) -or $appDesc.ToLower().Contains($searchText)) {
                    $child.SetResourceReference([System.Windows.Controls.Control]::BackgroundProperty, 'SearchHighlightColor')
                    $script:AppSearchMatches += $child
                }
            }
        }

        if ($script:AppSearchMatches.Count -gt 0) {
            $script:AppSearchMatchIndex = 0
            $script:AppSearchMatches[0].SetResourceReference([System.Windows.Controls.Control]::BackgroundProperty, 'SearchHighlightActiveColor')
            $scrollViewer = Find-ParentScrollViewer -Element $appsPanel
            if ($scrollViewer -and -not $script:UpdatingLanguage) {
                Scroll-ToItemIfNotVisible -ScrollViewer $scrollViewer -Item $script:AppSearchMatches[0] -Container $appsPanel
            }
        }
    })

    $appSearchBox.Add_KeyDown({
        param($sourceControl, $e)
        if ($e.Key -eq [System.Windows.Input.Key]::Enter -and $script:AppSearchMatches.Count -gt 0) {
            $script:AppSearchMatches[$script:AppSearchMatchIndex].SetResourceReference([System.Windows.Controls.Control]::BackgroundProperty, 'SearchHighlightColor')
            $script:AppSearchMatchIndex = ($script:AppSearchMatchIndex + 1) % $script:AppSearchMatches.Count
            $script:AppSearchMatches[$script:AppSearchMatchIndex].SetResourceReference([System.Windows.Controls.Control]::BackgroundProperty, 'SearchHighlightActiveColor')
            $scrollViewer = Find-ParentScrollViewer -Element $appsPanel
            if ($scrollViewer) {
                Scroll-ToItemIfNotVisible -ScrollViewer $scrollViewer -Item $script:AppSearchMatches[$script:AppSearchMatchIndex] -Container $appsPanel
            }
            $e.Handled = $true
        }
    })

    # ---- Tweak Search Box ----
    $tweaksScrollViewer.Add_ScrollChanged({
        if ($tweaksScrollViewer.ScrollableHeight -gt 0) {
            $tweakSearchBorder.Margin = [System.Windows.Thickness]::new(0, 0, 17, 0)
        }
        else {
            $tweakSearchBorder.Margin = [System.Windows.Thickness]::new(0)
        }
    })

    $tweakSearchBox.Add_TextChanged({
        $searchText = $tweakSearchBox.Text.ToLower().Trim()
        $tweakSearchPlaceholder.Visibility = if ([string]::IsNullOrWhiteSpace($tweakSearchBox.Text)) { 'Visible' } else { 'Collapsed' }

        Clear-TweakHighlights -Window $window

        if ([string]::IsNullOrWhiteSpace($searchText)) { return }

        $firstMatch = $null
        $col0 = $window.FindName('Column0Panel')
        $col1 = $window.FindName('Column1Panel')
        $col2 = $window.FindName('Column2Panel')
        $columns = @($col0, $col1, $col2) | Where-Object { $_ -ne $null }

        foreach ($column in $columns) {
            foreach ($card in $column.Children) {
                if ($card -is [System.Windows.Controls.Border] -and $card.Child -is [System.Windows.Controls.StackPanel]) {
                    $controlsList = @($card.Child.Children)
                    for ($i = 0; $i -lt $controlsList.Count; $i++) {
                        $control = $controlsList[$i]
                        $matchFound = $false
                        $controlToHighlight = $null

                        if ($control -is [System.Windows.Controls.CheckBox]) {
                            if ($control.Content.ToString().ToLower().Contains($searchText)) {
                                $matchFound = $true
                                $controlToHighlight = $control
                            }
                        }
                        elseif ($control -is [System.Windows.Controls.Border] -and $control.Name -like '*_LabelBorder') {
                            $labelText = if ($control.Child) { $control.Child.Text.ToLower() } else { "" }
                            $comboBox = if ($i + 1 -lt $controlsList.Count -and $controlsList[$i + 1] -is [System.Windows.Controls.ComboBox]) { $controlsList[$i + 1] } else { $null }

                            if ($labelText.Contains($searchText) -or ($comboBox -and (Test-ComboBoxContainsMatch -ComboBox $comboBox -SearchText $searchText))) {
                                $matchFound = $true
                                $controlToHighlight = $control
                            }
                        }

                        if ($matchFound -and $controlToHighlight) {
                            $backgroundProperty = if ($controlToHighlight -is [System.Windows.Controls.Border]) {
                                [System.Windows.Controls.Border]::BackgroundProperty
                            }
                            else {
                                [System.Windows.Controls.Control]::BackgroundProperty
                            }
                            $controlToHighlight.SetResourceReference($backgroundProperty, 'SearchHighlightColor')
                            if ($null -eq $firstMatch) { $firstMatch = $controlToHighlight }
                        }
                    }
                }
            }
        }

        if ($firstMatch -and $tweaksScrollViewer -and -not $script:UpdatingLanguage) {
            Scroll-ToItemIfNotVisible -ScrollViewer $tweaksScrollViewer -Item $firstMatch -Container $tweaksGrid
        }
    })

    # ---- Show currently applied tweaks checkbox ----
    if ($ShowCurrentlyAppliedTweaksCheckBox) {
        $ShowCurrentlyAppliedTweaksCheckBox.Add_Checked({
            Reset-TweaksToSystemState -Window $window -LoadSystemState $true
            Update-AppliedTweaksUserModeState -ShowCurrentlyAppliedTweaksCheckBox $ShowCurrentlyAppliedTweaksCheckBox -UserSelectionCombo $userSelectionCombo
        })
        $ShowCurrentlyAppliedTweaksCheckBox.Add_Unchecked({
            Reset-TweaksToSystemState -Window $window -LoadSystemState $false
            Update-AppliedTweaksUserModeState -ShowCurrentlyAppliedTweaksCheckBox $ShowCurrentlyAppliedTweaksCheckBox -UserSelectionCombo $userSelectionCombo
        })
    }

    # ---- Ctrl+F keyboard shortcut ----
    $window.Add_KeyDown({
        param($sourceControl, $e)
        if ($e.Key -eq [System.Windows.Input.Key]::F -and
            ([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control)) {
            if ($tabControl.SelectedIndex -eq 1 -and $appSearchBox) {
                $appSearchBox.Focus()
                $e.Handled = $true
            }
            elseif ($tabControl.SelectedIndex -eq 2 -and $tweakSearchBox) {
                $tweakSearchBox.Focus()
                $e.Handled = $true
            }
        }
    })

    # ---- Navigation button handlers ----
    function Invoke-NavigationUpdate {
        Update-NavigationButtons -Window $window -TabControl $tabControl
    }

    $previousBtn.Add_Click({
        Hide-Bubble -Immediate
        if ($tabControl.SelectedIndex -gt 0) {
            $tabControl.SelectedIndex--
            Invoke-NavigationUpdate
        }
    })

    $nextBtn.Add_Click({
        if ($tabControl.SelectedIndex -lt ($tabControl.Items.Count - 1)) {
            $tabControl.SelectedIndex++
            Invoke-NavigationUpdate
        }
    })

    # ---- User selection combo ----
    $userSelectionCombo.Add_SelectionChanged({
        Update-UserSelectionDescription -Window $window -UserSelectionCombo $userSelectionCombo -OtherUsernameTextBox $otherUsernameTextBox -UserSelectionDescription $userSelectionDescription

        switch ($userSelectionCombo.SelectedIndex) {
            0 {
                $otherUserPanel.Visibility = 'Collapsed'
                $usernameValidationMessage.Text = ""
                $appRemovalScopeCurrentUser.Visibility = 'Visible'
                $appRemovalScopeTargetUser.Visibility = 'Collapsed'
                $appRemovalScopeCombo.SelectedIndex = 0
                if ($ShowCurrentlyAppliedTweaksCheckBox -and $ShowCurrentlyAppliedTweaksCheckBox.IsChecked -ne $true) {
                    $ShowCurrentlyAppliedTweaksCheckBox.IsChecked = $true
                }
            }
            1 {
                $otherUserPanel.Visibility = 'Visible'
                $usernameValidationMessage.Text = ""
                $appRemovalScopeCurrentUser.Visibility = 'Collapsed'
                $appRemovalScopeTargetUser.Visibility = 'Visible'
                $appRemovalScopeCombo.SelectedIndex = 0
                if ($ShowCurrentlyAppliedTweaksCheckBox -and $ShowCurrentlyAppliedTweaksCheckBox.IsChecked -eq $true) {
                    $ShowCurrentlyAppliedTweaksCheckBox.IsChecked = $false
                }
            }
            2 {
                $otherUserPanel.Visibility = 'Collapsed'
                $usernameValidationMessage.Text = ""
                $appRemovalScopeCurrentUser.Visibility = 'Collapsed'
                $appRemovalScopeTargetUser.Visibility = 'Collapsed'
                $appRemovalScopeCombo.SelectedIndex = 0
                if ($ShowCurrentlyAppliedTweaksCheckBox -and $ShowCurrentlyAppliedTweaksCheckBox.IsChecked -eq $true) {
                    $ShowCurrentlyAppliedTweaksCheckBox.IsChecked = $false
                }
            }
        }

        Update-AppSelectionStatus -AppsPanel $appsPanel -AppSelectionStatus $appSelectionStatus -AppRemovalScopeCombo $appRemovalScopeCombo -AppRemovalScopeSection $appRemovalScopeSection -AppRemovalScopeDescription $appRemovalScopeDescription -UserSelectionCombo $userSelectionCombo
        Update-AppliedTweaksUserModeState -ShowCurrentlyAppliedTweaksCheckBox $ShowCurrentlyAppliedTweaksCheckBox -UserSelectionCombo $userSelectionCombo
    })

    # ---- App removal scope combo ----
    $appRemovalScopeCombo.Add_SelectionChanged({
        Update-AppRemovalScopeDescription -AppRemovalScopeCombo $appRemovalScopeCombo -AppRemovalScopeDescription $appRemovalScopeDescription
        Test-OtherUsername -Window $window -UserSelectionCombo $userSelectionCombo -OtherUsernameTextBox $otherUsernameTextBox -UsernameValidationMessage $usernameValidationMessage -AppRemovalScopeCombo $appRemovalScopeCombo | Out-Null
    })

    # ---- Other username text box ----
    $otherUsernameTextBox.Add_TextChanged({
        if ([string]::IsNullOrWhiteSpace($otherUsernameTextBox.Text)) {
            $usernameTextBoxPlaceholder.Visibility = 'Visible'
        }
        else {
            $usernameTextBoxPlaceholder.Visibility = 'Collapsed'
        }
        Update-UserSelectionDescription -Window $window -UserSelectionCombo $userSelectionCombo -OtherUsernameTextBox $otherUsernameTextBox -UserSelectionDescription $userSelectionDescription
        Test-OtherUsername -Window $window -UserSelectionCombo $userSelectionCombo -OtherUsernameTextBox $otherUsernameTextBox -UsernameValidationMessage $usernameValidationMessage -AppRemovalScopeCombo $appRemovalScopeCombo | Out-Null
    })

    # ---- Validate target user helper ----
    $ensureValidTargetUserOrWarn = {
        if (-not (Test-OtherUsername -Window $window -UserSelectionCombo $userSelectionCombo -OtherUsernameTextBox $otherUsernameTextBox -UsernameValidationMessage $usernameValidationMessage -AppRemovalScopeCombo $appRemovalScopeCombo)) {
            $validationMessage = if (-not [string]::IsNullOrWhiteSpace($usernameValidationMessage.Text)) {
                $usernameValidationMessage.Text
            }
            else {
                Get-Translation -Key 'InvalidUsernameFallbackMessage'
            }
            Show-MessageBox -Message $validationMessage -Title (Get-Translation -Key 'InvalidUsernameTitle') -Button 'OK' -Icon 'Warning' | Out-Null
            return $false
        }
        return $true
    }

    # ---- Home Start button ----
    $homeStartBtn.Add_Click({
        if (-not (& $ensureValidTargetUserOrWarn)) { return }
        $tabControl.SelectedIndex = 1
        Invoke-NavigationUpdate
    })

    # ---- Home Default Mode button ----
    $homeDefaultModeBtn.Add_Click({
        if (-not (& $ensureValidTargetUserOrWarn)) { return }

        if ($ShowCurrentlyAppliedTweaksCheckBox) {
            $ShowCurrentlyAppliedTweaksCheckBox.IsChecked = $false
        }

        $defaultsJson = Import-JsonFile -filePath $script:DefaultSettingsFilePath -expectedVersion "1.0"
        if ($defaultsJson) {
            Apply-SettingsToUiControls -window $window -settingsJson $defaultsJson -uiControlMappings $script:UiControlMappings
        }

        if ($script:IsLoadingApps) {
            $script:PendingDefaultMode = $true
        }
        else {
            Invoke-AppPreset -AppsPanel $appsPanel -MatchFilter { param($c) $c.SelectedByDefault -eq $true } -Exclusive
        }

        $tabControl.SelectedIndex = 3
        Invoke-NavigationUpdate

        $window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Loaded, [action]{
            Show-Bubble -TargetControl $reviewChangesBtn -Message (Get-Translation -Key 'BubbleViewChanges')
        }) | Out-Null
    })

    # ---- Review Changes link ----
    $reviewChangesBtn.Add_Click({
        Hide-Bubble
        Invoke-ShowChangesOverview -Window $window -AppsPanel $appsPanel -ShowCurrentlyAppliedTweaksCheckBox $ShowCurrentlyAppliedTweaksCheckBox
    })

    # ---- Apply Changes button ----
    $deploymentApplyBtn.Add_Click({
        if (-not (& $ensureValidTargetUserOrWarn)) { return }

        Hide-Bubble -Immediate

        $showAppliedTweaksMode = ($ShowCurrentlyAppliedTweaksCheckBox -and $ShowCurrentlyAppliedTweaksCheckBox.IsChecked -eq $true)
        $selectedForwardFeatureIds = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

        # App Removal - collect selected apps
        $selectedApps = @()
        foreach ($child in $appsPanel.Children) {
            if ($child -is [System.Windows.Controls.CheckBox] -and $child.IsChecked) {
                $selectedApps += @($child.AppIds)
            }
        }
        $selectedApps = @($selectedApps | Where-Object { $_ } | Select-Object -Unique)
        $hasAppSelection = ($selectedApps.Count -gt 0)

        if ($selectedApps.Count -gt 0) {
            if (-not (Confirm-UnsafeAppRemoval -SelectedApps $selectedApps -Owner $window)) { return }

            $scopeTarget = Get-AppRemovalScopeTarget -AppRemovalScopeCombo $appRemovalScopeCombo -OtherUsernameTextBox $otherUsernameTextBox
            if ([string]::IsNullOrWhiteSpace($scopeTarget)) {
                Write-Warning 'App removal was cancelled because the selected removal scope is invalid.'
                return
            }

            Add-Parameter 'RemoveApps'
            Add-Parameter 'Apps' ($selectedApps -join ',')
            Add-Parameter 'AppRemovalTarget' $scopeTarget
        }

        # Apply dynamic tweaks
        foreach ($tweakAction in @(Get-PendingTweakActions -Window $window -ShowAppliedTweaksMode:$showAppliedTweaksMode)) {
            if ($tweakAction.Action -eq 'Apply') {
                Add-Parameter $tweakAction.FeatureId
                $null = $selectedForwardFeatureIds.Add([string]$tweakAction.FeatureId)
                continue
            }
            $script:UndoParams[[string]$tweakAction.FeatureId] = $true
        }

        if (-not $hasAppSelection -and $selectedForwardFeatureIds.Count -eq 0 -and $script:UndoParams.Count -eq 0) {
            Show-MessageBox -Message (Get-Translation -Key 'NoChangesSelectedMessage') -Title (Get-Translation -Key 'NoChangesSelectedTitle') -Button 'OK' -Icon 'Information'
            return
        }

        $restorePointCheckBox = $window.FindName('RestorePointCheckBox')
        if ($restorePointCheckBox -and $restorePointCheckBox.IsChecked) {
            Add-Parameter 'CreateRestorePoint'
        }

        $registryBackupCheckBox = $window.FindName('RegistryBackupCheckBox')
        if ($registryBackupCheckBox -and -not $registryBackupCheckBox.IsChecked) {
            Add-Parameter 'SkipRegistryBackup'
        }

        switch ($userSelectionCombo.SelectedIndex) {
            0 { Write-Host "Selected user mode: current user ($(Get-UserName))" }
            1 {
                Write-Host "Selected user mode: $($otherUsernameTextBox.Text.Trim())"
                Add-Parameter User ($otherUsernameTextBox.Text.Trim())
            }
            2 {
                Write-Host "Selected user mode: default user profile (Sysprep)"
                Add-Parameter Sysprep
            }
        }

        Save-Settings

        $restartExplorerCheckBox = $window.FindName('RestartExplorerCheckBox')
        $shouldRestartExplorer = $restartExplorerCheckBox -and $restartExplorerCheckBox.IsChecked

        Show-ApplyModal -Owner $window -InvokeRestartExplorer $shouldRestartExplorer
        $window.Close()
    })

    # ---- Tweaks presets tri-state ----
    foreach ($presetCheckBox in @($presetDefaultTweaksBtn, $presetLastUsedTweaksBtn, $presetPrivacyTweaksBtn, $presetAITweaksBtn)) {
        Add-TriStateClickBehavior -CheckBox $presetCheckBox
    }

    # ---- Clear All Tweaks ----
    $clearAllTweaksBtn.Add_Click({
        if ($ShowCurrentlyAppliedTweaksCheckBox -and $ShowCurrentlyAppliedTweaksCheckBox.IsChecked -eq $true) {
            $ShowCurrentlyAppliedTweaksCheckBox.IsChecked = $false
        }
        Clear-TweakSelections -Window $window
        Update-TweakPresetStates -Window $window
    })

    # ---- Window Load event ----
    $showInitializationError = {
        param($errorRecord)
        Write-Warning "Error during GUI initialization: $($errorRecord.Exception.Message)"
        Write-Warning "Stack trace: $($errorRecord.Exception.StackTrace)"
        Show-MessageBox -Message (Get-Translation -Key 'InitializationErrorMessage' -FormatArgs @($errorRecord.Exception.Message)) -Title (Get-Translation -Key 'InitializationErrorTitle') -Button 'OK' -Icon 'Error' | Out-Null
    }

    # Runs once the slow tweak-state queries have finished (see Invoke-AfterTweakStateProbe).
    $completeWindowLoad = {
        try {
            # Record the detected state, then show it unless the user selection made at load
            # (another user, Sysprep, SYSTEM) has already turned "show applied tweaks" off.
            Update-CurrentTweakSystemState -Window $window -ApplyToUi:$false
            $showAppliedTweaks = -not $ShowCurrentlyAppliedTweaksCheckBox -or $ShowCurrentlyAppliedTweaksCheckBox.IsChecked -eq $true
            Reset-TweaksToSystemState -Window $window -LoadSystemState $showAppliedTweaks

            $lastUsedSettingsJson = Import-JsonFile -filePath $script:SavedSettingsFilePath -expectedVersion "1.0" -optionalFile
            $defaultsJson = Import-JsonFile -filePath $script:DefaultSettingsFilePath -expectedVersion "1.0"

            $script:SavedAppIds = Get-SavedAppIdsFromSettingsJson -SettingsJson $lastUsedSettingsJson

            Initialize-TweakPresetSources -Window $window -DefaultSettingsJson $defaultsJson -LastUsedSettingsJson $lastUsedSettingsJson
            Register-TweakPresetControlStateHandlers -Window $window
            Update-TweakPresetStates -Window $window

            Invoke-NavigationUpdate
        }
        catch {
            & $showInitializationError $_
        }
    }

    # Settles the user selection and other labels before the first render, so they do not change once shown.
    $initializeUserSelection = {
        # Update Current User label
        if ($userSelectionCombo -and $userSelectionCombo.Items.Count -gt 0) {
            $currentUserItem = $userSelectionCombo.Items[0]
            if ($currentUserItem -is [System.Windows.Controls.ComboBoxItem]) {
                $currentUserItem.Content = Get-Translation -Key 'HomeCurrentUserWithName' -FormatArgs @(Get-UserName)
            }
        }

        # When running as SYSTEM, the "Current User" option is not meaningful.
        # Hide it from the dropdown and default to "Other User".
        $isSystem = ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -eq 'S-1-5-18')
        if ($isSystem -and $userSelectionCombo.Items.Count -gt 0) {
            $currentUserItem = $userSelectionCombo.Items[0]
            if ($currentUserItem -is [System.Windows.Controls.ComboBoxItem]) {
                $currentUserItem.Visibility = 'Collapsed'
                $currentUserItem.IsEnabled = $false
            }
            $userSelectionCombo.SelectedIndex = 1
        }

        $restartExplorerCheckBox = $window.FindName('RestartExplorerCheckBox')
        if ($restartExplorerCheckBox -and $script:Params.ContainsKey('SkipExplorerRestart')) {
            $restartExplorerCheckBox.IsChecked = $false
            $restartExplorerCheckBox.IsEnabled = $false
        }

        $registryBackupCheckBox = $window.FindName('RegistryBackupCheckBox')
        if ($registryBackupCheckBox -and $script:Params.ContainsKey('SkipRegistryBackup')) {
            $registryBackupCheckBox.IsChecked = $false
            $registryBackupCheckBox.IsEnabled = $false
        }

        if ($script:Params.ContainsKey("Sysprep")) {
            $userSelectionCombo.SelectedIndex = 2
            $userSelectionCombo.IsEnabled = $false
        }
        elseif ($script:Params.ContainsKey("User")) {
            $userSelectionCombo.SelectedIndex = 1
            $userSelectionCombo.IsEnabled = $false
            $otherUsernameTextBox.Text = $script:Params.Item("User")
            $otherUsernameTextBox.IsEnabled = $false
        }

        Update-UserSelectionDescription -Window $window -UserSelectionCombo $userSelectionCombo -OtherUsernameTextBox $otherUsernameTextBox -UserSelectionDescription $userSelectionDescription
        Update-AppliedTweaksUserModeState -ShowCurrentlyAppliedTweaksCheckBox $ShowCurrentlyAppliedTweaksCheckBox -UserSelectionCombo $userSelectionCombo
    }

    $window.Add_Loaded({
        try {
            & $updateHomeContentPosition
            New-DynamicTweakControls -Window $window -WinVersion $WinVersion
            Update-TweaksResponsiveColumns -Window $window
            & $initializeUserSelection

            # The app list does not depend on tweak state, so load it alongside the tweak-state queries.
            Initialize-MainWindowApps -Window $window -AppsPanel $appsPanel -OnlyInstalledAppsBox $onlyInstalledAppsBox -LoadingAppsIndicator $loadingAppsIndicator -ImportConfigBtn $importConfigBtn

            # Let the window render while the tweak-state queries finish; input that could read
            # or change tweak controls stays blocked until their state has been applied.
            Invoke-AfterTweakStateProbe -Window $window -BlockedElements @($contentGrid, $window.FindName('SettingsBtn'), $menuBtn) -Action $completeWindowLoad
        }
        catch {
            & $showInitializationError $_
        }
    })

    # ---- Tab change event ----
    $tabControl.Add_SelectionChanged({
        if ($tabControl.SelectedIndex -eq ($tabControl.Items.Count - 2)) {
            New-Overview -Window $window -AppsPanel $appsPanel -ShowCurrentlyAppliedTweaksCheckBox $ShowCurrentlyAppliedTweaksCheckBox | Out-Null
        }
        Invoke-NavigationUpdate
    })

    # ---- Tweak presets wiring ----
    $lastUsedSettingsJson = Import-JsonFile -filePath $script:SavedSettingsFilePath -expectedVersion "1.0" -optionalFile
    $defaultsJson = Import-JsonFile -filePath $script:DefaultSettingsFilePath -expectedVersion "1.0"
    $script:DefaultTweakPresetMap = @{}
    $script:LastUsedTweakPresetMap = @{}
    $script:PrivacyTweakPresetMap = @{}
    $script:AITweakPresetMap = @{}
    $script:SavedAppIds = Get-SavedAppIdsFromSettingsJson -SettingsJson $lastUsedSettingsJson

    if ($presetDefaultTweaksBtn) {
        $presetDefaultTweaksBtn.Add_Click({
            if ($script:UpdatingTweakPresets) { return }
            $check = ConvertTo-NormalizedCheckboxState -CheckBox $this
            Invoke-ApplyTweakPresetMap -PresetMap $script:DefaultTweakPresetMap -Check $check
        })
    }

    if ($presetLastUsedTweaksBtn) {
        $presetLastUsedTweaksBtn.Add_Click({
            if ($script:UpdatingTweakPresets) { return }
            $check = ConvertTo-NormalizedCheckboxState -CheckBox $this
            Invoke-ApplyTweakPresetMap -PresetMap $script:LastUsedTweakPresetMap -Check $check
        })
    }

    if ($presetPrivacyTweaksBtn) {
        $presetPrivacyTweaksBtn.Add_Click({
            if ($script:UpdatingTweakPresets) { return }
            $check = ConvertTo-NormalizedCheckboxState -CheckBox $this
            Invoke-ApplyTweakPresetMap -PresetMap $script:PrivacyTweakPresetMap -Check $check
        })
    }

    if ($presetAITweaksBtn) {
        $presetAITweaksBtn.Add_Click({
            if ($script:UpdatingTweakPresets) { return }
            $check = ConvertTo-NormalizedCheckboxState -CheckBox $this
            Invoke-ApplyTweakPresetMap -PresetMap $script:AITweakPresetMap -Check $check
        })
    }

    # Hide Last used tweak preset by default
    if ($presetLastUsedTweaksBtn) {
        $presetLastUsedTweaksBtn.Visibility = 'Collapsed'
    }

    # ---- Preset: Last used selection (apps) ----
    if ($script:SavedAppIds) {
        $presetLastUsed.Add_Click({
            if ($script:UpdatingPresets) { return }
            $check = ConvertTo-NormalizedCheckboxState -CheckBox $this
            Invoke-AppPreset -AppsPanel $appsPanel -MatchFilter { param($c) (@($c.AppIds) | Where-Object { $script:SavedAppIds -contains $_ }).Count -gt 0 } -Check $check
        })
    }
    else {
        $script:SavedAppIds = $null
        $presetLastUsed.Visibility = 'Collapsed'
    }

    # ---- Preload app data ----
    try {
        $script:PreloadedAppData = Import-AppDetailsFromJson -OnlyInstalled:$false -InstalledList $null -InitialCheckedFromJson:$false
    }
    catch {
        Write-Warning "Failed to preload apps list: $_"
    }

    # ---- Show window ----
    $frame = [System.Windows.Threading.DispatcherFrame]::new()
    $window.Add_Closed({
        $frame.Continue = $false
    })

    $window.Show() | Out-Null
    $themeTimer = [System.Windows.Threading.DispatcherTimer]::new()
    $themeTimer.Interval = [TimeSpan]::FromSeconds(2)
    $themeTimer.Add_Tick({ Update-AutoThemeResources -Window $window })
    $themeTimer.Start()

    # If WhatIf mode is enabled, notify the user that no changes will be made
    if ($script:Params.ContainsKey("WhatIf")) {
        $window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Loaded, [action]{
            Show-MessageBox -Message (Get-Translation -Key 'WhatIfModeMessage') -Title (Get-Translation -Key 'WhatIfModeTitle') -Button 'OK' -Icon 'Information' -Owner $window
        }) | Out-Null
    }

    try { [System.Windows.Threading.Dispatcher]::PushFrame($frame) }
    finally {
        $themeTimer.Stop()
        [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Remove_UnhandledException($dispatcherErrorHandler)
        if ($script:BubblePopup) { $script:BubblePopup.IsOpen = $false }
    }
    return $null
}
