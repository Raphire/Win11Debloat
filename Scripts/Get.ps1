param (
    [switch]$Verbose,
    [switch]$WhatIf,
    [switch]$Dev,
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
    [switch]$DisableNotifications,
    [switch]$DisableStorageSense,
    [switch]$DisableUpdateASAP,
    [switch]$PreventUpdateAutoReboot,
    [switch]$DisableDriverUpdates,
    [switch]$DisableDeliveryOptimization,
    [switch]$DisableDeviceAutoAppDownload,
    [switch]$DisableBing,
    [switch]$DisableCloudSearch,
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

# Check if current PowerShell environment is limited by security policies
if ($ExecutionContext.SessionState.LanguageMode -ne "FullLanguage") {
    Write-Error "Win11Debloat is unable to run on your system, PowerShell execution is restricted by security policies"
    if (-not $Silent) {
        Write-Output "Press enter to exit..."
        Read-Host | Out-Null
    }
    Exit 1
}

Clear-Host
Write-Output "-------------------------------------------------------------------------------------------"
Write-Output " Win11Debloat Script"
Write-Output "-------------------------------------------------------------------------------------------"

# For SYSTEM, GetTempPath returns the protected C:\Windows\SystemTemp, while TEMP is a folder that every user can write to
$tempRootPath = [System.IO.Path]::GetTempPath()
$tempWorkPath = Join-Path $tempRootPath 'Win11Debloat'
$tempArchivePath = Join-Path $tempRootPath 'win11debloat.zip'

# Read the expected SHA-256 of a file from the text of a SHA256SUMS file (lines of "<64 hex digits>  <file name>", as
# written by sha256sum). Returns $null when the file is not listed.
function Get-ExpectedFileHash([string]$SumsText, [string]$FileName) {
    foreach ($line in ($SumsText -split "`r?`n")) {
        if ($line -match '^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$' -and $Matches[2] -ceq $FileName) {
            return $Matches[1].ToLowerInvariant()
        }
    }
    return $null
}

# Check a file against an expected SHA-256 value (hex digits, any case).
function Test-FileHashMatch([string]$Path, [string]$ExpectedHash) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ieq $ExpectedHash
}

# Show an error, wait for enter unless the run is silent, and exit
function Exit-WithError([string]$Message, [System.Management.Automation.ErrorRecord]$ErrorRecord) {
    Write-Host $Message -ForegroundColor Red
    if ($ErrorRecord) {
        Write-Error -ErrorRecord $ErrorRecord -ErrorAction Continue
    }
    if (-not $Silent) {
        Write-Output ""
        Write-Output "Press enter to exit..."
        # Read-Host throws in a non-interactive session, which would skip the exit
        try { Read-Host | Out-Null } catch {}
    }
    Exit 1
}

# Release assets used to verify the download
$releaseArchiveName = 'Win11Debloat.zip'
$releaseChecksumsName = 'SHA256SUMS'
$expectedArchiveHash = $null

# Drawing the progress bar slows down the download
$ProgressPreference = 'SilentlyContinue'

# Download Win11Debloat from GitHub as a zip archive.
try {
    if ($Dev) {
        # Dev version has no published checksum and is not verified
        Write-Output "> Downloading development version of Win11Debloat..."
        $sourceUri = "https://github.com/Raphire/Win11Debloat/archive/refs/heads/master.zip"
    } else {
        Write-Output "> Downloading Win11Debloat..."
        $release = Invoke-RestMethod https://api.github.com/repos/Raphire/Win11Debloat/releases/latest

        $archiveAsset = @($release.assets | Where-Object { $_.name -ceq $releaseArchiveName }) | Select-Object -First 1
        $checksumsAsset = @($release.assets | Where-Object { $_.name -ceq $releaseChecksumsName }) | Select-Object -First 1
        if ($archiveAsset -and $checksumsAsset) {
            $checksumsPath = Join-Path $tempRootPath 'win11debloat.sha256sums'
            Invoke-RestMethod $checksumsAsset.browser_download_url -OutFile $checksumsPath
            $expectedArchiveHash = Get-ExpectedFileHash ([System.IO.File]::ReadAllText($checksumsPath)) $releaseArchiveName
            Remove-Item -LiteralPath $checksumsPath -Force
        }

        # Exit if the release can't be verified
        if (-not $expectedArchiveHash) {
            Exit-WithError "Unable to verify the download, the latest release is missing required files."
        }

        $sourceUri = $archiveAsset.browser_download_url
    }
    Invoke-RestMethod $sourceUri -OutFile $tempArchivePath
}
catch {
    Exit-WithError "Unable to fetch required files from GitHub. Please check your internet connection and try again." $_
}

# Do not use an archive that differs from the checksum published with the release
if (-not $Dev -and -not (Test-FileHashMatch $tempArchivePath $expectedArchiveHash)) {
    Remove-Item -LiteralPath $tempArchivePath -Force
    Exit-WithError "The downloaded Win11Debloat archive does not match the SHA-256 checksum published with the release."
}

