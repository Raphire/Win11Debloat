<#
    .SYNOPSIS
        Uninstalls OneDrive via WinGet.

    .DESCRIPTION
        When the uninstall is deferred, each target profile also loses the startup entry
        that would otherwise install OneDrive at sign-in. When all users are targeted without
        deferring the uninstall, the entry is removed from the Default profile, so that new
        accounts do not get OneDrive either. This also happens when the uninstall fails or
        WinGet is missing.

    .PARAMETER app
        The OneDrive WinGet package ID from Apps.json.

    .PARAMETER targetUser
        See Remove-WinGetApp.

    .OUTPUTS
        PSCustomObject. See New-AppRemovalOutcome.
#>
function Remove-OneDrive {
    param(
        [string]$app,
        [string]$targetUser = (Get-TargetUserForAppRemoval)
    )

    # Prevent Windows from automatically installing OneDrive at first sign-in.
    $removeSetupEntry = [PSCustomObject]@{
        KeyPath       = 'HKEY_USERS\Default\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
        ValueName     = 'OneDriveSetup'
        OperationType = 'DeleteValue'
    }

    # The outcome is the last value, so stray output cannot get in the way of changing it.
    $outcome = Remove-WinGetApp -app $app -targetUser $targetUser -DeferredOperations @($removeSetupEntry) | Select-Object -Last 1

    # A deferred uninstall needs no verification, and a failed one means that scheduling was tried.
    if ($targetUser -eq 'AllUsers' -and $outcome.NeedsWinGetVerification -and -not $outcome.Failed) {
        try {
            $null = Invoke-WithTargetUserHive -TargetUserName 'Default' -ArgumentObject $removeSetupEntry -ScriptBlock {
                param($operation)
                Invoke-RegistryOperation -Operation $operation -RegFilePath '<dynamic>'
            }
        }
        catch {
            Write-Warning "Unable to prevent Windows from installing OneDrive for new accounts: $_"
            $outcome.Failed = $true
        }
    }
    return $outcome
}
