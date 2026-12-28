<#
    .SYNOPSIS
    Replaces the Start menu layout for all existing and future users.

    .DESCRIPTION
    Iterates over every existing user profile and the Default user profile,
    replacing each user's start2.bin file with the specified template. When
    using the default template, this clears all pinned apps from the start menu.

    Credit: https://lazyadmin.nl/win-11/customize-windows-11-start-menu-layout/

    .PARAMETER startMenuTemplate
    Path to the .bin template file to apply. Defaults to the blank template
    bundled with the script (Assets/Start/start2.bin).

    .EXAMPLE
    Replace-StartMenuForAllUsers

    .EXAMPLE
    Replace-StartMenuForAllUsers -startMenuTemplate "C:\CustomLayout.bin"

    .OUTPUTS
    System.Boolean. $true when all resolved profiles are updated or the change is previewed; otherwise $false. Throws when the Default profile cannot be found.
#>
function Replace-StartMenuForAllUsers {
    param (
        [string]$startMenuTemplate = "$script:AssetsPath\Start\start2.bin"
    )

    Write-Host "> Removing all pinned apps from the start menu for all users..."

    # Check if template bin file exists
    if (-not (Test-Path -LiteralPath $startMenuTemplate)) {
        Write-Host "Error: Unable to clear start menu, start2.bin file missing from script folder" -ForegroundColor Red
        return $false
    }

    # Get path to start menu file for all users
    $userPathString = Get-UserDirectory -userName "*" -fileName "AppData\Local\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState"
    $usersStartMenuPaths = Get-ChildItem -Path $userPathString -ErrorAction SilentlyContinue

    # Go through all users and replace the start menu file
    $success = $true
    ForEach ($startMenuPath in $usersStartMenuPaths) {
        if (-not (Replace-StartMenu -startMenuBinFile "$($startMenuPath.Fullname)\start2.bin" -startMenuTemplate $startMenuTemplate)) {
            $success = $false
        }
    }

    # Also replace the start menu file for the default user profile
    $defaultStartMenuPath = Get-UserDirectory -userName "Default" -fileName "AppData\Local\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState" -throwIfPathNotFound $false

    if ($script:Params.ContainsKey("WhatIf")) {
        Write-Host "[WhatIf] Replace Start Menu for Default user profile with template $startMenuTemplate" -ForegroundColor Cyan
        return $true
    }

    # Create folder if it doesn't exist
    if (-not (Test-Path -LiteralPath $defaultStartMenuPath)) {
        try {
            Assert-ProfilePathNotRedirected -Path $defaultStartMenuPath
            New-Item $defaultStartMenuPath -ItemType Directory -Force -ErrorAction Stop | Out-Null
            Write-Host "Created LocalState folder for default user profile"
        }
        catch {
            Write-Warning "Failed to create the Default profile Start Menu directory: $($_.Exception.Message)"
            return $false
        }
    }

    # Copy template to default profile
    if (-not (Replace-StartMenu -startMenuBinFile "$($defaultStartMenuPath)\start2.bin" -startMenuTemplate $startMenuTemplate)) {
        $success = $false
    }
    else {
        Write-Host "Replaced start menu for the default user profile"
    }
    return $success
}


<#
    .SYNOPSIS
    Replaces the start menu layout for a single user.

    .DESCRIPTION
    Backs up the current start2.bin file (if it exists and differs from the
    template), then copies the specified template over it. When using the
    default template this clears all pinned apps from the start menu.
    Validates that the template file exists and has a .bin extension before
    proceeding.

    Credit: https://lazyadmin.nl/win-11/customize-windows-11-start-menu-layout/

    .PARAMETER startMenuBinFile
    The full path to the user's start2.bin file to replace.

    .PARAMETER startMenuTemplate
    Path to the .bin template file to apply. Defaults to the blank template
    bundled with the script (Assets/Start/start2.bin).

    .EXAMPLE
    Replace-StartMenu -startMenuBinFile "$env:LOCALAPPDATA\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState\start2.bin"

    .EXAMPLE
    Replace-StartMenu -startMenuBinFile "$env:LOCALAPPDATA\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState\start2.bin" -startMenuTemplate "C:\CustomLayout.bin"

    .OUTPUTS
    System.Boolean. $true when the template is valid and copied, or the change is previewed; otherwise $false.
