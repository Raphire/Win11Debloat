<#
    .SYNOPSIS
    Removes one or more Windows app packages based on the target scope.

    .PARAMETER appsList
    An array of app package identifiers to remove (e.g. 'Microsoft.BingNews').

    .PARAMETER targetUser
    Target scope: "AllUsers", "CurrentUser", or a specific username. Defaults to the
    selected app-removal target.

    .EXAMPLE
    Remove-SelectedApps @('Microsoft.BingNews', 'Microsoft.BingWeather')

    .EXAMPLE
    Remove-SelectedApps -appsList (Generate-AppsList)

    .OUTPUTS
    System.Boolean. $true when all removals can be confirmed; otherwise $false.
#>
function Remove-SelectedApps {
    param (
        $appslist,
        [string]$targetUser = (Get-TargetUserForAppRemoval)
    )

    # Handle each ID once. A repeated ID could be scheduled on the second attempt and still be
    # reported as failed, or offered for forced removal, because of the first.
    $seenIds = @{}
    $appsList = @(foreach ($app in $appsList) {
        if (-not $seenIds.ContainsKey([string]$app)) {
            $seenIds[[string]$app] = $true
            $app
        }
    })

    if ($script:Params.ContainsKey("WhatIf")) {
        foreach ($app in $appslist) {
            Write-Host "[WhatIf] Remove App Package: $app" -ForegroundColor Cyan
        }

        return $true
    }

    $appCount = @($appsList).Count
    # Report progress per app, because an app can have several IDs
    $uniqueAppCount = @(Get-UniqueAppIds $appsList).Count
    $startedApps = @{}

    $unverifiedRemovals = @()
    $batchIssues = @{}
    if ($null -eq $script:AppRemovalIssues) { $script:AppRemovalIssues = @{} }
    if (-not $script:WingetDeferredRemovals) { $script:WingetDeferredRemovals = @{} }

    # Most apps in a long list are usually not installed. Look up all packages once, so Remove-AppxApp can skip those.
    $script:AppxRemovalPackageNames = if ($appCount -gt 5) { Get-AppxRemovalPackageNames -targetUser $targetUser } else { $null }

    try {
        Foreach ($app in $appsList) {
            if ($script:CancelRequested) { return $false }

            $startedApps[(Get-PrimaryAppId $app)] = $true

            if ($script:ApplySubStepCallback -and $uniqueAppCount -gt 1) {
                & $script:ApplySubStepCallback (Get-Translation -Key 'RemovingAppsSubStep' -FormatArgs @($startedApps.Count, $uniqueAppCount)) $startedApps.Count $uniqueAppCount
            }

            if ($script:WingetDeferredRemovals.ContainsKey($app)) {
                Write-Host "Skipping $app because its uninstall is already scheduled."
                continue
            }

            Write-Host "Removing $app"
            # Only replace an earlier result when the retry actually starts.
            $script:AppRemovalIssues.Remove($app)
            $batchIssues[$app] = 'Failed'

            $removalFunction = Get-AppRemovalFunction $app
            if (-not $removalFunction) { continue }

            # The outcome is the last value, so stray output from the function is ignored.
            $outcome = & $removalFunction -app $app -targetUser $targetUser | Select-Object -Last 1
            if (-not $outcome) { continue }
            if ($outcome.NeedsWinGetVerification) {
                $unverifiedRemovals += $outcome
                if (-not $outcome.Failed -and -not $outcome.CommandFailed) {
                    $batchIssues[$app] = 'Unverified'
                }
            }
            elseif (-not $outcome.Failed) {
                $batchIssues.Remove($app)
            }
        }

        if ($script:CancelRequested) {
            return $false
        }

        # Check once, after all removals, whether any of these apps are still installed.
        if ($unverifiedRemovals.Count -gt 0) {
            $postRemovalList = $null
            if ($script:WingetInstalled) {
                Write-Host "Verifying app removal via WinGet..."
                $postRemovalList = Get-WingetInstalledApps -TimeOut 30 -NonBlocking
            }
            $fallbackResults = @{}

            # Without an inventory the command results above stand.
            if ($null -ne $postRemovalList) {
                foreach ($removal in $unverifiedRemovals) {
                    if (-not ($removal.InstalledIds | Where-Object { Test-AppInWingetList -appId $_ -InstalledList $postRemovalList })) {
                        # A shortened ID can hide the app, so the command result stands in that case.
                        $mayBeShortened = $removal.InstalledIds | Where-Object { Test-AppInShortenedWingetId -appId $_ -InstalledList $postRemovalList }
                        if (-not $removal.Failed -and -not $removal.AbsenceInconclusive -and -not $mayBeShortened) { $batchIssues.Remove($removal.AppId) }
                        continue
                    }

                    $batchIssues[$removal.AppId] = 'Failed'
                    Write-Host "Unable to uninstall $($removal.DisplayName) via WinGet" -ForegroundColor Red

                    # Package IDs of the same app share a fallback, so run it only once.
                    $fallback = $removal.FallbackFunction
                    if ($fallback) {
                        if (-not $fallbackResults.ContainsKey($fallback)) { $fallbackResults[$fallback] = & $fallback | Select-Object -Last 1 }
                        if ($fallbackResults[$fallback] -and -not $removal.Failed) { $batchIssues.Remove($removal.AppId) }
                    }
                }
            }
        }

        return ($batchIssues.Count -eq 0)
    }
    finally {
        # Preserve completed work even if a later command or verification throws.
        foreach ($id in $batchIssues.Keys) { $script:AppRemovalIssues[$id] = $batchIssues[$id] }
        $script:AppRemovalFailures += $batchIssues.Count

        # The installed-package list is cached for the session, and an app that was
        # just removed is no longer installed. This runs for every exit path,
        # including a cancellation that happens after some apps were removed, so the
        # next apps-tab refresh enumerates again instead of listing the removed app.
        Reset-InstalledAppxNameCache
        $script:AppxRemovalPackageNames = $null
    }
}

