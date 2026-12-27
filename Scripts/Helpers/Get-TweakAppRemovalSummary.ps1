<#
    .SYNOPSIS
        Leaves out the app IDs that a selected feature already removes for all users.

    .PARAMETER AppIds
        The app IDs that are selected for removal.

    .PARAMETER FeatureIds
        The features that will be applied. Other parameter names are ignored.

    .OUTPUTS
        System.String[]. The app IDs that are left, or an empty array.
#>
function Get-UserScopedAppIds {
    param(
        [string[]]$AppIds,
        [string[]]$FeatureIds
    )

    # With -WhatIf, ForEach-Object returns nothing for a property name, so use a script block
    $handledIds = @($FeatureIds | ForEach-Object { $script:Features[$_] } | Where-Object RemoveAppsForAllUsers | ForEach-Object { $_.RemoveApps })
    return @($AppIds | Where-Object { $_ -and $handledIds -notcontains $_ })
}

<#
    .SYNOPSIS
        Returns one translated line that lists the apps that the selected features remove for all users.

    .DESCRIPTION
        Names each app once, separated as usual for the language.

    .PARAMETER FeatureIds
        The features that will be applied. Other parameter names are ignored.

    .OUTPUTS
        System.String. Nothing when none of the features remove apps for all users.
#>
function Get-TweakAppRemovalSummary {
    param([string[]]$FeatureIds)

    $names = foreach ($id in $FeatureIds) {
        $feature = $script:Features[$id]
        if (-not $feature.RemoveAppsForAllUsers) { continue }

        foreach ($appId in $feature.RemoveApps) {
            $name = Get-Translation -Section Apps -Key $appId -Field FriendlyName
            # Alternate package IDs for the same app have no catalog entry.
            if ($name -ne $appId) { $name }
        }
    }

    if ($names) {
        $separator = if ($script:Lang.LanguageCode -match '^(ja|zh)-') { [string][char]0x3001 } else { ', ' }
        Get-Translation -Key 'DeployTweakAppsAllUsers' -FormatArgs @(($names -join $separator))
    }
}
