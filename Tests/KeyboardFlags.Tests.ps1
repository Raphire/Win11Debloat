BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Backup-RegistryFeatureSelection.ps1')
    . "$PSScriptRoot\..\Scripts\Helpers\Registry-PathHelpers.ps1"
    . "$PSScriptRoot\..\Scripts\Features\KeyboardFlags.ps1"
    . "$PSScriptRoot\..\Scripts\FileIO\Save-ToFile.ps1"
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
    function New-KeyboardKey($flags, $valueName = 'InitialKeyboardIndicators') {
        $key = [PSCustomObject]@{ Flags = $flags; ValueName = $valueName; Writes = 0 }
        $key | Add-Member ScriptMethod GetValueNames { $this.ValueName, 'Unrelated' }
        $key | Add-Member ScriptMethod GetValueKind { [Microsoft.Win32.RegistryValueKind]::String }
        $key | Add-Member ScriptMethod GetValue { param($name, $fallback) if ($null -eq $this.Flags) { return $fallback }; $this.Flags }
        $key | Add-Member ScriptMethod SetValue {
            param($name, $value, $kind)
            $name | Should -Be $this.ValueName
            $this.Writes++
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
        $other = $catalog.Features | Where-Object FeatureId -eq DisableTransparency
        $selected = @($script:Features.Values) + $other
        $backedUp = @(Get-RegistryBackedFeatures -Features $selected)
        $plans = @(Get-RegistryBackupCapturePlans -SelectedRegistryFeatures $backedUp)
        $plans | Should -HaveCount 3
        $plans.Path | Should -Contain 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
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

Describe 'Sticky Keys shortcut' {
    BeforeEach {
        $script:Params = @{}
        $script:sticky = $catalog.Features | Where-Object FeatureId -eq DisableStickyKeys
        $script:Features = @{ DisableStickyKeys = $script:sticky }
        $script:key = New-KeyboardKey '511' 'Flags'
        $script:root = [PSCustomObject]@{ Key = $script:key; Path = 'Control Panel\Accessibility\StickyKeys' }
        $script:root | Add-Member ScriptMethod OpenSubKey {
            param($path)
            if ($path -ne $this.Path) { throw "Unexpected target $path" }
            $this.Key
        }
        $script:root | Add-Member ScriptMethod CreateSubKey { param($path) $this.OpenSubKey($path) }
        Mock Get-RegistryRootKey { $script:root }
        Mock Write-Host {}
    }

    It 'preserves other bits when changing <Before> to <After>' -ForEach @(
        @{ Before = '510'; After = '506' }
        @{ Before = '511'; After = '507' }
        @{ Before = '446'; After = '442' }
        @{ Before = '30'; After = '26' }
        @{ Before = '4294967295'; After = '4294967291' }
    ) {
        $script:key.Flags = $Before
        Test-FeatureApplied DisableStickyKeys | Should -BeFalse
        Invoke-FeatureApply DisableStickyKeys | Should -BeTrue
        $script:key.Flags | Should -Be $After
        Test-FeatureApplied DisableStickyKeys | Should -BeTrue
        Invoke-FeatureApply DisableStickyKeys | Should -BeTrue
        $script:key.Writes | Should -Be 1
        Invoke-FeatureUndo DisableStickyKeys | Should -BeTrue
        $script:key.Flags | Should -Be $Before
    }

    It 'leaves missing, invalid and non-string values untouched' {
        foreach ($value in $null, '', 'bad', '-1', '4294967296', 511) {
            $script:key.Flags = $value
            if ($value -is [int]) { $script:key | Add-Member ScriptMethod GetValueKind { 'DWord' } -Force }
            Test-FeatureApplied DisableStickyKeys | Should -BeFalse
            Invoke-FeatureApply DisableStickyKeys -WarningAction SilentlyContinue | Should -BeFalse
            Invoke-FeatureUndo DisableStickyKeys -WarningAction SilentlyContinue | Should -BeFalse
        }
        $script:key.Writes | Should -Be 0
    }

    It 'does not create a missing Sticky Keys key' {
        $script:root.Key = $null
        $script:root | Add-Member NoteProperty CreateAttempts 0
        $script:root | Add-Member ScriptMethod CreateSubKey { $this.CreateAttempts++ } -Force
        Test-FeatureApplied DisableStickyKeys | Should -BeFalse
        Invoke-FeatureApply DisableStickyKeys -WarningAction SilentlyContinue | Should -BeFalse
        Invoke-FeatureUndo DisableStickyKeys -WarningAction SilentlyContinue | Should -BeFalse
        $script:root.CreateAttempts | Should -Be 0
    }

    It 'rejects unrelated values in an undo backup' {
        $snapshot = [PSCustomObject]@{
            Path = 'HKEY_CURRENT_USER\Control Panel\Accessibility\StickyKeys'; Exists = $true; SubKeys = @()
            Values = @([PSCustomObject]@{ Name = 'Unrelated'; Exists = $true; Kind = 'String'; Data = '1' })
        }
        Test-RegistryBackupMatchesSelectedFeatures -SelectedFeatureIds @() -SelectedUndoFeatureIds @('DisableStickyKeys') -Target 'CurrentUser:Alice' -RegistryKeys @($snapshot) | Should -Be 'BackupUnexpectedValue'
    }

    It 'previews both directions without loading the target' {
        $script:Params = @{ User = 'Bob'; WhatIf = $true }
        Mock Invoke-WithTargetUserHive { throw 'Unexpected hive load' }
        Invoke-FeatureApply DisableStickyKeys | Should -BeTrue
        Invoke-FeatureUndo DisableStickyKeys | Should -BeTrue
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '[WhatIf] Clear bit mask 4 for DisableStickyKeys' }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '[WhatIf] Set bit mask 4 for DisableStickyKeys' }
        Should -Invoke Invoke-WithTargetUserHive -Times 0
        Should -Invoke Get-RegistryRootKey -Times 0
    }

    It 'backs up only Flags and preserves later preferences on undo for <Target>' -ForEach @(
        @{ Target = 'CurrentUser:Alice'; User = $null }
        @{ Target = 'DefaultUserProfile'; User = 'Default' }
        @{ Target = 'User:Bob'; User = 'Bob' }
    ) {
        $script:expectedUser = $User
        if ($User -eq 'Default') { $script:Params.Sysprep = $true }
        elseif ($User) { $script:Params.User = $User }
        if ($User) { $script:root.Path = "MountedProfile\$($script:root.Path)" }
        $apply = Get-RegistryBackupPayload -SelectedFeatures @($script:sticky) -CreatedAt (Get-Date)
        Invoke-FeatureApply DisableStickyKeys | Should -BeTrue
        $script:key.Flags | Should -Be '507'
        $script:key.Flags = '443'
        $script:RegistryBackupsPath = $TestDrive
        $path = New-RegistrySettingsBackup -ActionableKeys @() -ExtraFeatures @($script:sticky)
        $undo = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        $undo.Target | Should -Be $Target
        $undo.SelectedUndoFeatures | Should -Be 'DisableStickyKeys'
        $undo.RegistryKeys | Should -HaveCount 1
        $undo.RegistryKeys[0].Values.Name | Should -Be 'Flags'
        $undo.RegistryKeys[0].Values.Data | Should -Be '443'
        Invoke-FeatureUndo DisableStickyKeys | Should -BeTrue
        $script:key.Flags | Should -Be '447'
        $script:Params = @{}
        Test-RegistryBackupMatchesSelectedFeatures -SelectedFeatureIds @() -SelectedUndoFeatureIds $undo.SelectedUndoFeatures -Target $Target -RegistryKeys $undo.RegistryKeys | Should -BeNullOrEmpty
        (Get-RestoreBackupFeatureLists -SelectedBackup $undo -Features $script:Features).Reapplied | Should -HaveCount 1
        if ($User) { $script:RegistryTargetHiveMountName = 'MountedProfile' }
        try {
            Restore-RegistryKeySnapshot -Snapshot $undo.RegistryKeys[0]
            $script:key.Flags | Should -Be '443'
            Restore-RegistryKeySnapshot -Snapshot $apply.RegistryKeys[0]
            $script:key.Flags | Should -Be '511'
        }
        finally { $script:RegistryTargetHiveMountName = $null }
    }
}
