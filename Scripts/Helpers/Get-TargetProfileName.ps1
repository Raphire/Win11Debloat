<#
    .SYNOPSIS
        Returns the name of the profile that changes should be applied to.

    .DESCRIPTION
        Returns 'Default' in Sysprep mode and the -User value for another user.
        Returns $null for the running user, whose paths come from the environment
        and must not depend on resolving the account name.
#>
function Get-TargetProfileName {
    if ($script:Params.ContainsKey('Sysprep')) { return 'Default' }
    if ($script:Params.ContainsKey('User')) { return $script:Params['User'] }
    return $null
}
