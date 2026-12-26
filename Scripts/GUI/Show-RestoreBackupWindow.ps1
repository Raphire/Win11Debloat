<#
    .SYNOPSIS
        Shows the backup-restore dialog and performs the selected restore.

    .OUTPUTS
        PSCustomObject
        RegistryMayHaveChanged is $true after a restore, also when it failed for one or more
        registry keys. It is $false with -WhatIf.
#>
function Show-RestoreBackupWindow {
    param(
        [System.Windows.Window]$Owner = $null
    )

    $skippedMessage = $null
    try {
        Write-Host 'Opening restore backup dialog.'

        $restoreResult = [PSCustomObject]@{
            RegistryMayHaveChanged = $false
            RestoredStartMenu = $false
        }

        $dialogResult = Show-RestoreBackupDialog -Owner $Owner
        if (-not $dialogResult -or $dialogResult.Result -eq 'Cancel') {
            Write-Host 'Restore canceled by user.'
            return $restoreResult
        }

        $successMessage = $null
        $warningMessage = $null

        if ($dialogResult.Result -eq 'RestoreRegistry') {
            $backup = $dialogResult.Backup
            if (-not $backup) {
                throw 'Registry backup restore requested without a selected backup.'
            }

            # Counted while loading the file, because the loaded backup no longer contains the skipped entries.
            $skippedCount = [int]$backup.SkippedEntryCount
            if ($skippedCount -gt 0) {
                $skippedMessage = Get-Translation -Key 'RestoreRegistrySkippedEntries' -Count $skippedCount -FormatArgs @($skippedCount)
            }

            Write-Host "User confirmed registry restore for $($backup.Target)."
            $confirmUntrustedValues = {
                param($mismatches)
                $details = @($mismatches | ForEach-Object {
                    $valueName = if ([string]::IsNullOrEmpty($_.Name)) { '(Default)' } else { $_.Name }
                    Get-Translation -Key 'BackupExecutableMismatchDetails' -FormatArgs @($_.Path, $valueName, $_.Kind, (ConvertTo-Json -InputObject $_.Data -Compress -Depth 10))
                }) -join "`n`n"
                $message = Get-Translation -Key 'BackupExecutableWarningMessage' -FormatArgs @($details)
                return (Show-MessageBox -Owner $Owner -Title (Get-Translation -Key 'BackupExecutableWarningTitle') -Message $message -Button 'OKCancel' -Icon 'Warning' -DefaultResult 'Cancel' -Width 700) -eq 'OK'
            }
            $restoreOpResult = Restore-RegistryBackupState -Backup $backup -ConfirmUntrustedValues $confirmUntrustedValues
            if ($restoreOpResult -and $restoreOpResult.Result) {
                if ($script:Params.ContainsKey("WhatIf")) {
                    $successMessage = Get-Translation -Key 'RestoreRegistryWhatIfMessage'
                }
                else {
                    $restoreResult.RegistryMayHaveChanged = $true
                    $successMessage = Get-Translation -Key 'RestoreRegistrySuccessMessage'
                }

                if ($skippedMessage) { $warningMessage = "$successMessage`n`n$skippedMessage" }
            }
        }
        elseif ($dialogResult.Result -eq 'Restore-StartMenu') {
            $scope = $dialogResult.StartMenuScope
            $useManualBackupFile = ($dialogResult.UseManualBackupFile -eq $true)
            # Only a manually chosen file is passed on. The restore finds an automatic backup itself, and checks it for links.
            $backupFilePath = if ($useManualBackupFile) { $dialogResult.BackupFilePath } else { $null }

            if ($useManualBackupFile -and [string]::IsNullOrWhiteSpace($backupFilePath)) {
                throw 'Start Menu restore canceled: no backup file selected.'
            }

            $result = if ($scope -eq 'AllUsers') {
                Restore-StartMenuForAllUsers -BackupFilePath $backupFilePath
            }
            else {
                Restore-StartMenu -BackupFilePath $backupFilePath
            }

            $resultEntries = @($result)
            $successCount = @($resultEntries | Where-Object { $_.Result -eq $true }).Count
            $failedEntries = @($resultEntries | Where-Object { $_.Result -ne $true })

            if ($successCount -eq 0) {
                $errorSummary = ($resultEntries | ForEach-Object { $_.Message }) -join [Environment]::NewLine
                throw (Get-Translation -Key 'RestoreStartMenuFailedMessage' -FormatArgs @($errorSummary))
            }

            if ($failedEntries.Count -gt 0) {
                $failureSummary = ($failedEntries | ForEach-Object { $_.Message }) -join [Environment]::NewLine
                $warningMessage = Get-Translation -Key 'RestoreStartMenuPartialSuccessMessage' -FormatArgs @($successCount, $failureSummary)
            }
            else {
                if ($script:Params.ContainsKey("WhatIf")) {
                    $successMessage = Get-Translation -Key 'RestoreStartMenuWhatIfMessage'
                }
                elseif ($scope -eq 'AllUsers') {
                    $successMessage = Get-Translation -Key 'RestoreStartMenuAllUsersSuccessMessage'
                }
                else {
                    $successMessage = Get-Translation -Key 'RestoreStartMenuCurrentUserSuccessMessage'
                }
            }

            $restoreResult.RestoredStartMenu = $true
        }

        if ($warningMessage) {
            Write-Host "$warningMessage"
            Show-MessageBox -Title (Get-Translation -Key 'RestoreBackupRestoredTitle') -Message $warningMessage -Icon Warning
        }
        elseif ($successMessage) {
            Write-Host "$successMessage"
            Show-MessageBox -Title (Get-Translation -Key 'RestoreBackupRestoredTitle') -Message $successMessage -Icon Success
        }

        return $restoreResult
    }
    catch {
        $errorMessage = if ($_.Exception.Message) { $_.Exception.Message } else { Get-Translation -Key 'RestoreUnexpectedError' }
        $failureCount = $_.Exception.Data['RegistryRestoreFailureCount']
        $dialogMessage = if ($failureCount -gt 0) {
            Get-Translation -Key 'RestoreRegistryFailures' -Count $failureCount -FormatArgs @($failureCount)
        }
        else {
            Get-Translation -Key 'RestoreOperationFailedMessage' -FormatArgs @($errorMessage)
        }
        # Skipped entries only matter when the rest of the backup was restored.
        if ($failureCount -gt 0 -and $skippedMessage) { $dialogMessage += "`n`n$skippedMessage" }
        Write-Error "Restore operation failed: $errorMessage" -ErrorAction Continue
        Show-MessageBox -Title (Get-Translation -Key 'RestoreOperationFailedTitle') -Message $dialogMessage -Icon Error
        return [PSCustomObject]@{
            RegistryMayHaveChanged = $failureCount -gt 0
            RestoredStartMenu = $false
        }
    }
}
