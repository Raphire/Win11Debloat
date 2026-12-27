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

        When WinGet is missing, a direct removal of the desktop version only fails if its uninstall
        entry exists or cannot be checked.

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
        if ($script:WingetInstalled) { $null = Remove-WinGetApp -app $app -targetUser $targetUser -SkipScheduling }
        return (New-AppRemovalOutcome -AppId $app)
    }

    # The default selection includes the desktop ID even on PCs without desktop Copilot.
    # Its ARP ID names the machine-wide 32-bit uninstall key. Only skip a confirmed absence.
    if (-not $script:WingetInstalled -and -not $script:Params.ContainsKey('User') -and
        -not $script:Params.ContainsKey('Sysprep') -and -not (Get-RunOnceWingetTarget -targetUser $targetUser).IsOtherUser) {
        $software = if ([Environment]::Is64BitProcess) { 'SOFTWARE\WOW6432Node' } else { 'SOFTWARE' }
        try {
            $null = Get-Item -LiteralPath "HKLM:\$software\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Copilot" -ErrorAction Stop
        }
        catch [System.Management.Automation.ItemNotFoundException] {
            return (New-AppRemovalOutcome -AppId $app)
        }
        catch {
            Write-Verbose "Could not check the desktop Copilot uninstall entry: $_"
        }
    }

    # The outcome is the last value, so stray output cannot get in the way of changing it.
    $outcome = Remove-WinGetApp -app $app -targetUser $targetUser | Select-Object -Last 1
    $outcome.DisplayName = 'Microsoft Copilot'
    # WinGet lists the desktop version by its Store ID when it installed that version itself.
    $outcome.InstalledIds = @($storeId, $app)
    return $outcome
}