# Stop on any error here, otherwise old files could stay in place and be launched instead of the downloaded ones
try {
    # Remove old script files if they exist, but keep logs and backups
    $workFolder = Get-Item -LiteralPath $tempWorkPath -Force -ErrorAction SilentlyContinue
    if ($workFolder) {
        if ($workFolder.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
            throw "The folder '$tempWorkPath' is a link to another location. Remove the link and try again."
        }

        Write-Output ""
        Write-Output "> Cleaning up old script files..."

        Get-ChildItem -LiteralPath $tempWorkPath -Force -ErrorAction Stop |
            Where-Object { $_.Name -notin 'Logs', 'Backups' } |
            Remove-Item -Recurse -Force -ErrorAction Stop
    }

    Write-Output ""
    Write-Output "> Unpacking..."

    # Unzip archive to Win11Debloat folder. Expand-Archive reads the destination as a wildcard pattern, so the folder has
    # to exist and its path has to be escaped.
    New-Item -ItemType Directory -Path $tempWorkPath -Force -ErrorAction Stop | Out-Null
    Expand-Archive -LiteralPath $tempArchivePath -DestinationPath ([WildcardPattern]::Escape($tempWorkPath)) -ErrorAction Stop

    # Move files out of the versioned folder in the archive
    Get-ChildItem -LiteralPath $tempWorkPath -Filter 'Win11Debloat-*' -Directory -ErrorAction Stop |
        Get-ChildItem -Force -ErrorAction Stop |
        Move-Item -Destination $tempWorkPath -ErrorAction Stop

    if (-not (Test-Path -LiteralPath (Join-Path $tempWorkPath 'Win11Debloat.ps1'))) {
        throw "The downloaded archive does not contain Win11Debloat.ps1."
    }
}
catch {
    Remove-Item -LiteralPath $tempArchivePath -Force -ErrorAction SilentlyContinue
    Exit-WithError "Unable to unpack Win11Debloat. If another Win11Debloat window is open, close it and try again." $_
}

# Remove archive
Remove-Item -LiteralPath $tempArchivePath -ErrorAction Continue

# Quote a value so it survives CommandLineToArgvW parsing in the child process: double any backslash run that
# precedes a quote or the closing quote, and escape embedded quotes, before wrapping the value in quotes.
function Format-LauncherArg([string]$Value) {
    $escaped = $Value -replace '(\\*)"', '$1$1\"'
    $escaped = $escaped -replace '(\\+)$', '$1$1'
    return '"' + $escaped + '"'
}

# Build the list of arguments to pass on to the script (excludes the -Dev switch, which only affects this launcher).
# Takes the bound parameters as input so it can be tested without running the launcher.
function Get-LauncherArgumentList([System.Collections.IDictionary]$BoundParameters) {
    foreach ($entry in $BoundParameters.GetEnumerator()) {
        if ($entry.Key -eq 'Dev') { continue }

        if ($entry.Value -is [System.Management.Automation.SwitchParameter]) {
            if ($entry.Value.IsPresent) {
                "-$($entry.Key)"
            }
        }
        else {
            $value = [string]$entry.Value
            # The elevated process starts in another folder, so a relative path would no longer be found
            if ($value -and $entry.Key -in 'Config', 'LogPath', 'ReplaceStart', 'ReplaceStartAllUsers') {
                $value = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($value)
            }
            "-$($entry.Key) $(Format-LauncherArg $value)"
        }
    }
}

$arguments = @(Get-LauncherArgumentList $PSBoundParameters)

Write-Output ""
Write-Output "> Launching Win11Debloat..."

# Minimize the PowerShell window when no parameters are provided
if ($arguments.Count -eq 0) {
    $windowStyle = "Minimized"
}
else {
    $windowStyle = "Normal"
}

# Remove PowerShell 7 modules from path to prevent module loading issues in the script
if ($PSVersionTable.PSVersion.Major -ge 7) {
    $NewPSModulePath = $env:PSModulePath -split ';' | Where-Object -FilterScript { $_ -like '*WindowsPowerShell*' }
    $env:PSModulePath = $NewPSModulePath -join ';'
}

# Run Win11Debloat script with the provided arguments
$debloatScriptPath = Join-Path $tempWorkPath 'Win11Debloat.ps1'
$exitCode = 0
$debloatProcess = $null
try {
    $debloatProcess = Start-Process powershell.exe -WindowStyle $windowStyle -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$debloatScriptPath`" $arguments" -Verb RunAs -ErrorAction Stop
}
catch {
    $exitCode = 1
    Write-Error "Failed to start Win11Debloat: $_"
}

# Wait for the process to finish before continuing
if ($null -ne $debloatProcess) {
    $debloatProcess.WaitForExit()
    $exitCode = $debloatProcess.ExitCode
}

# Remove all remaining script files, except for logs and backups. An error here must not change the exit code.
if (Test-Path -LiteralPath $tempWorkPath) {
    Write-Output ""
    Write-Output "> Cleaning up..."

    Get-ChildItem -LiteralPath $tempWorkPath -Force -ErrorAction Continue |
        Where-Object { $_.Name -notin 'Logs', 'Backups' } |
        Remove-Item -Recurse -Force -ErrorAction Continue
}

Write-Output ""
Exit $exitCode
