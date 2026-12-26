BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Backup-RegistryFeatureSelection.ps1')
    $registryPathHelperScriptPath = Join-Path $PSScriptRoot '..\Scripts\Helpers\Registry-PathHelpers.ps1'
    $validationScriptPath = Join-Path $PSScriptRoot '..\Scripts\Features\Registry-BackupValidation.ps1'

    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-JsonFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1')
    . $registryPathHelperScriptPath
    . $validationScriptPath
    $script:LanguagesPath = Join-Path $PSScriptRoot '..\Config\Languages'
    $script:Lang = Import-LanguageFile -LanguageCode 'en-US'
}

Describe 'Get-NormalizedSelectedFeatureIdsFromBackup' {
    It 'returns distinct feature IDs without changing their first occurrence' {
        $backup = [PSCustomObject]@{
            SelectedFeatures = @('DisableTelemetry', 'disabletelemetry', 'DisableCopilot')
        }

        $result = Get-NormalizedSelectedFeatureIdsFromBackup -Backup $backup

        $result.Errors | Should -BeNullOrEmpty
        $result.SelectedFeatures | Should -Be @('DisableTelemetry', 'DisableCopilot')
    }

    It 'reports missing SelectedFeatures' {
        $result = Get-NormalizedSelectedFeatureIdsFromBackup -Backup ([PSCustomObject]@{})

        $result.SelectedFeatures | Should -BeNullOrEmpty
        $result.Errors | Should -Contain 'Missing property: SelectedFeatures'
    }

    It 'reports non-string and empty feature IDs' {
        $backup = [PSCustomObject]@{
            SelectedFeatures = @('DisableTelemetry', '', 42, $null)
        }

        $result = Get-NormalizedSelectedFeatureIdsFromBackup -Backup $backup

        $result.SelectedFeatures | Should -Be 'DisableTelemetry'
        $result.Errors | Should -Contain 'SelectedFeatures must contain non-empty string feature IDs.'
    }
}

Describe 'Get-NormalizedSelectedUndoFeatureIdsFromBackup' {
    It 'allows backups created before SelectedUndoFeatures was introduced' {
        $result = Get-NormalizedSelectedUndoFeatureIdsFromBackup -Backup ([PSCustomObject]@{})

        $result.SelectedUndoFeatures | Should -BeNullOrEmpty
        $result.Errors | Should -BeNullOrEmpty
    }

    It 'deduplicates undo feature IDs case-insensitively' {
        $backup = [PSCustomObject]@{
            SelectedUndoFeatures = @('EnableTelemetry', 'enabletelemetry')
        }

        $result = Get-NormalizedSelectedUndoFeatureIdsFromBackup -Backup $backup

        $result.Errors | Should -BeNullOrEmpty
        $result.SelectedUndoFeatures | Should -Be 'EnableTelemetry'
    }
}

Describe 'Get-SelectedRegistryFeaturesForBackupValidation' {
    BeforeEach {
        $script:Features = @{
            ApplyFeature = [PSCustomObject]@{ Id = 'ApplyFeature'; RegistryKey = 'ApplyFeature.reg' }
            UndoFeature = [PSCustomObject]@{ Id = 'UndoFeature'; RegistryKey = 'UndoFeature.reg'; RegistryUndoKey = 'UndoFeature.undo.reg' }
            FallbackUndoFeature = [PSCustomObject]@{ Id = 'FallbackUndoFeature'; RegistryKey = 'FallbackUndoFeature.reg'; RegistryUndoKey = '' }
            CustomFeature = [PSCustomObject]@{ Id = 'CustomFeature'; RegistryKey = '' }
        }
    }

    It 'creates a case-insensitive registry value-name set' {
        $valueNames = ConvertTo-RegistryValueNameSet -ValueNames @('Enabled', 'enabled', 'Mode')

        $valueNames.Count | Should -Be 2
        $valueNames.Contains('ENABLED') | Should -BeTrue
        $valueNames.Contains('mode') | Should -BeTrue
    }

    It 'selects registry-backed apply features and warns for unknown IDs' {
        Mock Write-Warning {}
        $errors = New-Object System.Collections.Generic.List[string]

        $result = @(Get-SelectedRegistryFeaturesForBackupValidation -SelectedFeatureIds @('ApplyFeature', 'CustomFeature', 'MissingFeature') -IsUndoFeature:$false -Errors $errors)

        $result.Id | Should -Be 'ApplyFeature'
        $errors | Should -BeNullOrEmpty
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*MissingFeature*' }
    }

    It 'uses undo registry keys and falls back to apply keys when needed' {
        $errors = New-Object System.Collections.Generic.List[string]

        $result = @(Get-SelectedRegistryFeaturesForBackupValidation -SelectedFeatureIds @('UndoFeature', 'FallbackUndoFeature') -IsUndoFeature:$true -Errors $errors)

        $result.Id | Should -Be @('UndoFeature', 'FallbackUndoFeature')
        $errors | Should -BeNullOrEmpty
    }
}

