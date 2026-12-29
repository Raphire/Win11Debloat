<#
    .SYNOPSIS
        Checks whether the selected action has a registry file or declared values.

    .PARAMETER Feature
        The feature definition to check.

    .PARAMETER Undo
        Check the undo file or declared values handled by an undo function.

    .EXAMPLE
        Test-RegistryBackedFeature -Feature $script:Features['EnableNumLock']
#>
function Test-RegistryBackedFeature {
    param($Feature, [switch]$Undo)

    if (-not $Feature) { return $false }
    $key = if ($Undo) { $Feature.RegistryUndoKey } else { $Feature.RegistryKey }
    return -not [string]::IsNullOrWhiteSpace([string]$key) -or
        ($Feature.RegistryValues.Count -gt 0 -and (-not $Undo -or $Feature.UndoFunction))
}

<#
    .SYNOPSIS
        Filters a list of features to those with a registry file or explicitly declared registry values.

    .PARAMETER Features
        An array of feature objects to filter.
#>
function Get-RegistryBackedFeatures {
    param(
        [object[]]$Features = @(),
        [switch]$Undo
    )

    return @($Features | Where-Object { Test-RegistryBackedFeature -Feature $_ -Undo:$Undo })
}
