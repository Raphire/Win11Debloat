<#
    .SYNOPSIS
        Uninstalls OneDrive via WinGet.

    .DESCRIPTION
        When the uninstall is deferred, each target profile also loses the startup entries
        that install and start OneDrive at sign-in. When all users are targeted without
        deferring the uninstall, the setup entry is removed from the Default profile, so that new
        accounts do not get OneDrive either. The uninstall is then also scheduled for every other
        user that has OneDrive, because WinGet only uninstalls it for the account that runs it.
        Both also happen when the uninstall fails or WinGet is missing, but not when the run is
        cancelled. The current user is only scheduled when WinGet could not search its source.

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
    # OneDrive that starts at sign-in can install a pending update right after the scheduled uninstall.
    $removeStartupEntry = $removeSetupEntry.PSObject.Copy()
    $removeStartupEntry.ValueName = 'OneDrive'
    $deferredOperations = @($removeSetupEntry, $removeStartupEntry)

    # The outcome is the last value, so stray output cannot get in the way of changing it.
    $outcome = Remove-WinGetApp -app $app -targetUser $targetUser -DeferredOperations $deferredOperations | Select-Object -Last 1

    # A deferred uninstall needs no verification, and a failed one means that scheduling was tried.
    # Leave the other profiles alone when the run was cancelled during the direct uninstall.
    if (-not $script:CancelRequested -and $targetUser -eq 'AllUsers' -and $outcome.NeedsWinGetVerification -and -not $outcome.Failed) {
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
        # WinGet did not look for OneDrive when it could not search its source, so schedule the current user as well.
        if (-not (Set-OneDriveUninstallForProfiles -app $app -DeferredOperations $deferredOperations -IncludeCurrentUser:$outcome.AbsenceInconclusive)) { $outcome.Failed = $true }
    }
    return $outcome
}

<#
    .SYNOPSIS
        Schedules the OneDrive uninstall for every user that has OneDrive in their profile.

    .PARAMETER IncludeCurrentUser
        Also schedules it for the account that runs this script. By default only for other users.

    .OUTPUTS
        System.Boolean. $false when the profiles could not be checked, or when scheduling failed for one of these users.
#>
function Set-OneDriveUninstallForProfiles {
    param(
        [string]$app,
        [object[]]$DeferredOperations,
        [switch]$IncludeCurrentUser
    )

    $currentSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    try {
        $userProfiles = @(Get-CimInstance -ClassName Win32_UserProfile -Filter 'Special = FALSE' -ErrorAction Stop | Where-Object { $IncludeCurrentUser -or $_.SID -ne $currentSid })
    }
    catch {
        Write-Warning "Unable to check which users have OneDrive: $_"
        return $false
    }

    $succeeded = $true
    foreach ($userProfile in $userProfiles) {
        try {
            # Stop on errors, so that a profile that cannot be read is not mistaken for one without OneDrive.
            if (-not (Test-Path -LiteralPath "$($userProfile.LocalPath)\AppData\Local\Microsoft\OneDrive\OneDrive.exe" -ErrorAction Stop)) { continue }
            $userName = ([Security.Principal.SecurityIdentifier]$userProfile.SID).Translate([Security.Principal.NTAccount]).Value
            Write-Host "Adding RunOnce uninstall for $app for user $userName..."
            $target = [PSCustomObject]@{ AllUsers = $false; UserName = $userName }
            if (Set-RunOnceWingetTask -appId $app -Target $target -DeferredOperations $DeferredOperations) {
                # Unlike other values, this one means that the uninstall for the current user still has to be verified.
                $script:WingetDeferredRemovals[$app] = 'OtherUsers'
            }
            else { $succeeded = $false }
        }
        catch {
            Write-Warning "Unable to schedule the OneDrive uninstall for the profile '$($userProfile.LocalPath)': $_"
            $succeeded = $false
        }
    }
    return $succeeded
}
