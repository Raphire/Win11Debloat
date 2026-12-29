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
        Returns features with a RegistryKey or declared RegistryValues.
        With -Undo, checks RegistryUndoKey and includes RegistryValues only
        when the feature has an UndoFunction.

    .PARAMETER Features
        An array of feature objects to filter.

    .PARAMETER Undo
        Selects features that need a registry backup before undo.
#>
function Get-RegistryBackedFeatures {
    param(
        [object[]]$Features = @(),
        [switch]$Undo
    )

    return @($Features | Where-Object { Test-RegistryBackedFeature -Feature $_ -Undo:$Undo })
}
