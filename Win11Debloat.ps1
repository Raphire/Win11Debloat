[CmdletBinding(SupportsShouldProcess)]
param (
    [switch]$CLI,
    [switch]$Silent,
    [switch]$Sysprep,
    [string]$LogPath,
    [string]$Language,
    [string]$User,
    [Alias('NoRestartExplorer')]
    [switch]$SkipExplorerRestart,
    [switch]$CreateRestorePoint,
    [switch]$SkipRegistryBackup,
    [switch]$RunDefaults,
    [switch]$RunDefaultsLite,
    [switch]$RunSavedSettings,
    [string]$Config,
    [string]$Apps,
    [string]$AppRemovalTarget,
    [switch]$RemoveApps,
    [switch]$RemoveGamingApps,
    [switch]$RemoveHPApps,
    [switch]$ForceRemoveEdge,
    [switch]$DisableDVR,
    [switch]$DisableGameBarIntegration,
    [switch]$EnableWindowsSandbox,
    [switch]$EnableWindowsSubsystemForLinux,
    [switch]$DisableTelemetry,
    [switch]$DisableDefenderSampleSubmission,
    [switch]$DisableFastStartup,
    [switch]$DisableEdgeStartup,
    [switch]$DisableStartupDelay,
    [switch]$DisableBitlockerAutoEncryption,
    [switch]$DisableModernStandbyNetworking,
    [switch]$DisableStorageSense,
    [switch]$DisableUpdateASAP,
    [switch]$PreventUpdateAutoReboot,
    [switch]$DisableDriverUpdates,
    [switch]$DisableDeliveryOptimization,
    [switch]$DisableDeviceAutoAppDownload,
    [switch]$DisableBing,
    [switch]$DisableCloudSearch,
    [switch]$DisableNotifications,
    [switch]$DisableStoreSearchSuggestions,
    [switch]$DisableDesktopSpotlight,
    [switch]$HideDesktopSpotlightIcon,
    [switch]$EnableDesktopSpotlight,
    [switch]$DisableLockscreenTips,
    [switch]$DisableSuggestions,
    [switch]$DisableLocationServices,
    [switch]$DisableFindMyDevice,
    [switch]$DisableEdgeAds,
    [switch]$DisableBackgroundApps,
    [switch]$DisableBraveBloat,
    [switch]$DisableLockScreen,
    [switch]$DisableSettings365Ads,
    [switch]$DisableSettingsHome,
    [switch]$ShowHiddenFolders,
    [switch]$ShowKnownFileExt,
    [switch]$HideDupliDrive,
    [switch]$EnableDarkMode,
    [switch]$DisableTransparency,
    [switch]$DisableAnimations,
    [switch]$TaskbarAlignLeft,
    [switch]$CombineTaskbarAlways, [switch]$CombineTaskbarWhenFull, [switch]$CombineTaskbarNever,
    [switch]$CombineMMTaskbarAlways, [switch]$CombineMMTaskbarWhenFull, [switch]$CombineMMTaskbarNever,
    [switch]$MMTaskbarModeAll, [switch]$MMTaskbarModeMainActive, [switch]$MMTaskbarModeActive,
    [switch]$HideSearchTb, [switch]$ShowSearchIconTb, [switch]$ShowSearchLabelTb, [switch]$ShowSearchBoxTb,
    [switch]$HideTaskview,
    [switch]$DisableStartRecommended,
    [switch]$DisableStartAllApps, [switch]$StartAllAppsCategory, [switch]$StartAllAppsGrid, [switch]$StartAllAppsList,
    [switch]$DisableStartPhoneLink,
    [switch]$HideStartUserInformation,
    [switch]$DisableStartWebView2,
    [switch]$DisableCopilot,
    [switch]$DisableOfficeCopilot,
    [switch]$DisableRecall,
    [switch]$DisableClickToDo, # Deprecated: now part of DisableRecall
    [switch]$DisableWindowsAI,
    [switch]$DisableAISvcAutoStart,
    [switch]$DisablePaintAI,
    [switch]$DisableNotepadAI,
    [switch]$DisableEdgeAI,
	[switch]$DisableChromeAI,
    [switch]$DisableWidgets,
    [switch]$HideChat,
    [switch]$EnableEndTask,
    [switch]$EnableLastActiveClick,
    [switch]$ClearStart,
    [string]$ReplaceStart,
    [switch]$ClearStartAllUsers,
    [string]$ReplaceStartAllUsers,
    [switch]$RevertContextMenu,
    [switch]$DisableMouseAcceleration,
    [switch]$DisableStickyKeys,
    [switch]$EnableNumLock, [switch]$DisableNumLock,
    [switch]$DisableWindowSnapping,
    [switch]$DisableSnapAssist,
    [switch]$DisableSnapLayouts,
    [switch]$HideTabsInAltTab, [switch]$Show3TabsInAltTab, [switch]$Show5TabsInAltTab, [switch]$Show20TabsInAltTab,
    [switch]$HideHome,
    [switch]$HideGallery,
    [switch]$ExplorerToHome,
    [switch]$ExplorerToThisPC,
    [switch]$ExplorerToDownloads,
    [switch]$ExplorerToOneDrive,
    [switch]$AddFoldersToThisPC,
    [switch]$HideOnedrive,
    [switch]$Hide3dObjects,
    [switch]$HideMusic,
    [switch]$HideIncludeInLibrary,
    [switch]$HideGiveAccessTo,
    [switch]$HideShare,
    [switch]$DisableExplorerPreloading,
    [switch]$ShowDriveLettersFirst,
    [switch]$ShowDriveLettersLast,
    [switch]$ShowNetworkDriveLettersFirst,
    [switch]$HideDriveLetters
)

