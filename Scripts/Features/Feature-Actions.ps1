# The functions that Features.json can name in ApplyFunction and UndoFunction, for work that a
# registry file or a fixed RemoveApps list cannot express. Each one takes no parameters, reads its
# target from $script:Params and returns $true on success. Each one writes its own progress header,
# unless a registry import already does: RegistryKey for ApplyFunction, RegistryUndoKey for
# UndoFunction. A function may throw, for example when the target profile cannot be found; the caller
# reports that as a failure.

<#
    .SYNOPSIS
        Lists the only functions that Features.json may name in ApplyFunction or UndoFunction.
#>
function Get-FeatureFunctionNames {
    return @(
        'Remove-UserSelectedApps'
        'Remove-EdgeForcefully'
        'Stop-WidgetProcesses'
        'Disable-TelemetryScheduledTasks'
        'Enable-TelemetryScheduledTasks'
        'Enable-NumLockAtStartup'
        'Disable-NumLockAtStartup'
        'Disable-StickyKeysShortcut'
        'Enable-StickyKeysShortcut'
        'Enable-WindowsSandbox'
        'Disable-WindowsSandbox'
        'Enable-WindowsSubsystemForLinux'
        'Disable-WindowsSubsystemForLinux'
        'Clear-StartMenu'
        'Set-StartMenuTemplate'
        'Replace-StartMenuForAllUsers'
        'Set-StartMenuTemplateForAllUsers'
        'Disable-StoreSearchSuggestions'
        'Enable-StoreSearchSuggestions'
    )
}

<#
    .SYNOPSIS
        Throws when a function name from Features.json is not on the allowlist.
#>
function Assert-FeatureFunction {
    param([string]$Name)

    if ((Get-FeatureFunctionNames) -notcontains $Name) {
        throw "'$Name' is not a supported feature function."
    }
}

<#
    .SYNOPSIS
        Writes a feature's translated progress header.
#>
function Write-FeatureHeader {
    param(
        [Parameter(Mandatory)]
        [string]$FeatureId,
        [string]$Field = 'ApplyText'
    )

    Write-Host "> $(Get-Translation -Key $FeatureId -Field $Field -Section 'Features')..."
}

<#
    .SYNOPSIS
        Uninstalls the selected applications for the specified users.

    .DESCRIPTION
        Leaves out the apps that another selected feature removes for all users, so that no app is
        removed for two different targets in one run.
#>
function Remove-UserSelectedApps {
    $applyText = Get-Translation -Key 'RemoveApps' -Field 'ApplyText' -Section 'Features'
    Write-Host "> $applyText for $(Get-FriendlyTargetUserName)..."
    $appsList = Generate-AppsList

    if ($appsList.Count -eq 0) {
        Write-Host "No valid apps were selected for removal" -ForegroundColor Yellow
        # Later steps must not treat this as an applied change
        [void]$script:Params.Remove('RemoveApps')
        return $true
    }

    $appsList = @(Get-UserScopedAppIds -AppIds $appsList -FeatureIds $script:Params.Keys)
    $appCount = @(Get-UniqueAppIds $appsList).Count
    if ($appCount -eq 0) {
        Write-Host "The other selected changes already remove these apps for all users"
    }
    else {
        Write-Host "$appCount $(if ($appCount -eq 1) { 'app' } else { 'apps' }) selected for removal"
    }

    return (Remove-SelectedApps $appsList)
}

<#
    .SYNOPSIS
        Forcefully uninstalls Microsoft Edge.
#>
function Remove-EdgeForcefully {
    Write-FeatureHeader -FeatureId 'ForceRemoveEdge'
    return (Invoke-ForceRemoveEdge)
}

<#
    .SYNOPSIS
        Stops running Windows Widgets processes before uninstalling the associated applications.

    .DESCRIPTION
        Stops the processes that run from the folder of a widget package.
