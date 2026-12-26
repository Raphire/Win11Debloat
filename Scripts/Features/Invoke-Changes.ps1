<#
    .SYNOPSIS
        Applies a single feature as declared in Features.json.

    .DESCRIPTION
        Runs the declared steps in order and stops at the first one that fails:
        1. RegistryKey: imports the .reg file.
        2. ApplyFunction: runs a function from Feature-Actions.ps1's allowlist.
        3. RemoveApps: removes a fixed list of app packages, for all users when
           RemoveAppsForAllUsers is set and otherwise for the app-removal target.
        Returns $true when every step succeeds; otherwise $false.
#>
function Invoke-FeatureApply {
    param(
        [Parameter(Mandatory)]
        [string]$FeatureId
    )

    $feature = $script:Features[$FeatureId]
    if (-not $feature.RegistryKey -and -not $feature.ApplyFunction -and -not $feature.RemoveApps) {
        Write-Warning "Unknown feature '$FeatureId' could not be applied."
        return $false
    }

    $applyText = Get-Translation -Key $FeatureId -Field 'ApplyText' -Section 'Features'

    try {
        # Check the function first, so that a bad reference cannot leave the feature half applied.
        if ($feature.ApplyFunction) { Assert-FeatureFunction $feature.ApplyFunction }

        if ($feature.RegistryKey) {
            if (-not (Import-RegistryFile "> $applyText..." $feature.RegistryKey)) { return $false }
        }
        elseif (-not $feature.ApplyFunction) {
            # Registry imports and apply functions write their own header.
            Write-FeatureHeader -FeatureId $FeatureId
        }

        if ($feature.ApplyFunction) {
            # The result is the last value, so stray output cannot turn a failure into a success.
            $succeeded = & $feature.ApplyFunction | Select-Object -Last 1
            if (-not $succeeded) { return $false }
        }

        if ($feature.RemoveApps) {
            $targetUser = if ($feature.RemoveAppsForAllUsers) { 'AllUsers' } else { Get-TargetUserForAppRemoval }
            return (Remove-SelectedApps @($feature.RemoveApps) -targetUser $targetUser)
        }
        return $true
    }
    catch {
        Write-Warning "Failed to apply '$applyText': $($_.Exception.Message)"
        return $false
    }
}


<#
    .SYNOPSIS
        Undoes a single feature as declared in Features.json.

    .DESCRIPTION
        Imports RegistryUndoKey, then runs UndoFunction. Apps removed through RemoveApps are not
        reinstalled. Returns $true when the requested undo succeeds; otherwise writes a warning
        and returns $false.
#>
function Invoke-FeatureUndo {
    param(
        [Parameter(Mandatory)]
        [string]$FeatureId
    )

    $feature = if ($script:Features.ContainsKey($FeatureId)) { $script:Features[$FeatureId] } else { $null }
    if (-not $feature) {
        Write-Warning "Unknown feature '$FeatureId' could not be undone."
        return $false
    }

    if (-not $feature.RegistryUndoKey -and -not $feature.UndoFunction) {
        Write-Warning "Feature '$FeatureId' does not support undo."
        return $false
    }

    $undoText = Get-Translation -Key $FeatureId -Field 'ApplyUndoText' -Section 'Features'

    try {
        # Check the function first, so that a bad reference cannot leave the feature half undone.
        if ($feature.UndoFunction) { Assert-FeatureFunction $feature.UndoFunction }

        if ($feature.RegistryUndoKey) {
            $undoFile = Resolve-UndoRegFilePath $feature.RegistryUndoKey
            if (-not (Import-RegistryFile "> $undoText" $undoFile)) { return $false }
        }

        if ($feature.UndoFunction) { return (& $feature.UndoFunction | Select-Object -Last 1) }
        return $true
    }
    catch {
        Write-Warning "Failed to undo '$undoText': $($_.Exception.Message)"
        return $false
    }
}


<#
    .SYNOPSIS
        Resolves the path of an undo .reg file relative to $script:RegfilesPath.

    .DESCRIPTION
        Checks the Undo/ subfolder first, then falls back to the root Regfiles/
        folder. This allows undo files to be organized separately from apply files.