Describe 'Test-RegistryValueDataMatchesKind' {
    It 'accepts <Case>' -ForEach @(
        @{ Case = 'the largest DWord'; Kind = 'DWord'; Data = [uint32]::MaxValue }
        @{ Case = 'the largest QWord'; Kind = 'QWord'; Data = [uint64]::MaxValue }
        @{ Case = 'non-empty Binary bytes'; Kind = 'Binary'; Data = @(0, 255) }
        @{ Case = 'empty Binary bytes'; Kind = 'Binary'; Data = [byte[]]::new(0) }
        @{ Case = 'a string array'; Kind = 'MultiString'; Data = @('one', 'two') }
    ) {
        Test-RegistryValueDataMatchesKind -KindName $Kind -Data $Data | Should -BeTrue
    }

    It 'rejects <Case>' -ForEach @(
        @{ Case = 'an overflowing DWord'; Kind = 'DWord'; Data = '4294967296' }
        @{ Case = 'a negative QWord'; Kind = 'QWord'; Data = -1 }
        @{ Case = 'null Binary data'; Kind = 'Binary'; Data = $null }
        @{ Case = 'an invalid binary byte'; Kind = 'Binary'; Data = @(0, 256) }
        @{ Case = 'an object in a MultiString'; Kind = 'MultiString'; Data = @('one', [PSCustomObject]@{}) }
    ) {
        Test-RegistryValueDataMatchesKind -KindName $Kind -Data $Data | Should -BeFalse
    }
}

Describe 'Get-RegistryValueReferenceForError' {
    It 'formats an empty value name as the default registry value' {
        Get-RegistryValueReferenceForError -SnapshotPath 'HKEY_CURRENT_USER\Software\Example' -ValueName '' |
            Should -Be 'HKEY_CURRENT_USER\Software\Example\\(Default)'
    }

    It 'keeps a named registry value in the error reference' {
        Get-RegistryValueReferenceForError -SnapshotPath 'HKEY_CURRENT_USER\Software\Example' -ValueName 'Setting' |
            Should -Be 'HKEY_CURRENT_USER\Software\Example\\Setting'
    }
}

Describe 'Test-RegistryValueKindNameSupported' {
    It 'rejects unsupported kind <KindName>' -ForEach @('99', '-2', 'Unknown', 'None', '', $null, 'NotARegistryValueKind') {
        Test-RegistryValueKindNameSupported -KindName $_ | Should -BeFalse
    }

    It 'accepts defined kind <KindName>' -ForEach @('String', 'expandstring', 'Binary', 'DWord', 'dword', 'QWord', 'MultiString', '1') {
        Test-RegistryValueKindNameSupported -KindName $_ | Should -BeTrue
    }
}

