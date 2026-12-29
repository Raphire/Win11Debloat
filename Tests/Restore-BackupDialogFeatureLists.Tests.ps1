BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-RegFileOperations.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Registry-PathHelpers.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Invoke-Changes.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Backup-RegistryFeatureSelection.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Backup-RegistrySnapshotCapture.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Registry-BackupValidation.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\GUI\Restore-BackupDialogFeatureLists.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1')
}

Describe 'New-RestoreDialogState' {
    BeforeEach {
        $script:Params = @{}
        $script:RegfilesPath = $TestDrive
        foreach ($name in 'RegistryFeature', 'SecondRegistryFeature', 'HiddenFeature') {
            "Windows Registry Editor Version 5.00`r`n`r`n[HKEY_CURRENT_USER\Software\Example]`r`n`"$name`"=dword:00000001" |
                Set-Content -LiteralPath (Join-Path $TestDrive "$name.reg")
        }
        # All features use the same key, each with its own value
        $script:exampleSnapshot = [PSCustomObject]@{ Path = 'HKEY_CURRENT_USER\Software\Example'; Values = @(
            [PSCustomObject]@{ Name = 'RegistryFeature' }, [PSCustomObject]@{ Name = 'SecondRegistryFeature' }, [PSCustomObject]@{ Name = 'HiddenFeature' }
        ) }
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
            Target = 'CurrentUser:Alice'
            RegistryKeys = @($script:exampleSnapshot)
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
            Target = 'CurrentUser:Alice'
            RegistryKeys = @($script:exampleSnapshot)
            SelectedFeatures = @('RegistryFeature', 'CustomFeature')
            SelectedUndoFeatures = @('registryfeature', 'customfeature')
        }

        $lists = Get-RestoreBackupFeatureLists -SelectedBackup $backup -Features $script:Features

        $lists.Reverted | Should -HaveCount 1
        $lists.Reapplied | Should -HaveCount 0
        $lists.NonRevertible | Should -HaveCount 1
    }

    It 'does not promise to revert or reapply a feature without entries in the backup' {
        # The key is in the backup, but only with the value of another feature
        $script:exampleSnapshot.Values = @([PSCustomObject]@{ Name = 'HiddenFeature' })
        $backup = [PSCustomObject]@{
            Target = 'CurrentUser:Alice'
            RegistryKeys = @($script:exampleSnapshot)
            SelectedFeatures = @('RegistryFeature')
            SelectedUndoFeatures = @('SecondRegistryFeature')
        }

        $lists = Get-RestoreBackupFeatureLists -SelectedBackup $backup -Features $script:Features

        $lists.Reverted | Should -HaveCount 0
        $lists.Reapplied | Should -HaveCount 0
        $lists.NonRevertible.DisplayText | Should -Be @('- Registry feature', '- Second registry feature')
    }

    It 'finds the entries of every registry feature in a new backup for <Target>' -ForEach @(
        @{ Target = 'CurrentUser:Alice'; UserHive = $false }
        @{ Target = 'User:Alice'; UserHive = $true }
        @{ Target = 'DefaultUserProfile'; UserHive = $true }
    ) {
        $script:RegfilesPath = Join-Path $PSScriptRoot '..\Regfiles'
        $catalog = @{}
        foreach ($feature in (Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\Config\Features.json') -Raw | ConvertFrom-Json).Features) {
            $catalog[$feature.FeatureId] = $feature
        }
        $registryFeatures = @(Get-RegistryBackedFeatures -Features @($catalog.Values) | Where-Object { $_.Category })
        $registryFeatures.Count | Should -BeGreaterThan 50

        $problems = @(
            foreach ($feature in $registryFeatures) {
                foreach ($undo in $false, $true) {
                    if ($undo -and -not (Test-RegistryBackedFeature -Feature $feature -Undo)) { continue }
                    $plans = if ($undo) { Get-RegistryBackupCapturePlans -UndoRegistryFeatures @($feature) -UseSysprepRegFiles:$UserHive }
                    else { Get-RegistryBackupCapturePlans -SelectedRegistryFeatures @($feature) -UseSysprepRegFiles:$UserHive }
                    $backup = [PSCustomObject]@{
                        Target = $Target
                        SelectedFeatures = @(if (-not $undo) { $feature.FeatureId })
                        SelectedUndoFeatures = @(if ($undo) { $feature.FeatureId })
                        RegistryKeys = @($plans | ForEach-Object {
                            [PSCustomObject]@{ Path = $_.Path; Values = @($_.ValueNames | ForEach-Object { [PSCustomObject]@{ Name = $_ } }) }
                        })
                    }
                    if ((Get-RestoreBackupFeatureLists -SelectedBackup $backup -Features $catalog).NonRevertible.Count -gt 0) { "$($feature.FeatureId) undo=$undo" }
                }
            }
        )
        $problems | Should -HaveCount 0 -Because ($problems -join ', ')
    }

    It 'returns empty arrays when there is nothing to show' {
        $lists = Get-RestoreBackupFeatureLists -SelectedBackup ([PSCustomObject]@{ SelectedFeatures = @('MissingFeature'); SelectedUndoFeatures = @() }) -Features $script:Features

        foreach ($list in 'Reverted', 'Reapplied', 'NonRevertible') {
            $lists.$list -is [array] | Should -BeTrue
            $lists.$list.Count | Should -Be 0
        }
    }
}
