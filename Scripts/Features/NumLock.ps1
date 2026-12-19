function Get-KeyboardIndicators {
    param([switch]$UseUserHive)

    # Default is the mounted profile. .DEFAULT is always the sign-in screen.
    $profile = if ($UseUserHive) { 'HKEY_USERS\Default' } else { 'HKEY_CURRENT_USER' }
    foreach ($hive in $profile, 'HKEY_USERS\.DEFAULT') {
        $path = "$hive\Control Panel\Keyboard"
        $parts = Split-RegistryPath -Path $path
        $root = Get-RegistryRootKey -HiveName $parts.Hive
        $key = $root.OpenSubKey($parts.SubKey, $false)
        try {
            $value = if ($key) { $key.GetValue('InitialKeyboardIndicators', $null) }
            $flags = [uint32]0
            if ($null -ne $value -and -not [uint32]::TryParse($value, [ref]$flags)) {
                throw "Invalid InitialKeyboardIndicators value at '$path'."
            }
            [PSCustomObject]@{ Root = $root; SubKey = $parts.SubKey; Flags = $flags; Exists = $null -ne $value }
        }
        finally {
            if ($key) { $key.Close() }
        }
    }
}

function Test-NumLockAtStartup {
    param([bool]$Enabled)

    try {
        foreach ($setting in Get-KeyboardIndicators) {
            if (-not $setting.Exists -or [bool]($setting.Flags -band 2) -ne $Enabled) { return $false }
        }
        return $true
    }
    catch { return $false }
}

function Set-NumLockAtStartup {
    param([Parameter(Mandatory)][bool]$Enabled)

    if ($script:Params.ContainsKey('WhatIf')) { return $true }

    $useUserHive = $script:Params.ContainsKey('Sysprep') -or $script:Params.ContainsKey('User')
    $apply = {
        param($enable)

        # Validate both values before writing either. Only change the Num Lock bit.
        $settings = Get-KeyboardIndicators -UseUserHive:$useUserHive
        foreach ($setting in $settings) {
            $flags = if ($enable) { $setting.Flags -bor 2L } else { $setting.Flags -band (-bnot 2L) }
            $key = $setting.Root.CreateSubKey($setting.SubKey)
            try {
                $key.SetValue('InitialKeyboardIndicators', [string]$flags, [Microsoft.Win32.RegistryValueKind]::String)
            }
            finally { $key.Close() }
        }
        return $true
    }

    if ($useUserHive) {
        $user = if ($script:Params.ContainsKey('Sysprep')) { 'Default' } else { $script:Params['User'] }
        return Invoke-WithTargetUserHive -TargetUserName $user -ScriptBlock $apply -ArgumentObject $Enabled
    }
    return & $apply $Enabled
}
