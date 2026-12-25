<#
    .SYNOPSIS
        Saves active feature settings, excluding control parameters, unless running in WhatIf mode.

    .DESCRIPTION
        The target user and app-removal scope are not saved, so they must be chosen for every run.
        A run without a selected tweak or app removal, such as one that only undoes tweaks, leaves
        the existing file untouched.
#>
function Save-Settings {
    $settings = @{
        "Version" = "1.0"
        "Settings" = @()
    }
    $appliesChanges = $false

    foreach ($param in $script:Params.Keys) {
        if ($script:ControlParams -contains $param -or -not $script:Features.ContainsKey($param)) { continue }

        # Without RemoveApps, the app list is not used
        if ($param -eq 'Apps' -and -not $script:Params.ContainsKey('RemoveApps')) { continue }

        # A restore point changes nothing by itself
        if ($param -ne 'CreateRestorePoint') { $appliesChanges = $true }

        # A switch would be saved as an object, which the GUI does not recognize as enabled
        $value = $script:Params[$param]
        if ($value -is [switch]) { $value = [bool]$value }

        # Save the apps themselves, as the GUI does, because its preset cannot read the word Default
        if ($param -eq 'Apps' -and $value -eq 'Default') {
            $value = (Import-AppsFromFile $script:AppsListFilePath) -join ','
        }

        $settings.Settings += @{
            "Name" = $param
            "Value" = $value
        }
    }

    if (-not $appliesChanges) { return }

    if ($script:Params.ContainsKey("WhatIf")) {
        Write-Host "[WhatIf] Save settings to LastUsedSettings.json" -ForegroundColor Cyan
        return
    }

    if (-not (Save-ToFile -Config $settings -FilePath $script:SavedSettingsFilePath)) {
        Write-Output ""
        Write-Host "Error: Failed to save settings to LastUsedSettings.json file" -ForegroundColor Red
    }
}
