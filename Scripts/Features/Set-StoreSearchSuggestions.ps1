<#
    .SYNOPSIS
    Disables Microsoft Store search suggestions in the start menu for all user profiles.

    .DESCRIPTION
    Iterates over every existing user profile and the Default user profile,
    denying the EVERYONE group FullControl access to each user's Store app
    database file (store.db). This prevents Windows from showing Store search
    suggestions in the start menu search pane.

    .EXAMPLE
    DisableStoreSearchSuggestionsForAllUsers

    .OUTPUTS
    System.Boolean. $true when all ACL changes succeed; otherwise $false. Throws when the Default profile cannot be found.
#>
function Set-StoreSearchSuggestionsDisabledForAllUsers {
    $success = $true

    # Get path to Store app database for all users
    $userPathString = Get-UserDirectory -userName "*" -fileName "AppData\Local\Packages"
    $usersStoreDbPaths = Get-ChildItem -Path $userPathString -ErrorAction SilentlyContinue

    # Go through all users and disable start search suggestions
    foreach ($storeDbPath in $usersStoreDbPaths) {
        if (-not (Set-StoreSearchSuggestionsDisabled -StoreAppsDatabase ($storeDbPath.FullName + "\Microsoft.WindowsStore_8wekyb3d8bbwe\LocalState\store.db"))) {
            $success = $false
        }
    }

    # Also disable start search suggestions for the default user profile
    if (-not (Set-StoreSearchSuggestionsDisabled -StoreAppsDatabase (Get-StoreAppsDatabasePathForUser -UserName "Default"))) {
        $success = $false
    }

    return $success
}


<#
    .SYNOPSIS
    Disables Microsoft Store search suggestions for a single user.

    .DESCRIPTION
    Denies the EVERYONE group FullControl access to the specified Store app
    database file (store.db). If the file does not exist (e.g. on EEA systems
    where Store app suggestions are absent by default), it creates the file
    and its parent directory first to prevent Windows from recreating it later.

    .PARAMETER StoreAppsDatabase
    The full path to the user's store.db file.

    .EXAMPLE
    DisableStoreSearchSuggestions -StoreAppsDatabase "$env:LOCALAPPDATA\Packages\Microsoft.WindowsStore_8wekyb3d8bbwe\LocalState\store.db"

    .OUTPUTS
    System.Boolean. $true when the database ACL is restricted or previewed; otherwise $false.
#>
function Set-StoreSearchSuggestionsDisabled {
    param (
        [Parameter(Mandatory)]
        [string]$StoreAppsDatabase
    )

    $userName = [regex]::Match($StoreAppsDatabase, '(?:Users\\)([^\\]+)(?:\\AppData)').Groups[1].Value
    if (-not $userName) { $userName = '<unknown>' }

    if ($script:Params.ContainsKey("WhatIf")) {
        Write-Host "[WhatIf] Disable Microsoft Store search suggestions for user $userName by restricting access to ${StoreAppsDatabase}" -ForegroundColor Cyan
        return $true
    }

    if (Test-ProfilePathRedirected -Path $StoreAppsDatabase) {
        Write-Warning "Skipped disabling Microsoft Store search suggestions for user ${userName}: its Store folder is redirected by a junction or symbolic link"
        return $false
    }

    try {
        # This file doesn't exist in EEA (No Store app suggestions).
        if (-not (Test-Path -LiteralPath $StoreAppsDatabase)) {
            Write-Host "Unable to find Store app database for user $userName, creating it now to prevent Windows from creating it later..." -ForegroundColor Yellow

            $storeDbDir = Split-Path -Path $StoreAppsDatabase -Parent
            if (-not (Test-Path -LiteralPath $storeDbDir)) {
                Assert-ProfilePathNotRedirected -Path $storeDbDir
                New-Item -Path $storeDbDir -ItemType Directory -Force -ErrorAction Stop | Out-Null
            }

            Assert-ProfilePathNotRedirected -Path $StoreAppsDatabase
            New-Item -Path $StoreAppsDatabase -ItemType File -Force -ErrorAction Stop | Out-Null
        }

        $AccountSid = [System.Security.Principal.SecurityIdentifier]::new('S-1-1-0') # 'EVERYONE' group
        $Acl = Get-Acl -LiteralPath $StoreAppsDatabase -ErrorAction Stop
        $Ace = [System.Security.AccessControl.FileSystemAccessRule]::new($AccountSid, 'FullControl', 'Deny')
        $Acl.SetAccessRule($Ace) | Out-Null
        Assert-ProfilePathNotRedirected -Path $StoreAppsDatabase
        Set-Acl -LiteralPath $StoreAppsDatabase -AclObject $Acl -ErrorAction Stop | Out-Null
    }
    catch {
        Write-Warning "Failed to restrict ACL for store database '$StoreAppsDatabase': $($_.Exception.Message)"
        return $false
    }

    Write-Host "Disabled Microsoft Store search suggestions for user $userName"
    return $true
}

