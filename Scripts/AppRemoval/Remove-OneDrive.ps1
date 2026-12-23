<#
    .SYNOPSIS
        Uninstalls OneDrive via WinGet.

    .DESCRIPTION
        When the uninstall is deferred, each target profile also loses the startup entry
        that would otherwise install OneDrive at sign-in.

    .PARAMETER app
        The OneDrive WinGet package ID from Apps.json.

    .OUTPUTS
        PSCustomObject. See New-AppRemovalOutcome.
#>
function Remove-OneDrive {
    param([string]$app)

    # Prevent Windows from automatically installing OneDrive at first sign-in.
    $removeSetupEntry = [PSCustomObject]@{
        KeyPath       = 'HKEY_USERS\Default\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
        ValueName     = 'OneDriveSetup'
        OperationType = 'DeleteValue'
    }

    return (Remove-WinGetApp -app $app -DeferredOperations @($removeSetupEntry))
}