<#
    .SYNOPSIS
    Lists the packages that Remove-AppxApp would find for an app-removal target.

    .PARAMETER targetUser
    The same target that is passed to Remove-AppxApp.

    .OUTPUTS
    System.String[]. Installed package names and, for all users, provisioned package names.
    $null when a lookup failed or found nothing, so that no app is skipped.
#>
function Get-AppxRemovalPackageNames {
    param([string]$targetUser)

    try {
        return (Invoke-NonBlocking -ScriptBlock {
            param($target)
            $getPackageParams = @{ ErrorAction = 'Stop' }
            if ($target -eq 'AllUsers') {
                $getPackageParams.AllUsers = $true
                (Get-AppxProvisionedPackage -Online -ErrorAction Stop).PackageName
            }
            elseif ($target -ne 'CurrentUser') {
                $userAccount = New-Object System.Security.Principal.NTAccount($target)
                $getPackageParams.User = $userAccount.Translate([System.Security.Principal.SecurityIdentifier]).Value
            }
            (Get-AppxPackage @getPackageParams).Name
        } -ArgumentList $targetUser)
    }
    catch {
        Write-Verbose "Unable to look up all packages at once, checking each app separately: $_"
        return $null
    }
}

<#
    .SYNOPSIS
    Creates the result that every app removal function returns to Remove-SelectedApps.

    .PARAMETER AppId
    The package identifier that was removed.

    .PARAMETER Failed
    The removal is known to have failed, regardless of any later verification.

    .PARAMETER NeedsWinGetVerification
    Remove-SelectedApps must check the WinGet app list before treating the app as removed.

    .PARAMETER CommandFailed
    The command reported an error that matters only if verification is unavailable.

    .PARAMETER AbsenceInconclusive
    The app can still be installed when the WinGet app list does not contain it, so the command
    result stands in that case.

    .OUTPUTS
    PSCustomObject. A removal function may also set InstalledIds, the IDs that show in the WinGet app
    list that the app is still installed, DisplayName, the name used in that case, and
    FallbackFunction, a function to run in that case. The fallback returns $true when it removed the app.
