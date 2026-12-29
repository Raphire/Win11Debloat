<#
    .SYNOPSIS
        Creates a timestamped JSON backup of registry state for selected features.

    .DESCRIPTION
        Resolves features to apply from ActionableKeys and takes the catalog
        objects for undo directly from ExtraFeatures. Saves their registry
        state under %LOCALAPPDATA%\Win11Debloat\Backups.
        Returns the file path on success, $null if no registry-backed features exist.

    .PARAMETER ActionableKeys
        Param keys from $script:Params to resolve into apply features.

    .PARAMETER ExtraFeatures
        Catalog features selected for undo.
#>
function New-RegistrySettingsBackup {
    param(
        [string[]]$ActionableKeys,
        [object[]]$ExtraFeatures = @()
    )

    $ActionableKeys = @($ActionableKeys)
    $selectedFeatures = @(Get-SelectedFeatures -ActionableKeys $ActionableKeys)
    $undoFeatures = @($ExtraFeatures | Where-Object { $_ -ne $null })
    if (@(Get-RegistryBackedFeatures -Features $selectedFeatures).Count -eq 0 -and
        @(Get-RegistryBackedFeatures -Features $undoFeatures -Undo).Count -eq 0) {
        return $null
    }

    $timestamp = Get-Date
    $backupFileName = 'Win11Debloat-RegistryBackup-{0}.json' -f $timestamp.ToString('yyyyMMdd_HHmmss')
    $backupFilePath = Join-Path $script:RegistryBackupsPath $backupFileName

    $backupConfig = Get-RegistryBackupPayload -SelectedFeatures $selectedFeatures -UndoFeatures $undoFeatures -CreatedAt $timestamp
    if (-not (Save-ToFile -Config $backupConfig -FilePath $backupFilePath -MaxDepth 25)) {
        throw "Failed to save registry backup to '$backupFilePath'"
    }

    Write-Host "Backup successfully created: $backupFilePath"
    Write-Host ""

    return $backupFilePath
}

<#
    .SYNOPSIS
        Resolves param keys into deduplicated feature objects from the catalog.

    .PARAMETER ActionableKeys
        Param keys to look up in $script:Features.
#>
function Get-SelectedFeatures {
    param(
        [string[]]$ActionableKeys
    )

    $selectedFeatures = New-Object System.Collections.Generic.List[object]
    $selectedFeatureIds = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($paramKey in $ActionableKeys) {
        if (-not $script:Features.ContainsKey($paramKey)) { continue }

        $feature = $script:Features[$paramKey]
        if (-not $feature) { continue }

        $featureId = [string]$feature.FeatureId
        if ($selectedFeatureIds.Add($featureId)) {
            $selectedFeatures.Add($feature)
        }
    }

    return @($selectedFeatures.ToArray())
}

<#
    .SYNOPSIS
        Builds a registry backup for selected apply and undo actions.

    .DESCRIPTION
        For DefaultUserProfile and User:* targets, uses Sysprep apply files and
        remaps declared HKEY_CURRENT_USER paths to the target profile.

    .PARAMETER SelectedFeatures
        Feature objects from the apply side.

    .PARAMETER UndoFeatures
        Feature objects from the undo side.

    .PARAMETER CreatedAt
        Timestamp recorded in the backup metadata.
#>
function Get-RegistryBackupPayload {
    param(
        [object[]]$SelectedFeatures = @(),
        [object[]]$UndoFeatures = @(),
        [Parameter(Mandatory)]
        [datetime]$CreatedAt
    )

    $selectedFeatureIds = New-Object System.Collections.Generic.List[string]
    $seenSelectedFeatureIds = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($feature in $SelectedFeatures) {
        $featureId = [string]$feature.FeatureId
        if ($seenSelectedFeatureIds.Add($featureId)) {
            $selectedFeatureIds.Add($featureId)
        }
    }

    $selectedUndoFeatureIds = New-Object System.Collections.Generic.List[string]
    $seenUndoFeatureIds = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($feature in $UndoFeatures) {
        $featureId = [string]$feature.FeatureId
        if ($seenUndoFeatureIds.Add($featureId)) {
            $selectedUndoFeatureIds.Add($featureId)
        }
    }

    $selectedRegistryFeatures = @(Get-RegistryBackedFeatures -Features $SelectedFeatures)
    $undoRegistryFeatures = @(Get-RegistryBackedFeatures -Features $UndoFeatures -Undo)
    $target = Get-RegistryBackupTargetDescription
    $useUserHive = $target -eq 'DefaultUserProfile' -or $target -like 'User:*'
    $capturePlans = @(Get-RegistryBackupCapturePlans -SelectedRegistryFeatures $selectedRegistryFeatures -UndoRegistryFeatures $undoRegistryFeatures -UseSysprepRegFiles:$useUserHive)
    $registryKeys = @(Get-RegistrySnapshotsForBackup -CapturePlans $capturePlans)

    $backupPayload = @{
        Version = '1.0'
        BackupType = 'RegistryState'
        CreatedAt = $CreatedAt.ToString('o')
        CreatedBy = 'Win11Debloat'
        Target = $target
        ComputerName = $env:COMPUTERNAME
        SelectedFeatures = @($selectedFeatureIds)
        RegistryKeys = @($registryKeys)
    }

    if ($selectedUndoFeatureIds.Count -gt 0) {
        $backupPayload['SelectedUndoFeatures'] = @($selectedUndoFeatureIds)
    }

    return $backupPayload
}
