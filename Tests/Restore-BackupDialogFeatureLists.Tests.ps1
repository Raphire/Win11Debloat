BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Backup-RegistryFeatureSelection.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\GUI\Restore-BackupDialogFeatureLists.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1')
}

Describe 'New-RestoreDialogState' {
    BeforeEach {
        $script:Features = @{
            RegistryFeature = [PSCustomObject]@{ Label = 'Registry feature'; Category = 'Privacy'; RegistryKey = 'RegistryFeature.reg' }
            CustomFeature = [PSCustomObject]@{ Label = 'Custom feature'; Category = 'Privacy'; RegistryKey = '' }
            SecondRegistryFeature = [PSCustomObject]@{ Label = 'Second registry feature'; Category = 'Privacy'; RegistryKey = 'SecondRegistryFeature.reg' }
            SecondCustomFeature = [PSCustomObject]@{ Label = 'Second custom feature'; Category = 'Privacy'; RegistryKey = '' }
            HiddenFeature = [PSCustomObject]@{ Label = 'Hidden feature'; Category = ''; RegistryKey = 'HiddenFeature.reg' }
        }

        $script:Lang = [PSCustomObject]@{
            LanguageCode = 'en-US'
            Chrome       = [PSCustomObject]@{}
            Features     = [PSCustomObject]@{
                RegistryFeature = [PSCustomObject]@{ Label = 'Registry feature' }
                CustomFeature   = [PSCustomObject]@{ Label = 'Custom feature' }
                SecondRegistryFeature = [PSCustomObject]@{ Label = 'Second registry feature' }
                SecondCustomFeature = [PSCustomObject]@{ Label = 'Second custom feature' }
                HiddenFeature   = [PSCustomObject]@{ Label = 'Hidden feature' }
            }
            UiGroups     = [PSCustomObject]@{}
            Categories   = [PSCustomObject]@{}
        }
    }

    It 'creates a dialog state with the supplied values' {
        $backup = [PSCustomObject]@{ SelectedFeatures = @('RegistryFeature') }

        $state = New-RestoreDialogState -Result 'OK' -SelectedFile 'C:\Backups\backup.json' -Backup $backup

        $state.Result | Should -Be 'OK'
        $state.SelectedFile | Should -Be 'C:\Backups\backup.json'
        $state.Backup | Should -Be $backup
    }

    It 'splits visible features into reverted, reapplied and manual lists' {
        $backup = [PSCustomObject]@{
            SelectedFeatures = @('HiddenFeature', 'RegistryFeature', 'MissingFeature', 'CustomFeature')
            SelectedUndoFeatures = @('SecondRegistryFeature', 'SecondCustomFeature')
        }

        $lists = Get-RestoreBackupFeatureLists -SelectedBackup $backup -Features $script:Features

        $lists.Reverted.DisplayText | Should -Be '- Registry feature'
        $lists.Reapplied.DisplayText | Should -Be '- Second registry feature'
        $lists.NonRevertible.DisplayText | Should -Be @('- Custom feature', '- Second custom feature')
    }

    It 'lists a feature that was both applied and undone once, as reverted' {
        $backup = [PSCustomObject]@{
            SelectedFeatures = @('RegistryFeature', 'CustomFeature')
            SelectedUndoFeatures = @('registryfeature', 'customfeature')
        }

        $lists = Get-RestoreBackupFeatureLists -SelectedBackup $backup -Features $script:Features

        $lists.Reverted | Should -HaveCount 1
        $lists.Reapplied | Should -HaveCount 0
        $lists.NonRevertible | Should -HaveCount 1
    }

    It 'returns empty arrays when there is nothing to show' {
        $lists = Get-RestoreBackupFeatureLists -SelectedBackup ([PSCustomObject]@{ SelectedFeatures = @('MissingFeature'); SelectedUndoFeatures = @() }) -Features $script:Features

        foreach ($list in 'Reverted', 'Reapplied', 'NonRevertible') {
            $lists.$list -is [array] | Should -BeTrue
            $lists.$list.Count | Should -Be 0
        }
    }
}