#>
function New-AppRemovalOutcome {
    param(
        [string]$AppId,
        [bool]$Failed,
        [bool]$NeedsWinGetVerification,
        [bool]$CommandFailed,
        [bool]$AbsenceInconclusive
    )

    return [PSCustomObject]@{
        AppId = $AppId
        Failed = $Failed
        NeedsWinGetVerification = $NeedsWinGetVerification
        CommandFailed = $CommandFailed
        AbsenceInconclusive = $AbsenceInconclusive
        InstalledIds = @($AppId)
        DisplayName = $AppId
        FallbackFunction = $null
    }
}

<#
    .SYNOPSIS
    Uninstalls an app via WinGet and/or schedules its removal.

    .DESCRIPTION
    WinGet can only uninstall for the account that runs it. The uninstall is scheduled for the next
    sign-in of the targeted users when another user is targeted, when WinGet refuses to uninstall a
    user-scope app as administrator, and when -User or -Sysprep is used.
    Nothing is scheduled when the run was cancelled during the uninstall.

    .PARAMETER app
    The WinGet package ID to uninstall (e.g. 'Microsoft.BingNews').

    .PARAMETER TimeoutSeconds
    Maximum time to allow the foreground WinGet uninstall to run. Defaults
    to 120 seconds.

    .PARAMETER DeferredOperations
    Extra registry operations for each profile when the uninstall is deferred.

    .PARAMETER SkipScheduling
    Skip the sign-in uninstall when another ID handles it for the same installation.

    .PARAMETER targetUser
    Target scope: "AllUsers", "CurrentUser", or a specific username. Defaults to the
    selected app-removal target.

    .OUTPUTS
    PSCustomObject. See New-AppRemovalOutcome. Failed is set when required RunOnce scheduling
    failed, or when the uninstall command threw while -User or -Sysprep is used. The app needs
    verification unless its uninstall was deferred or another user is targeted.
