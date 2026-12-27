<#
    .SYNOPSIS
        Prints a summary of all pending changes to the console for the user to review.

    .DESCRIPTION
        Iterates over every non-control parameter in $script:Params and emits a
        human-readable line for each change that will be applied. For the
        'RemoveApps' parameter the removal scope and the list of targeted app names
        are displayed inline. Feature labels are resolved from the language catalogs when available;
        otherwise the raw parameter name is used as a fallback.

        Tweaks that this Windows build does not support are left out. Apps that the selected
        tweaks remove for all users are listed on their own line instead of with 'RemoveApps'.

        After printing the summary the function pauses until the user presses
        Enter, giving them an opportunity to review and cancel via Ctrl+C.
        When there is nothing to apply, the script exits instead.
#>
function Write-PendingChanges {
    # Invoke-AllChanges skips tweaks that this Windows build does not support, so leave them out here too
    $currentBuild = Get-CurrentWindowsBuild
    $supportedIds = @($script:Params.Keys | Where-Object { Test-FeatureSupportedOnBuild -Feature $script:Features[$_] -Build $currentBuild })

    # Same rule and exit code as the check at the end of Win11Debloat.ps1
    if (-not ($supportedIds | Where-Object { $_ -ne 'Apps' -and $script:ControlParams -notcontains $_ })) {
        $skippedIds = @($script:Params.Keys | Where-Object { $supportedIds -notcontains $_ })
        if ($skippedIds) {
            Write-Warning "Skipping changes that are not supported on this version of Windows: $($skippedIds -join ', ')"
        }
        Write-Output "There are no changes to apply."
        Wait-ForKeyPress -ExitCode 1
    }

    Write-Output "Win11Debloat will make the following changes:"

    if ($script:Params['CreateRestorePoint']) {
        Write-Output "- $(Get-Translation -Key 'CreateRestorePoint' -Field 'Label' -Section 'Features')"
    }

    foreach ($parameterName in $supportedIds) {
        if ($script:ControlParams -contains $parameterName) {
            continue
        }

        # Print parameter description
        switch ($parameterName) {
            'Apps' {
                continue
            }
            'CreateRestorePoint' {
                continue
            }
            'RemoveApps' {
                $appsList = Generate-AppsList

                if ($appsList.Count -eq 0) {
                    Write-Host "No valid apps were selected for removal" -ForegroundColor Yellow
                    Write-Output ""
                    continue
                }

                # The summary below lists the apps that the selected tweaks remove for all users
                $appIds = @(Get-UniqueAppIds (Get-UserScopedAppIds -AppIds $appsList -FeatureIds $supportedIds))
                if ($appIds.Count -eq 0) { continue }

                $appNames = $appIds | ForEach-Object { Get-Translation -Section Apps -Key $_ -Field FriendlyName }
                Write-Output "- Remove $($appIds.Count) $(if ($appIds.Count -eq 1) { 'app' } else { 'apps' }) for $(Get-FriendlyTargetUserName):"
                Write-Host ($appNames -join ', ') -ForegroundColor DarkGray
                continue
            }
            default {
                $message = Get-Translation -Key $parameterName -Field 'Label' -Section 'Features'
                Write-Output "- $message"
                continue
            }
        }
    }

    $summary = Get-TweakAppRemovalSummary -FeatureIds $supportedIds
    if ($summary) { Write-Output "- $summary" }

    Write-Output ""
    Write-Output ""
    Write-Output "Press enter to execute the script or press CTRL+C to quit..."
    Read-Host | Out-Null
}
