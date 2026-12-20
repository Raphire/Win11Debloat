BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Backup-RegistryFeatureSelection.ps1')
    function Get-RegistryBackupCapturePlans {}

    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-JsonFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Registry-PathHelpers.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Registry-BackupValidation.ps1')
    . (Join-Path $PSScriptRoot 'TestSupport\Registry-BackupValidation.TestHelpers.ps1')
    $script:LanguagesPath = Join-Path $PSScriptRoot '..\Config\Languages'
    $script:Lang = Import-LanguageFile -LanguageCode 'en-US'
}

Describe 'Test-RegistryBackupMatchesSelectedFeatures' {
    BeforeEach {
        $script:Features = @{
            ApplyFeature = [PSCustomObject]@{ RegistryKey = 'apply.reg'; RegistryUndoKey = 'undo.reg' }
        }
        $script:CapturePlanCalls = [System.Collections.Generic.List[bool]]::new()
        Mock Get-RegistryBackupTrustedValueMap { @{} }
        Mock Get-RegistryBackupCapturePlans {
            param($SelectedRegistryFeatures, $UndoRegistryFeatures, $UseSysprepRegFiles)
            $script:CapturePlanCalls.Add([bool]$UseSysprepRegFiles)
            @([PSCustomObject]@{
                Path = 'HKEY_CURRENT_USER\Software\Example'
                IncludeSubKeys = $false
                CaptureAllValues = $false
                ValueNames = @('Enabled')
            })
        }
    }

    It 'derives an allow list from selected features and accepts a matching snapshot' {
        $snapshot = [PSCustomObject]@{
            Path = 'HKEY_CURRENT_USER\Software\Example'
            Exists = $true
            Values = @([PSCustomObject]@{ Name = 'Enabled'; Exists = $true; Kind = 'DWord'; Data = 1 })
            SubKeys = @()
        }

        $errors = @(Test-RegistryBackupMatchesSelectedFeatures -SelectedFeatureIds @('ApplyFeature') -SelectedUndoFeatureIds @() -Target 'CurrentUser' -RegistryKeys @($snapshot))

        $errors | Should -BeNullOrEmpty
        $script:CapturePlanCalls | Should -Be @($false)
    }

    It 'uses Sysprep registry files when restoring a user-profile backup' {
        $errors = @(Test-RegistryBackupMatchesSelectedFeatures -SelectedFeatureIds @('ApplyFeature') -SelectedUndoFeatureIds @() -Target 'User:Alice' -RegistryKeys @())

        $errors | Should -BeNullOrEmpty
        $script:CapturePlanCalls | Should -Be @($true)
    }

    It 'warns and skips unknown selected features without deriving capture plans' {
        Mock Write-Warning {}
        $errors = @(Test-RegistryBackupMatchesSelectedFeatures -SelectedFeatureIds @('UnknownFeature') -SelectedUndoFeatureIds @() -Target 'CurrentUser' -RegistryKeys @())

        $errors | Should -BeNullOrEmpty
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*UnknownFeature*' }
        $script:CapturePlanCalls | Should -BeNullOrEmpty
    }

    It 'rejects registry snapshots when no feature definitions are loaded' {
        $script:Features = @{}
        $snapshot = [PSCustomObject]@{ Path = 'HKEY_CURRENT_USER\Software\Example'; Values = @(); SubKeys = @() }

        $errors = @(Test-RegistryBackupMatchesSelectedFeatures -SelectedFeatureIds @('ApplyFeature') -SelectedUndoFeatureIds @() -Target 'CurrentUser' -RegistryKeys @($snapshot))

        $errors | Should -Contain 'Unable to validate registry backup allowlist because feature definitions are not loaded.'
    }
}