#>
function Remove-WinGetApp {
    param(
        [string]$app,
        [int]$TimeoutSeconds = 120,
        [object[]]$DeferredOperations = @(),
        [switch]$SkipScheduling,
        [string]$targetUser = (Get-TargetUserForAppRemoval)
    )

    $runOnceTarget = Get-RunOnceWingetTarget -targetUser $targetUser
    $targetsOtherProfile = $runOnceTarget.IsOtherUser -or $script:Params.ContainsKey('User') -or $script:Params.ContainsKey('Sysprep')

    if (-not $script:WingetInstalled -and -not $targetsOtherProfile) {
        Write-Error "WinGet is either not installed or is outdated; $app could not be removed"
        return (New-AppRemovalOutcome -AppId $app -NeedsWinGetVerification $true -CommandFailed $true)
    }

    $uninstallCommandSucceeded = $true
    $exitCode = $null
    $userScopeBlocked = $false
    $sourceFailed = $false
    $isStoreApp = $app -match '^(9[0-9A-Z]{11}|XP[0-9A-Z]{12})$'
    if ($script:WingetInstalled -and -not $runOnceTarget.IsOtherUser) {
        try {
            $uninstallResult = Invoke-NonBlocking -ScriptBlock {
                param($appId)
                $output = @(& winget uninstall --accept-source-agreements --disable-interactivity --id $appId 2>&1)
                return [PSCustomObject]@{
                    ExitCode = $LASTEXITCODE
                    Output = $output
                }
            } -ArgumentList $app -TimeoutSeconds $TimeoutSeconds
            Write-WinGetUninstallOutput -Output $(if ($uninstallResult) { $uninstallResult.Output } else { $null })
            $exitCode = if ($uninstallResult) { $uninstallResult.ExitCode } else { 'unknown' }
            Write-Verbose "WinGet uninstall for $app returned exit code $exitCode."

            # WinGet reports APPINSTALLER_CLI_ERROR_ADMIN_CONTEXT_ACTION_PROHIBITED (0x8A15007D).
            # Keep the English message check as a fallback for clients that don't return the specific code.
            $userScopeBlocked = ([string]$exitCode -eq '-1978335107') -or ([string]$exitCode -match '^0x0?8A15007D$') -or
                @($uninstallResult.Output) -match 'package installed for user scope cannot be uninstalled when running with administrator privileges'

            # WinGet reports every uninstaller exit code except 0 as a failure, also the ones that mean success for Edge
            # and Copilot: APPINSTALLER_CLI_ERROR_EXEC_UNINSTALL_COMMAND_FAILED (0x8A150030). Its message is translated,
            # but always ends with the exit code of the uninstaller.
            if ($exitCode -eq -1978335184 -and "$(@($uninstallResult.Output) -match ':\s*\d+\s*$' | Select-Object -Last 1)" -match '(\d+)\s*$' -and
                (Test-ChromiumUninstallSuccess $Matches[1])) { $exitCode = 0 }

            # When WinGet cannot search a source, it only prints a warning and does not find the app.
            # The warning ends with the name of the source in every language. Only local IDs contain a
            # backslash, and WinGet finds those without a source.
            $sourceName = if ($isStoreApp) { 'msstore' } else { 'winget' }
            $sourceFailed = $app -notlike '*\*' -and [bool](@($uninstallResult.Output) -match "\W$sourceName\W?\s*$")
        }
        catch {
            $uninstallCommandSucceeded = $false
            if ($_.Exception.Message -like 'Operation timed out after *') {
                Write-Error "WinGet uninstall for $app did not complete within $TimeoutSeconds seconds: $_"
            }
            else {
                Write-Verbose "WinGet uninstall for $app failed: $_"
            }
        }
    }

    # APPINSTALLER_CLI_ERROR_NO_APPLICATIONS_FOUND (0x8A150014)
    $notFound = $exitCode -eq -1978335212

    $deferred = $false
    $scheduleSucceeded = $true
    if (-not $SkipScheduling -and -not $script:CancelRequested -and ($userScopeBlocked -or $targetsOtherProfile)) {
        if (-not $userScopeBlocked) {
            $targetDescription = if ($runOnceTarget.AllUsers) { 'all users' } else { "user $($runOnceTarget.UserName)" }
            Write-Host "Adding RunOnce uninstall for $app for $targetDescription..."
        }

        try {
            $scheduleSucceeded = Set-RunOnceWingetTask -appId $app -Target $runOnceTarget -DeferredOperations $DeferredOperations
        }
        catch {
            $scheduleSucceeded = $false
            Write-Warning "Failed to schedule the uninstall of ${app}: $_"
        }

        if ($scheduleSucceeded) {
            $deferred = $true
            if (-not $script:WingetDeferredRemovals) { $script:WingetDeferredRemovals = @{} }
            $script:WingetDeferredRemovals[$app] = $targetUser

            if ($userScopeBlocked -and $runOnceTarget.AllUsers) {
                Write-Host (Get-Translation -Key 'WingetAllUsersUninstallDeferred' -FormatArgs @($app)) -ForegroundColor Yellow
            }
            elseif ($userScopeBlocked) {
                Write-Host (Get-Translation -Key 'WingetUserScopeUninstallDeferred' -FormatArgs @($app, $runOnceTarget.UserName)) -ForegroundColor Yellow
            }
        }
    }

    $failed = -not $scheduleSucceeded -or ($targetsOtherProfile -and -not $uninstallCommandSucceeded)
    $commandFailed = -not $uninstallCommandSucceeded -or -not ($exitCode -eq 0 -or $notFound)
    # The app list has the Store ID of an app only when WinGet installed it, so it cannot make up for a failed command.
    $absenceInconclusive = $exitCode -ne 0 -and ($sourceFailed -or ($isStoreApp -and $commandFailed))
    # The app list of this account says nothing about another user.
    $needsVerification = -not $deferred -and -not $runOnceTarget.IsOtherUser
    return (New-AppRemovalOutcome -AppId $app -Failed $failed -NeedsWinGetVerification $needsVerification -CommandFailed $commandFailed -AbsenceInconclusive $absenceInconclusive)
}