Describe 'Normalize-RegistryKeySnapshot' {
    It 'normalizes nested snapshots and supplies value defaults' {
        $snapshot = [PSCustomObject]@{
            Path = 'HKEY_CURRENT_USER\Software\Example'
            Exists = $true
            Values = @(
                [PSCustomObject]@{ Name = 'Enabled'; Kind = 'DWord'; Data = 1 }
                [PSCustomObject]@{ Name = 'Removed'; Exists = $false }
            )
            SubKeys = @(
                [PSCustomObject]@{
                    Path = 'HKEY_CURRENT_USER\Software\Example\Child'
                    Exists = $true
                }
            )
        }

        $result = Normalize-RegistryKeySnapshot -Snapshot $snapshot

        $result.Path | Should -Be 'HKEY_CURRENT_USER\Software\Example'
        $result.Exists | Should -BeTrue
        $result.Values.Count | Should -Be 2
        $result.Values[0].Exists | Should -BeTrue
        $result.Values[0].Kind | Should -Be 'DWord'
        $result.Values[1].Exists | Should -BeFalse
        $result.Values[1].Kind | Should -BeNullOrEmpty
        $result.Values[1].Data | Should -BeNullOrEmpty
        $result.SubKeys[0].Path | Should -Be 'HKEY_CURRENT_USER\Software\Example\Child'
        $result.SubKeys[0].Values | Should -BeNullOrEmpty
    }

    It 'repairs <Case> from a backup saved by an earlier version' -ForEach @(
        @{ Case = 'an empty Binary value'; Kind = 'Binary'; Json = '{}'; Expected = @() }
        @{ Case = 'a single-byte Binary value'; Kind = 'Binary'; Json = '5'; Expected = @(5) }
        @{ Case = 'an empty MultiString value'; Kind = 'MultiString'; Json = '{}'; Expected = @() }
    ) {
        $snapshot = "{ `"Path`": `"HKEY_CURRENT_USER\\Software\\Example`", `"Exists`": true, `"Values`": [ { `"Name`": `"Value`", `"Exists`": true, `"Kind`": `"$Kind`", `"Data`": $Json } ] }" | ConvertFrom-Json

        $data = (Normalize-RegistryKeySnapshot -Snapshot $snapshot).Values[0].Data

        $data -is [array] | Should -BeTrue
        $data.Count | Should -Be $Expected.Count
        $data | Should -Be $(if ($Expected.Count -gt 0) { $Expected })
        Test-RegistryValueDataMatchesKind -KindName $Kind -Data $data | Should -BeTrue
    }

    It 'still rejects <Kind> data <Json>, which no version saves' -ForEach @(
        @{ Kind = 'Binary'; Json = 'null' }
        @{ Kind = 'Binary'; Json = '256' }
        @{ Kind = 'Binary'; Json = '"5"' }
        @{ Kind = 'Binary'; Json = '{ "a": 1 }' }
        @{ Kind = 'MultiString'; Json = 'null' }
        @{ Kind = 'MultiString'; Json = '5' }
        @{ Kind = 'MultiString'; Json = '{ "a": 1 }' }
        @{ Kind = 'String'; Json = '{}' }
    ) {
        $snapshot = "{ `"Path`": `"HKEY_CURRENT_USER\\Software\\Example`", `"Exists`": true, `"Values`": [ { `"Name`": `"Value`", `"Exists`": true, `"Kind`": `"$Kind`", `"Data`": $Json } ] }" | ConvertFrom-Json

        $value = (Normalize-RegistryKeySnapshot -Snapshot $snapshot).Values[0]

        Test-RegistryValueDataMatchesKind -KindName $Kind -Data $value.Data | Should -BeFalse
    }

    It 'rejects a snapshot without a registry path' {
        { Normalize-RegistryKeySnapshot -Snapshot ([PSCustomObject]@{ Exists = $true }) } |
            Should -Throw 'Backup validation failed: Registry key snapshot is missing Path.'
    }

    It 'rejects a <Case> key existence flag' -ForEach @(
        @{ Case = 'missing'; Properties = @{} }
        @{ Case = 'null'; Properties = @{ Exists = $null } }
        @{ Case = 'string'; Properties = @{ Exists = 'false' } }
        @{ Case = 'numeric'; Properties = @{ Exists = 0 } }
    ) {
        $propertiesWithPath = @{ Path = 'HKEY_CURRENT_USER\Software\Example' }
        foreach ($entry in $Properties.GetEnumerator()) { $propertiesWithPath[$entry.Key] = $entry.Value }

        { Normalize-RegistryKeySnapshot -Snapshot ([PSCustomObject]$propertiesWithPath) } |
            Should -Throw '*must define Exists as a Boolean*'
    }
}