#>
function Replace-StartMenu {
    param (
        [Parameter(Mandatory)]
        [string]$startMenuBinFile,
        [string]$startMenuTemplate = "$script:AssetsPath\Start\start2.bin"
    )

    # Check if template bin file exists
    if (-not (Test-Path -LiteralPath $startMenuTemplate)) {
        Write-Host "Error: Unable to replace start menu, template file not found" -ForegroundColor Red
        return $false
    }

    if ([IO.Path]::GetExtension($startMenuTemplate) -ne ".bin") {
        Write-Host "Error: Unable to replace start menu, template file is not a valid .bin file" -ForegroundColor Red
        return $false
    }

    $userName = Get-StartMenuUserNameFromPath -StartMenuBinFile $startMenuBinFile

    if ($script:Params.ContainsKey("WhatIf")) {
        Write-Host "[WhatIf] Replace Start Menu for user $userName with template $startMenuTemplate" -ForegroundColor Cyan
        return $true
    }

    if (Test-ProfilePathRedirected -Path $startMenuBinFile) {
        Write-Warning "Skipped replacing Start Menu for user ${userName}: its Start Menu folder is redirected by a junction or symbolic link"
        return $false
    }

    $startMenuDir = Split-Path $startMenuBinFile -Parent

    try {
        if (Test-Path -LiteralPath $startMenuBinFile) {
            # Restore uses the newest backup, so a backup of the template itself would hide the user's own layout.
            # A current file that cannot be read has no hash and is backed up as usual.
            $templateHash = (Get-FileHash -LiteralPath $startMenuTemplate -ErrorAction Stop).Hash
            $currentHash = (Get-FileHash -LiteralPath $startMenuBinFile -ErrorAction SilentlyContinue).Hash

            if ($currentHash -eq $templateHash) {
                Write-Verbose "Start menu for user $userName already matches the template, no backup needed"
            }
            else {
                # Restore picks the newest name, so always name this backup later than the existing ones. This also
                # keeps earlier backups from being overwritten, and holds when the clock was moved back.
                $culture = [Globalization.CultureInfo]::InvariantCulture
                $backupTime = Get-Date
                foreach ($entry in (Get-ChildItem -LiteralPath $startMenuDir -Force -ErrorAction Stop)) {
                    $existingTime = [datetime]::MinValue
                    if ($entry.Name -match '^Win11Debloat-StartBackup-(\d{8}_\d{6})\.bak$' -and
                        [datetime]::TryParseExact($Matches[1], 'yyyyMMdd_HHmmss', $culture, 'None', [ref]$existingTime) -and
                        $existingTime.AddSeconds(1) -gt $backupTime) {
                        $backupTime = $existingTime.AddSeconds(1)
                    }
                }
                $backupFileName = "Win11Debloat-StartBackup-$($backupTime.ToString('yyyyMMdd_HHmmss', $culture)).bak"
                $backupBinFile = Join-Path $startMenuDir $backupFileName

                Assert-ProfilePathNotRedirected -Path $startMenuBinFile, $backupBinFile
                Assert-StartMenuPathNotFolder -Path $startMenuBinFile, $backupBinFile
                Copy-Item -LiteralPath $startMenuBinFile -Destination $backupBinFile -Force -ErrorAction Stop
                Write-Verbose "Start menu backup for user $userName saved to $backupFileName"
            }
        }
        else {
            Write-Host "Unable to find original start2.bin file for user $userName, no backup was created for this user" -ForegroundColor Yellow
            Assert-ProfilePathNotRedirected -Path $startMenuBinFile
            New-Item -ItemType File -Path $startMenuBinFile -Force -ErrorAction Stop | Out-Null
        }

        # Copy template file
        Assert-ProfilePathNotRedirected -Path $startMenuBinFile
        Assert-StartMenuPathNotFolder -Path $startMenuBinFile
        Copy-Item -LiteralPath $startMenuTemplate -Destination $startMenuBinFile -Force -ErrorAction Stop
    }
    catch {
        Write-Warning "Failed to replace Start Menu for user ${userName}: $($_.Exception.Message)"
        return $false
    }

    Write-Host "Replaced start menu for user $userName"
    return $true
}

