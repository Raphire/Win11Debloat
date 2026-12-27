<#
    .SYNOPSIS
    Returns the first package ID of the catalog entry that an app ID belongs to.

    .DESCRIPTION
    Lets an app with several package IDs be reported once. Uses the aliases cached by
    Get-AppRemovalFunction, so an ID is returned unchanged until that function has run.

    .PARAMETER AppId
    The package identifier (e.g. 'XPFFTQ037JWMHS').

    .OUTPUTS
    System.String.
#>
function Get-PrimaryAppId {
    param([string]$AppId)

    if ($script:AppRemovalAliases -and $script:AppRemovalAliases[$AppId]) {
        return $script:AppRemovalAliases[$AppId]
    }
    return $AppId
}

<#
    .SYNOPSIS
    Returns one ID per app, for counting and listing apps that have several package IDs.

    .PARAMETER AppIds
    The package identifiers, which can include several for the same app.

    .OUTPUTS
    System.String[]. The first package ID of each app, or an empty array.
#>
function Get-UniqueAppIds {
    param([string[]]$AppIds)

    if (-not $AppIds) { return @() }

    # Loads the aliases that Get-PrimaryAppId uses
    $null = Get-AppRemovalFunction $AppIds[0]
    return @($AppIds | ForEach-Object { Get-PrimaryAppId $_ } | Select-Object -Unique)
}
