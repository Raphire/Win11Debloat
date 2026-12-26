# Returns the directory path of the specified user, throws if the user path can't be found
function Get-UserDirectory {
    param (
        $userName,
        $fileName = "",
        $throwIfPathNotFound = $true
    )

    try {
        if ($userName -eq "*") {
            $rootPaths = @(
                (Join-Path $env:SystemDrive 'Users')
                (Split-Path -Path $env:USERPROFILE -Parent)
            ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique

            foreach ($rootPath in $rootPaths) {
                if (-not (Test-Path -LiteralPath $rootPath -PathType Container)) {
                    continue
                }

                $wildcardPath = if ([string]::IsNullOrWhiteSpace($fileName)) {
                    Join-Path $rootPath '*'
                }
                else {
                    Join-Path (Join-Path $rootPath '*') $fileName
                }

                return $wildcardPath
            }
        }

        $userContext = Resolve-UserProfileContext -UserName $userName
        $resolvedUserDirectory = if ($userContext) { $userContext.ProfilePath } else { $null }
        if ($resolvedUserDirectory) {
            $userPath = if ([string]::IsNullOrWhiteSpace($fileName)) {
                $resolvedUserDirectory
            }
            else {
                Join-Path $resolvedUserDirectory $fileName
            }

            if ((Test-Path -LiteralPath $userPath) -or ((Test-Path -LiteralPath $resolvedUserDirectory -PathType Container) -and (-not $throwIfPathNotFound))) {
                return $userPath
            }
        }
    }
    catch {
        throw "Something went wrong when trying to find the user directory path for user $userName. $($_.Exception.Message)"
    }

    $hint = if ((Test-UserNameIsQualified -UserName $userName) -and (Test-MachineIsDomainJoined)) { ". Without a connection to the domain, the user must have signed in since the last restart" }
    throw "Unable to find user directory path for user $userName$hint"
}