<#
    .SYNOPSIS
    Writes captured WinGet uninstall output to the verbose stream.

    .OUTPUTS
    None.
#>
function Write-WinGetUninstallOutput {
    param(
        [object[]]$Output
    )

    foreach ($line in @($Output)) {
        if ($null -eq $line) { continue }

        $lineText = if ($line -is [System.Management.Automation.ErrorRecord]) { $line.Exception.Message } else { $line.ToString() }
        if ([string]::IsNullOrWhiteSpace($lineText)) { continue }

        Write-Verbose $lineText
    }
}

<#
    .SYNOPSIS
    Removes an app via Remove-AppxPackage / Remove-ProvisionedAppxPackage.

    .DESCRIPTION
    Removes every package with the ID as a whole word in its name. Refuses a blank ID and an ID with
    wildcard characters.

    During a batch with a package list from Get-AppxRemovalPackageNames, an app that is not in that
    list counts as removed without another lookup. That list covers the same app-removal target.

    .PARAMETER app
    The package identifier to remove (e.g. 'Clipchamp.Clipchamp').

    .PARAMETER targetUser
    Target scope: "AllUsers", "CurrentUser", or a specific username. Defaults to the
    selected app-removal target.

    .OUTPUTS
    PSCustomObject. See New-AppRemovalOutcome. Never needs WinGet verification.
