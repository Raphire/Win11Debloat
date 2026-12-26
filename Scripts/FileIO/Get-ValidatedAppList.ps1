<#
    .SYNOPSIS
        Returns the IDs from a list of apps that Apps.json supports.

    .DESCRIPTION
        An app with several IDs can be selected by any of them, and is returned with all of them.
        Shows a message for each ID that is not supported and leaves it out.

    .PARAMETER appsList
        The app IDs to validate. Spaces and asterisks around an ID are ignored.

    .OUTPUTS
        System.String[]. Each supported ID once.
#>
function Get-ValidatedAppList {
    param (
        $appsList
    )

    $supportedApps = @{}
    foreach ($supportedApp in Import-AppDetailsFromJson) {
        foreach ($id in $supportedApp.AppId) { $supportedApps[$id] = $supportedApp.AppId }
    }
    $validatedAppsList = @()

    # Validate provided appsList against the supported apps
    Foreach ($app in $appsList) {
        $app = $app.Trim()
        $appString = $app.Trim('*')

        if (-not $supportedApps.ContainsKey($appString)) {
            Write-Host "Removal of app '$appString' is not supported and will be skipped" -ForegroundColor Yellow
            continue
        }

        $validatedAppsList += @($supportedApps[$appString] | Where-Object { $validatedAppsList -notcontains $_ })
    }

    return $validatedAppsList
}
