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
        Tests whether a registry backup contains at least one registry entry of a feature.

    .DESCRIPTION
        A backup can lack them when the feature has no registry settings, or got them in a later
        version than the one that made the backup.

    .PARAMETER Feature
        The feature definition from Features.json.

    .PARAMETER Target
        The Target of the backup.

    .PARAMETER SavedValueNames
        The value names in the backup, by normalized registry path.

    .PARAMETER Undo
        Checks the registry entries that undoing the feature changes, instead of applying it.
#>
function Test-FeatureInRegistryBackup {
    param(
        [Parameter(Mandatory)]
        $Feature,
        [string]$Target,
        [Parameter(Mandatory)]
        [hashtable]$SavedValueNames,
        [switch]$Undo
    )

    $useSysprepRegFiles = ($Target -eq 'DefaultUserProfile') -or ($Target -like 'User:*')
    $plans = if ($Undo) { Get-RegistryBackupCapturePlans -UndoRegistryFeatures @($Feature) -UseSysprepRegFiles:$useSysprepRegFiles }
    else { Get-RegistryBackupCapturePlans -SelectedRegistryFeatures @($Feature) -UseSysprepRegFiles:$useSysprepRegFiles }

    foreach ($plan in $plans) {
        $path = Get-NormalizedRegistryPathKey -Path $plan.Path
        if (-not $SavedValueNames.ContainsKey($path)) { continue }
        if ($plan.CaptureAllValues) { return $true }
        # Other features can use the same key, so also look for a value of this feature
        if (@($plan.ValueNames | Where-Object { $SavedValueNames[$path] -contains $_ }).Count -gt 0) { return $true }
    }

    return $false
}

<#
    .SYNOPSIS
        Builds the lists of changes shown before a registry backup is restored.

    .DESCRIPTION
        The backup reverts the features in Reverted, which were applied, and re-applies the
        ones in Reapplied, which were undone. NonRevertible holds features without any registry
        settings in the backup. Features without a Category are not shown.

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

    $savedValueNames = New-RegistryNameMap
    foreach ($snapshot in @($SelectedBackup.RegistryKeys | Where-Object { $_ })) {
        $savedValueNames[(Get-NormalizedRegistryPathKey -Path $snapshot.Path)] = @($snapshot.Values | ForEach-Object { $_.Name })
    }

    foreach ($featureId in $appliedIds + $undoneIds) {
        $isApplied = $appliedIds -contains $featureId
        $feature = $Features[$featureId]
        if (-not $feature -or [string]::IsNullOrWhiteSpace([string]$feature.Category)) { continue }

        $listName = if (-not (Test-FeatureInRegistryBackup -Feature $feature -Target $SelectedBackup.Target -SavedValueNames $savedValueNames -Undo:(-not $isApplied))) { 'NonRevertible' }
        elseif ($isApplied) { 'Reverted' }
        else { 'Reapplied' }
        $lists.$listName += [PSCustomObject]@{ DisplayText = "- $(Get-Translation -Key $featureId -Field 'Label' -Section 'Features')" }
    }

    return $lists
}