#>
function Remove-AppxApp {
    param(
        [string]$app,
        [string]$targetUser = (Get-TargetUserForAppRemoval)
    )

    # The ID is searched as '*ID*', so a blank or wildcard ID would remove every package.
    if ([string]::IsNullOrWhiteSpace($app) -or [WildcardPattern]::ContainsWildcardCharacters($app)) {
        Write-Error "Unable to remove '$app' via Appx: the app ID is blank or contains wildcard characters."
        return (New-AppRemovalOutcome -AppId $app -Failed $true)
    }

    $idPattern = Get-AppIdPattern $app
    if ($script:AppxRemovalPackageNames -and -not ($script:AppxRemovalPackageNames -match $idPattern)) {
        return (New-AppRemovalOutcome -AppId $app)
    }

    $isWindows10 = $script:WinVersion -ge 10240 -and $script:WinVersion -lt 22000

    try {
        $removalResult = Invoke-NonBlocking -ScriptBlock {
            param($appId, $idPattern, $target, $isWindows10)

            $removalErrors = @()
            $ignoredRemovalMessages = [System.Collections.Generic.List[string]]::new()
            $verificationWarnings = [System.Collections.Generic.List[string]]::new()
            $getPackageParams = @{ Name = "*$appId*"; ErrorAction = 'Continue'; ErrorVariable = '+removalErrors' }
            $removePackageParams = @{ ErrorAction = 'Stop' }

            # Windows 10 can report file-not-found after successfully removing an Appx package.
            # Suppress it only after confirming the exact package is absent in the same scope.
            function Test-IgnorableAppxRemovalError {
                param($RemovalError, [string]$PackageName, [switch]$Provisioned)
                if (-not ($isWindows10 -and ($RemovalError.Exception.HResult -eq -2147024894 -or
                    $RemovalError.ToString() -match '\b0x80070002\b'))) {
                    return $false
                }

                try {
                    if ($Provisioned) {
                        $remainingPackages = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop |
                            Where-Object { $_.PackageName -eq $PackageName })
                    }
                    else {
                        $verificationParams = $getPackageParams.Clone()
                        $verificationParams.Remove('ErrorVariable')
                        $verificationParams.ErrorAction = 'Stop'
                        $remainingPackages = @(Get-AppxPackage @verificationParams |
                            Where-Object { $_.PackageFullName -eq $PackageName })
                    }
                    return ($remainingPackages.Count -eq 0)
                }
                catch {
                    # An unsuccessful query cannot confirm removal; preserve the original error.
                    $verificationWarnings.Add("Unable to verify removal of $PackageName (target: $target, provisioned: $Provisioned): $_")
                    return $false
                }
            }

            switch ($target) {
                'AllUsers' {
                    $getPackageParams.AllUsers = $true
                    $removePackageParams.AllUsers = $true
                }
                'CurrentUser' { }
                default {
                    $userAccount = New-Object System.Security.Principal.NTAccount($target)
                    $userSid = $userAccount.Translate([System.Security.Principal.SecurityIdentifier]).Value
                    $getPackageParams.User = $userSid
                    $removePackageParams.User = $userSid
                }
            }

            # The name search also finds other apps that contain the ID, such as preview versions.
            foreach ($package in @(Get-AppxPackage @getPackageParams | Where-Object { $_.PackageFullName -match $idPattern })) {
                $removePackageParams.Package = $package.PackageFullName
                try {
                    $null = Remove-AppxPackage @removePackageParams
                }
                catch {
                    if (Test-IgnorableAppxRemovalError $_ -PackageName $package.PackageFullName) {
                        $ignoredRemovalMessages.Add("Windows 10 Appx removal reported error 0x80070002 for $($package.PackageFullName), but the removal succeeded.")
                    }
                    else {
                        Write-Error -ErrorRecord $_ -ErrorAction Continue -ErrorVariable +removalErrors
                    }
                }
            }

            if ($target -eq 'AllUsers') {
                $provisionedPackages = @(Get-AppxProvisionedPackage -Online -ErrorAction Continue -ErrorVariable +removalErrors | Where-Object { $_.PackageName -match $idPattern })
                foreach ($package in $provisionedPackages) {
                    try {
                        $null = Remove-ProvisionedAppxPackage -Online -AllUsers -PackageName $package.PackageName -ErrorAction Stop
                    }
                    catch {
                        if (Test-IgnorableAppxRemovalError $_ -PackageName $package.PackageName -Provisioned) {
                            $ignoredRemovalMessages.Add("Windows 10 Appx removal reported error 0x80070002 for $($package.PackageName), but the removal succeeded.")
                        }
                        else {
                            Write-Error -ErrorRecord $_ -ErrorAction Continue -ErrorVariable +removalErrors
                        }
                    }
                }
            }

            return [PSCustomObject]@{
                Success = ($removalErrors.Count -eq 0)
                IgnoredRemovalMessages = $ignoredRemovalMessages.ToArray()
                VerificationWarnings = $verificationWarnings.ToArray()
            }
        } -ArgumentList @($app, $idPattern, $targetUser, $isWindows10)
    }
    catch {
        Write-Error "Unable to remove $app via Appx: $_"
        return (New-AppRemovalOutcome -AppId $app -Failed $true)
    }

    # Write in the caller's runspace so the active transcript captures these messages in GUI mode too.
    foreach ($message in @($removalResult.IgnoredRemovalMessages)) {
        if ($message) { Write-Host $message }
    }
    foreach ($message in @($removalResult.VerificationWarnings)) {
        if ($message) { Write-Warning $message }
    }

    return (New-AppRemovalOutcome -AppId $app -Failed (-not ($removalResult -and $removalResult.Success)))
}

<#
    .SYNOPSIS
    Lists the only functions that Apps.json may name in RemovalFunction.

    .DESCRIPTION
    Each one accepts the package identifier as -app and the target scope as -targetUser, and returns a New-AppRemovalOutcome result.
#>
function Get-AppRemovalFunctionNames {
    return @(
        'Remove-AppxApp'
        'Remove-WinGetApp'
        'Remove-OneDrive'
        'Remove-Edge'
        'Remove-Copilot'
    )
}

<#
    .SYNOPSIS
    Returns the name of the function that removes an app.

    .DESCRIPTION
    Parses Apps.json once (cached in script scope) to build a lookup of
    AppId -> RemovalFunction. IDs that are not in the catalog use Remove-AppxApp.

    .PARAMETER appId
    The package identifier (e.g. 'Clipchamp.Clipchamp').

    .OUTPUTS
    System.String. $null, with a warning, when a catalog entry has no supported RemovalFunction.
