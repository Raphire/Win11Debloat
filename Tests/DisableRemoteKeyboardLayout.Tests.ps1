BeforeAll {
    $script:RepoRoot = Join-Path $PSScriptRoot '..'
    . (Join-Path $script:RepoRoot 'Scripts\Helpers\Get-RegFileOperations.ps1')

    $script:Features = @((Get-Content -LiteralPath (Join-Path $script:RepoRoot 'Config\Features.json') -Raw -Encoding UTF8 | ConvertFrom-Json).Features)
    $script:Feature = $script:Features | Where-Object { $_.FeatureId -eq 'DisableRemoteKeyboardLayout' }
    $script:KeyboardLayoutKey = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Keyboard Layout'
}

Describe 'DisableRemoteKeyboardLayout feature' {
    It 'is declared as a keyboard feature that requires a reboot and has apply and undo regfiles' {
        $script:Feature | Should -Not -BeNullOrEmpty
        $script:Feature.Category | Should -Be 'Keyboard & Mouse'
        $script:Feature.Priority | Should -Be 3
        $script:Feature.RegistryKey | Should -Be 'Disable_Remote_Keyboard_Layout.reg'
        $script:Feature.RegistryUndoKey | Should -Be 'Enable_Remote_Keyboard_Layout.reg'
        $script:Feature.RequiresReboot | Should -BeTrue
    }

    It 'sets IgnoreRemoteKeyboardLayout in the <Case> regfile' -ForEach @(
        @{ Case = 'normal'; Path = 'Regfiles\Disable_Remote_Keyboard_Layout.reg' }
        @{ Case = 'Sysprep'; Path = 'Regfiles\Sysprep\Disable_Remote_Keyboard_Layout.reg' }
    ) {
        $operations = @(Get-RegFileOperations -regFilePath (Join-Path $script:RepoRoot $Path))

        $operations | Should -HaveCount 1
        $operations[0].OperationType | Should -Be 'SetValue'
        $operations[0].KeyPath | Should -Be $script:KeyboardLayoutKey
        $operations[0].ValueName | Should -Be 'IgnoreRemoteKeyboardLayout'
        $operations[0].ValueType | Should -Be 'DWord'
        $operations[0].ValueData | Should -Be 1
    }

    It 'deletes IgnoreRemoteKeyboardLayout in the undo regfile' {
        $operations = @(Get-RegFileOperations -regFilePath (Join-Path $script:RepoRoot 'Regfiles\Undo\Enable_Remote_Keyboard_Layout.reg'))

        $operations | Should -HaveCount 1
        $operations[0].OperationType | Should -Be 'DeleteValue'
        $operations[0].KeyPath | Should -Be $script:KeyboardLayoutKey
        $operations[0].ValueName | Should -Be 'IgnoreRemoteKeyboardLayout'
    }

    It 'exposes the -DisableRemoteKeyboardLayout switch on both entry points' {
        foreach ($relativePath in 'Win11Debloat.ps1', 'Scripts\Get.ps1') {
            $tokens = $null
            $parseErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:RepoRoot $relativePath), [ref]$tokens, [ref]$parseErrors)
            $parseErrors | Should -BeNullOrEmpty

            @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath }) | Should -Contain 'DisableRemoteKeyboardLayout' -Because $relativePath
        }
    }

    It 'has English text for the feature label, tooltip and operations' {
        $translations = (Get-Content -LiteralPath (Join-Path $script:RepoRoot 'Config\Languages\en-US\Features.json') -Raw -Encoding UTF8 | ConvertFrom-Json).Features
        $entry = $translations.DisableRemoteKeyboardLayout

        $entry | Should -Not -BeNullOrEmpty
        foreach ($field in 'Label', 'ToolTip', 'ApplyText', 'UndoLabel', 'ApplyUndoText') {
            [string]::IsNullOrWhiteSpace($entry.$field) | Should -BeFalse -Because $field
        }
    }
}
