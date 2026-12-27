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
        Applies RemoveApps: removes the apps selected through the Apps parameter.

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
        Applies ForceRemoveEdge.
#>
function Remove-EdgeForcefully {
    Write-FeatureHeader -FeatureId 'ForceRemoveEdge'
    return (Invoke-ForceRemoveEdge)
}

<#
    .SYNOPSIS
        Applies DisableWidgets, before the widget packages in its RemoveApps list are removed.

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
        Applies EnableNumLock.
#>
function Enable-NumLockAtStartup {
    Write-FeatureHeader -FeatureId 'EnableNumLock'
    return (Set-NumLockAtStartup -Feature $script:Features['EnableNumLock'])
}

<#
    .SYNOPSIS
        Applies DisableNumLock.
#>
function Disable-NumLockAtStartup {
    Write-FeatureHeader -FeatureId 'DisableNumLock'
    return (Set-NumLockAtStartup -Feature $script:Features['DisableNumLock'])
}

<#
    .SYNOPSIS
        Applies EnableWindowsSandbox.
#>
function Enable-WindowsSandbox {
    Write-FeatureHeader -FeatureId 'EnableWindowsSandbox'
    return (Enable-WindowsFeature "Containers-DisposableClientVM")
}

<#
    .SYNOPSIS
        Undoes EnableWindowsSandbox.
#>
function Disable-WindowsSandbox {
    Write-FeatureHeader -FeatureId 'EnableWindowsSandbox' -Field 'ApplyUndoText'
    return (Disable-WindowsFeature 'Containers-DisposableClientVM')
}

<#
    .SYNOPSIS
        Applies EnableWindowsSubsystemForLinux.
#>
function Enable-WindowsSubsystemForLinux {
    Write-FeatureHeader -FeatureId 'EnableWindowsSubsystemForLinux'
    if (-not (Enable-WindowsFeature "VirtualMachinePlatform")) { return $false }
    return (Enable-WindowsFeature "Microsoft-Windows-Subsystem-Linux")
}

<#
    .SYNOPSIS
        Undoes EnableWindowsSubsystemForLinux.
#>
function Disable-WindowsSubsystemForLinux {
    Write-FeatureHeader -FeatureId 'EnableWindowsSubsystemForLinux' -Field 'ApplyUndoText'
    if (-not (Disable-WindowsFeature 'Microsoft-Windows-Subsystem-Linux')) { return $false }
    return (Disable-WindowsFeature 'VirtualMachinePlatform')
}

<#
    .SYNOPSIS
        Applies ClearStart: replaces the target user's Start menu with the bundled blank template.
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
        Applies ReplaceStart: replaces the target user's Start menu with the template passed to -ReplaceStart.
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
        Applies ReplaceStartAllUsers with the template passed to -ReplaceStartAllUsers.
#>
function Set-StartMenuTemplateForAllUsers {
    return (Replace-StartMenuForAllUsers -startMenuTemplate $script:Params.Item("ReplaceStartAllUsers"))
}

<#
    .SYNOPSIS
        Applies DisableStoreSearchSuggestions to all users in Sysprep mode, otherwise to the target user.
#>
function Disable-StoreSearchSuggestions {
    if ($script:Params.ContainsKey("Sysprep")) {
        Write-Host "> Disabling Microsoft Store search suggestions in the start menu for all users..."
        return (Set-StoreSearchSuggestionsDisabledForAllUsers)
    }

    Write-Host "> Disabling Microsoft Store search suggestions for user $(Get-UserName)..."
    return (Set-StoreSearchSuggestionsDisabled -StoreAppsDatabase (Get-StoreAppsDatabasePathForUser -UserName (Get-TargetProfileName)))
}

<#
    .SYNOPSIS
        Undoes DisableStoreSearchSuggestions for all users in Sysprep mode, otherwise for the target user.
#>
function Enable-StoreSearchSuggestions {
    if ($script:Params.ContainsKey('Sysprep')) {
        Write-Host "> Re-enabling Microsoft Store search suggestions in the start menu for all users..."
        return (Set-StoreSearchSuggestionsEnabledForAllUsers)
    }

    Write-Host "> Re-enabling Microsoft Store search suggestions for user $(Get-UserName)..."
    return (Set-StoreSearchSuggestionsEnabled -StoreAppsDatabase (Get-StoreAppsDatabasePathForUser -UserName (Get-TargetProfileName)))
}
