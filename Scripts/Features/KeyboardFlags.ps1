<#
    .SYNOPSIS
        Reads the decimal flags at each registry location declared by the keyboard feature.

    .PARAMETER Feature
        The catalog feature whose RegistryValues specify the locations to read.

    .PARAMETER UseUserHive
        Resolves current-user paths against the mounted target profile.

    .PARAMETER RequireExisting
        Rejects missing or non-string values. Otherwise, a missing value
        returns zero flags with Exists set to $false.

    .EXAMPLE
        Get-KeyboardFlags -Feature $script:Features['EnableNumLock']
#>
function Get-KeyboardFlags {
    param(
        [Parameter(Mandatory)]$Feature,
        [switch]$UseUserHive,
        [switch]$RequireExisting
    )

    $targets = @(Get-FeatureRegistryValues -Feature $Feature -UseUserHive:$UseUserHive)
    if (-not $targets.Count) { throw "No registry values declared for '$($Feature.FeatureId)'." }

    foreach ($target in $targets) {
        $parts = Split-RegistryPath -Path $target.Path
        $root = Get-RegistryRootKey -HiveName $parts.Hive
        $key = $root.OpenSubKey($parts.SubKey, $false)
        try {
            $value = if ($key) { $key.GetValue($target.Name, $null) }
            if ($RequireExisting -and ($null -eq $value -or $key.GetValueKind($target.Name) -ne [Microsoft.Win32.RegistryValueKind]::String)) {
                throw "Missing or non-string value for $($target.Name) at '$($target.Path)'."
            }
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
        Checks the requested bit in every declared value. Missing or invalid values do not match.

    .PARAMETER Feature
        The catalog feature whose RegistryValues specify the locations to check.

    .PARAMETER Mask
        The bit to check, 2 for Num Lock or 4 for the Sticky Keys shortcut.

    .PARAMETER Enabled
        Use $true to check that the bit is set or $false to check that it is clear.

    .PARAMETER RequireExisting
        Requires each value to be a registry string, even if another type
        contains a valid number.

    .EXAMPLE
        Test-KeyboardFlags -Feature $script:Features['DisableStickyKeys'] -Mask 4 -Enabled $false -RequireExisting
#>
function Test-KeyboardFlags {
    param(
        [Parameter(Mandatory)]$Feature,
        [Parameter(Mandatory)][long]$Mask,
        [Parameter(Mandatory)][bool]$Enabled,
        [switch]$RequireExisting
    )

    try {
        foreach ($setting in Get-KeyboardFlags -Feature $Feature -RequireExisting:$RequireExisting) {
            if (-not $setting.Exists -or [bool]($setting.Flags -band $Mask) -ne $Enabled) { return $false }
        }
        return $true
    }
    catch { return $false }
}

<#
    .SYNOPSIS
        Updates a keyboard setting while preserving the other bits in each value.

    .DESCRIPTION
        In User or Sysprep mode, current-user paths target the selected user
        or the Default profile, respectively. WhatIf previews the operation
        without loading a hive or accessing the registry.

    .PARAMETER Feature
        The catalog feature whose RegistryValues specify the locations to update.

    .PARAMETER Mask
        The bit to change, 2 for Num Lock or 4 for the Sticky Keys shortcut.

    .PARAMETER Enabled
        Use $true to set the bit or $false to clear it.

    .PARAMETER RequireExisting
        Requires an existing registry string for Sticky Keys. Without this
        switch, Num Lock can initialize a missing value from zero.

    .EXAMPLE
        Set-KeyboardFlags -Feature $script:Features['EnableNumLock'] -Mask 2 -Enabled $true
#>
function Set-KeyboardFlags {
    param(
        [Parameter(Mandatory)]$Feature,
        [Parameter(Mandatory)][long]$Mask,
        [Parameter(Mandatory)][bool]$Enabled,
        [switch]$RequireExisting
    )

    if ($script:Params.ContainsKey('WhatIf')) {
        $action = if ($Enabled) { 'Set' } else { 'Clear' }
        Write-Host "[WhatIf] $action bit mask $Mask for $($Feature.FeatureId)" -ForegroundColor Cyan
        return $true
    }

    $useUserHive = $script:Params.ContainsKey('Sysprep') -or $script:Params.ContainsKey('User')
    $apply = {
        param($targetFeature)

        # Open all targets before writing so a denied sign-in key leaves the profile unchanged.
        $settings = Get-KeyboardFlags -Feature $targetFeature -UseUserHive:$useUserHive -RequireExisting:$RequireExisting
        try {
            foreach ($setting in $settings) {
                if ($RequireExisting -and [bool]($setting.Flags -band $Mask) -eq $Enabled) { continue }
                $setting.WriteKey = if ($RequireExisting) { $setting.Root.OpenSubKey($setting.SubKey, $true) }
                else { $setting.Root.CreateSubKey($setting.SubKey) }
                if (-not $setting.WriteKey) { throw "Cannot open '$($setting.SubKey)' for writing." }
            }

            foreach ($setting in $settings) {
                if (-not $setting.WriteKey) { continue }
                $flags = if ($Enabled) { $setting.Flags -bor $Mask } else { $setting.Flags -band (-bnot $Mask) }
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
