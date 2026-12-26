<#
    .SYNOPSIS
        Reads a boolean deployment value from a configuration file.

    .DESCRIPTION
        Returns $true or $false for a JSON boolean, for the text true or false (any case) and for the numbers 1 and 0
        in any JSON notation (1, 1.0 and 1e0 are read as different number types by ConvertFrom-Json).
        Returns $null for anything else. A plain [bool] cast cannot be used because it turns any non-empty string,
        such as "false", into $true.
#>
function ConvertTo-ConfigBoolean {
    param($Value)

    if ($Value -is [bool]) { return $Value }
    if ($Value -is [string]) {
        $text = $Value.Trim()
        if ($text -ieq 'true') { return $true }
        if ($text -ieq 'false') { return $false }
        return $null
    }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [decimal] -or $Value -is [double]) {
        if ($Value -eq 1) { return $true }
        if ($Value -eq 0) { return $false }
    }
    return $null
}

<#
    .SYNOPSIS
        Reads one boolean deployment setting from the deployment values of a configuration file.

    .DESCRIPTION
        Returns $null when the setting is missing. A setting that is present but is not a boolean (see ConvertTo-ConfigBoolean)
        also gives $null, after a warning that names the setting and the value, so it is never silently dropped.
#>
function Get-ConfigDeploymentFlag {
    param(
        [hashtable]$Lookup,
        [string]$Name
    )

    if (-not $Lookup.ContainsKey($Name)) { return $null }

    $flagValue = ConvertTo-ConfigBoolean $Lookup[$Name]
    if ($null -eq $flagValue) {
        Write-Warning "Ignoring deployment setting '$Name' in the config file: expected true or false, found '$($Lookup[$Name])'."
    }
    return $flagValue
}

<#
    .SYNOPSIS
        Imports valid application, tweak, and deployment selections from a configuration JSON file into active parameters.

    .DESCRIPTION
        Warns about tweaks that this PC does not support. Throws when the file cannot be used, or when it sets
        something that is also set by the active -User, -Sysprep, -Apps or -AppRemovalTarget parameter.