<#
    .SYNOPSIS
    Re-enables Microsoft Store search suggestions in the start menu for all user profiles.

    .DESCRIPTION
    Iterates over every existing user profile and the Default user profile,
    deleting each user's Store app database file (store.db) together with the
    deny ACL on it. This restores the default Windows behavior
    where Store search suggestions appear in the start menu.

    .EXAMPLE
    EnableStoreSearchSuggestionsForAllUsers

    .OUTPUTS
    System.Boolean. $true when every database is deleted or absent, or the change is previewed; otherwise $false. Throws when the Default profile cannot be found.
#>
function Set-StoreSearchSuggestionsEnabledForAllUsers {
    $success = $true

    # Get path to Store app database for all users
    $userPathString = Get-UserDirectory -userName "*" -fileName "AppData\Local\Packages"
    $usersStoreDbPaths = Get-ChildItem -Path $userPathString -ErrorAction SilentlyContinue

    # Go through all users and re-enable start search suggestions
    foreach ($storeDbPath in $usersStoreDbPaths) {
        if (-not (Set-StoreSearchSuggestionsEnabled -StoreAppsDatabase ($storeDbPath.FullName + "\Microsoft.WindowsStore_8wekyb3d8bbwe\LocalState\store.db"))) {
            $success = $false
        }
    }

    # Also re-enable for the default user profile
    if (-not (Set-StoreSearchSuggestionsEnabled -StoreAppsDatabase (Get-StoreAppsDatabasePathForUser -UserName "Default"))) {
        $success = $false
    }

    return $success
}

<#
    .SYNOPSIS
    Re-enables Microsoft Store search suggestions for a single user.

    .DESCRIPTION
    Deletes the specified Store app database file, including the EVERYONE deny
    FullControl ACL entry on it. If the file does not exist, no action is taken.

    .PARAMETER StoreAppsDatabase
    The full path to the user's store.db file.

    .EXAMPLE
    EnableStoreSearchSuggestions -StoreAppsDatabase "$env:LOCALAPPDATA\Packages\Microsoft.WindowsStore_8wekyb3d8bbwe\LocalState\store.db"

    .OUTPUTS
    System.Boolean. $true when the database is deleted or absent, or the change is previewed; otherwise $false.
#>
function Set-StoreSearchSuggestionsEnabled {
    param (
        [Parameter(Mandatory)]
        [string]$StoreAppsDatabase
    )

    $userName = [regex]::Match($StoreAppsDatabase, '(?:Users\\)([^\\]+)(?:\\AppData)').Groups[1].Value
    if (-not $userName) { $userName = '<unknown>' }

    if ($script:Params.ContainsKey("WhatIf")) {
        Write-Host "[WhatIf] Re-enable Microsoft Store search suggestions for user $userName by restoring access to ${StoreAppsDatabase}" -ForegroundColor Cyan
        return $true
    }

    if (Test-ProfilePathRedirected -Path $StoreAppsDatabase) {
        Write-Warning "Skipped re-enabling Microsoft Store search suggestions for user ${userName}: its Store folder is redirected by a junction or symbolic link"
        return $false
    }

    if (-not (Test-Path -LiteralPath $StoreAppsDatabase)) {
        Write-Host "Store app database not found for user $userName, nothing to undo"
        return $true
    }

    try {
        Assert-ProfilePathNotRedirected -Path $StoreAppsDatabase
        # The rights administrators have on the folder allow this despite the deny rule on the file.
        # Remove-Item -Force would fail, because it changes the attributes of the file first.
        [System.IO.File]::Delete($StoreAppsDatabase)
        Write-Host "Re-enabled Microsoft Store search suggestions for user $userName"
        return $true
    }
    catch {
        Write-Warning "Failed to remove '$StoreAppsDatabase' while undoing Microsoft Store search suggestions for user $userName. $($_.Exception.Message)"
        return $false
    }
}