# Check if current PowerShell environment is limited by security policies. This must come first, because the
# administrator check below fails in such an environment. Console methods such as ReadKey are blocked there as well.
if ($ExecutionContext.SessionState.LanguageMode -ne "FullLanguage") {
    Write-Error "Win11Debloat is unable to run on your system, PowerShell execution is restricted by security policies"
    if (-not $Silent) {
        Write-Output "Press enter to exit..."
        Read-Host | Out-Null
    }
    Exit 1
}

# Win11Debloat depends on Windows PowerShell 5.1 cmdlets (the Appx module's Get-AppxPackage /
# Remove-AppxPackage, and Get-ComputerRestorePoint) that do not load in PowerShell 7 (pwsh), where the
# Appx module fails with "Operation is not supported on this platform" (0x80131539). Without this guard
# the run continues and silently fails to remove any apps while still reporting success. See issue #675.
if ($PSVersionTable.PSEdition -eq 'Core') {
    Write-Host "Win11Debloat requires Windows PowerShell 5.1, but it is running under PowerShell $($PSVersionTable.PSVersion) (pwsh / Core edition)." -ForegroundColor Red
    Write-Host "App removal and system restore points rely on modules that are not available in PowerShell 7, so the run cannot complete correctly here." -ForegroundColor Red
    Write-Host "Please re-run this script with Windows PowerShell instead (powershell.exe)." -ForegroundColor Yellow
    exit 1
}

