# Leaves out the app IDs that a selected feature already removes for all users.
function Get-UserScopedAppIds {
    param(
        [string[]]$AppIds,
        [string[]]$FeatureIds
    )

    $handledIds = @($FeatureIds | ForEach-Object { $script:Features[$_] } | Where-Object RemoveAppsForAllUsers | ForEach-Object RemoveApps)
    return @($AppIds | Where-Object { $_ -and $handledIds -notcontains $_ })
}

# Summarize app removals triggered by tweaks separately from the user's app selection.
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