<#
    .SYNOPSIS
    Returns the full path to the start menu bin file for a given user.

    .DESCRIPTION
    Resolves the path to the start2.bin file for the specified username.
    When no username is provided or the value is empty, falls back to
    the current user's local app data path via $env:LOCALAPPDATA.
    Throws when the profile of the specified user cannot be found.

    .PARAMETER UserName
    The target username. Pass an empty string or omit to resolve for the current user.

    .EXAMPLE
    Get-StartMenuBinPathForUser -UserName "Jeff"

    .EXAMPLE
    Get-StartMenuBinPathForUser -UserName "Default"
#>
function Get-StartMenuBinPathForUser {
    param(
        [string]$UserName
    )

    if ([string]::IsNullOrWhiteSpace($UserName)) {
        return "$env:LOCALAPPDATA\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState\start2.bin"
    }

    return (Get-UserDirectory -userName $UserName -fileName "AppData\Local\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState\start2.bin" -throwIfPathNotFound $false)
}

<#
    .SYNOPSIS
    Extracts the username from a start2.bin file path.

    .DESCRIPTION
    Parses a typical C:\Users\<UserName>\AppData\... path and returns the
    username portion. Returns 'unknown' if the path does not match the
    expected pattern.

    .PARAMETER StartMenuBinFile
    The full path to a start2.bin file.

    .EXAMPLE
    Get-StartMenuUserNameFromPath -StartMenuBinFile "$env:LOCALAPPDATA\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState\start2.bin"
#>
function Get-StartMenuUserNameFromPath {
    param(
        [string]$StartMenuBinFile
    )

    $resolvedUserName = [regex]::Match($StartMenuBinFile, '(?:Users\\)([^\\]+)(?:\\AppData)').Groups[1].Value
    if ([string]::IsNullOrWhiteSpace($resolvedUserName)) {
        return 'unknown'
    }

    return $resolvedUserName
}


<#
    .SYNOPSIS
    Returns the paths of the start menu backups in a LocalState folder, newest first.

    .DESCRIPTION
    Returns nothing when the folder does not exist. Throws when it cannot be
    read, so that this is not mistaken for a folder without backups.
#>
function Get-StartMenuBackupFile {
    param(
        [Parameter(Mandatory)]
        [string]$LocalStatePath
    )

    try {
        # A backup of a hidden layout is hidden as well
        $entries = @(Get-ChildItem -LiteralPath $LocalStatePath -Force -ErrorAction Stop)
    }
    catch [System.Management.Automation.ItemNotFoundException] {
        return
    }

    $entries |
        Where-Object { $_.Name -like 'Win11Debloat-StartBackup-*.bak' } |
        Sort-Object Name -Descending |
        ForEach-Object { $_.FullName }
}


<#
    .SYNOPSIS
    Returns the path to the start menu backup to restore for the Default profile, or $null.

    .DESCRIPTION
    Returns the newest backup that is not the bundled blank layout. Without one,
    new profiles should get the start menu of Windows itself. A backup that is a
    folder or a link is returned unread, so that the restore refuses it. Throws
    when a backup cannot be compared with the blank layout.
#>
function Get-DefaultStartMenuBackup {
    param(
        [Parameter(Mandatory)]
        [string]$LocalStatePath
    )

    foreach ($backupPath in (Get-StartMenuBackupFile -LocalStatePath $LocalStatePath)) {
        if (-not (Test-Path -LiteralPath $backupPath -PathType Leaf) -or (Test-ProfilePathRedirected -Path $backupPath)) { return $backupPath }

        $blankHash = (Get-FileHash -LiteralPath "$script:AssetsPath\Start\start2.bin" -ErrorAction Stop).Hash
        $backupHash = (Get-FileHash -LiteralPath $backupPath -ErrorAction Stop).Hash
        if ($backupHash -ne $blankHash) { return $backupPath }
    }

    return $null
}


