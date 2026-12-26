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
}
