<#
    .SYNOPSIS
        Returns the installed Appx package names, cached for the current session.

    .DESCRIPTION
        Get-AppxPackage is slow enough that calling it on every apps-tab refresh is
        noticeable. This helper keeps the result in a script-scoped cache so repeated
        refreshes (toggling the "only installed" filter) reuse one enumeration.

        The cache holds a single enumeration for the process lifetime. Call
        Reset-InstalledAppxNameCache to force a fresh enumeration, for example after
        the user removes an app and wants the list to reflect it.

        A null cache means enumeration has not succeeded yet; an empty hashtable is
        a successfully empty inventory. The async loader returns the worker's cache
        to the caller after enumeration finishes off the UI thread.

    .OUTPUTS
        System.Collections.Hashtable. The installed package names as keys. Returns
        null on failure so the next call retries.
#>
function Get-InstalledAppxNameSet {
    [CmdletBinding()]
    param ()

    if ($null -ne $script:InstalledAppxNameCache) {
        return $script:InstalledAppxNameCache
    }

    $nameSet = @{}
    try {
        foreach ($installedApp in @(Get-AppxPackage -ErrorAction Stop)) {
            if ($installedApp.Name -is [string] -and $installedApp.Name) {
                $nameSet[$installedApp.Name] = $true
            }
        }
    }
    catch {
        Write-Warning "Unable to enumerate installed Appx packages: $($_.Exception.Message)"
        return $null
    }

    # Publish only a complete enumeration, including a successfully empty result.
    $script:InstalledAppxNameCache = $nameSet
    return $nameSet
}

<#
    .SYNOPSIS
        Discards the cached Appx package name enumeration.

    .DESCRIPTION
        Forces the next Get-InstalledAppxNameSet call to enumerate again, so a freshly
        installed or removed app is picked up.
#>
function Reset-InstalledAppxNameCache {
    $script:InstalledAppxNameCache = $null
}

<#
    .SYNOPSIS
        Loads application details from Apps.json.

    .DESCRIPTION
        Reads the application definitions from Apps.json, optionally filters the
        results to installed applications, and returns normalized app objects for
        display and selection.

    .PARAMETER OnlyInstalled
        Filters the results to applications detected through Appx or the supplied
        winget installation list.

    .PARAMETER InstalledList
        A pre-fetched winget installation list used when filtering installed apps.

    .PARAMETER InitialCheckedFromJson
        Sets each returned app's IsChecked value from its SelectedByDefault setting.

    .OUTPUTS
        System.Management.Automation.PSCustomObject[]
        Application detail objects containing display, selection, and removal data.
#>
function Import-AppDetailsFromJson {
    param (
        [switch]$OnlyInstalled,
        [object[]]$InstalledList = $null,
        [switch]$InitialCheckedFromJson
    )

    $apps = @()
    try {
        $jsonContent = Get-Content -Path $script:AppsListFilePath -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    catch {
        Write-Error "Failed to read Apps.json: $_"
        return $apps
    }

    $installedAppNames = $null
    if ($OnlyInstalled) {
        $installedAppNames = Get-InstalledAppxNameSet
    }

    foreach ($appData in $jsonContent.Apps) {
        # Handle AppId as array (could be single or multiple IDs)
        $appIdArray = @(
            foreach ($rawAppId in @($appData.AppId)) {
                if ($rawAppId -isnot [string]) { continue }
                $normalizedAppId = $rawAppId.Trim()
                if ($normalizedAppId.Length -gt 0) { $normalizedAppId }
            }
        )
        if ($appIdArray.Count -eq 0) { continue }

        if ($OnlyInstalled) {
            $isInstalled = $false
            foreach ($appId in $appIdArray) {
                if ($null -ne $installedAppNames -and $installedAppNames.ContainsKey($appId)) {
                    $isInstalled = $true
                    break
                }

                # Then check the pre-fetched winget list
                if ($InstalledList -and (Test-AppInWingetList -appId $appId -InstalledList $InstalledList)) {
                    $isInstalled = $true
                    break
                }
            }

            if (-not $isInstalled) { continue }
        }

        # Use first AppId for fallback names, join all for display
        $primaryAppId = $appIdArray[0]
        $appIdDisplay = $appIdArray -join ', '
        $friendlyName = Get-Translation -Key $primaryAppId -Field 'FriendlyName' -Section 'Apps'
        $displayName = "$friendlyName ($appIdDisplay)"
        $isChecked = if ($InitialCheckedFromJson) { $appData.SelectedByDefault } else { $false }

        $apps += [PSCustomObject]@{
            AppId = $appIdArray
            AppIdDisplay = $appIdDisplay
            FriendlyName = $friendlyName
            DisplayName = $displayName
            IsChecked = $isChecked
            Description = Get-Translation -Key $primaryAppId -Field 'Description' -Section 'Apps'
            SelectedByDefault = $appData.SelectedByDefault
            Recommendation = $appData.Recommendation
            RemovalMethod = if ($appData.RemovalMethod -and $appData.RemovalMethod -eq 'WinGet') { 'WinGet' } else { 'Appx' }
        }
    }

    return $apps
}

<#
    .SYNOPSIS
        Runs Import-AppDetailsFromJson in a background runspace via Invoke-NonBlocking.

    .DESCRIPTION
        The runspace inherits neither dot-sourced functions nor script-scoped variables, so
        this dot-sources the app loader, its winget helper, and the language loader inside the
        scriptblock, and passes $Lang through to be reassigned to $script:Lang there.

    .PARAMETER OnlyInstalled
        Filters the results to applications detected through Appx or the supplied
        winget installation list.

    .PARAMETER InstalledList
        A pre-fetched winget installation list used when filtering installed apps.

    .PARAMETER Lang
        The loaded language object ($script:Lang) to make available inside the runspace.
#>
function Invoke-AppDetailsFromJsonAsync {
    param (
        [string]$LoaderScriptPath = $script:LoadAppsDetailsScriptPath,
        [string]$HelperScriptPath = $script:TestAppInWingetListScriptPath,
        [string]$LanguageFileScriptPath = $script:ImportLanguageFileScriptPath,
        [string]$AppsFilePath = $script:AppsListFilePath,
        [object[]]$InstalledList = $null,
        [switch]$OnlyInstalled,
        [object]$Lang = $script:Lang
    )

    $onlyInstalledValue = [bool]$OnlyInstalled

    # Enumerate cache misses in the worker, then publish its inventory in the caller.
    $result = Invoke-NonBlocking -ScriptBlock {
        param($loaderScript, $helperScript, $languageFileScript, $appsListFilePath, $installedList, $onlyInstalled, $Lang, $appxCache)
        $script:AppsListFilePath = $appsListFilePath
        $script:Lang = $Lang
        . $helperScript
        . $languageFileScript
        . $loaderScript
        $script:InstalledAppxNameCache = $appxCache

        $apps = @(Import-AppDetailsFromJson -OnlyInstalled:$onlyInstalled -InstalledList $installedList)
        [PSCustomObject]@{
            Apps = $apps
            InstalledAppxNameCache = $script:InstalledAppxNameCache
        }
    } -ArgumentList $LoaderScriptPath, $HelperScriptPath, $LanguageFileScriptPath, $AppsFilePath, $InstalledList, $onlyInstalledValue, $Lang, $script:InstalledAppxNameCache

    if ($result) {
        $script:InstalledAppxNameCache = $result.InstalledAppxNameCache
        return $result.Apps
    }
}