<#
    .SYNOPSIS
    Returns the path to the latest start menu backup file for the given scope.

    .DESCRIPTION
    Resolves the LocalState folder for the specified scope and returns the
    full path to the most recent Win11Debloat-StartBackup-*.bak file, or
    $null if no backup exists.

    For CurrentUser, uses $env:LOCALAPPDATA directly. For AllUsers, scans
    every user profile, and the Default profile last. A folder that cannot be
    read is skipped here, the restore itself reports it.

    .PARAMETER Scope
    The scope to check: CurrentUser or AllUsers.

    .EXAMPLE
    $backupPath = Get-StartMenuBackupPath -Scope 'CurrentUser'

    .EXAMPLE
    $backupPath = Get-StartMenuBackupPath -Scope 'AllUsers'
#>
function Get-StartMenuBackupPath {
    param(
        [Parameter(Mandatory)]
        [ValidateSet('CurrentUser', 'AllUsers')]
        [string]$Scope
    )

    if ($Scope -eq 'CurrentUser') {
        $localStateDir = "$env:LOCALAPPDATA\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState"
        try {
            return Get-StartMenuBackupFile -LocalStatePath $localStateDir | Select-Object -First 1
        }
        catch {
            return $null
        }
    }
    else {
        $userPathString = Get-UserDirectory -userName "*" -fileName "AppData\Local\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState"
        try {
            $defaultStartMenuPath = Get-UserDirectory -userName "Default" -fileName "AppData\Local\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState" -throwIfPathNotFound $false
        }
        catch {
            $defaultStartMenuPath = $null
        }

        $usersStartMenuPaths = Get-ChildItem -Path $userPathString -ErrorAction SilentlyContinue | Where-Object { $_.FullName -ne $defaultStartMenuPath }
        foreach ($startMenuPath in $usersStartMenuPaths) {
            try {
                $latestBackup = Get-StartMenuBackupFile -LocalStatePath $startMenuPath.FullName | Select-Object -First 1
            }
            catch {
                continue
            }
            if ($latestBackup) { return $latestBackup }
        }

        if (-not $defaultStartMenuPath) { return $null }
        try {
            return Get-DefaultStartMenuBackup -LocalStatePath $defaultStartMenuPath
        }
        catch {
            return $null
        }
    }
}


<#
    .SYNOPSIS
    Throws when one of the paths is a folder.

    .DESCRIPTION
    Call this directly before copying or moving a file to a path, because a
    file that is copied or moved to a folder ends up inside that folder.
#>
function Assert-StartMenuPathNotFolder {
    param(
        [Parameter(Mandatory)]
        [string[]]$Path
    )

    foreach ($filePath in $Path) {
        if (Test-Path -LiteralPath $filePath -PathType Container) {
            throw "'$filePath' is a folder instead of a file."
        }
    }
}


<#
    .SYNOPSIS
    Moves a start2.bin file to a safety copy in the same folder and returns the path of the copy.

    .DESCRIPTION
    The copy is named Win11Debloat-StartRestore-*.bak, so that it is never
    found as a backup by an automatic restore. Throws when the file cannot be
    moved or the name is already taken.
#>
function Move-StartMenuToSafetyCopy {
    param(
        [Parameter(Mandatory)]
        [string]$StartMenuBinFile
    )

    $safetyCopyName = "Win11Debloat-StartRestore-$(Get-Date -Format 'yyyyMMdd_HHmmss').bak"
    $safetyCopy = Join-Path (Split-Path $StartMenuBinFile -Parent) $safetyCopyName

    # Moving would overwrite an earlier safety copy, or put the file inside a folder or linked folder
    if (Test-Path -LiteralPath $safetyCopy) {
        throw "The safety copy $safetyCopyName already exists."
    }
    Assert-ProfilePathNotRedirected -Path $StartMenuBinFile, $safetyCopy
    Assert-StartMenuPathNotFolder -Path $StartMenuBinFile, $safetyCopy
    Move-Item -LiteralPath $StartMenuBinFile -Destination $safetyCopy -Force -ErrorAction Stop

    return $safetyCopy
}