Describe 'Registry lookup tables' {
    BeforeAll {
        # The comparer of a normal hashtable follows the regional settings of the process, which a test
        # can not change. It also ignores invisible characters, so that shows which comparer is used.
        $script:InvisibleCharacter = [char]0x200D
    }

    It 'compares registry paths of plans like the registry does' {
        $planMap = New-RegistryBackupAllowListPlanMap -CapturePlans @(
            [PSCustomObject]@{ Path = 'HKEY_CURRENT_USER\Software\Win'; IncludeSubKeys = $false; CaptureAllValues = $false; AllowDeleteKey = $false; ValueNames = @('Example') }
        )

        Find-RegistryAllowListPlanMatch -NormalizedPath (Get-NormalizedRegistryPathKey -Path 'hkey_current_user\SOFTWARE\WIN') -PlanMap $planMap | Should -Not -BeNullOrEmpty
        Find-RegistryAllowListPlanMatch -NormalizedPath (Get-NormalizedRegistryPathKey -Path "HKEY_CURRENT_USER\Software\Win$script:InvisibleCharacter") -PlanMap $planMap | Should -BeNullOrEmpty
    }

    It 'compares trusted registry paths and value names like the registry does' {
        $regFile = Join-Path $TestDrive 'trusted.reg'
        '' | Set-Content -LiteralPath $regFile
        function Resolve-RegistryBackupUndoFilePath { param($Feature) }
        function Get-RegFileOperations { param($regFilePath) }
        Mock Get-RegistryFilePathForFeature { $regFile }
        Mock Get-RegFileOperations {
            [PSCustomObject]@{ OperationType = 'SetValue'; KeyPath = 'HKEY_CURRENT_USER\Software\Win\Run'; ValueName = 'Win'; ValueType = 'String'; ValueData = 'example.exe' }
        }

        $trustedValueMap = Get-RegistryBackupTrustedValueMap -Features @([PSCustomObject]@{ RegistryKey = 'trusted.reg' })

        $pathKey = Get-NormalizedRegistryPathKey -Path 'HKEY_CURRENT_USER\Software\Win\Run'
        $trustedValueMap.ContainsKey($pathKey.ToUpperInvariant()) | Should -BeTrue
        $trustedValueMap.ContainsKey("$pathKey$script:InvisibleCharacter") | Should -BeFalse
        $trustedValueMap[$pathKey].ContainsKey('WIN') | Should -BeTrue
        $trustedValueMap[$pathKey].ContainsKey("Win$script:InvisibleCharacter") | Should -BeFalse
    }
}

Describe 'Test-RegistryExecutableValueDataAllowed' {
    It 'returns <Expected> for <Case>' -ForEach @(
        @{ Case = 'the exact trusted value'; Data = 'example.exe'; Expected = $true }
        @{ Case = 'an empty value'; Data = ''; Expected = $true }
        @{ Case = 'the trusted value with an invisible character'; Data = "example$([char]0x200D).exe"; Expected = $false }
        @{ Case = 'only an invisible character'; Data = "$([char]0x200D)"; Expected = $false }
    ) {
        $path = 'HKEY_CURRENT_USER\Software\Example\Run'
        $trustedValueMap = @{ (Get-NormalizedRegistryPathKey -Path $path) = @{ Example = @([PSCustomObject]@{ ValueType = 'String'; ValueData = 'example.exe' }) } }

        Test-RegistryExecutableValueDataAllowed -Snapshot ([PSCustomObject]@{ Name = 'Example'; Kind = 'String'; Data = $Data }) -Path $path -TrustedValueMap $trustedValueMap |
            Should -Be $Expected
    }
}

