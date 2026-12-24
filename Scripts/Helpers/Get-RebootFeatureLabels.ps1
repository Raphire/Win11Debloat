<#
    .SYNOPSIS
    Resolves the apply or undo label for each completed change requiring a reboot.
#>
function Get-RebootFeatureLabels {
    if ($script:Params.ContainsKey('WhatIf')) { return }
    foreach ($id in $script:CompletedFeatures.Keys) {
        if ($script:Features[$id].RequiresReboot -ne $true) { continue }
        $label = Get-Translation -Key $id -Field $script:CompletedFeatures[$id] -Section 'Features'
        if (-not [string]::IsNullOrWhiteSpace($label)) { $label }
    }
}

<#
    .SYNOPSIS
        Resolves one deferred-removal display label per catalog app, grouping its package IDs.
#>
function Get-DeferredAppRemovalLabels {
    if (-not $script:WingetDeferredRemovals -or $script:WingetDeferredRemovals.Count -eq 0) { return }

    $deferredPrimaryIds = foreach ($appId in $script:WingetDeferredRemovals.Keys) {
        Get-PrimaryAppId $appId
    }
    foreach ($appId in @($deferredPrimaryIds | Sort-Object -Unique)) {
        Get-Translation -Key $appId -Field 'FriendlyName' -Section 'Apps'
    }
}
