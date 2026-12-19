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
