<#
    .SYNOPSIS
        Uninstalls Microsoft Copilot: the Store package via Appx, the desktop version via WinGet.

    .DESCRIPTION
        Windows replaces the preinstalled Store package with a desktop version by itself. WinGet finds
        the desktop version by its Store ID only while it can reach the msstore source, and by its local
        ID always. That is why Apps.json has an ID for each, and a direct removal tries all of them.

        Both WinGet IDs remove the same installation, so only the local ID reports a result for it. Only
        that ID is scheduled for a sign-in too: Windows runs all scheduled uninstalls at the same time, so
        a second one would only show a second admin prompt.

    .PARAMETER app
        One of the Copilot package IDs from Apps.json.

    .PARAMETER targetUser
        See Remove-WinGetApp. The desktop version is installed for the whole PC.

    .OUTPUTS
        PSCustomObject. See New-AppRemovalOutcome.
#>
function Remove-Copilot {
    param(
        [string]$app,
        [string]$targetUser = (Get-TargetUserForAppRemoval)
    )

    if ($app -eq 'Microsoft.Copilot') {
        return (Remove-AppxApp -app $app -targetUser $targetUser)
    }

    $storeId = 'XP9CXNGPPJ97XX'
    if ($app -eq $storeId) {
        if ($script:WingetInstalled) { $null = Remove-WinGetApp -app $app -targetUser $targetUser -Scheduling Never }
        return (New-AppRemovalOutcome -AppId $app)
    }

    # The outcome is the last value, so stray output cannot get in the way of changing it.
    $outcome = Remove-WinGetApp -app $app -targetUser $targetUser -Scheduling IfNeeded | Select-Object -Last 1
    $outcome.DisplayName = 'Microsoft Copilot'
    # WinGet lists the desktop version by its Store ID when it installed that version itself.
    $outcome.InstalledIds = @($storeId, $app)
    return $outcome
}
