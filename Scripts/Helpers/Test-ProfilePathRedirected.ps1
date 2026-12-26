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
            # Much faster than Get-Item; this runs before every change
            if ([System.IO.File]::GetAttributes($current) -band [System.IO.FileAttributes]::ReparsePoint) {
                return $true
            }
        }
        catch [System.IO.FileNotFoundException], [System.IO.DirectoryNotFoundException] {
            # A part that does not exist cannot be redirected
        }
        catch {
            return $true
        }

        $current = [System.IO.Path]::GetDirectoryName($current)
    }

    return $false
}

<#
    .SYNOPSIS
        Throws when a path inside a user profile is redirected by a junction or symbolic link.

    .DESCRIPTION
        Call this directly before each change to a file or folder in a profile, so
        that the change is not made when the check fails. Also throws when a path
        is not inside an AppData folder or cannot be inspected.

    .PARAMETER Path
        One or more full paths inside a user's AppData folder.
#>
function Assert-ProfilePathNotRedirected {
    param(
        [Parameter(Mandatory)]
        [string[]]$Path
    )

    foreach ($profilePath in $Path) {
        if (Test-ProfilePathRedirected -Path $profilePath) {
            throw "'$profilePath' is redirected by a junction or symbolic link, or could not be checked."
        }
    }
}
