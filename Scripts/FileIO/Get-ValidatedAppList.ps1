# Returns a validated list of apps based on the provided appsList and the supported apps from Apps.json.
# An app with several IDs can be selected by any of them, and is returned with all of them.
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
