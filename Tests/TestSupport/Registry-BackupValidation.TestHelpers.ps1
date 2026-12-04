<#
    .SYNOPSIS
        Test helpers for Registry-BackupValidation.ps1. Dot-source after that script.
#>

<#
    .SYNOPSIS
        Validates that a backup's registry snapshots only contain paths and values the
        selected (and undo) features are actually allowed to touch.

    .DESCRIPTION
        Builds an allow-list from the capture plans of the selected features, then checks
        every snapshot against it. Returns an array of translated error strings; an empty
        array means the backup is valid. Test-only: production restore builds the plan map
        itself and calls Test-RegistryBackupAgainstAllowList directly.

#>
function Test-RegistryBackupMatchesSelectedFeatures {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$SelectedFeatureIds,
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$SelectedUndoFeatureIds,
        [Parameter(Mandatory)]
        [string]$Target,
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$RegistryKeys
    )

    $errors = New-Object System.Collections.Generic.List[string]

    $planMap = Get-RegistryBackupValidationPlanMap -SelectedFeatureIds $SelectedFeatureIds -SelectedUndoFeatureIds $SelectedUndoFeatureIds -Target $Target -Errors $errors

    if ($errors.Count -gt 0) {
        return $errors.ToArray()
    }

    return Test-RegistryBackupAgainstAllowList -RegistryKeys $RegistryKeys -PlanMap $planMap
}