#>
function Get-AppRemovalFunction {
    param([string]$appId)

    if (-not $script:AppRemovalFunctionCache) {
        $script:AppRemovalFunctionCache = @{}
        $script:AppRemovalAliases = @{}
        try {
            if (Test-Path $script:AppsListFilePath) {
                $appsJson = Get-Content -Path $script:AppsListFilePath -Raw -Encoding UTF8 | ConvertFrom-Json
                foreach ($appData in $appsJson.Apps) {
                    $primaryId = $null
                    foreach ($id in @($appData.AppId)) {
                        if ($id -isnot [string]) { continue }
                        $normalizedId = $id.Trim()
                        if (-not [string]::IsNullOrWhiteSpace($normalizedId)) {
                            $script:AppRemovalFunctionCache[$normalizedId] = [string]$appData.RemovalFunction
                            if (-not $primaryId) { $primaryId = $normalizedId }
                            else { $script:AppRemovalAliases[$normalizedId] = $primaryId }
                        }
                    }
                }
            }
        }
        catch {
            Write-Warning "Failed to load app removal functions from '$script:AppsListFilePath'. Defaulting unknown apps to Remove-AppxApp. Error: $_"
        }
    }

    if (-not $script:AppRemovalFunctionCache.ContainsKey($appId)) {
        return 'Remove-AppxApp'
    }

    $removalFunction = $script:AppRemovalFunctionCache[$appId]
    if ((Get-AppRemovalFunctionNames) -notcontains $removalFunction) {
        Write-Warning "Unable to remove ${appId}: Apps.json names an unsupported RemovalFunction '$removalFunction'."
        return $null
    }
    return $removalFunction
}

<#
    .SYNOPSIS
    Resolves for which user a WinGet uninstall has to run.

    .PARAMETER targetUser
    Target scope: "AllUsers", "CurrentUser", or a specific username. Defaults to the
    selected app-removal target.

    .OUTPUTS
    System.Management.Automation.PSCustomObject. AllUsers (Boolean) is set when all
    users are targeted. Otherwise UserName (String) is the target account, and IsOtherUser
    (Boolean) tells whether that is another account than the one running this script.
