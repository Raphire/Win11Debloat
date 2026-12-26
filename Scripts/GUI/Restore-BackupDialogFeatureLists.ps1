<#
    .SYNOPSIS
        Creates a lightweight state object for the restore-backup dialog result.

    .DESCRIPTION
        Encapsulates the user's dialog choice (Result), the selected backup file
        path, and the parsed backup payload so callers receive a single object.
#>
function New-RestoreDialogState {
    param(
        [string]$Result = 'Cancel',
        [string]$SelectedFile = $null,
        $Backup = $null
    )

    return @{ Result = $Result; SelectedFile = $SelectedFile; Backup = $Backup }
}

<#
    .SYNOPSIS
        Builds the lists of changes shown before a registry backup is restored.

    .DESCRIPTION
        The backup reverts the features in Reverted, which were applied, and re-applies the
        ones in Reapplied, which were undone. NonRevertible holds features without registry
        settings. Features without a Category are not shown.

    .PARAMETER SelectedBackup
        A backup returned by Import-RegistryBackup, which removes invalid and duplicate IDs.

    .PARAMETER Features
        A hashtable loaded from Features.json (FeatureId -> feature object).
#>
function Get-RestoreBackupFeatureLists {
    param(
        $SelectedBackup,
        [hashtable]$Features
    )

    $lists = [PSCustomObject]@{ Reverted = @(); Reapplied = @(); NonRevertible = @() }
    $appliedIds = @($SelectedBackup.SelectedFeatures)
    $undoneIds = @($SelectedBackup.SelectedUndoFeatures | Where-Object { $appliedIds -notcontains $_ })

    foreach ($featureId in $appliedIds + $undoneIds) {
        $feature = $Features[$featureId]
        if (-not $feature -or [string]::IsNullOrWhiteSpace([string]$feature.Category)) { continue }

        $listName = if (-not (Test-RegistryBackedFeature -Feature $feature)) { 'NonRevertible' }
        elseif ($appliedIds -contains $featureId) { 'Reverted' }
        else { 'Reapplied' }
        $lists.$listName += [PSCustomObject]@{ DisplayText = "- $(Get-Translation -Key $featureId -Field 'Label' -Section 'Features')" }
    }

    return $lists
}