<#
    .SYNOPSIS
    Restores a user's start menu from a backup file.

    .DESCRIPTION
    Moves the current start2.bin to a Win11Debloat-StartRestore-*.bak safety
    copy, then copies the specified backup file into place. When that fails,
    the current start2.bin is put back. Returns a PSCustomObject with
    UserName, Result ($true/$false), and Message properties describing
    the outcome.

    .PARAMETER StartMenuBinFile
    The full path to the user's start2.bin file to restore.

    .PARAMETER BackupFilePath
    Path to the backup file to restore from. If omitted, automatically
    finds the latest Win11Debloat-StartBackup-*.bak file.

    .PARAMETER BackupFoundAutomatically
    States that BackupFilePath was not chosen by the administrator, so that it
    is checked for links like a backup this function finds itself.

    .EXAMPLE
    Restore-StartMenuFromBackup -StartMenuBinFile "$env:LOCALAPPDATA\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState\start2.bin"

    .EXAMPLE
    Restore-StartMenuFromBackup -StartMenuBinFile "$env:LOCALAPPDATA\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState\start2.bin" -BackupFilePath "C:\Backups\Win11Debloat-StartBackup-20260101_120000.bak"
#>
function Restore-StartMenuFromBackup {
    param(
        [Parameter(Mandatory)]
        [string]$StartMenuBinFile,
        [string]$BackupFilePath,
        [switch]$BackupFoundAutomatically
    )

    $userName = Get-StartMenuUserNameFromPath -StartMenuBinFile $StartMenuBinFile
    $backupBinFile = $BackupFilePath
    $checkBackupForLinks = $BackupFoundAutomatically.IsPresent
    if ([string]::IsNullOrWhiteSpace($BackupFilePath)) {
        $checkBackupForLinks = $true
        try {
            # Auto-detect latest backup in the same folder as the start2.bin
            $backupBinFile = Get-StartMenuBackupFile -LocalStatePath (Split-Path $StartMenuBinFile -Parent) | Select-Object -First 1
        }
        catch {
            return [PSCustomObject]@{
                UserName = $userName
                Result = $false
                Message = Get-Translation -Key 'StartMenuRestoreFailedForUser' -FormatArgs @($userName, $_.Exception.Message)
            }
        }
    }

    if ([string]::IsNullOrWhiteSpace($backupBinFile)) {
        return [PSCustomObject]@{
            UserName = $userName
            Result = $false
            Message = Get-Translation -Key 'StartMenuNoBackupFoundForUser' -FormatArgs @($userName)
        }
    }

    if ($script:Params.ContainsKey("WhatIf")) {
        Write-Host "[WhatIf] Restore start menu for user $userName from backup $backupBinFile" -ForegroundColor Cyan
        return [PSCustomObject]@{
            UserName = $userName
            Result = $true
            Message = Get-Translation -Key 'StartMenuWhatIfRestoredForUser' -FormatArgs @($userName)
        }
    }

    if (-not (Test-Path -LiteralPath $backupBinFile)) {
        return [PSCustomObject]@{
            UserName = $userName
            Result = $false
            Message = Get-Translation -Key 'StartMenuNoBackupFoundForUser' -FormatArgs @($userName)
        }
    }

    if (Test-ProfilePathRedirected -Path $StartMenuBinFile) {
        return [PSCustomObject]@{
            UserName = $userName
            Result = $false
            Message = Get-Translation -Key 'StartMenuRestoreFailedForUser' -FormatArgs @($userName, 'the Start Menu folder is redirected by a junction or symbolic link')
        }
    }

    # The automatically found backup is in a folder the user can write to, so it can itself be a link to
    # a file only administrators can read. An explicitly chosen backup may lie outside any profile and
    # is the administrator's own choice. Neither may be a folder.
    if (-not (Test-Path -LiteralPath $backupBinFile -PathType Leaf) -or
        ($checkBackupForLinks -and (Test-ProfilePathRedirected -Path $backupBinFile))) {
        return [PSCustomObject]@{
            UserName = $userName
            Result = $false
            Message = Get-Translation -Key 'StartMenuBackupNotVerifiedForUser' -FormatArgs @($userName)
        }
    }

    $safetyCopy = $null
    try {
        if (Test-Path -LiteralPath $StartMenuBinFile) {
            $safetyCopy = Move-StartMenuToSafetyCopy -StartMenuBinFile $StartMenuBinFile
        }

        Assert-ProfilePathNotRedirected -Path $StartMenuBinFile
        if ($checkBackupForLinks) { Assert-ProfilePathNotRedirected -Path $backupBinFile }
        Assert-StartMenuPathNotFolder -Path $StartMenuBinFile, $backupBinFile

        # Literal, so that a name with [ ] cannot copy another file than the one checked above
        Copy-Item -LiteralPath $backupBinFile -Destination $StartMenuBinFile -Force -ErrorAction Stop
        return [PSCustomObject]@{
            UserName = $userName
            Result = $true
            Message = Get-Translation -Key 'StartMenuRestoredForUser' -FormatArgs @($userName)
        }
    }
    catch {
        $failure = $_.Exception.Message
        if ($safetyCopy) {
            try {
                Assert-ProfilePathNotRedirected -Path $StartMenuBinFile, $safetyCopy
                Assert-StartMenuPathNotFolder -Path $StartMenuBinFile
                Move-Item -LiteralPath $safetyCopy -Destination $StartMenuBinFile -Force -ErrorAction Stop
            }
            catch {
                $failure += " (the previous layout is kept in $(Split-Path $safetyCopy -Leaf))"
            }
        }

        return [PSCustomObject]@{
            UserName = $userName
            Result = $false
            Message = Get-Translation -Key 'StartMenuRestoreFailedForUser' -FormatArgs @($userName, $failure)
        }
    }
}

