<#
    .SYNOPSIS
    Returns a regular expression that matches an app ID as a whole word.

    .DESCRIPTION
    Some catalog IDs are only part of a package name, such as 'Flipboard' for
    'Flipboard.Flipboard'. Matching whole words finds those, while 'Microsoft.WindowsTerminal'
    does not match 'Microsoft.WindowsTerminalPreview'.

    .PARAMETER AppId
    The app ID to match (e.g. 'Microsoft.WindowsTerminal').

    .OUTPUTS
    System.String.
#>
function Get-AppIdPattern {
    param([string]$AppId)

    return '(?<![a-zA-Z0-9])' + [regex]::Escape($AppId) + '(?![a-zA-Z0-9])'
}

<#
    .SYNOPSIS
    Checks whether an app ID appears in a parsed winget installed list.

    .DESCRIPTION
    Tries an exact match against the .Id property first. When that
    fails, searches the IDs that WinGet makes up for apps it cannot find in a
    source, such as 'MSIX\<package name>', for the app ID as a whole word.
    When the app ID contains a dot, it cannot be followed by another one there, so
    that 'Microsoft.Edge' does not match 'MSIX\Microsoft.Edge.GameAssist_<version>'.
    IDs from a source are only matched exactly, so that 'Microsoft.Edge'
    does not match 'Microsoft.Edge.Dev'.

    .PARAMETER appId
    The identifier to search for (e.g. 'Microsoft.Copilot').

    .PARAMETER InstalledList
    An array of PSCustomObject from Get-WingetInstalledApps.
#>
function Test-AppInWingetList {
    param(
        [string]$appId,
        [object[]]$InstalledList
    )

    if (-not $InstalledList) { return $false }

    # Normalize to array
    $list = @($InstalledList)

    # Exact match first (fast and precise)
    if ($list.Id -contains $appId) {
        return $true
    }

    # Only local IDs contain a backslash
    $idPattern = Get-AppIdPattern $appId
    # An ID with a dot already has the app name after the publisher, so another dot starts the name of
    # another app: 'Microsoft.Edge' is not 'Microsoft.Edge.GameAssist'.
    if ($appId.Contains('.')) { $idPattern += '(?!\.)' }

    foreach ($entry in $list) {
        if ($entry.Id -like '*\*' -and $entry.Id -match $idPattern) {
            return $true
        }
    }

    return $false
}