#>
function Stop-WidgetProcesses {
    Write-FeatureHeader -FeatureId 'DisableWidgets'
    # Stop widgets related processes before removing the app packages to prevent potential issues
    if (-not $script:Params.ContainsKey("WhatIf")) {
        # Find them by package folder, because other programs can also have "Widget" in their name
        $packagePattern = '\\WindowsApps\\(' + ((Get-WidgetsAppIds | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')_'
        Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -match $packagePattern } |
            Stop-Process -Force -ErrorAction SilentlyContinue
    }
    return $true
}

<#
    .SYNOPSIS
        Enables Num Lock at startup for the selected user and on the Windows sign-in screen.
#>
function Enable-NumLockAtStartup {
    Write-FeatureHeader -FeatureId 'EnableNumLock'
    return (Set-KeyboardFlags -Feature $script:Features['EnableNumLock'] -Mask 2 -Enabled $true)
}

<#
    .SYNOPSIS
        Disables Num Lock at startup for the selected user and on the Windows sign-in screen.
#>
function Disable-NumLockAtStartup {
    Write-FeatureHeader -FeatureId 'DisableNumLock'
    return (Set-KeyboardFlags -Feature $script:Features['DisableNumLock'] -Mask 2 -Enabled $false)
}

<#
    .SYNOPSIS
        Disables the five-Shift shortcut without changing other Sticky Keys preferences.
#>
function Disable-StickyKeysShortcut {
    Write-FeatureHeader -FeatureId 'DisableStickyKeys'
    return (Set-KeyboardFlags -Feature $script:Features['DisableStickyKeys'] -Mask 4 -Enabled $false -RequireExisting)
}

<#
    .SYNOPSIS
        Re-enables the five-Shift shortcut using the current Sticky Keys preferences.
#>
function Enable-StickyKeysShortcut {
    Write-FeatureHeader -FeatureId 'DisableStickyKeys' -Field 'ApplyUndoText'
    return (Set-KeyboardFlags -Feature $script:Features['DisableStickyKeys'] -Mask 4 -Enabled $true -RequireExisting)
}

<#
    .SYNOPSIS
        Enables Windows Sandbox.
#>
function Enable-WindowsSandbox {
    Write-FeatureHeader -FeatureId 'EnableWindowsSandbox'
    return (Enable-WindowsFeature "Containers-DisposableClientVM")
}

<#
    .SYNOPSIS
        Disables Windows Sandbox.
#>
function Disable-WindowsSandbox {
    Write-FeatureHeader -FeatureId 'EnableWindowsSandbox' -Field 'ApplyUndoText'
    return (Disable-WindowsFeature 'Containers-DisposableClientVM')
}

<#
    .SYNOPSIS
        Enables Windows Subsystem for Linux and Virtual Machine Platform.
#>
function Enable-WindowsSubsystemForLinux {
    Write-FeatureHeader -FeatureId 'EnableWindowsSubsystemForLinux'
    if (-not (Enable-WindowsFeature "VirtualMachinePlatform")) { return $false }
    return (Enable-WindowsFeature "Microsoft-Windows-Subsystem-Linux")
}

<#
    .SYNOPSIS
        Disables Windows Subsystem for Linux and Virtual Machine Platform.
#>
function Disable-WindowsSubsystemForLinux {
    Write-FeatureHeader -FeatureId 'EnableWindowsSubsystemForLinux' -Field 'ApplyUndoText'
    if (-not (Disable-WindowsFeature 'Microsoft-Windows-Subsystem-Linux')) { return $false }
    return (Disable-WindowsFeature 'VirtualMachinePlatform')
}

<#
    .SYNOPSIS
        Removes all pinned apps from the selected user's Start menu.
#>
function Clear-StartMenu {
    $applyText = Get-Translation -Key 'ClearStart' -Field 'ApplyText' -Section 'Features'
    $profileName = Get-TargetProfileName
    $displayName = if ($profileName) { $profileName } else { Get-UserName }
    Write-Host "> $applyText for user $displayName..."
    return (Replace-StartMenu -startMenuBinFile (Get-StartMenuBinPathForUser -UserName $profileName))
}

<#
    .SYNOPSIS
        Replaces the selected user's Start menu layout with the specified template.
#>
function Set-StartMenuTemplate {
    $applyText = Get-Translation -Key 'ReplaceStart' -Field 'ApplyText' -Section 'Features'
    $profileName = Get-TargetProfileName
    $displayName = if ($profileName) { $profileName } else { Get-UserName }
    Write-Host "> $applyText for user $displayName..."
    return (Replace-StartMenu -startMenuBinFile (Get-StartMenuBinPathForUser -UserName $profileName) -startMenuTemplate $script:Params.Item("ReplaceStart"))
}

<#
    .SYNOPSIS
        Replaces the Start menu layout for all existing and future users with the specified template.
#>
function Set-StartMenuTemplateForAllUsers {
    return (Replace-StartMenuForAllUsers -startMenuTemplate $script:Params.Item("ReplaceStartAllUsers"))
}

<#
    .SYNOPSIS
        Restricts access to the Microsoft Store database (store.db) to prevent app suggestions in Windows search.

    .DESCRIPTION
        Applies to all users in Sysprep mode and to the selected user otherwise.
#>
function Disable-StoreSearchSuggestions {
    if ($script:Params.ContainsKey("Sysprep")) {
        return (Set-StoreSearchSuggestionsDisabledForAllUsers)
    }

    return (Set-StoreSearchSuggestionsDisabled -StoreAppsDatabase (Get-StoreAppsDatabasePathForUser -UserName (Get-TargetProfileName)))
}

<#
    .SYNOPSIS
        Deletes the restricted Microsoft Store database (store.db) to allow app suggestions in Windows search again.

    .DESCRIPTION
        Applies to all users in Sysprep mode and to the selected user otherwise.
#>
function Enable-StoreSearchSuggestions {
    if ($script:Params.ContainsKey('Sysprep')) {
        return (Set-StoreSearchSuggestionsEnabledForAllUsers)
    }

    return (Set-StoreSearchSuggestionsEnabled -StoreAppsDatabase (Get-StoreAppsDatabasePathForUser -UserName (Get-TargetProfileName)))
}