<#
    .SYNOPSIS
    Restores the start menu for the current target user from a backup.

    .DESCRIPTION
    Resolves the start2.bin path for the currently logged-in user, then
    delegates to Restore-StartMenuFromBackup.

    .PARAMETER BackupFilePath
    Path to the backup file to restore from. If omitted, automatically
    finds the latest Win11Debloat-StartBackup-*.bak file.

    .EXAMPLE
    Restore-StartMenu

    .EXAMPLE
    Restore-StartMenu -BackupFilePath "C:\Backups\Win11Debloat-StartBackup-20260101_120000.bak"
#>
function Restore-StartMenu {
    param(
        [string]$BackupFilePath
    )

    $targetUserName = $env:USERNAME
    $startMenuBinFile = "$env:LOCALAPPDATA\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState\start2.bin"

    Write-Host "Restoring start menu for user $targetUserName from backup..."

    return Restore-StartMenuFromBackup -StartMenuBinFile $startMenuBinFile -BackupFilePath $BackupFilePath
}

<#
    .SYNOPSIS
    Restores the start menu for all user profiles from a backup.

    .DESCRIPTION
    Iterates over every existing user profile and restores each user's
    start2.bin from the latest backup in their LocalState folder. The Default
    user profile is restored from its own backup as well. When it has none, or
    when BackupFilePath is given, its start2.bin file is moved to a
    Win11Debloat-StartRestore-*.bak safety copy instead, so that new profiles
    revert to the system default start menu. It is left alone when its backups
    cannot be read or the given backup file is not valid.

    .PARAMETER BackupFilePath
    Path to the backup file to restore from. If omitted, automatically
    finds the latest Win11Debloat-StartBackup-*.bak in each user's
    LocalState folder.

    .EXAMPLE
    Restore-StartMenuForAllUsers

    .EXAMPLE
    Restore-StartMenuForAllUsers -BackupFilePath "C:\Backups\Win11Debloat-StartBackup-20260101_120000.bak"