#>
function Resolve-UndoRegFilePath {
    param([string]$FileName)

    $undoSubPath = Join-Path 'Undo' $FileName
    if (Test-Path (Join-Path $script:RegfilesPath $undoSubPath)) {
        return $undoSubPath
    }
    return $FileName
}


<#
.SYNOPSIS
    Applies a list of features, reporting progress for each.

.DESCRIPTION
    Iterates through the provided feature IDs and calls Invoke-FeatureApply
    for each. Handles progress callbacks (GUI mode) and cancellation checks.
    This is called by Invoke-AllChanges during the apply phase.
#>
function Invoke-ApplyFeatures {
    param(
        [Parameter(Mandatory)]
        [string[]]$FeatureIds,
        [Parameter(Mandatory)]
        [int]$StartStep,
        [Parameter(Mandatory)]
        [int]$TotalSteps
    )

    if ($FeatureIds.Count -eq 0) { return }

    $step = $StartStep
    foreach ($featureId in $FeatureIds) {
        if ($script:CancelRequested) { return }

        # Resolve display name for the progress indicator
        $displayName = Get-Translation -Key $featureId -Field 'ApplyText' -Section 'Features'

        if ($script:ApplyProgressCallback) {
            & $script:ApplyProgressCallback $step $TotalSteps $displayName
        }

        # Compare app-removal failure counts so a feature that only fails due to
        # app removal isn't also double-reported as a feature failure.
        $appRemovalFailuresBefore = $script:AppRemovalFailures
        $applied = Invoke-FeatureApply -FeatureId $featureId
        if ($applied) { $script:CompletedFeatures[$featureId] = 'Label' }
        if ($script:CancelRequested) { return }
        if (-not $applied -and $script:AppRemovalFailures -eq $appRemovalFailuresBefore) {
            $script:FeatureFailures++
        }
        Write-Host ""
        $step++
    }
}


<#
    .SYNOPSIS
        Undoes a list of features, reporting progress for each.

    .DESCRIPTION
    Iterates through the provided feature IDs and delegates each to
    Invoke-FeatureUndo, which handles registry-backed and custom undo logic.
        This is called by Invoke-AllChanges during the undo phase.
#>
function Invoke-UndoFeatures {
    param(
        [Parameter(Mandatory)]
        [string[]]$FeatureIds,
        [Parameter(Mandatory)]
        [int]$StartStep,
        [Parameter(Mandatory)]
        [int]$TotalSteps
    )

    if ($FeatureIds.Count -eq 0) { return }

    $step = $StartStep
    foreach ($featureId in $FeatureIds) {
        if ($script:CancelRequested) { return }

        $undoText = Get-Translation -Key $featureId -Field 'ApplyUndoText' -Section 'Features'

        if ($script:ApplyProgressCallback) {
            & $script:ApplyProgressCallback $step $TotalSteps $undoText
        }

        if (Invoke-FeatureUndo -FeatureId $featureId) {
            $script:CompletedFeatures[$featureId] = 'UndoLabel'
        }
        elseif (-not $script:CancelRequested) {
            $script:FeatureFailures++
        }
        Write-Host ""
        $step++
    }
}


<#
    .SYNOPSIS
        Main orchestrator: applies and undoes all selected features.

    .DESCRIPTION
        Sequenced in four phases:
        1. Registry backup (skipped when SkipRegistryBackup is present)
        2. System restore point (skipped when CreateRestorePoint is absent)
        3. Apply phase - applies all selected features via Invoke-ApplyFeatures
        4. Undo phase - undoes selected features via Invoke-UndoFeatures

        Progress is reported through $script:ApplyProgressCallback when set
        (used by the GUI modal). Cancellation is checked between each step.
