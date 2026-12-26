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
        Warns about tweaks that this PC does not support. Throws when the file cannot be used, when it contains
        apps while the -Apps parameter is already active, or when it removes apps for one user while -Sysprep is active
        without -AppRemovalTarget. The active -User, -Sysprep and -AppRemovalTarget parameters take precedence over the
        file, with a warning when they replace another choice.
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

        # The command line decides who the changes are for, the file is only used for what is not passed
        $otherUserName = "$($deploymentLookup['OtherUsername'])".Trim()
        $passedTarget = if ($script:Params.ContainsKey('Sysprep')) { '-Sysprep' } elseif ($script:Params.ContainsKey('User')) { "-User $("$($script:Params['User'])".Trim())" }
        $configTarget = switch ([int]$deploymentLookup['UserSelectionIndex']) {
            1 { "-User $otherUserName" }
            2 { '-Sysprep' }
        }
        if ($configTarget) {
            $importedItems++
            if ($passedTarget) {
                if ($passedTarget -ne $configTarget) { Write-Warning "Using $passedTarget from the command line instead of $configTarget from the config file." }
            }
            elseif ($configTarget -eq '-Sysprep') { Add-Parameter 'Sysprep' }
            else { Add-Parameter 'User' $otherUserName }
        }

        # The scope only has an effect when apps are removed
        if ($deploymentLookup.ContainsKey('AppRemovalScopeIndex') -and $script:Params.ContainsKey('RemoveApps')) {
            $importedItems++
            $configScope = switch ([int]$deploymentLookup['AppRemovalScopeIndex']) {
                0 { 'AllUsers' }
                1 { 'CurrentUser' }
                2 { $otherUserName }
            }

            if ($script:Params.ContainsKey('AppRemovalTarget')) {
                # Every exported config has a scope, so without apps in the file it is not a choice that gets replaced
                $passedScope = "$($script:Params['AppRemovalTarget'])".Trim()
                if ($appIds.Count -gt 0 -and $passedScope -ne $configScope) { Write-Warning "Using -AppRemovalTarget $passedScope from the command line instead of $configScope from the config file." }
            }
            elseif ($passedTarget -eq '-Sysprep' -and $configScope -ne 'AllUsers') {
                throw "The config file removes apps for one user only, which is not possible with -Sysprep, no changes were made. Add -AppRemovalTarget AllUsers to remove them for all users, or change the app removal scope in the config file: $resolvedConfigPath"
            }
            else {
                # A scope that is limited to the target user of the file moves along with -User
                if ($configScope -ne 'AllUsers' -and $script:Params.ContainsKey('User')) { $configScope = "$($script:Params['User'])".Trim() }
                Add-Parameter 'AppRemovalTarget' $configScope
            }
        }
    }

    if ($importedItems -eq 0) {
        throw "The config file contains no importable data: $resolvedConfigPath"
    }

    return $resolvedConfigPath
}
