<#
    .SYNOPSIS
        Uninstalls Microsoft Edge via WinGet, with forced removal as the fallback.

    .DESCRIPTION
        Handles every Edge package ID in Apps.json. The fallback only runs when Edge is still
        installed after all WinGet uninstalls, and at most once per Remove-SelectedApps call.
        Does nothing when -ForceRemoveEdge is used, because that option removes Edge itself.

    .PARAMETER app
        The Edge WinGet package ID to uninstall (e.g. 'Microsoft.Edge').

    .PARAMETER targetUser
        See Remove-WinGetApp.

    .OUTPUTS
        PSCustomObject. See New-AppRemovalOutcome.
#>
function Remove-Edge {
    param(
        [string]$app,
        [string]$targetUser = (Get-TargetUserForAppRemoval)
    )

    # Edge is then removed and reported by that option, so it is not removed or reported here as well.
    if ($script:Params.ContainsKey('ForceRemoveEdge')) {
        Write-Host "Skipping WinGet for $app because -ForceRemoveEdge is used."
        return (New-AppRemovalOutcome -AppId $app)
    }

    # The outcome is the last value, so stray output cannot get in the way of changing it.
    $outcome = Remove-WinGetApp -app $app -targetUser $targetUser | Select-Object -Last 1
    $outcome.DisplayName = 'Microsoft Edge'
    $outcome.FallbackFunction = 'Request-EdgeForceRemove'
    # The check of Microsoft.Edge covers the Store ID too, which the app list does not have.
    if ($app -ne 'Microsoft.Edge') { $outcome.AbsenceInconclusive = $false }
    return $outcome
}

<#
    .SYNOPSIS
    Offers to forcefully remove Microsoft Edge when winget cannot uninstall it.

    .DESCRIPTION
    Only invoked after it has been confirmed that Edge is still present
    following all winget uninstall attempts. In GUI mode, displays a
    warning message box; in CLI mode, prompts via Read-Host. On
    confirmation, performs a force-remove of the Edge package.
    A silent CLI run is never prompted and only gets a warning.

    .OUTPUTS
    System.Boolean. $true when Edge is forcefully removed; otherwise $false.
#>
function Request-EdgeForceRemove {
    if ($script:GuiWindow) {
        $result = Show-MessageBox -Message (Get-Translation -Key 'ForceRemoveEdgeMessage') -Title (Get-Translation -Key 'ForceRemoveEdgeTitle') -Button 'YesNo' -Icon 'Warning'
        if ($result -eq 'Yes') {
            Write-Host ""
            return (Invoke-ForceRemoveEdge)
        }
    }
    elseif ($Silent) {
        Write-Warning "Microsoft Edge was not removed. Use -ForceRemoveEdge to forcefully uninstall it, this is NOT RECOMMENDED."
    }
    elseif ($(Read-Host -Prompt "Would you like to forcefully uninstall Microsoft Edge? NOT RECOMMENDED! (y/n)") -eq 'y') {
        Write-Host ""
        return (Invoke-ForceRemoveEdge)
    }

    return $false
}
