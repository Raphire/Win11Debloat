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