#>
function Import-ConfigToParams {
    param (
        [Parameter(Mandatory = $true)]
        [string]$ConfigPath,
        [int]$CurrentBuild,
        [string]$ExpectedVersion = '1.0'
    )

    $resolvedConfigPath = $null
    try {
        $resolvedConfigPath = (Resolve-Path -LiteralPath $ConfigPath -ErrorAction Stop).Path
    }
    catch {
        throw "Unable to find config file at path: $ConfigPath"
    }

    if (-not (Test-Path -LiteralPath $resolvedConfigPath -PathType Leaf)) {
        throw "Provided config path is not a file: $resolvedConfigPath"
    }

    if ([System.IO.Path]::GetExtension($resolvedConfigPath) -ne '.json') {
        throw "Provided config file must be a .json file: $resolvedConfigPath"
    }

    $configJson = Import-JsonFile -filePath $resolvedConfigPath -expectedVersion $ExpectedVersion
    if ($null -eq $configJson) {
        throw "Failed to read config file: $resolvedConfigPath"
    }

    $consistencyError = Test-ConfigConsistency -Config $configJson
    if ($consistencyError) {
        throw "Invalid config file '$resolvedConfigPath': $consistencyError"
    }

    $importedItems = 0
    $appIds = @()

    if ($configJson.Apps) {
        $appIds = @(
            $configJson.Apps | 
            Where-Object { $_ -is [string] } | 
            ForEach-Object { $_.Trim() } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
        )
        
        if ($appIds.Count -gt 0) {
            if ($script:Params.ContainsKey('Apps')) {
                throw "The config file already contains apps, so -Apps can not be used, no changes were made. Remove the -Apps parameter, or remove the apps from the config file: $resolvedConfigPath"
            }

            Add-Parameter 'RemoveApps'
            Add-Parameter 'Apps' ($appIds -join ',')
            $importedItems++
        }
    }

    if ($configJson.Tweaks) {
        $unsupportedTweaks = @()
        foreach ($setting in @($configJson.Tweaks)) {
            if (-not $setting -or -not $setting.Name -or $setting.Value -ne $true) {
                continue
            }

            # The app list is only read from Apps, as a tweak it would replace the list or remove the default apps
            if ($setting.Name -in 'Apps', 'RemoveApps') { continue }

            $feature = $script:Features[$setting.Name]
            if (-not $feature) {
                continue
            }

            if (-not (Test-FeatureSupportedOnBuild -Feature $feature -Build $CurrentBuild) -or ($feature.FeatureId -eq 'DisableModernStandbyNetworking' -and (-not $script:ModernStandbySupported))) {
                $unsupportedTweaks += $setting.Name
                continue
            }

            Add-Parameter $setting.Name $true
            $importedItems++
        }

        if ($unsupportedTweaks.Count -gt 0) {
            Write-Warning "Skipping tweaks from the config file that are not supported on this version of Windows or this device: $($unsupportedTweaks -join ', ')"
        }
    }

    if ($configJson.Deployment) {
        $deploymentLookup = @{}
        foreach ($setting in @($configJson.Deployment)) {
            if ($setting -and $setting.Name) {
                $deploymentLookup[$setting.Name] = $setting.Value
            }
        }

        $deploymentFlags = @{}
        foreach ($flagName in 'CreateRestorePoint', 'SkipRegistryBackup', 'RestartExplorer') {
            $flagValue = Get-ConfigDeploymentFlag -Lookup $deploymentLookup -Name $flagName
            if ($null -ne $flagValue) { $deploymentFlags[$flagName] = $flagValue }
        }

        if ($deploymentFlags['CreateRestorePoint'] -eq $true) {
            Add-Parameter 'CreateRestorePoint'
            $importedItems++
        }

        if ($deploymentFlags['SkipRegistryBackup'] -eq $true) {
            Add-Parameter 'SkipRegistryBackup'
            $importedItems++
        }

        if ($deploymentFlags['RestartExplorer'] -eq $false) {
            Add-Parameter 'SkipExplorerRestart'
            $importedItems++
        }

        # The current user is the default in every exported config, so it does not count as a choice
        if ([int]$deploymentLookup['UserSelectionIndex'] -ne 0 -and ($script:Params.ContainsKey('User') -or $script:Params.ContainsKey('Sysprep'))) {
            throw "The config file already sets the target user, so -User and -Sysprep can not be used, no changes were made. Remove the parameter, or change the target user in the config file: $resolvedConfigPath"
        }

        if ($deploymentLookup.ContainsKey('UserSelectionIndex')) {
            switch ([int]$deploymentLookup['UserSelectionIndex']) {
                1 {
                    $otherUserName = if ($deploymentLookup.ContainsKey('OtherUsername')) { "$($deploymentLookup['OtherUsername'])".Trim() } else { '' }
                    if (-not [string]::IsNullOrWhiteSpace($otherUserName)) {
                        Add-Parameter 'User' $otherUserName
                        $importedItems++
                    }
                }
                2 {
                    Add-Parameter 'Sysprep'
                    $importedItems++
                }
            }
        }

        # The scope only has an effect when apps are removed
        if ($deploymentLookup.ContainsKey('AppRemovalScopeIndex') -and $script:Params.ContainsKey('RemoveApps')) {
            $importedItems++
            if (-not $script:Params.ContainsKey('AppRemovalTarget')) {
                Add-Parameter 'AppRemovalTarget' $(switch ([int]$deploymentLookup['AppRemovalScopeIndex']) {
                    0 { 'AllUsers' }
                    1 { 'CurrentUser' }
                    2 { "$($deploymentLookup['OtherUsername'])".Trim() }
                })
            }
            # Every exported config has a scope, so without apps in the file it does not count as a choice
            elseif ($appIds.Count -gt 0) {
                throw "The config file already sets for which users its apps are removed, so -AppRemovalTarget can not be used, no changes were made. Remove the -AppRemovalTarget parameter, or change the app removal scope in the config file: $resolvedConfigPath"
            }
        }
    }

    if ($importedItems -eq 0) {
        throw "The config file contains no importable data: $resolvedConfigPath"
    }

    return $resolvedConfigPath
}