#>
function Get-RunOnceWingetTarget {
    param([string]$targetUser = (Get-TargetUserForAppRemoval))

    $namesUser = $targetUser -notin 'AllUsers', 'CurrentUser'
    return [PSCustomObject]@{
        AllUsers = $targetUser -eq 'AllUsers'
        UserName = if ($namesUser) { $targetUser } else { Get-UserName }
        IsOtherUser = $namesUser -and (Resolve-UserSid -UserName $targetUser) -ne [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    }
}

<#
    .SYNOPSIS
    Returns the profile targets for deferred AllUsers WinGet uninstall tasks.

    .DESCRIPTION
    Lists resolvable accounts with non-special profiles containing NTUSER.DAT.
    Includes Default so the task also applies to profiles created later.
    Profiles that cannot be read or whose SIDs cannot be resolved are skipped with a
    warning and mark the result incomplete.

    .OUTPUTS
    System.Management.Automation.PSCustomObject. UserNames contains account names
    and Default. Success is false if enumeration, reading a profile or any SID translation fails.
#>
function Get-RunOnceWingetTargetUserNames {
    $targetUsers = New-Object 'System.Collections.Generic.List[string]'
    $seenSids = @{}
    $allSucceeded = $true

    try {
        foreach ($userProfile in @(Get-CimInstance -ClassName Win32_UserProfile -ErrorAction Stop)) {
            if ($userProfile.Special -or [string]::IsNullOrWhiteSpace([string]$userProfile.SID) -or
                [string]::IsNullOrWhiteSpace([string]$userProfile.LocalPath)) {
                continue
            }

            $sid = [string]$userProfile.SID
            if ($seenSids.ContainsKey($sid)) { continue }

            try {
                # Stop on errors, so that a profile that cannot be read is not skipped silently.
                if (-not (Test-Path -LiteralPath (Join-Path $userProfile.LocalPath 'NTUSER.DAT') -ErrorAction Stop)) { continue }
                $accountName = ([System.Security.Principal.SecurityIdentifier]$sid).Translate(
                    [System.Security.Principal.NTAccount]
                ).Value
            }
            catch {
                $allSucceeded = $false
                Write-Warning "The deferred AllUsers WinGet uninstall may be incomplete: unable to read the profile or resolve the account name for SID '$sid'. This profile will not be scheduled. $_"
                continue
            }

            $seenSids[$sid] = $true
            $targetUsers.Add($accountName)
        }
    }
    catch {
        Write-Error "Unable to enumerate user profiles for deferred WinGet uninstall: $_"
        return [PSCustomObject]@{ UserNames = @(); Success = $false }
    }

    # RunOnce values in the Default profile are copied into profiles created later.
    $targetUsers.Add('Default')
    return [PSCustomObject]@{ UserNames = @($targetUsers); Success = $allSucceeded }
}

<#
    .SYNOPSIS
    Dynamically sets RunOnce registry keys to schedule a winget uninstall.

    .DESCRIPTION
    Writes through Invoke-WithTargetUserHive,
    which handles hive loading and HKEY_USERS\Default → SID remapping.
    Used instead of static .reg files to avoid file dependency for each WinGet app.

    Invokes winget.exe directly with a quoted app ID, without a shell wrapper.
    Escapes embedded quotes and trailing backslashes for native argument parsing,
    and rejects commands exceeding RunOnce's 260-character limit.

    .PARAMETER appId
    The winget package ID to schedule for uninstall (e.g. 'XP9CXNGPPJ97XX').

    .PARAMETER Target
    Resolved RunOnce target from Get-RunOnceWingetTarget.

    .PARAMETER DeferredOperations
    Extra registry operations to run in each target profile before the RunOnce value is set.
    Every operation is attempted, even when another one fails.
#>
function Set-RunOnceWingetTask {
    param(
        [string]$appId,
        [PSCustomObject]$Target,
        [object[]]$DeferredOperations = @()
    )

    if ($null -eq $Target) { $Target = Get-RunOnceWingetTarget }

    $allSucceeded = $true
    $targetUserNames = if ($Target.AllUsers) {
        $profileTargets = Get-RunOnceWingetTargetUserNames
        $allSucceeded = $profileTargets.Success
        @($profileTargets.UserNames)
    }
    else {
        @($Target.UserName)
    }
    if ($targetUserNames.Count -eq 0) { return $false }

    # Sanitize appId for use in registry value names (backslashes are path separators)
    $safeAppId = $appId.Replace('\', '_')

    $taskName = "Uninstall_$safeAppId"

    # Preserve the ID as one native argument. No cmd.exe or PowerShell interprets its contents.
    $escapedAppId = $appId -replace '(\\*)"', '$1$1\"'
    $escapedAppId = $escapedAppId -replace '(\\+)$', '$1$1'
    $wingetCommand = "winget.exe uninstall --accept-source-agreements --disable-interactivity --id `"$escapedAppId`""
    if ($wingetCommand.Length -gt 260) {
        Write-Error "Failed to schedule uninstall task for $($appId): the RunOnce command exceeds 260 characters."
        return $false
    }

    $operations = $DeferredOperations + [PSCustomObject]@{
        KeyPath       = 'HKEY_USERS\Default\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'
        ValueName     = $taskName
        ValueType     = 'String'
        ValueData     = $wingetCommand
        OperationType = 'SetValue'
    }

    foreach ($targetUserName in $targetUserNames) {
        try {
            Invoke-WithTargetUserHive -TargetUserName $targetUserName -ScriptBlock {
                param($ops)
                $failures = @()
                foreach ($op in $ops) {
                    try {
                        Invoke-RegistryOperation -Operation $op -RegFilePath '<dynamic>'
                    }
                    catch {
                        $failures += "$($op.OperationType) '$($op.ValueName)': $_"
                    }
                }
                if ($failures.Count) { throw ($failures -join '; ') }
            } -ArgumentObject $operations
        }
        catch {
            Write-Error "Failed to prepare deferred uninstall of $($appId) for '$targetUserName': $_"
            $allSucceeded = $false
        }
    }

    return $allSucceeded
}
