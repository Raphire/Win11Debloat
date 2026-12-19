BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Backup-RegistryFeatureSelection.ps1')
    . "$PSScriptRoot\..\Scripts\Helpers\Registry-PathHelpers.ps1"
    . "$PSScriptRoot\..\Scripts\Features\NumLock.ps1"
    . "$PSScriptRoot\..\Scripts\Features\Get-CurrentTweakState.ps1"
    . "$PSScriptRoot\..\Scripts\Features\Invoke-Changes.ps1"
    $catalog = Get-Content "$PSScriptRoot\..\Config\Features.json" -Raw | ConvertFrom-Json
    $script:group = $catalog.UiGroups | Where-Object GroupId -eq NumLock
    $script:Features = @{}
    foreach ($id in $script:group.Values.FeatureIds) {
        $script:Features[$id] = $catalog.Features | Where-Object FeatureId -eq $id
    }
    function Get-Translation { param($Key, $Field, $Section) $Key }
    function Invoke-WithTargetUserHive {
        param($TargetUserName, $ScriptBlock, $ArgumentObject)
        $TargetUserName | Should -Be $script:expectedUser
        $script:RegistryTargetHiveMountName = 'MountedProfile'
        try { & $ScriptBlock $ArgumentObject }
        finally { $script:RegistryTargetHiveMountName = $null }
    }
    function New-KeyboardKey($flags) {
        $key = [PSCustomObject]@{ Flags = $flags }
        $key | Add-Member ScriptMethod GetValue { param($name, $fallback) if ($null -eq $this.Flags) { return $fallback }; $this.Flags }
        $key | Add-Member ScriptMethod SetValue {
            param($name, $value, $kind)
            $name | Should -Be 'InitialKeyboardIndicators'
            $kind | Should -Be 'String'
            $this.Flags = $value
        }
        $key | Add-Member ScriptMethod Close {}
        return $key
    }
}

Describe 'Num Lock at startup' {
    It 'leaves both custom actions out of registry backups alongside a registry tweak' {
        $script:group.Values.FeatureIds | Should -Be @('EnableNumLock', 'DisableNumLock')
        $other = $catalog.Features | Where-Object FeatureId -eq DisableStickyKeys
        $selected = @($script:Features.Values) + $other
        $backedUp = @(Get-RegistryBackedFeatures -Features $selected)
        $backedUp.FeatureId | Should -Be 'DisableStickyKeys'
    }

    It 'preserves other flags and targets both keys for <Target>' -ForEach @(
        @{ Target = 'CurrentUser:Alice'; SubKey = 'Control Panel\Keyboard' }
        @{ Target = 'DefaultUserProfile'; SubKey = 'MountedProfile\Control Panel\Keyboard' }
        @{ Target = 'User:Bob'; SubKey = 'MountedProfile\Control Panel\Keyboard' }
    ) {
        $script:Params = @{}
        if ($Target -eq 'DefaultUserProfile') {
            $script:Params.Sysprep = $true
            $script:expectedUser = 'Default'
        }
        if ($Target -eq 'User:Bob') {
            $script:Params.User = 'Bob'
            $script:expectedUser = 'Bob'
        }
        $script:root = [PSCustomObject]@{ Keys = @{
            $SubKey = New-KeyboardKey '5'
            '.DEFAULT\Control Panel\Keyboard' = New-KeyboardKey '2147483648'
        }}
        $script:root | Add-Member ScriptMethod CreateSubKey { param($path) $this.Keys[$path] }
        $script:root | Add-Member ScriptMethod OpenSubKey { param($path) $this.Keys[$path] }
        Mock Get-RegistryRootKey { $script:root }
        $userKey = $script:root.Keys[$SubKey]
        $screenKey = $script:root.Keys['.DEFAULT\Control Panel\Keyboard']
        $script:Params.WhatIf = $true
        Invoke-FeatureApply EnableNumLock | Should -BeTrue
        $userKey.Flags | Should -Be '5'
        $script:Params.Remove('WhatIf')

        $screenKey.Flags = 'bad'
        Invoke-FeatureApply EnableNumLock -WarningAction SilentlyContinue | Should -BeFalse
        $userKey.Flags | Should -Be '5'
        $screenKey.Flags = '2147483648'

        Invoke-FeatureApply EnableNumLock | Should -BeTrue
        $userKey.Flags | Should -Be '7'
        $screenKey.Flags | Should -Be '2147483650'
        if ($Target -eq 'CurrentUser:Alice') {
            Get-CurrentGroupActiveIndex $script:group | Should -Be 1
            $screenKey.Flags = '2147483648'
            Get-CurrentGroupActiveIndex $script:group | Should -Be 0
            $screenKey.Flags = '2147483650'
        }
        Invoke-FeatureApply DisableNumLock | Should -BeTrue
        $userKey.Flags | Should -Be '5'
        $screenKey.Flags | Should -Be '2147483648'
        if ($Target -eq 'CurrentUser:Alice') { Get-CurrentGroupActiveIndex $script:group | Should -Be 2 }

        $screenKey.Flags = $null
        if ($Target -eq 'CurrentUser:Alice') { Get-CurrentGroupActiveIndex $script:group | Should -Be 0 }
        Invoke-FeatureApply EnableNumLock | Should -BeTrue
        $screenKey.Flags | Should -Be '2'
    }
}
