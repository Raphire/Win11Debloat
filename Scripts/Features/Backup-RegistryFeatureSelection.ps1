function Test-RegistryBackedFeature {
    param($Feature)

    return $Feature -and ($Feature.RegistryValues.Count -gt 0 -or
        -not [string]::IsNullOrWhiteSpace([string]$Feature.RegistryKey))
}

<#
    .SYNOPSIS
        Filters a list of features to those with a registry file or explicitly declared registry values.

    .PARAMETER Features
        An array of feature objects to filter.
#>
function Get-RegistryBackedFeatures {
    param(
        [object[]]$Features = @()
    )

    return @($Features | Where-Object { Test-RegistryBackedFeature -Feature $_ })
}
