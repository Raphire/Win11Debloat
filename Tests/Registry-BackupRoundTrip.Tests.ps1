BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-JsonFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Save-ToFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Registry-PathHelpers.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-RegFileOperations.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Resolve-UserProfilePath.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Test-TargetUserName.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-FriendlyRegistryBackupTarget.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Invoke-Changes.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Backup-RegistryFeatureSelection.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Backup-RegistryState.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Backup-RegistrySnapshotCapture.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Registry-BackupValidation.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Restore-RegistryApplyState.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Restore-RegistryBackup.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\GUI\Restore-BackupDialogFeatureLists.ps1')
    function Test-RunningAsSystem { $false }
    $script:LanguagesPath = Join-Path $PSScriptRoot '..\Config\Languages'
    $script:Lang = Import-LanguageFile -LanguageCode 'en-US'
}

Describe 'Registry backup from capture to restore' {
    BeforeAll {
        $script:TestSubKey = "Software\Win11Debloat\Tests\RegistryBackupRoundTrip-$([guid]::NewGuid().ToString('N'))"
    }

    AfterAll {
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($script:TestSubKey, $false)
    }

    It 'restores empty, single and multiple list values through the backup file' {
        $script:Params = @{}
        $script:RegistryBackupsPath = Join-Path $TestDrive 'Backups'
        $script:RegfilesPath = $TestDrive
        $script:Features = @{ Example = [PSCustomObject]@{ FeatureId = 'Example'; RegistryKey = 'Example.reg' } }
        # Deleting the key makes the backup capture every value in it.
        "Windows Registry Editor Version 5.00`r`n`r`n[-HKEY_CURRENT_USER\$script:TestSubKey]" | Set-Content -LiteralPath (Join-Path $TestDrive 'Example.reg')
        Mock Get-RegistryBackupTargetDescription { "CurrentUser:$env:USERNAME" }
        Mock Test-UserNameMatch { $true }
        Mock Write-Host {}

        $binary = [Microsoft.Win32.RegistryValueKind]::Binary
        $multiString = [Microsoft.Win32.RegistryValueKind]::MultiString
        $expected = [ordered]@{
            BinaryEmpty = @{ Kind = $binary; Data = [byte[]]@() }
            BinarySingle = @{ Kind = $binary; Data = [byte[]]@(5) }
            BinaryMultiple = @{ Kind = $binary; Data = [byte[]]@(0, 255) }
            MultiStringEmpty = @{ Kind = $multiString; Data = [string[]]@() }
            MultiStringSingle = @{ Kind = $multiString; Data = [string[]]@('one') }
            MultiStringMultiple = @{ Kind = $multiString; Data = [string[]]@('one', 'two') }
        }
        $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($script:TestSubKey)
        try { foreach ($name in $expected.Keys) { $key.SetValue($name, $expected[$name].Data, $expected[$name].Kind) } }
        finally { $key.Close() }

        $backupPath = New-RegistrySettingsBackup -ActionableKeys @('Example')
        # Check the file itself, because loading it repairs the forms saved by earlier versions.
        $savedValues = (Get-Content -LiteralPath $backupPath -Raw | ConvertFrom-Json).RegistryKeys[0].Values
        foreach ($name in $expected.Keys) {
            $savedData = ($savedValues | Where-Object Name -eq $name).Data
            $savedData -is [array] | Should -BeTrue -Because $name
            $savedData.Count | Should -Be $expected[$name].Data.Count -Because $name
        }
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($script:TestSubKey)
        $backup = Import-RegistryBackup -FilePath $backupPath
        (Restore-RegistryBackupState -Backup $backup).Result | Should -BeTrue

        $backup.SkippedEntryCount | Should -Be 0
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:TestSubKey)
        try {
            @($key.GetValueNames()).Count | Should -Be $expected.Count
            foreach ($name in $expected.Keys) {
                $key.GetValueKind($name) | Should -Be $expected[$name].Kind -Because $name
                ($key.GetValue($name) -join '|') | Should -BeExactly ($expected[$name].Data -join '|') -Because $name
                $key.GetValue($name).Count | Should -Be $expected[$name].Data.Count -Because $name
            }
        }
        finally { $key.Close() }
    }

    It 'backs up and restores the Store search setting after <Action>, for <Target>' -ForEach @(
        @{ Action = 'apply'; Target = "CurrentUser:$env:USERNAME"; UserHive = $false; Before = $null }
        @{ Action = 'apply'; Target = "CurrentUser:$env:USERNAME"; UserHive = $false; Before = 1 }
        @{ Action = 'undo'; Target = "CurrentUser:$env:USERNAME"; UserHive = $false; Before = 0 }
        @{ Action = 'apply'; Target = 'User:bob'; UserHive = $true; Before = $null }
        @{ Action = 'apply'; Target = 'DefaultUserProfile'; UserHive = $true; Before = $null }
    ) {
        $script:Params = @{}
        $script:RegistryBackupsPath = Join-Path $TestDrive 'Backups'
        $script:RegfilesPath = Join-Path $PSScriptRoot '..\Regfiles'
        $script:Features = @{}
        foreach ($feature in (Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\Config\Features.json') -Raw | ConvertFrom-Json).Features) {
            $script:Features[$feature.FeatureId] = $feature
        }
        # Every hive points to the test key, so that the real registry file cannot change the real setting.
        $script:hiveRoot = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey("$script:TestSubKey\Hive")
        Mock Get-RegistryRootKey { $script:hiveRoot }
        Mock Invoke-WithLoadedRestoreHive { & $ScriptBlock $ArgumentObject }
        Mock Test-TargetUserName { [PSCustomObject]@{ IsValid = $true } }
        Mock Get-RegistryBackupTargetDescription { $Target }
        Mock Test-UserNameMatch { $true }
        Mock Write-Host {}

        $feature = $script:Features['DisableStoreSearchSuggestions']
        $prefix = if ($UserHive) { 'default\' } else { '' }
        $settingPath = "${prefix}Software\Microsoft\Windows\CurrentVersion\SearchSettings"
        try {
            $key = $script:hiveRoot.CreateSubKey($settingPath)
            $key.SetValue('IsWebSuggestionsEnabled', 1, 'DWord')
            if ($null -ne $Before) { $key.SetValue('IsStoreSuggestionsEnabled', $Before, 'DWord') }

            $backupPath = if ($Action -eq 'apply') { New-RegistrySettingsBackup -ActionableKeys @($feature.FeatureId) }
            else {
                New-RegistrySettingsBackup -ActionableKeys @() -ExtraFeatures @([PSCustomObject]@{
                    FeatureId = $feature.FeatureId; RegistryKey = (Resolve-UndoRegFilePath $feature.RegistryUndoKey)
                })
            }
            $backupPath | Should -Not -BeNullOrEmpty
            $key.SetValue('IsStoreSuggestionsEnabled', $(if ($Action -eq 'apply') { 0 } else { 1 }), 'DWord')

            $backup = Import-RegistryBackup -FilePath $backupPath
            $backup.SkippedEntryCount | Should -Be 0
            $lists = Get-RestoreBackupFeatureLists -SelectedBackup $backup -Features $script:Features
            $lists.NonRevertible | Should -HaveCount 0
            $(if ($Action -eq 'apply') { $lists.Reverted } else { $lists.Reapplied }) | Should -HaveCount 1
            (Restore-RegistryBackupState -Backup $backup).Result | Should -BeTrue

            $key.GetValue('IsStoreSuggestionsEnabled') | Should -Be $Before
            $key.GetValue('IsWebSuggestionsEnabled') | Should -Be 1
        }
        finally {
            if ($key) { $key.Close() }
            $script:hiveRoot.Close()
            [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree("$script:TestSubKey\Hive", $false)
        }
    }
}
