# Throws an error with the ID 'AmbiguousUserName' when several users with a profile have this name
function Test-UserProfileExists {
    param (
        [string]$userName
    )

    if ([string]::IsNullOrWhiteSpace($userName)) {
        return $false
    }

    $lookupName = $userName.Trim()

    # Validate special characters against the local username segment (user in DOMAIN\user or user@domain).
    $localUserName = Get-LocalUserNameSegment -UserName $lookupName

    if ($localUserName.IndexOfAny([System.IO.Path]::GetInvalidFileNameChars()) -ge 0) {
        return $false
    }

    # PowerShell treats [] as wildcard chars in non-literal paths; disallow them explicitly.
    if ($localUserName -match '[\[\]]') {
        return $false
    }

    try {
        $userContext = Resolve-UserProfileContext -UserName $lookupName
        if (-not $userContext -or [string]::IsNullOrWhiteSpace($userContext.ProfilePath)) {
            return $false
        }

        if ($lookupName -ieq 'Default') {
            return $true
        }

        return -not [string]::IsNullOrWhiteSpace($userContext.UserSid)

    }
    catch {
        if ($_.FullyQualifiedErrorId -eq 'AmbiguousUserName') { throw }
        Write-Error "Something went wrong when trying to find the user directory path for user $lookupName. $($_.Exception.Message)"
    }

    return $false
}