Describe 'Test-RegistryValueMayExecuteCode' {
    It 'gives the same result for any letter case with <Culture> regional settings' -ForEach @(
        @{ Culture = 'en-US' }
        @{ Culture = 'tr-TR' }
    ) {
        # PowerShell caches the regular expressions of -match, so each culture needs its own process.
        $checkScript = Join-Path $TestDrive 'check-culture.ps1'
        @'
param([string]$Culture, [string]$ScriptsPath)
[System.Threading.Thread]::CurrentThread.CurrentCulture = $Culture
. (Join-Path $ScriptsPath 'Helpers\Registry-PathHelpers.ps1')
. (Join-Path $ScriptsPath 'Features\Registry-BackupValidation.ps1')
$checks = @(
    @{ Path = 'HKEY_CURRENT_USER\Software\Example\InprocServer32'; ValueName = '' }
    @{ Path = 'HKEY_CURRENT_USER\Software\Example\InprocHandler32'; ValueName = '' }
    @{ Path = 'HKEY_CURRENT_USER\Software\Example\Shell\Open\DdeExec'; ValueName = '' }
    @{ Path = 'HKEY_CURRENT_USER\Software\Example\Shellex\ContextMenuHandlers\Example'; ValueName = '' }
    @{ Path = 'HKEY_CURRENT_USER\Software\Classes\CLSID\Example'; ValueName = 'Example' }
    @{ Path = 'HKEY_CURRENT_USER\Software\Example'; ValueName = 'ScriptletURL' }
)
@{
    Culture = [System.Threading.Thread]::CurrentThread.CurrentCulture.Name
    Missed = @(foreach ($check in $checks) {
        foreach ($method in 'ToLowerInvariant', 'ToUpperInvariant') {
            $path = $check.Path.$method()
            $valueName = $check.ValueName.$method()
            if (-not (Test-RegistryValueMayExecuteCode -Path $path -ValueName $valueName)) { "$path [$valueName]" }
        }
    })
    NumericSetting = Test-RegistryValueMayExecuteCode -Path 'HKEY_CURRENT_USER\Software\Classes\CLSID\Example' -ValueName 'Example' -KindName 'DWord'
} | ConvertTo-Json
'@ | Set-Content -LiteralPath $checkScript -Encoding UTF8

        $process = [System.Diagnostics.Process]::new()
        $process.StartInfo.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $process.StartInfo.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$checkScript`" $Culture `"$(Join-Path $PSScriptRoot '..\Scripts')`""
        $process.StartInfo.UseShellExecute = $false
        $process.StartInfo.CreateNoWindow = $true
        $process.StartInfo.RedirectStandardOutput = $true
        try {
            $null = $process.Start()
            $output = $process.StandardOutput.ReadToEnd()
            $process.WaitForExit()
            $process.ExitCode | Should -Be 0
        }
        finally { $process.Dispose() }

        $result = $output | ConvertFrom-Json
        $result.Culture | Should -Be $Culture
        $result.Missed | Should -BeNullOrEmpty
        $result.NumericSetting | Should -BeFalse
    }
}

