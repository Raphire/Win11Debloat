BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Backup-RegistryFeatureSelection.ps1')
    . "$PSScriptRoot\..\Scripts\Helpers\Registry-PathHelpers.ps1"
    . "$PSScriptRoot\..\Scripts\Features\NumLock.ps1"
    . "$PSScriptRoot\..\Scripts\Features\Get-CurrentTweakState.ps1"
    . "$PSScriptRoot\..\Scripts\Features\Feature-Actions.ps1"
    . "$PSScriptRoot\..\Scripts\Features\Invoke-Changes.ps1"
    . "$PSScriptRoot\..\Scripts\Helpers\Get-RegFileOperations.ps1"
    . "$PSScriptRoot\..\Scripts\Features\Backup-RegistryState.ps1"
    . "$PSScriptRoot\..\Scripts\Features\Backup-RegistrySnapshotCapture.ps1"
    . "$PSScriptRoot\..\Scripts\Features\Registry-BackupValidation.ps1"
    . "$PSScriptRoot\..\Scripts\Features\Restore-RegistryApplyState.ps1"
    . "$PSScriptRoot\..\Scripts\GUI\Restore-BackupDialogFeatureLists.ps1"
    . "$PSScriptRoot\TestSupport\Registry-BackupValidation.TestHelpers.ps1"
    $script:RegfilesPath = Join-Path $PSScriptRoot '..\Regfiles'
    function Get-UserName { if ($script:Params.User) { return $script:Params.User }; return 'Alice' }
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
        $key | Add-Member ScriptMethod GetValueNames { 'InitialKeyboardIndicators', 'Unrelated' }
        $key | Add-Member ScriptMethod GetValueKind { [Microsoft.Win32.RegistryValueKind]::String }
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
    It 'combines both custom actions with a registry tweak without duplicating values' {
        $script:Params = @{}
        $script:group.Values.FeatureIds | Should -Be @('EnableNumLock', 'DisableNumLock')
        $other = $catalog.Features | Where-Object FeatureId -eq DisableStickyKeys
        $selected = @($script:Features.Values) + $other
        $backedUp = @(Get-RegistryBackedFeatures -Features $selected)
        $plans = @(Get-RegistryBackupCapturePlans -SelectedRegistryFeatures $backedUp)
        $plans | Should -HaveCount 3
        $plans.Path | Should -Contain 'HKEY_CURRENT_USER\Control Panel\Accessibility\StickyKeys'
        foreach ($plan in $plans | Where-Object Path -like '*\Keyboard') {
            $plan.ValueNames | Should -Be @('InitialKeyboardIndicators')
            $plan.CaptureAllValues | Should -BeFalse
            $plan.IncludeSubKeys | Should -BeFalse
            $plan.AllowDeleteKey | Should -BeFalse
        }
    }

    It 'uses the selected feature declaration for detection, writes and backup' {
        $script:Params = @{}
        $original = $script:Features.DisableNumLock
        $feature = [PSCustomObject]@{
            FeatureId = 'DisableNumLock'
            ApplyFunction = 'Disable-NumLockAtStartup'
            RegistryValues = @(@{ Path = 'HKEY_CURRENT_USER\Software\TestKeyboard'; Name = 'TestFlags' })
        }
        $script:root = [PSCustomObject]@{ TestFlags = '7' }
        $script:root | Add-Member ScriptMethod OpenSubKey { param($path) if ($path -eq 'Software\TestKeyboard') { $this } }
        $script:root | Add-Member ScriptMethod CreateSubKey { param($path) $this.OpenSubKey($path) }
        $script:root | Add-Member ScriptMethod GetValue { param($name) $this.$name }
        $script:root | Add-Member ScriptMethod SetValue { param($name, $value) $this.$name = $value }
        $script:root | Add-Member ScriptMethod Close {}
        Mock Get-RegistryRootKey { $script:root }

        try {
            $script:Features.DisableNumLock = $feature
            Test-FeatureApplied DisableNumLock | Should -BeFalse
            Invoke-FeatureApply DisableNumLock | Should -BeTrue
            $script:root.TestFlags | Should -Be '5'
            Test-FeatureApplied DisableNumLock | Should -BeTrue
            $plan = Get-RegistryBackupCapturePlans -SelectedRegistryFeatures @($feature)
            $plan.Path | Should -Be 'HKEY_CURRENT_USER\Software\TestKeyboard'
            $plan.ValueNames | Should -Be @('TestFlags')
        }
        finally { $script:Features.DisableNumLock = $original }
    }

    It 'rejects unrelated values supplied in the backup itself' {
        $script:Params = @{}
        $snapshot = [PSCustomObject]@{
            Path = 'HKEY_USERS\.DEFAULT\Control Panel\Keyboard'; Exists = $true; SubKeys = @()
            Values = @([PSCustomObject]@{ Name = 'Unrelated'; Exists = $true; Kind = 'String'; Data = '2' })
        }
        $errors = @(Test-RegistryBackupMatchesSelectedFeatures -SelectedFeatureIds @('EnableNumLock') -SelectedUndoFeatureIds @() -Target 'DefaultUserProfile' -RegistryKeys @($snapshot))
        $errors | Should -HaveCount 1
        $errors[0] | Should -Be 'BackupUnexpectedValue'
    }

    It 'does not write the profile if the sign-in key cannot be opened for <Action>' -ForEach @(
        @{ Action = 'EnableNumLock'; Initial = '5' }
        @{ Action = 'DisableNumLock'; Initial = '7' }
    ) {
        $script:Params = @{}
        $script:root = [PSCustomObject]@{ Profile = New-KeyboardKey $Initial; Denied = $false }
        $script:root.Profile | Add-Member NoteProperty Closed $false
        $script:root.Profile | Add-Member ScriptMethod Close { $this.Closed = $true } -Force
        $script:root | Add-Member ScriptMethod OpenSubKey { New-KeyboardKey $this.Profile.Flags }
        $script:root | Add-Member ScriptMethod CreateSubKey {
            param($path)
            if ($path -eq '.DEFAULT\Control Panel\Keyboard') {
                $this.Denied = $true
                throw [UnauthorizedAccessException]::new('Sign-in key is read-only')
            }
            return $this.Profile
        }
        Mock Get-RegistryRootKey { $script:root }

        Invoke-FeatureApply $Action -WarningAction SilentlyContinue | Should -BeFalse
        $script:root.Denied | Should -BeTrue
        $script:root.Profile.Flags | Should -Be $Initial
        $script:root.Profile.Closed | Should -BeTrue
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
        $profile = if ($Target -eq 'CurrentUser:Alice') { 'HKEY_CURRENT_USER' } else { 'HKEY_USERS\Default' }
        foreach ($feature in $script:Features.Values) {
            $payload = Get-RegistryBackupPayload -SelectedFeatures @($feature) -CreatedAt (Get-Date)
            $backup = $payload | ConvertTo-Json -Depth 8 | ConvertFrom-Json
            $backup.Target | Should -Be $Target
            $backup.RegistryKeys | Should -HaveCount 2
            $backup.RegistryKeys.Path | Should -Contain "$profile\Control Panel\Keyboard"
            $backup.RegistryKeys.Path | Should -Contain 'HKEY_USERS\.DEFAULT\Control Panel\Keyboard'

            # Restore uses the saved target, without the original deployment parameters.
            $originalParams = $script:Params
            $script:Params = @{}
            # Importing a backup always adds this list.
            $dialogBackup = $backup | Select-Object *, @{ Name = 'SelectedUndoFeatures'; Expression = { @() } }
            (Get-RestoreBackupFeatureLists -SelectedBackup $dialogBackup -Features $script:Features).Reverted | Should -HaveCount 1
            Test-RegistryBackupMatchesSelectedFeatures -SelectedFeatureIds $backup.SelectedFeatures -SelectedUndoFeatureIds @() -Target $backup.Target -RegistryKeys $backup.RegistryKeys | Should -BeNullOrEmpty
            $script:Params = $originalParams
        }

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

        $script:RegistryTargetHiveMountName = 'MountedProfile'
        try {
            foreach ($snapshot in $backup.RegistryKeys) { Restore-RegistryKeySnapshot -Snapshot $snapshot }
        }
        finally { $script:RegistryTargetHiveMountName = $null }
        $userKey.Flags | Should -Be '5'
        $screenKey.Flags | Should -Be '2147483648'
    }
}
