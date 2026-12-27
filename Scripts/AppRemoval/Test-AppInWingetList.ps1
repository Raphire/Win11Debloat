<#
    .SYNOPSIS
    Returns a regular expression that matches an app ID as a whole word.

    .DESCRIPTION
    Some catalog IDs are only part of a package name, such as 'Flipboard' for
    'Flipboard.Flipboard'. Matching whole words finds those, while 'Microsoft.WindowsTerminal'
    does not match 'Microsoft.WindowsTerminalPreview'.

    .PARAMETER AppId
    The app ID to match (e.g. 'Microsoft.WindowsTerminal').

    .PARAMETER WingetLocalId
    Do not match a dotted ID before another dot, e.g. Microsoft.Edge in Microsoft.Edge.GameAssist.

    .OUTPUTS
    System.Text.RegularExpressions.Regex.
#>
function Get-AppIdPattern {
    param([string]$AppId, [switch]$WingetLocalId)

    $pattern = '(?<![a-zA-Z0-9])' + [regex]::Escape($AppId) + '(?![a-zA-Z0-9])'
    if ($WingetLocalId -and $AppId.Contains('.')) { $pattern += '(?!\.)' }

    return [regex]::new($pattern, 'IgnoreCase, CultureInvariant')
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
    $idPattern = Get-AppIdPattern $appId -WingetLocalId

    foreach ($entry in $list) {
        if ($entry.Id -like '*\*' -and $entry.Id -match $idPattern) {
            return $true
        }
    }

    return $false
}

<#
    .SYNOPSIS
    Checks whether an ID that WinGet shortened could be the given app.

    .DESCRIPTION
    Older WinGet versions shorten long IDs to fit 120 columns and end them with an ellipsis.
    The app cannot be ruled out when the remaining part ends with the start of its ID.

    .PARAMETER appId
    The identifier to search for (e.g. 'Microsoft.Copilot').

    .PARAMETER InstalledList
    An array of PSCustomObject from Get-WingetInstalledApps.

    .OUTPUTS
    System.Boolean. $true when the app cannot be ruled out.
#>
function Test-AppInShortenedWingetId {
    param(
        [string]$appId,
        [object[]]$InstalledList
    )

    foreach ($entry in $InstalledList) {
        $id = [string]$entry.Id
        if (-not $id.EndsWith([string][char]0x2026)) { continue }
        $id = $id.Substring(0, $id.Length - 1)

        # An underscore ends the package name in an MSIX ID, and a GUID contains no app name.
        if ($id -match '^MSIX\\.*_|\\\{') { continue }

        # Like in Test-AppInWingetList, only a local ID can contain the app ID after its start.
        # A full local ID and a Store ID only match from the start, and an ID with a publisher does not start after a dot.
        $starts = @(0)
        if ($id.Contains('\') -and $appId -notmatch '\\|^(9[0-9A-Z]{11}|XP[0-9A-Z]{12})$') {
            $wordStart = if ($appId.Contains('.')) { '(?<![a-zA-Z0-9.])' } else { '(?<![a-zA-Z0-9])' }
            $starts = @([regex]::Matches($id, $wordStart) | ForEach-Object { $_.Index })
        }
        foreach ($start in $starts) {
            $rest = $id.Substring($start)
            # With nothing left to compare, only an ID that was cut right after its prefix can be the app.
            if (-not $rest -and -not $id.EndsWith('\')) { continue }
            if ($rest.Length -lt $appId.Length -and $appId.StartsWith($rest, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        }
    }

    return $false
}