<#
    .SYNOPSIS
    Returns the full path to the Store app database file for a given user.

    .DESCRIPTION
    Resolves the path to the Microsoft Store app database (store.db) for the
    specified username. When no username is provided or the value is empty,
    falls back to the current user's local app data path via $env:LOCALAPPDATA.
    Throws when the profile of the specified user cannot be found.

    .PARAMETER UserName
    The target username. Pass an empty string or omit to resolve for the current user.

    .EXAMPLE
    Get-StoreAppsDatabasePathForUser -UserName "Jeff"

    .EXAMPLE
    Get-StoreAppsDatabasePathForUser -UserName "Default"
#>
function Get-StoreAppsDatabasePathForUser {
    param(
        [string]$UserName
    )

    if ([string]::IsNullOrWhiteSpace($UserName)) {
        return "$env:LOCALAPPDATA\Packages\Microsoft.WindowsStore_8wekyb3d8bbwe\LocalState\store.db"
    }

    return (Get-UserDirectory -userName $UserName -fileName "AppData\Local\Packages\Microsoft.WindowsStore_8wekyb3d8bbwe\LocalState\store.db" -throwIfPathNotFound $false)
}

<#
    .SYNOPSIS
    Tests whether Store search suggestions are disabled for a single user.

    .DESCRIPTION
    Checks whether the specified store.db file has an EVERYONE deny
    FullControl ACL entry applied. Returns $true if the deny rule is present,
    $false otherwise (including when the file or directory does not exist).

    .PARAMETER StoreAppsDatabase
    The full path to the user's store.db file.

    .EXAMPLE
    Test-StoreSearchSuggestionsDisabled -StoreAppsDatabase "C:\Users\Jeff\AppData\Local\Packages\Microsoft.WindowsStore_8wekyb3d8bbwe\LocalState\store.db"
#>
function Test-StoreSearchSuggestionsDisabled {
    param(
        [Parameter(Mandatory)]
        [string]$StoreAppsDatabase
    )

    if (-not (Test-Path -LiteralPath $StoreAppsDatabase)) {
        return $false
    }

    try {
        $acl = Get-Acl -LiteralPath $StoreAppsDatabase
    }
    catch {
        return $false
    }

    $everyoneSid = [System.Security.Principal.SecurityIdentifier]::new('S-1-1-0')

    foreach ($accessRule in @($acl.Access)) {
        $isDenyFullControl = $accessRule.AccessControlType -eq [System.Security.AccessControl.AccessControlType]::Deny -and
            (($accessRule.FileSystemRights -band [System.Security.AccessControl.FileSystemRights]::FullControl) -ne 0)
        if (-not $isDenyFullControl) { continue }

        $isEveryone = $false
        try {
            $isEveryone = $accessRule.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]) -eq $everyoneSid
        }
        catch { }

        if ($isEveryone) {
            return $true
        }
    }

    return $false
}

<#
    .SYNOPSIS
    Tests whether Store search suggestions are disabled for all user profiles.

    .DESCRIPTION
    Collects the store.db paths for all existing user profiles and the Default
    user profile, then verifies that every one of them has the EVERYONE deny
    FullControl ACL applied. Returns $true only if ALL paths pass the check.
    Returns $false immediately if any user's store.db is not disabled.

    .EXAMPLE
    Test-StoreSearchSuggestionsDisabledForAllUsers
#>
function Test-StoreSearchSuggestionsDisabledForAllUsers {
    $paths = @()

    $userPathString = Get-UserDirectory -userName "*" -fileName "AppData\Local\Packages"
    $usersStoreDbPaths = Get-ChildItem -Path $userPathString -ErrorAction SilentlyContinue
    foreach ($storeDbPath in $usersStoreDbPaths) {
        $paths += ($storeDbPath.FullName + "\Microsoft.WindowsStore_8wekyb3d8bbwe\LocalState\store.db")
    }

    $paths += Get-StoreAppsDatabasePathForUser -UserName "Default"

    foreach ($path in $paths) {
        if (-not (Test-StoreSearchSuggestionsDisabled -StoreAppsDatabase $path)) {
            return $false
        }
    }

    return $true
}
