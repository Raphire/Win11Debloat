<#
    .SYNOPSIS
        Tests whether a path inside a user profile is redirected by a junction or symbolic link.

    .DESCRIPTION
        Everything below a user's profile folder is writable by that user, so a
        standard user can replace e.g. their AppData or LocalState folder with a
        junction to redirect the elevated script's file operations elsewhere.
        Checks the path and every parent folder up to and including AppData, and
        returns $true if any of them is a reparse point.

        Fails closed: returns $true when the path is not inside a profile's
        AppData folder, or when any part of it cannot be inspected for a reason
        other than not existing (e.g. access denied).

    .PARAMETER Path
        Full path of a file or folder inside a user's AppData folder.

    .OUTPUTS
        System.Boolean
#>
function Test-ProfilePathRedirected {
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    if ($Path -notmatch '\\AppData\\') {
        return $true
    }

    $current = $Path
    while ($current -match '\\AppData(\\|$)') {
        try {
            $item = Get-Item -LiteralPath $current -Force -ErrorAction Stop
        }
        catch [System.Management.Automation.ItemNotFoundException] {
            $item = $null
        }
        catch {
            return $true
        }

        if ($item -and ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
            return $true
        }
        $current = Split-Path -Path $current -Parent
    }

    return $false
}
