<#
    .SYNOPSIS
        Reads the keyboard indicator flags for each registry value declared by the feature.

    .DESCRIPTION
        Returns the flags and registry location for each entry in RegistryValues.
        A missing value has zero flags and Exists set to $false. Invalid flags
        or an empty list of targets cause an error.

    .PARAMETER Feature
        The EnableNumLock or DisableNumLock feature from the catalog.

    .PARAMETER UseUserHive
        Resolves current-user paths against the mounted target profile.

    .EXAMPLE
        Get-KeyboardIndicators -Feature $script:Features['EnableNumLock']
#>
function Get-KeyboardIndicators {
    param(
        [Parameter(Mandatory)]$Feature,
        [switch]$UseUserHive
    )

    $targets = @(Get-FeatureRegistryValues -Feature $Feature -UseUserHive:$UseUserHive)
    if (-not $targets.Count) { throw "No registry values declared for '$($Feature.FeatureId)'." }

    foreach ($target in $targets) {
        $parts = Split-RegistryPath -Path $target.Path
        $root = Get-RegistryRootKey -HiveName $parts.Hive
        $key = $root.OpenSubKey($parts.SubKey, $false)
        try {
            $value = if ($key) { $key.GetValue($target.Name, $null) }
            $flags = [uint32]0
            if ($null -ne $value -and -not [uint32]::TryParse($value, [ref]$flags)) {
                throw "Invalid $($target.Name) value at '$($target.Path)'."
            }
            [PSCustomObject]@{
                Root = $root
                SubKey = $parts.SubKey
                Name = $target.Name
                Flags = $flags
                Exists = $null -ne $value
                WriteKey = $null
            }
        }
        finally {
            if ($key) { $key.Close() }
        }
    }
}

<#
    .SYNOPSIS
        Checks whether Num Lock matches the requested startup state.

    .DESCRIPTION
        Returns $true only when every declared value exists and its Num Lock bit
        matches the feature. Missing, unreadable or conflicting values return $false.

    .PARAMETER Feature
        The EnableNumLock or DisableNumLock feature from the catalog.

    .EXAMPLE
        Test-NumLockAtStartup -Feature $script:Features['DisableNumLock']
#>
function Test-NumLockAtStartup {
    param([Parameter(Mandatory)]$Feature)

    try {
        $enabled = $Feature.FeatureId -eq 'EnableNumLock'
        foreach ($setting in Get-KeyboardIndicators -Feature $Feature) {
            if (-not $setting.Exists -or [bool]($setting.Flags -band 2) -ne $enabled) { return $false }
        }
        return $true
    }
    catch { return $false }
}

<#
    .SYNOPSIS
        Sets the startup Num Lock state for the target profile and sign-in screen.

    .DESCRIPTION
        Validates the values and opens both keys for writing before changing the
        Num Lock bit. Preserves all other flags. User and Sysprep modes use the
        target profile hive. WhatIf skips the writes.

    .PARAMETER Feature
        The EnableNumLock or DisableNumLock feature from the catalog.

    .EXAMPLE
        Set-NumLockAtStartup -Feature $script:Features['EnableNumLock']
#>
function Set-NumLockAtStartup {
    param([Parameter(Mandatory)]$Feature)

    if ($script:Params.ContainsKey('WhatIf')) { return $true }

    $useUserHive = $script:Params.ContainsKey('Sysprep') -or $script:Params.ContainsKey('User')
    $apply = {
        param($targetFeature)

        # Validate both values and acquire both writable handles before changing either value.
        $settings = Get-KeyboardIndicators -Feature $targetFeature -UseUserHive:$useUserHive
        try {
            foreach ($setting in $settings) {
                $setting.WriteKey = $setting.Root.CreateSubKey($setting.SubKey)
                if (-not $setting.WriteKey) { throw "Cannot open '$($setting.SubKey)' for writing." }
            }

            foreach ($setting in $settings) {
                $flags = if ($targetFeature.FeatureId -eq 'EnableNumLock') { $setting.Flags -bor 2L } else { $setting.Flags -band (-bnot 2L) }
                $setting.WriteKey.SetValue($setting.Name, [string]$flags, [Microsoft.Win32.RegistryValueKind]::String)
            }
        }
        finally {
            foreach ($setting in $settings) {
                if ($setting.WriteKey) { $setting.WriteKey.Close() }
            }
        }
        return $true
    }

    if ($useUserHive) {
        $user = if ($script:Params.ContainsKey('Sysprep')) { 'Default' } else { $script:Params['User'] }
        return Invoke-WithTargetUserHive -TargetUserName $user -ScriptBlock $apply -ArgumentObject $Feature
    }
    return & $apply $Feature
}
