<#
    .SYNOPSIS
        Reads the decimal flags at each registry location declared by the keyboard feature.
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

    .PARAMETER RequireExisting
        Reject missing Sticky Keys preferences. Num Lock can start from zero.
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