#>
function Restore-StartMenuForAllUsers {
    param(
        [string]$BackupFilePath
    )

    $userPathString = Get-UserDirectory -userName "*" -fileName "AppData\Local\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState"
    $results = @()
    $defaultFailure = $null
    $defaultBackup = $null

    Write-Host "Restoring start menu for all users from backup..."

    try {
        $defaultStartMenuPath = Get-UserDirectory -userName "Default" -fileName "AppData\Local\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState" -throwIfPathNotFound $false
    }
    catch {
        # The other users can still be restored
        $defaultStartMenuPath = $null
        $defaultFailure = Get-Translation -Key 'StartMenuRestoreFailedForUser' -FormatArgs @('Default', $_.Exception.Message)
    }

    # The Default profile is handled separately below, also when its folder is not hidden
    $usersStartMenuPaths = Get-ChildItem -Path $userPathString -ErrorAction SilentlyContinue | Where-Object { $_.FullName -ne $defaultStartMenuPath }
    foreach ($startMenuPath in $usersStartMenuPaths) {
        $startMenuBinFile = Join-Path $startMenuPath.FullName 'start2.bin'
        $results += Restore-StartMenuFromBackup -StartMenuBinFile $startMenuBinFile -BackupFilePath $BackupFilePath
    }

    if (-not $defaultFailure) {
        if ([string]::IsNullOrWhiteSpace($BackupFilePath)) {
            try {
                $defaultBackup = Get-DefaultStartMenuBackup -LocalStatePath $defaultStartMenuPath
            }
            catch {
                $defaultFailure = Get-Translation -Key 'StartMenuRestoreFailedForUser' -FormatArgs @('Default', $_.Exception.Message)
            }
        }
        elseif (-not (Test-Path -LiteralPath $BackupFilePath -PathType Leaf)) {
            $defaultFailure = Get-Translation -Key 'StartMenuBackupNotVerifiedForUser' -FormatArgs @('Default')
        }
    }

    if ($defaultFailure) {
        $results += [PSCustomObject]@{
            UserName = 'Default'
            Result   = $false
            Message  = $defaultFailure
        }
    }
    elseif ($defaultBackup) {
        $results += Restore-StartMenuFromBackup -StartMenuBinFile (Join-Path $defaultStartMenuPath 'start2.bin') -BackupFilePath $defaultBackup -BackupFoundAutomatically
    }
    elseif (Test-Path -LiteralPath $defaultStartMenuPath) {
        $defaultStartMenuBinFile = Join-Path $defaultStartMenuPath 'start2.bin'
        if (Test-Path -LiteralPath $defaultStartMenuBinFile) {
            if ($script:Params.ContainsKey("WhatIf")) {
                Write-Host "[WhatIf] Remove start2.bin for the default user profile" -ForegroundColor Cyan
                $results += [PSCustomObject]@{
                    UserName = 'Default'
                    Result   = $true
                    Message  = Get-Translation -Key 'StartMenuWhatIfRemovedDefaultProfile'
                }
            }
            elseif (Test-ProfilePathRedirected -Path $defaultStartMenuBinFile) {
                $results += [PSCustomObject]@{
                    UserName = 'Default'
                    Result   = $false
                    Message  = Get-Translation -Key 'StartMenuRemoveFailedDefaultProfile' -FormatArgs @('the Start Menu folder is redirected by a junction or symbolic link')
                }
            }
            else {
                try {
                    # Without a backup, this layout may come from the PC maker or an administrator, so keep a copy
                    $safetyCopy = Move-StartMenuToSafetyCopy -StartMenuBinFile $defaultStartMenuBinFile
                    Write-Host "The previous start menu layout of the default user profile is kept in $safetyCopy"
                    $results += [PSCustomObject]@{
                        UserName = 'Default'
                        Result   = $true
                        Message  = Get-Translation -Key 'StartMenuRemovedDefaultProfile'
                    }
                }
                catch {
                    $results += [PSCustomObject]@{
                        UserName = 'Default'
                        Result   = $false
                        Message  = Get-Translation -Key 'StartMenuRemoveFailedDefaultProfile' -FormatArgs @($_.Exception.Message)
                    }
                }
            }
        }
    }

    if ($results.Count -eq 0) {
        $results += [PSCustomObject]@{
            UserName = 'unknown'
            Result = $false
            Message = Get-Translation -Key 'StartMenuNoUserLocationsFound'
        }
    }

    return $results
}