# Check if script is running as administrator
$isAdmin = ([Security.Principal.WindowsPrincipal] `
    [Security.Principal.WindowsIdentity]::GetCurrent()
).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

# If script is not running as administrator ask user if they want to allow it
if (-not $isAdmin) {
    Write-Host "Win11Debloat must be run as Administrator." -ForegroundColor Red

    if ($Silent) { Exit 1 }

    $choice = Read-Host "Restart as Administrator? (y/n)"

    if ($choice -match '^[Yy]$') {
        # Win32-safe escaping for arguments to pass to elevated process
        function Format-ElevatedArg([string]$Value) {
            $escaped = $Value -replace '(\\*)"', '$1$1\"'
            $escaped = $escaped -replace '(\\+)$', '$1$1'
            return '"' + $escaped + '"'
        }

        $elevatedArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", (Format-ElevatedArg $PSCommandPath))

        foreach ($paramName in $PSBoundParameters.Keys) {
            $paramValue = $PSBoundParameters[$paramName]

            if ($paramValue -is [System.Management.Automation.SwitchParameter]) {
                if ($paramValue.IsPresent) {
                    $elevatedArgs += "-$paramName"
                }
            }
            else {
                # The elevated process starts in another folder, so a relative path would no longer be found
                if ($paramValue -and $paramName -in 'Config', 'LogPath', 'ReplaceStart', 'ReplaceStartAllUsers') {
                    $paramValue = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($paramValue)
                }

                $elevatedArgs += "-$paramName"
                $elevatedArgs += (Format-ElevatedArg $paramValue)
            }
        }

        if ($MyInvocation.UnboundArguments.Count -gt 0) {
            foreach ($unboundArg in $MyInvocation.UnboundArguments) {
                $elevatedArgs += (Format-ElevatedArg "$unboundArg")
            }
        }

        try {
            $elevatedProcess = Start-Process powershell -ArgumentList $elevatedArgs -Verb RunAs -PassThru -ErrorAction Stop
        }
        catch {
            Write-Error "Failed to start Win11Debloat as Administrator: $_"
            Exit 1
        }

        # Wait for the elevated process, so that its exit code can be passed on
        $elevatedProcess.WaitForExit()
        Exit $elevatedProcess.ExitCode
    }

    Exit 1
}

# Define script-level variables & paths
$script:Version = "2026.12.28-r2"
$configPath = Join-Path $PSScriptRoot 'Config'
# Deployment environments such as SCCM task sequences may not define LOCALAPPDATA.
if ([string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
    $script:UserDataPath = $PSScriptRoot
}
else {
    $script:UserDataPath = Join-Path $env:LOCALAPPDATA 'Win11Debloat'
}
$script:LogsPath = Join-Path $script:UserDataPath 'Logs'
$schemasPath = Join-Path $PSScriptRoot 'Schemas'
$scriptsPath = Join-Path $PSScriptRoot 'Scripts'

$script:AppsListFilePath = Join-Path $configPath 'Apps.json'
$script:DefaultSettingsFilePath = Join-Path $configPath 'DefaultSettings.json'
$script:FeaturesFilePath = Join-Path $configPath 'Features.json'
$script:SavedSettingsFilePath = Join-Path $script:UserDataPath 'LastUsedSettings.json'
$script:UiPreferencesFilePath = Join-Path $script:UserDataPath 'Preferences.json'
$script:LanguagesPath = Join-Path $configPath 'Languages'
$script:DefaultLanguagePath = Join-Path $script:LanguagesPath 'en-US'
$script:DefaultLogPath = Join-Path $script:LogsPath 'Win11Debloat.log'
$script:RegfilesPath = Join-Path $PSScriptRoot 'Regfiles'
$script:RegistryBackupsPath = Join-Path $script:UserDataPath 'Backups'
$script:AssetsPath = Join-Path $PSScriptRoot 'Assets'
$script:AppSelectionSchema = Join-Path $schemasPath 'AppSelectionWindow.xaml'
$script:MainWindowSchema = Join-Path $schemasPath 'MainWindow.xaml'
$script:MessageBoxSchema = Join-Path $schemasPath 'MessageBox.xaml'
$script:AboutWindowSchema = Join-Path $schemasPath 'AboutWindow.xaml'
$script:ApplyChangesWindowSchema = Join-Path $schemasPath 'ApplyChangesWindow.xaml'
$script:SharedStylesSchema = Join-Path $schemasPath 'SharedStyles.xaml'
$script:BubbleHintSchema = Join-Path $schemasPath 'BubbleHint.xaml'
$script:ImportExportConfigSchema = Join-Path $schemasPath 'ImportExportConfigWindow.xaml'
$script:RestoreBackupWindowSchema = Join-Path $schemasPath 'RestoreBackupWindow.xaml'
$script:LoadAppsDetailsScriptPath = Join-Path (Join-Path $scriptsPath 'FileIO') 'Import-AppDetailsFromJson.ps1'
$script:TestAppInWingetListScriptPath = Join-Path (Join-Path $scriptsPath 'AppRemoval') 'Test-AppInWingetList.ps1'
$script:ImportLanguageFileScriptPath = Join-Path (Join-Path $scriptsPath 'FileIO') 'Import-LanguageFile.ps1'

# Explicitly passed common parameters such as -ErrorAction also end up in $PSBoundParameters, but they are not features
$script:ControlParams = @([System.Management.Automation.PSCmdlet]::CommonParameters) + 'WhatIf', 'Confirm', 'LogPath', 'Language', 'Silent', 'Sysprep', 'User', 'SkipExplorerRestart', 'SkipRegistryBackup', 'RunDefaults', 'RunDefaultsLite', 'RunSavedSettings', 'Config', 'CLI', 'AppRemovalTarget'

# Script-level variables for GUI elements
$script:GuiWindow = $null
$script:CancelRequested = $false
$script:ApplyProgressCallback = $null
$script:ApplySubStepCallback = $null
$script:AppRemovalFailures = 0
$script:AppRemovalVerificationUnavailable = $false

Clear-Host

# Ensure required Windows command paths are present in PATH for this session.
$system32Path = "$env:SystemRoot\System32"
if ($env:PATH -notmatch "(?i)(^|;)$([regex]::Escape($system32Path))(?=;|$)") {
    $env:PATH = "$env:SystemRoot\System32;$env:SystemRoot;" + $env:PATH
    Write-Warning "System32 path was missing from PATH environment variable, it has been added for this session."
}

# Display ASCII art launch logo in CLI
Write-Host ""
Write-Host ""
Write-Host "                   " -NoNewline; Write-Host "      ^" -ForegroundColor Blue
Write-Host "                   " -NoNewline; Write-Host "     / \" -ForegroundColor Blue
Write-Host "                   " -NoNewline; Write-Host "    /   \" -ForegroundColor Blue
Write-Host "                   " -NoNewline; Write-Host "   /     \" -ForegroundColor Blue
Write-Host "                   " -NoNewline; Write-Host "  / ===== \" -ForegroundColor Blue
Write-Host "                   " -NoNewline; Write-Host "  |" -ForegroundColor Blue -NoNewline; Write-Host "  ---  " -ForegroundColor White -NoNewline; Write-Host "|" -ForegroundColor Blue
Write-Host "                   " -NoNewline; Write-Host "  |" -ForegroundColor Blue -NoNewline; Write-Host " ( O ) " -ForegroundColor DarkCyan -NoNewline; Write-Host "|" -ForegroundColor Blue
Write-Host "                   " -NoNewline; Write-Host "  |" -ForegroundColor Blue -NoNewline; Write-Host "  ---  " -ForegroundColor White -NoNewline; Write-Host "|" -ForegroundColor Blue
Write-Host "                   " -NoNewline; Write-Host "  |       |" -ForegroundColor Blue
Write-Host "                   " -NoNewline; Write-Host " /|       |\" -ForegroundColor Blue
Write-Host "                   " -NoNewline; Write-Host "/ |       | \" -ForegroundColor Blue
Write-Host "                   " -NoNewline; Write-Host "  |  " -ForegroundColor DarkGray -NoNewline; Write-Host "'''" -ForegroundColor Red -NoNewline; Write-Host "  |" -ForegroundColor DarkGray -NoNewline; Write-Host "    *" -ForegroundColor Yellow
Write-Host "                   " -NoNewline; Write-Host "    (" -ForegroundColor Yellow -NoNewline; Write-Host "'''" -ForegroundColor Red -NoNewline; Write-Host ") " -ForegroundColor Yellow -NoNewline; Write-Host "   *  *" -ForegroundColor DarkYellow
Write-Host "                   " -NoNewline; Write-Host "    ( " -ForegroundColor DarkYellow -NoNewline; Write-Host "'" -ForegroundColor Red -NoNewline; Write-Host " )   " -ForegroundColor DarkYellow -NoNewline; Write-Host "*" -ForegroundColor Yellow
Write-Host ""
Write-Host "             Win11Debloat is launching..." -ForegroundColor White
Write-Host "                Keep this window open" -ForegroundColor DarkGray
Write-Host ""
Write-Host ""

# Log script output to 'Win11Debloat.log' at the specified path
$logFilePath = $script:DefaultLogPath
if ($LogPath) {
    try {
        # Create the folder here, because Start-Transcript gives no error when it can not. New-Item fails for an
        # existing drive or share root, and only reports a file with the same name without -Force.
        if (-not (Test-Path -LiteralPath $LogPath -PathType Container)) {
            New-Item -ItemType Directory -Path $LogPath -ErrorAction Stop | Out-Null
        }
        $logFilePath = Join-Path $LogPath 'Win11Debloat.log'
    }
    catch {
        Write-Warning "Unable to use log folder '$LogPath', logging to '$script:LogsPath' instead: $($_.Exception.Message)"
    }
}
Start-Transcript -LiteralPath $logFilePath -Append -IncludeInvocationHeader -Force | Out-Null
Write-Host "Win11Debloat version $script:Version"

# When Group Policy overrides Run.bat's Process-scope Bypass, marked PowerShell source files
# can prompt as they are dot-sourced. Outside -WhatIf, remove Mark-of-the-Web only from marked
# .ps1, .psm1, and .psd1 files under Scripts; leave all other downloaded files untouched.
# See issue #720.
if (-not $WhatIfPreference) {
    $gpoExecutionPolicySet = (Get-ExecutionPolicy -Scope MachinePolicy) -ne 'Undefined' -or
        (Get-ExecutionPolicy -Scope UserPolicy) -ne 'Undefined'

    if ($gpoExecutionPolicySet) {
        $markedScriptFiles = @(Get-ChildItem -LiteralPath $scriptsPath -Recurse -File |
            Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1' } |
            Where-Object {
                Get-Item -LiteralPath $_.FullName -Stream * -ErrorAction SilentlyContinue |
                    Where-Object { $_.Stream -eq 'Zone.Identifier' }
            })

        if ($markedScriptFiles.Count -gt 0) {
            Write-Host "Unblocking $($markedScriptFiles.Count) PowerShell file(s)..."
            $unblockErrors = @()
            $markedScriptFiles | Unblock-File -ErrorAction SilentlyContinue -ErrorVariable +unblockErrors

            if ($unblockErrors.Count -gt 0) {
                Write-Warning "Failed to unblock $($unblockErrors.Count) PowerShell file(s)."
            }
            else {
                Write-Host "All files were unblocked successfully."
            }
        }
    }
}

# Check if the device is domain-joined and warn the user (Group Policy may override changes)
try {
    $computerSystem = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    if ($null -ne $computerSystem -and $computerSystem.PartOfDomain) {
        Write-Warning "This machine is domain-joined. Group Policy may override changes made by Win11Debloat."
    }
}
catch { }

# Many file reads treat [ and ] as wildcards
$startupError = $null
if ($PSScriptRoot -match '[\[\]]') {
    $startupError = "Win11Debloat is unable to run from a folder with [ or ] in its path. Please move it to another folder and try again. Current folder: $PSScriptRoot"
}
# Check if script has all required files
elseif (-not ((Test-Path $script:DefaultSettingsFilePath) -and (Test-Path $script:AppsListFilePath) -and (Test-Path $script:RegfilesPath) -and (Test-Path $script:AssetsPath) -and (Test-Path $script:AppSelectionSchema) -and (Test-Path $script:ApplyChangesWindowSchema) -and (Test-Path $script:SharedStylesSchema) -and (Test-Path $script:BubbleHintSchema) -and (Test-Path $script:RestoreBackupWindowSchema) -and (Test-Path $script:FeaturesFilePath) -and (Test-Path $script:DefaultLanguagePath))) {
    $startupError = "Win11Debloat is unable to find required files, please ensure all script files are present"
}

if ($startupError) {
    Write-Error $startupError
    if (-not $Silent) {
        Write-Output "Press any key to exit..."
        $null = [System.Console]::ReadKey()
    }
    Exit 1
}

# Stop before making any changes if a catalog does not have the format that these scripts expect
foreach ($catalog in @(
    @{ Path = $script:FeaturesFilePath; Version = '2.0' }
    @{ Path = $script:AppsListFilePath; Version = '2.0' }
)) {
    try {
        $foundVersion = (Get-Content -Path $catalog.Path -Raw -Encoding UTF8 | ConvertFrom-Json).Version
    }
    catch {
        $foundVersion = $null
    }

    # Require text, because PowerShell also treats values such as true and [] as a match
    if ($foundVersion -isnot [string] -or $foundVersion -ne $catalog.Version) {
        Write-Error "$(Split-Path $catalog.Path -Leaf) is not compatible with this version of Win11Debloat (expected version $($catalog.Version), found '$foundVersion'). Please download Win11Debloat again, or update your customized file to the new format."
        if (-not $Silent) {
            Write-Output "Press any key to exit..."
            $null = [System.Console]::ReadKey()
        }
        Exit 1
    }
}

# Load feature info from file
$script:Features = @{}
try {
    $featuresData = Get-Content -Path $script:FeaturesFilePath -Raw | ConvertFrom-Json
    foreach ($feature in $featuresData.Features) {
        if ([string]::IsNullOrWhiteSpace([string]$feature.FeatureId)) {
            Write-Warning "A feature is missing a FeatureId in Features.json and will be skipped."
            continue
        }
        $script:Features[$feature.FeatureId] = $feature
    }
}
catch {
    Write-Error "Failed to load feature info from Features.json file"
    if (-not $Silent) {
        Write-Output "Press any key to exit..."
        $null = [System.Console]::ReadKey()
    }
    Exit 1
}

# Check if WinGet is installed & if it is, check if the version is at least v1.4
try {
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        $script:WingetInstalled = $true
    }
    else {
        $script:WingetInstalled = $false
    }
}
catch {
    Write-Error "Unable to determine if WinGet is installed, winget command failed: $_"
    $script:WingetInstalled = $false
}

# Only warn here, the console can be minimized when the GUI is about to open. The CLI asks for confirmation below.
if (-not $script:WingetInstalled) {
    Write-Warning "WinGet is not installed or outdated, this may prevent Win11Debloat from removing certain apps"
}



##################################################################################################################
#                                                                                                                #
#                                                FUNCTION IMPORTS                                                #
#                                                                                                                #
##################################################################################################################

# App removal functions
. "$PSScriptRoot/Scripts/AppRemoval/Test-ChromiumUninstallSuccess.ps1"
. "$PSScriptRoot/Scripts/AppRemoval/Invoke-ForceRemoveEdge.ps1"
. "$PSScriptRoot/Scripts/AppRemoval/Get-PrimaryAppId.ps1"
. "$PSScriptRoot/Scripts/AppRemoval/Remove-SelectedApps.ps1"
. "$PSScriptRoot/Scripts/AppRemoval/Remove-OneDrive.ps1"
. "$PSScriptRoot/Scripts/AppRemoval/Remove-Edge.ps1"
. "$PSScriptRoot/Scripts/AppRemoval/Remove-Copilot.ps1"
. "$PSScriptRoot/Scripts/AppRemoval/Get-WingetInstalledApps.ps1"
. "$PSScriptRoot/Scripts/AppRemoval/Test-AppInWingetList.ps1"

# CLI functions
. "$PSScriptRoot/Scripts/CLI/Wait-ForKeyPress.ps1"
. "$PSScriptRoot/Scripts/CLI/Show-ConsoleWindow.ps1"
. "$PSScriptRoot/Scripts/CLI/Show-CliLastUsedSettings.ps1"
. "$PSScriptRoot/Scripts/CLI/Show-CliDefaultModeAppRemovalOptions.ps1"
. "$PSScriptRoot/Scripts/CLI/Show-CliDefaultModeOptions.ps1"
. "$PSScriptRoot/Scripts/CLI/Show-CliAppRemoval.ps1"
. "$PSScriptRoot/Scripts/CLI/Show-CliMenuOptions.ps1"
. "$PSScriptRoot/Scripts/CLI/Write-PendingChanges.ps1"
. "$PSScriptRoot/Scripts/CLI/Write-CliHeader.ps1"

# Features functions
. "$PSScriptRoot/Scripts/Features/NumLock.ps1"
. "$PSScriptRoot/Scripts/Features/Get-CurrentTweakState.ps1"
. "$PSScriptRoot/Scripts/Features/Feature-Actions.ps1"
. "$PSScriptRoot/Scripts/Features/Invoke-Changes.ps1"
. "$PSScriptRoot/Scripts/Features/Invoke-SystemRestorePoint.ps1"
. "$PSScriptRoot/Scripts/Features/Backup-RegistryFeatureSelection.ps1"
. "$PSScriptRoot/Scripts/Features/Backup-RegistrySnapshotCapture.ps1"
. "$PSScriptRoot/Scripts/Features/Backup-RegistryState.ps1"
. "$PSScriptRoot/Scripts/Features/Registry-BackupValidation.ps1"
. "$PSScriptRoot/Scripts/Features/Restore-RegistryApplyState.ps1"
. "$PSScriptRoot/Scripts/Features/Restore-RegistryBackup.ps1"
. "$PSScriptRoot/Scripts/Features/Set-StoreSearchSuggestions.ps1"
. "$PSScriptRoot/Scripts/Features/Telemetry-ScheduledTasks.ps1"
. "$PSScriptRoot/Scripts/Features/Windows-OptionalFeatures.ps1"
. "$PSScriptRoot/Scripts/Features/Import-RegistryFile.ps1"
. "$PSScriptRoot/Scripts/Features/Replace-StartMenu.ps1"
. "$PSScriptRoot/Scripts/Features/Invoke-RestartExplorer.ps1"

# File I/O functions
. "$PSScriptRoot/Scripts/FileIO/Import-JsonFile.ps1"
. "$PSScriptRoot/Scripts/FileIO/Import-LanguageFile.ps1"
. "$PSScriptRoot/Scripts/FileIO/Save-ToFile.ps1"
. "$PSScriptRoot/Scripts/FileIO/Save-Settings.ps1"
. "$PSScriptRoot/Scripts/FileIO/Import-Settings.ps1"
. "$PSScriptRoot/Scripts/FileIO/Get-ValidatedAppList.ps1"
. "$PSScriptRoot/Scripts/FileIO/Import-AppsFromFile.ps1"
. "$PSScriptRoot/Scripts/FileIO/Import-AppDetailsFromJson.ps1"
. "$PSScriptRoot/Scripts/FileIO/Import-AppPresetsFromJson.ps1"

# GUI functions
. "$PSScriptRoot/Scripts/GUI/Get-SystemUsesDarkMode.ps1"
. "$PSScriptRoot/Scripts/GUI/Ui-Preferences.ps1"
. "$PSScriptRoot/Scripts/GUI/MainWindow-Localization.ps1"
. "$PSScriptRoot/Scripts/GUI/Show-SettingsDialog.ps1"
. "$PSScriptRoot/Scripts/GUI/Set-WindowThemeResources.ps1"
. "$PSScriptRoot/Scripts/GUI/Attach-ShiftClickBehavior.ps1"
. "$PSScriptRoot/Scripts/GUI/Apply-SettingsToUiControls.ps1"
. "$PSScriptRoot/Scripts/GUI/Show-MessageBox.ps1"
. "$PSScriptRoot/Scripts/GUI/Show-ImportExportConfigWindow.ps1"
. "$PSScriptRoot/Scripts/GUI/Show-ApplyModal.ps1"
. "$PSScriptRoot/Scripts/GUI/Show-AppSelectionWindow.ps1"
. "$PSScriptRoot/Scripts/GUI/Show-RestoreBackupWindow.ps1"
. "$PSScriptRoot/Scripts/GUI/Restore-BackupDialogFeatureLists.ps1"
. "$PSScriptRoot/Scripts/GUI/Show-RestoreBackupDialog.ps1"
. "$PSScriptRoot/Scripts/GUI/MainWindow-WindowChrome.ps1"
. "$PSScriptRoot/Scripts/GUI/MainWindow-AppSelection.ps1"
. "$PSScriptRoot/Scripts/GUI/MainWindow-TweaksBuilder.ps1"
. "$PSScriptRoot/Scripts/GUI/MainWindow-Navigation.ps1"
. "$PSScriptRoot/Scripts/GUI/MainWindow-Deployment.ps1"
. "$PSScriptRoot/Scripts/GUI/Show-MainWindow.ps1"
. "$PSScriptRoot/Scripts/GUI/Show-AboutDialog.ps1"
. "$PSScriptRoot/Scripts/GUI/Show-Bubble.ps1"

# Helper functions
. "$PSScriptRoot/Scripts/Helpers/Add-Parameter.ps1"
. "$PSScriptRoot/Scripts/Helpers/Remove-FalseSwitchParameters.ps1"
. "$PSScriptRoot/Scripts/Helpers/Resolve-UserProfilePath.ps1"
. "$PSScriptRoot/Scripts/Helpers/User-HiveHelpers.ps1"
. "$PSScriptRoot/Scripts/Helpers/Test-UserProfileExists.ps1"
. "$PSScriptRoot/Scripts/Helpers/Test-ModernStandbySupport.ps1"
. "$PSScriptRoot/Scripts/Helpers/Generate-AppsList.ps1"
. "$PSScriptRoot/Scripts/Helpers/Get-FriendlyRegistryBackupTarget.ps1"
. "$PSScriptRoot/Scripts/Helpers/Get-FriendlyTargetUserName.ps1"
. "$PSScriptRoot/Scripts/Helpers/Get-TweakAppRemovalSummary.ps1"
. "$PSScriptRoot/Scripts/Helpers/Get-RebootFeatureLabels.ps1"
. "$PSScriptRoot/Scripts/Helpers/Windows-BuildHelpers.ps1"
. "$PSScriptRoot/Scripts/Helpers/Import-ConfigToParams.ps1"
. "$PSScriptRoot/Scripts/Helpers/Test-ConfigConsistency.ps1"
. "$PSScriptRoot/Scripts/Helpers/Get-TargetUserForAppRemoval.ps1"
. "$PSScriptRoot/Scripts/Helpers/Get-TargetProfileName.ps1"
. "$PSScriptRoot/Scripts/Helpers/Get-RegFileOperations.ps1"
. "$PSScriptRoot/Scripts/Helpers/Test-TargetUserName.ps1"
. "$PSScriptRoot/Scripts/Helpers/Get-UserDirectory.ps1"
. "$PSScriptRoot/Scripts/Helpers/Test-ProfilePathRedirected.ps1"
. "$PSScriptRoot/Scripts/Helpers/Get-UserName.ps1"
. "$PSScriptRoot/Scripts/Helpers/Registry-PathHelpers.ps1"
. "$PSScriptRoot/Scripts/Helpers/Apply-RegistryRegFile.ps1"
. "$PSScriptRoot/Scripts/Helpers/Confirm-UnsafeAppRemoval.ps1"

# Threading functions
. "$PSScriptRoot/Scripts/Threading/Invoke-DoEvents.ps1"
. "$PSScriptRoot/Scripts/Threading/Invoke-NonBlocking.ps1"



##################################################################################################################
#                                                                                                                #
#                                                  SCRIPT START                                                  #
#                                                                                                                #
##################################################################################################################



# Get current Windows build version
$WinVersion = Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' CurrentBuild

# Check if the machine supports Modern Standby, this is used to determine if the DisableModernStandbyNetworking option can be used
$script:ModernStandbySupported = Test-ModernStandbySupport

# CLI menus, operation messages, and app selection always use English.
$script:UiPreferences = Get-UiPreferences
$script:Lang = Import-LanguageFile -LanguageCode 'en-US'

$script:Params = $PSBoundParameters

# A switch passed as -Switch:$false is still bound, but means "not requested", the same as when the script relaunches itself as administrator
Remove-FalseSwitchParameters $script:Params

$script:UndoParams = @{}

# DisableClickToDo is deprecated, Click to Do is now disabled as part of DisableRecall
if ($script:Params.ContainsKey('DisableClickToDo')) {
    Write-Warning "-DisableClickToDo is no longer supported and will be ignored. Use -DisableRecall to disable Click to Do."
    $null = $script:Params.Remove('DisableClickToDo')
}

# Hide progress bars for app removal, as they block Win11Debloat's output
if (-not ($script:Params.ContainsKey("Verbose"))) {
    $ProgressPreference = 'SilentlyContinue'
}
else {
    Write-Host "Verbose mode is enabled"
    if (-not $Silent) {
        Write-Output ""
        Write-Output "Press any key to continue..."
        $null = [System.Console]::ReadKey()
    }

    $ProgressPreference = 'Continue'
}

# Import the config before the checks below, as it can also set the target user and the app-removal scope
if ($Config) {
    try {
        if ($RunDefaults -or $RunDefaultsLite -or $RunSavedSettings) {
            throw "The -Config parameter can not be used together with -RunDefaults, -RunDefaultsLite or -RunSavedSettings, no changes were made. Remove -Config or the other parameter."
        }
        Import-ConfigToParams -ConfigPath $Config -CurrentBuild $WinVersion -ExpectedVersion '1.0' -WarningVariable configWarnings
    }
    catch {
        Write-Error "$_"
        Wait-ForKeyPress -ExitCode 1
    }
}

# Add default Apps parameter when RemoveApps is requested without apps. This comes after the config import, which treats Apps as an explicit choice.
if ((-not $script:Params.ContainsKey("Apps")) -and $script:Params.ContainsKey("RemoveApps")) {
    $script:Params.Add('Apps', 'Default')
}

# Part of the changes would be applied to the user and part of them to the Default profile
if ($script:Params.ContainsKey("User") -and $script:Params.ContainsKey("Sysprep")) {
    Write-Error "The -User and -Sysprep parameters can not be used together, no changes were made"
    Wait-ForKeyPress -ExitCode 1
}

# Sysprep is for new users, who still get the apps when they are only removed for an existing user
if ($script:Params.ContainsKey("Sysprep") -and $script:Params.ContainsKey("AppRemovalTarget") -and $script:Params["AppRemovalTarget"] -ne "AllUsers") {
    Write-Error "Apps can only be removed for all users in Sysprep mode, but the app removal target is '$($script:Params["AppRemovalTarget"])', no changes were made. Set -AppRemovalTarget to AllUsers"
    Wait-ForKeyPress -ExitCode 1
}

# The current user is the account that runs the script, not the targeted user, which can also come from the config
if ($script:Params.ContainsKey("User") -and $script:Params["AppRemovalTarget"] -eq "CurrentUser") {
    Write-Error "The changes target user '$($script:Params["User"])', but the app removal target is 'CurrentUser', no changes were made. Set -AppRemovalTarget to AllUsers or to the targeted user"
    Wait-ForKeyPress -ExitCode 1
}

# Exit script if run in Sysprep mode on Windows 10
if ($script:Params.ContainsKey("Sysprep") -and $WinVersion -lt 22000) {
    Write-Error "Win11Debloat Sysprep mode is not supported on Windows 10"
    Wait-ForKeyPress -ExitCode 1
}

# Other code uses * as a user name for all users
foreach ($userParameter in 'User', 'AppRemovalTarget') {
    if ($script:Params[$userParameter] -match '[*?]') {
        Write-Error "The user name '$($script:Params[$userParameter])' for -$userParameter can not contain * or ?, no changes were made"
        Wait-ForKeyPress -ExitCode 1
    }
}

# Ensure that the target profiles exist, if Sysprep, User or AppRemovalTarget parameter was provided
try {
    if ($script:Params.ContainsKey("Sysprep")) {
        Get-UserDirectory -userName "Default" | Out-Null
    }
    if ($script:Params.ContainsKey("User")) {
        Get-UserDirectory -userName $script:Params.Item("User") | Out-Null
    }
    if ($script:Params.ContainsKey("AppRemovalTarget")) {
        $appRemovalTargetValue = $script:Params.Item("AppRemovalTarget")
        # 'AllUsers' / 'CurrentUser' are sentinel scope values, not real usernames - don't resolve them as a profile
        if ($appRemovalTargetValue -notin @('AllUsers', 'CurrentUser')) {
            Get-UserDirectory -userName $appRemovalTargetValue | Out-Null
            Get-TargetUserForAppRemoval | Out-Null
        }
    }
}
catch {
    Write-Error "$_"
    Wait-ForKeyPress -ExitCode 1
}

# Remove LastUsedSettings.json file if it exists and is empty
if ((Test-Path $script:SavedSettingsFilePath) -and ([String]::IsNullOrWhiteSpace((Get-content $script:SavedSettingsFilePath)))) {
    Remove-Item -Path $script:SavedSettingsFilePath -Force
}

# Default to CLI mode for deployment-targeted parameters. The GUI must not open for an unattended run that only passes a deprecated switch.
$launchInCLI = $CLI -or $script:Params.ContainsKey("User") -or $script:Params.ContainsKey("Sysprep") -or $script:Params.ContainsKey("AppRemovalTarget") -or ($Silent -and $DisableClickToDo)

# Without a preset, a config or any other parameter than the control parameters, the user still has to select the changes
$usePreset = $RunDefaults -or $RunDefaultsLite -or $RunSavedSettings -or $Config
$selectChanges = -not $usePreset -and -not ($script:Params.Keys | Where-Object { $script:ControlParams -notcontains $_ })

# The GUI does not need this confirmation, and its console can be minimized
if (-not $script:WingetInstalled -and -not $Silent -and ($launchInCLI -or -not $selectChanges)) {
    Write-Host ""
    Write-Host "Press any key to continue without WinGet..."
    $null = [System.Console]::ReadKey()
}

# Only the menu sets a mode, so do not use a variable with this name from the session that started the script
$Mode = $null

# Change script execution based on provided parameters or user input
if ($usePreset -or $selectChanges) {
    if ($RunDefaults -or $RunDefaultsLite) {
        Show-CliDefaultModeOptions
    }
    elseif ($RunSavedSettings) {
        if (-not (Test-Path $script:SavedSettingsFilePath)) {
            Write-CliHeader 'Custom Mode'
            Write-Error "Unable to find LastUsedSettings.json file, no changes were made"
            Wait-ForKeyPress -ExitCode 1
        }

        Show-CliLastUsedSettings
    }
    elseif ($Config) {
        if (-not $Silent) {
            Write-CliHeader 'Custom Mode'
            # The header clears the screen, so repeat the warnings from the import
            $configWarnings | ForEach-Object { Write-Warning $_ }
            Write-PendingChanges
            Write-CliHeader 'Custom Mode'
        }
    }
    else {
        if ($launchInCLI) {
            # A silent run can not select anything, so it ends below because there is nothing to apply
            $Mode = if (-not $Silent) { Show-CliMenuOptions }
        }
        else {
            try {
                # Explicit -Language takes precedence over saved UI preferences and the system culture.
                Initialize-UiPreferences -Language $Language
                $null = Show-MainWindow
            
                try {
                    Stop-Transcript
                }
                catch { }

                Exit
            }
            catch {
                $script:Lang = Import-LanguageFile -LanguageCode 'en-US'
                Write-Warning "The graphical interface could not start: $($_.Exception.Message)"
                Write-Verbose "GUI Failure details: $($_.Exception.ToString())"
                if ($Silent) { Wait-ForKeyPress -ExitCode 1 }

                Show-ConsoleWindow
                Write-Host ""
                Write-Host "Press any key to continue in CLI mode..."
                $null = [System.Console]::ReadKey()

                $Mode = Show-CliMenuOptions
            }
        }
    }

    # Add execution parameters based on the mode
    switch ($Mode) {
        # Default mode, loads defaults and app removal options
        '1' { 
            Show-CliDefaultModeOptions
        }

        # App removal, remove apps based on user selection
        '2' {
            Show-CliAppRemoval
        }

        # Load last used options from the "LastUsedSettings.json" file
        '3' {
            Show-CliLastUsedSettings
        }
    }
}
else {
    Write-CliHeader 'Configuration'
}

if ($script:Params.ContainsKey('Apps') -and -not $script:Params.ContainsKey('RemoveApps')) {
    Write-Warning "-Apps is ignored, because it only has an effect together with -RemoveApps."
}

# Execute all selected/provided parameters using the consolidated function
# (This also handles restore point creation if requested)
try {
    Invoke-AllChanges
}
catch {
    Write-Error "$_"
    Wait-ForKeyPress -ExitCode 1
}

# Exit codes: 0 = completed, 1 = could not run or nothing to apply, 2 = one or more changes failed, 3 = cancelled by the user
if ($script:CancelRequested) {
    Write-Warning "Script execution was cancelled by the user. Any remaining changes were not applied."
    Wait-ForKeyPress -ExitCode 3
}

# Invoke-AllChanges has removed the parameters that it had nothing to apply for, such as features that this Windows version does not support
$changes = @($script:Params.Keys | Where-Object { $_ -ne 'Apps' -and $script:ControlParams -notcontains $_ })
if ($changes.Count -eq 0) {
    Write-Output "The script completed without making any changes."
    Wait-ForKeyPress -ExitCode 1
}

# Restart Explorer process unless running in Sysprep or User context, or if only a restore point was created
if (-not ($script:Params.ContainsKey("Sysprep") -or $script:Params.ContainsKey("User")) -and ($changes -ne 'CreateRestorePoint')) {
    Invoke-RestartExplorer
}

Write-Output ""
Write-Output ""
Write-Output ""
Write-Output "Script completed! Please check above for any errors."

# Removals that could not be verified are not counted as failures
if ($script:FeatureFailures -gt 0 -or $script:AppRemovalFailures -gt 0) {
    Wait-ForKeyPress -ExitCode 2
}

Wait-ForKeyPress
