<#
    .SYNOPSIS
        Removes switch parameters that were explicitly passed as $false from a parameter collection.

    .DESCRIPTION
        PowerShell keeps an explicitly passed -Switch:$false in $PSBoundParameters, but the rest of the script
        treats every key as "requested". Removing these keys makes -Switch:$false behave the same as leaving
        the switch out, which is also what happens when the script relaunches itself as administrator.
#>
function Remove-FalseSwitchParameters {
    param (
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Parameters
    )

    # Enumerate a copy of the keys, as the collection is modified inside the loop
    foreach ($name in @($Parameters.Keys)) {
        $value = $Parameters[$name]

        if ($value -is [System.Management.Automation.SwitchParameter] -and -not $value.IsPresent) {
            $null = $Parameters.Remove($name)
        }
    }
}