#>
function Invoke-AllChanges {
    # Keep the last successful action per feature for the reboot notice.
    $script:CompletedFeatures = [ordered]@{}
    $script:WingetDeferredRemovals = @{}
    if ($script:CancelRequested) { return }

    # Guard: prevent running as SYSTEM account without explicit target user
    $isSystem = Test-RunningAsSystem
    if ($isSystem -and -not $script:Params.ContainsKey("User") -and -not $script:Params.ContainsKey("Sysprep")) {
        throw "Win11Debloat is running as the SYSTEM account. Use the '-User' or '-Sysprep' parameter to target a specific user."
    }

    $script:AppRemovalFailures = 0
    $script:AppRemovalIssues = @{}
    $script:AppRemovalIssueTargets = @{}
    $script:FeatureFailures = 0
    $script:AppRemovalVerificationUnavailable = $false

    # ---- Gather work items ----
    $applyIds = @()
    foreach ($key in $script:Params.Keys) {
        if ($script:ControlParams -contains $key) { continue }
        if ($key -eq 'Apps') { continue }
        if ($key -eq 'CreateRestorePoint') { continue }
        $applyIds += $key
    }
    $undoIds = @($script:UndoParams.Keys)

    # Features passed as switches are not filtered by the GUI or the config import, so skip the ones this Windows build does not support
    $currentBuild = Get-CurrentWindowsBuild
    $unsupportedIds = @($applyIds | Where-Object { -not (Test-FeatureSupportedOnBuild -Feature $script:Features[$_] -Build $currentBuild) })
    foreach ($id in $unsupportedIds) {
        $feature = $script:Features[$id]
        $range = @()
        if ($feature.MinVersion) { $range += "build $($feature.MinVersion) or newer" }
        if ($feature.MaxVersion) { $range += "build $($feature.MaxVersion) or older" }
        Write-Warning "Skipping ${id}: it is only supported on Windows $($range -join ' and '), this system runs build $currentBuild."

        # Also drop it from the parameters, so that later steps do not treat it as selected
        [void]$script:Params.Remove($id)
    }
    $applyIds = @($applyIds | Where-Object { $unsupportedIds -notcontains $_ })

    # ---- Determine if registry backup is needed ----
    $needsBackup = $false
    foreach ($id in $applyIds) {
        $f = $script:Features[$id]
        if (Test-RegistryBackedFeature -Feature $f) {
            $needsBackup = $true
            break
        }
    }
    if (-not $needsBackup) {
        foreach ($id in $undoIds) {
            $f = if ($script:Features.ContainsKey($id)) { $script:Features[$id] } else { $null }
            if ($f -and $f.RegistryUndoKey) { $needsBackup = $true; break }
        }
    }

    # ---- Calculate total progress steps ----
    $totalSteps = $applyIds.Count + $undoIds.Count
    if ($needsBackup -and -not $script:Params.ContainsKey('SkipRegistryBackup')) { $totalSteps++ }
    if ($script:Params.ContainsKey("CreateRestorePoint")) { $totalSteps++ }
    $step = 0

    # ================================================================
    # Phase 1: Registry backup
    # ================================================================
    if ($needsBackup -and -not $script:Params.ContainsKey('SkipRegistryBackup')) {
        if ($script:CancelRequested) { return }
        $step++
        if ($script:ApplyProgressCallback) {
            & $script:ApplyProgressCallback $step $totalSteps (Get-Translation -Key 'ApplyCreatingRegistryBackup')
        }

        if ($script:Params.ContainsKey("WhatIf")) {
            Write-Host "[WhatIf] Create registry backup" -ForegroundColor Cyan
        }
        else {
            Write-Host "> Creating registry backup..."
            try {
                $undoSyntheticFeatures = @($undoIds | ForEach-Object {
                    $f = if ($script:Features.ContainsKey($_)) { $script:Features[$_] } else { $null }
                    if ($f -and $f.RegistryUndoKey) {
                        [PSCustomObject]@{ FeatureId = $_; RegistryKey = (Resolve-UndoRegFilePath $f.RegistryUndoKey) }
                    }
                } | Where-Object { $_ })
                New-RegistrySettingsBackup -ActionableKeys $applyIds -ExtraFeatures $undoSyntheticFeatures | Out-Null
            }
            catch {
                throw "Registry backup failed before applying changes. $($_.Exception.Message)"
            }
        }
    }

    # ================================================================
    # Phase 2: System restore point
    # ================================================================
    if ($script:Params.ContainsKey("CreateRestorePoint")) {
        if ($script:CancelRequested) { return }
        $step++
        if ($script:ApplyProgressCallback) {
            & $script:ApplyProgressCallback $step $totalSteps (Get-Translation -Key 'ApplyCreatingRestorePoint')
        }
        if ($script:Params.ContainsKey("WhatIf")) {
            Write-Host "[WhatIf] Create system restore point" -ForegroundColor Cyan
            Write-Host ""
        }
        else {
            Write-Host "> Creating a system restore point..."
            $restorePointSucceeded = Invoke-SystemRestorePoint
            if (-not $restorePointSucceeded) {
                if ($script:CancelRequested) { return }
                $script:FeatureFailures++
            }
            Write-Host ""
        }
    }

    # ================================================================
    # Phase 3: Apply features
    # ================================================================
    if ($applyIds.Count -gt 0) {
        Invoke-ApplyFeatures -FeatureIds $applyIds -StartStep ($step + 1) -TotalSteps $totalSteps
        $step += $applyIds.Count
    }

    # ================================================================
    # Phase 4: Undo features
    # ================================================================
    if (-not $script:CancelRequested -and $undoIds.Count -gt 0) {
        Invoke-UndoFeatures -FeatureIds $undoIds -StartStep ($step + 1) -TotalSteps $totalSteps
        $step += $undoIds.Count
    }

    # ================================================================
    # Final: Report required reboots and failures
    # ================================================================
    foreach ($displayLabel in Get-RebootFeatureLabels) {
        Write-Host "Warning: '$displayLabel' requires a reboot to take full effect" -ForegroundColor Yellow
    }

    # During apply the counter tracks failed attempts. Report each app only once,
    # keeping a failure if another package ID for the same app was unverified.
    # An unverified removal is not reported when the app is scheduled for the same or all users.
    $issues = @{}
    foreach ($id in $script:AppRemovalIssues.Keys) {
        $primaryId = Get-PrimaryAppId $id
        $scheduledTargets = @(foreach ($deferredId in $script:WingetDeferredRemovals.Keys) {
            if ((Get-PrimaryAppId $deferredId) -eq $primaryId) { $script:WingetDeferredRemovals[$deferredId] }
        })
        $isScheduled = $scheduledTargets -contains 'AllUsers' -or $scheduledTargets -contains $script:AppRemovalIssueTargets[$id]
        if ($script:AppRemovalIssues[$id] -eq 'Unverified' -and $isScheduled) { continue }

        if ($issues[$primaryId] -ne 'Failed') { $issues[$primaryId] = $script:AppRemovalIssues[$id] }
    }

    $script:AppRemovalFailures = @($issues.Values -eq 'Failed').Count
    $script:AppRemovalVerificationUnavailable = $issues.Values -contains 'Unverified'
    foreach ($status in 'Failed', 'Unverified') {
        $appIds = @($issues.Keys | Where-Object { $issues[$_] -eq $status } | Sort-Object)
        if (-not $appIds.Count) { continue }

        $heading = if ($status -eq 'Failed') {
            "$($appIds.Count) app removal(s) failed:"
        }
        else {
            "Unable to verify removal of the following apps:"
        }
        $lines = foreach ($appId in $appIds) {
            "  - $(Get-Translation -Key $appId -Field 'FriendlyName' -Section 'Apps')"
        }
        Write-Host ""
        Write-Warning (@($heading) + $lines -join "`n")
    }

    if ($script:FeatureFailures -gt 0) {
        Write-Host ""
        Write-Warning "$($script:FeatureFailures) feature change(s) failed. See output above for details."
    }
}

<#
    .SYNOPSIS
        Tests whether Win11Debloat is running under the SYSTEM account.

    .DESCRIPTION
        Compares the current Windows identity's security identifier (SID) with
        the well-known Local System SID (S-1-5-18).

    .OUTPUTS
        System.Boolean
        Returns $true when the current process runs as SYSTEM; otherwise, $false.
#>
function Test-RunningAsSystem {
    return ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -eq 'S-1-5-18')
}