Describe 'Test-RegistrySnapshotAgainstAllowList' {
    It 'normalizes path separators and hive casing' {
        Get-NormalizedRegistryPathKey -Path 'hkey_current_user/Software/Example/' |
            Should -Match '^HKEY_CURRENT_USER\\+Software\\Example$'
    }

    It 'matches configured value names case-insensitively' {
        $planMap = New-RegistryBackupAllowListPlanMap -CapturePlans @(
            [PSCustomObject]@{
                Path = 'HKEY_CURRENT_USER\Software\Example'
                IncludeSubKeys = $false
                CaptureAllValues = $false
                ValueNames = @('Enabled')
            }
        )
        $planMatch = Find-RegistryAllowListPlanMatch -NormalizedPath (Get-NormalizedRegistryPathKey -Path 'HKEY_CURRENT_USER\Software\Example') -PlanMap $planMap

        Test-RegistryValueAllowedByPlan -PlanMatch $planMatch -ValueName 'enabled' | Should -BeTrue
        Test-RegistryValueAllowedByPlan -PlanMatch $planMatch -ValueName 'Unexpected' | Should -BeFalse
    }

    It 'allows configured values at an exact path' {
        $planMap = New-RegistryBackupAllowListPlanMap -CapturePlans @(
            [PSCustomObject]@{
                Path = 'HKEY_CURRENT_USER\Software\Example'
                IncludeSubKeys = $false
                CaptureAllValues = $false
                ValueNames = @('Enabled')
            }
        )
        $errors = New-Object 'System.Collections.Generic.List[string]'
        $snapshot = [PSCustomObject]@{
            Path = 'HKEY_CURRENT_USER\Software\Example'
            Exists = $true
            Values = @([PSCustomObject]@{ Name = 'Enabled'; Exists = $true; Kind = 'DWord'; Data = 1 })
            SubKeys = @()
        }

        Test-RegistrySnapshotAgainstAllowList -Snapshot $snapshot -PlanMap $planMap -Errors $errors

        $errors | Should -BeNullOrEmpty
    }

    It 'rejects corrupt value data even when its path and kind are allowed' {
        $planMap = New-RegistryBackupAllowListPlanMap -CapturePlans @(
            [PSCustomObject]@{
                Path = 'HKEY_CURRENT_USER\Software\Example'
                IncludeSubKeys = $false
                CaptureAllValues = $false
                ValueNames = @('Bytes')
            }
        )
        $errors = New-Object 'System.Collections.Generic.List[string]'
        $snapshot = [PSCustomObject]@{
            Path = 'HKEY_CURRENT_USER\Software\Example'
            Exists = $true
            Values = @([PSCustomObject]@{ Name = 'Bytes'; Exists = $true; Kind = 'Binary'; Data = @(1, 256) })
            SubKeys = @()
        }

        Test-RegistrySnapshotAgainstAllowList -Snapshot $snapshot -PlanMap $planMap -Errors $errors

        $errors | Should -HaveCount 1
        $errors[0] | Should -BeLike "Backup contains invalid registry data for kind 'Binary'*"
    }

    It 'allows all values in descendants of a recursive plan' {
        $planMap = New-RegistryBackupAllowListPlanMap -CapturePlans @(
            [PSCustomObject]@{
                Path = 'HKEY_CURRENT_USER\Software\Example'
                IncludeSubKeys = $true
                CaptureAllValues = $true
                ValueNames = @()
            }
        )
        $errors = New-Object 'System.Collections.Generic.List[string]'
        $snapshot = [PSCustomObject]@{
            Path = 'HKEY_CURRENT_USER\Software\Example\Child'
            Exists = $true
            Values = @([PSCustomObject]@{ Name = 'Unlisted'; Exists = $true; Kind = 'String'; Data = 'value' })
            SubKeys = @()
        }

        Test-RegistrySnapshotAgainstAllowList -Snapshot $snapshot -PlanMap $planMap -Errors $errors

        $errors | Should -BeNullOrEmpty
    }

    It 'reports unexpected paths and values' {
        $planMap = New-RegistryBackupAllowListPlanMap -CapturePlans @(
            [PSCustomObject]@{
                Path = 'HKEY_CURRENT_USER\Software\Example'
                IncludeSubKeys = $false
                CaptureAllValues = $false
                ValueNames = @('Enabled')
            }
        )
        $errors = New-Object 'System.Collections.Generic.List[string]'
        $unexpectedPathSnapshot = [PSCustomObject]@{
            Path = 'HKEY_CURRENT_USER\Software\Unexpected'
            Exists = $true
            Values = @()
            SubKeys = @()
        }
        $unexpectedValueSnapshot = [PSCustomObject]@{
            Path = 'HKEY_CURRENT_USER\Software\Example'
            Exists = $true
            Values = @([PSCustomObject]@{ Name = 'Unexpected'; Exists = $true; Kind = 'String'; Data = 'value' })
            SubKeys = @()
        }

        Test-RegistrySnapshotAgainstAllowList -Snapshot $unexpectedPathSnapshot -PlanMap $planMap -Errors $errors
        Test-RegistrySnapshotAgainstAllowList -Snapshot $unexpectedValueSnapshot -PlanMap $planMap -Errors $errors

        $errors | Should -Contain "Backup contains unexpected registry path 'HKEY_CURRENT_USER\Software\Unexpected' that is not allowed by SelectedFeatures."
        $errors | Should -Contain "Backup contains unexpected value 'Unexpected' under 'HKEY_CURRENT_USER\Software\Example'."
    }
}
