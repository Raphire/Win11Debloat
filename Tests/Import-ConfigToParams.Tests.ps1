BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-JsonFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Add-Parameter.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Windows-BuildHelpers.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Import-ConfigToParams.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Test-ConfigConsistency.ps1')
    $script:ConfigFixturePath = Join-Path $PSScriptRoot 'TestData\JsonFileLoading\ExportedConfig.WithSettings.json'
    $script:SkipRegistryBackupFixturePath = Join-Path $PSScriptRoot 'TestData\JsonFileLoading\ExportedConfig.SkipRegistryBackup.json'
    $script:LanguagesPath = Join-Path $PSScriptRoot '..\Config\Languages'
    $script:Lang = Import-LanguageFile -LanguageCode 'en-US'
}

Describe 'Import-ConfigToParams' {
    BeforeEach {
        $script:Params = @{}
        $script:ModernStandbySupported = $false
        $script:Features = @{}
        foreach ($featureId in @(
            'DisableSettings365Ads', 'DisableSnapAssist', 'EnableDarkMode', 'ShowSearchBoxTb',
            'DisableTelemetry', 'DisableWidgets', 'DisableLockscreenTips', 'DisableSnapLayouts',
            'DisableAISvcAutoStart', 'DisableMouseAcceleration', 'DisableCopilot', 'DisableRecall'
        )) {
            $script:Features[$featureId] = [PSCustomObject]@{ FeatureId = $featureId; MinVersion = $null; MaxVersion = $null }
        }
    }

    It 'loads the selected tweaks and deployment settings from an exported config file' {
        $result = Import-ConfigToParams -ConfigPath $script:ConfigFixturePath -CurrentBuild 22631

        $result | Should -Be (Resolve-Path -LiteralPath $script:ConfigFixturePath).Path
        foreach ($featureId in @(
            'DisableSettings365Ads', 'DisableSnapAssist', 'EnableDarkMode', 'ShowSearchBoxTb',
            'DisableTelemetry', 'DisableWidgets', 'DisableLockscreenTips', 'DisableSnapLayouts',
            'DisableAISvcAutoStart', 'DisableMouseAcceleration', 'DisableCopilot', 'DisableRecall'
        )) {
            $script:Params[$featureId] | Should -BeTrue
        }
        $script:Params['CreateRestorePoint'] | Should -BeTrue
        $script:Params.ContainsKey('SkipRegistryBackup') | Should -BeFalse
        $script:Params['SkipExplorerRestart'] | Should -BeTrue
        $script:Params.ContainsKey('User') | Should -BeFalse
        $script:Params.ContainsKey('AppRemovalTarget') | Should -BeFalse
    }

    It 'imports SkipRegistryBackup when deployment settings request it' {
        Import-ConfigToParams -ConfigPath $script:SkipRegistryBackupFixturePath -CurrentBuild 22631 | Out-Null

        $script:Params['SkipRegistryBackup'] | Should -BeTrue
    }

    It 'refuses a config for another user without a username (<Text>) and leaves the parameters unchanged' -ForEach @(
        @{ Text = 'missing'; Username = '' }
        @{ Text = 'null'; Username = ', { "Name": "OtherUsername", "Value": null }' }
        @{ Text = 'empty'; Username = ', { "Name": "OtherUsername", "Value": "" }' }
        @{ Text = 'spaces'; Username = ', { "Name": "OtherUsername", "Value": "   " }' }
    ) {
        $path = Join-Path $TestDrive 'other-user.json'
        Set-Content -LiteralPath $path -Encoding UTF8 -Value ('{ "Version": "1.0", "Tweaks": [ { "Name": "DisableTelemetry", "Value": true } ], "Deployment": [ { "Name": "UserSelectionIndex", "Value": 1 }' + $Username + ' ] }')

        { Import-ConfigToParams -ConfigPath $path -CurrentBuild 22631 } | Should -Throw "*'Other User' (UserSelectionIndex 1) requires an 'OtherUsername' value*"

        $script:Params.Count | Should -Be 0
    }

    It 'refuses <Text> before changing any parameter' -ForEach @(
        @{ Text = 'a list as user index'; Deployment = '{ "Name": "UserSelectionIndex", "Value": [1] }, { "Name": "OtherUsername", "Value": "jdoe" }'; Message = '*UserSelectionIndex must be*' }
        @{ Text = 'a list as scope index'; Deployment = '{ "Name": "AppRemovalScopeIndex", "Value": [0] }'; Message = '*AppRemovalScopeIndex must be*' }
        @{ Text = 'a null entry'; Deployment = '{ "Name": "UserSelectionIndex", "Value": 0 }, null'; Message = '*Deployment entries must contain Name and Value*' }
    ) {
        $path = Join-Path $TestDrive 'malformed.json'
        Set-Content -LiteralPath $path -Encoding UTF8 -Value ('{ "Version": "1.0", "Apps": [ "Some.App" ], "Deployment": [ ' + $Deployment + ' ] }')

        { Import-ConfigToParams -ConfigPath $path -CurrentBuild 22631 } | Should -Throw $Message

        $script:Params.Count | Should -Be 0
    }

    It 'imports a username that is written as a number' {
        $path = Join-Path $TestDrive 'numeric-user.json'
        Set-Content -LiteralPath $path -Encoding UTF8 -Value '{ "Version": "1.0", "Deployment": [ { "Name": "UserSelectionIndex", "Value": "1" }, { "Name": "OtherUsername", "Value": 123 } ] }'

        Import-ConfigToParams -ConfigPath $path -CurrentBuild 22631 | Out-Null

        $script:Params['User'] | Should -Be '123'
    }

    It 'reads the given file when its name has brackets, not a similar one' {
        foreach ($name in 'config[1]', 'config1') {
            $json = '{ "Version": "1.0", "Deployment": [ { "Name": "UserSelectionIndex", "Value": 1 }, { "Name": "OtherUsername", "Value": "' + $name + '" } ] }'
            Set-Content -LiteralPath (Join-Path $TestDrive "$name.json") -Encoding UTF8 -Value $json
        }

        Import-ConfigToParams -ConfigPath (Join-Path $TestDrive 'config[1].json') -CurrentBuild 22631 | Out-Null

        $script:Params['User'] | Should -Be 'config[1]'
    }

    It 'names all skipped tweaks in one warning' {
        $script:Features['DisableRecall'].MinVersion = '26100'
        $script:Features['DisableSnapLayouts'].MinVersion = '26200'
        $script:Features['DisableModernStandbyNetworking'] = [PSCustomObject]@{ FeatureId = 'DisableModernStandbyNetworking'; MinVersion = $null; MaxVersion = $null }
        $path = Join-Path $TestDrive 'newer-windows.json'
        $tweaks = 'DisableRecall', 'DisableTelemetry', 'DisableSnapLayouts', 'DisableModernStandbyNetworking' | ForEach-Object { '{ "Name": "' + $_ + '", "Value": true }' }
        Set-Content -LiteralPath $path -Encoding UTF8 -Value ('{ "Version": "1.0", "Tweaks": [ ' + ($tweaks -join ', ') + ', { "Name": "DisableWidgets", "Value": false } ] }')
        Mock Write-Warning {}

        Import-ConfigToParams -ConfigPath $path -CurrentBuild 22631 | Out-Null

        @($script:Params.Keys) | Should -Be 'DisableTelemetry'
        Should -Invoke Write-Warning -Times 1 -Exactly
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*: DisableRecall, DisableSnapLayouts, DisableModernStandbyNetworking' }
    }

    It '<Result> a config for <ConfigTarget> with <Passed>' -ForEach @(
        @{ Result = 'refuses'; ConfigTarget = 'alice'; Index = 1; Passed = '-User bob'; Params = @{ User = 'bob' } }
        @{ Result = 'refuses'; ConfigTarget = 'alice'; Index = 1; Passed = '-User alice'; Params = @{ User = 'alice' } }
        @{ Result = 'refuses'; ConfigTarget = 'alice'; Index = 1; Passed = '-Sysprep'; Params = @{ Sysprep = $true } }
        @{ Result = 'refuses'; ConfigTarget = 'Sysprep'; Index = 2; Passed = '-User bob'; Params = @{ User = 'bob' } }
        @{ Result = 'refuses'; ConfigTarget = 'Sysprep'; Index = 2; Passed = '-Sysprep'; Params = @{ Sysprep = $true } }
        @{ Result = 'accepts'; ConfigTarget = 'alice'; Index = 1; Passed = 'no target'; Params = @{} }
        @{ Result = 'accepts'; ConfigTarget = 'Sysprep'; Index = 2; Passed = 'no target'; Params = @{} }
        @{ Result = 'accepts'; ConfigTarget = 'the current user'; Index = 0; Passed = '-User bob'; Params = @{ User = 'bob' } }
        @{ Result = 'accepts'; ConfigTarget = 'the current user'; Index = 0; Passed = '-Sysprep'; Params = @{ Sysprep = $true } }
    ) {
        $script:Params = $Params.Clone()
        $path = Join-Path $TestDrive 'target.json'
        Set-Content -LiteralPath $path -Encoding UTF8 -Value ('{ "Version": "1.0", "Apps": [ "Some.App" ], "Deployment": [ { "Name": "UserSelectionIndex", "Value": ' + $Index + ' }, { "Name": "OtherUsername", "Value": "alice" }, { "Name": "AppRemovalScopeIndex", "Value": 0 } ] }')

        if ($Result -eq 'refuses') {
            { Import-ConfigToParams -ConfigPath $path -CurrentBuild 22631 } | Should -Throw '*already sets the target user*'
        }
        else {
            { Import-ConfigToParams -ConfigPath $path -CurrentBuild 22631 } | Should -Not -Throw
        }

        foreach ($name in $Params.Keys) { $script:Params[$name] | Should -Be $Params[$name] }
    }

    Context 'Apps and app removal target from the command line' {
        BeforeAll {
            # A scope of -1 leaves it out of the file
            function New-AppConfig([string]$Apps, [int]$Scope) {
                $path = Join-Path $TestDrive 'apps.json'
                $deployment = '{ "Name": "UserSelectionIndex", "Value": ' + $(if ($Scope -eq 2) { 1 } else { 0 }) + ' }, { "Name": "OtherUsername", "Value": "alice" }'
                if ($Scope -ge 0) { $deployment += ', { "Name": "AppRemovalScopeIndex", "Value": ' + $Scope + ' }' }
                Set-Content -LiteralPath $path -Encoding UTF8 -Value ('{ "Version": "1.0", "Apps": [ ' + $Apps + ' ], "Tweaks": [ { "Name": "DisableTelemetry", "Value": true } ], "Deployment": [ ' + $deployment + ' ] }')
                $path
            }
        }

        It 'refuses -AppRemovalTarget <Passed> with a config that has apps and scope <Scope>' -ForEach @(
            @{ Passed = 'CurrentUser'; Scope = 0 }
            @{ Passed = 'AllUsers'; Scope = 0 }
            @{ Passed = 'AllUsers'; Scope = 1 }
            @{ Passed = 'bob'; Scope = 2 }
        ) {
            $script:Params = @{ AppRemovalTarget = $Passed }

            { Import-ConfigToParams -ConfigPath (New-AppConfig '"One.App"' $Scope) -CurrentBuild 22631 } | Should -Throw '*-AppRemovalTarget can not be used*'

            $script:Params['AppRemovalTarget'] | Should -Be $Passed
        }

        It 'uses <Expected> for a config with apps and scope <Scope>' -ForEach @(
            @{ Scope = 0; Expected = 'AllUsers' }
            @{ Scope = 1; Expected = 'CurrentUser' }
            @{ Scope = 2; Expected = 'alice' }
        ) {
            Import-ConfigToParams -ConfigPath (New-AppConfig '"One.App"' $Scope) -CurrentBuild 22631 | Out-Null

            $script:Params['AppRemovalTarget'] | Should -Be $Expected
        }

        It 'keeps -AppRemovalTarget with a config that has no <Missing>' -ForEach @(
            @{ Missing = 'scope'; Apps = '"One.App"'; Scope = -1 }
            @{ Missing = 'apps'; Apps = ''; Scope = 0 }
        ) {
            $script:Params = @{ RemoveApps = $true; AppRemovalTarget = 'CurrentUser' }

            Import-ConfigToParams -ConfigPath (New-AppConfig $Apps $Scope) -CurrentBuild 22631 | Out-Null

            $script:Params['AppRemovalTarget'] | Should -Be 'CurrentUser'
        }

        It 'refuses -Apps "<Passed>" with a config that has apps' -ForEach @(@{ Passed = 'Two.App' }, @{ Passed = 'One.App' }, @{ Passed = 'Default' }) {
            $script:Params = @{ Apps = $Passed }

            { Import-ConfigToParams -ConfigPath (New-AppConfig '"One.App"' 0) -CurrentBuild 22631 } | Should -Throw '*-Apps can not be used*'

            $script:Params['Apps'] | Should -Be $Passed
        }

        It 'does not read <Name> as a tweak' -ForEach @(@{ Name = 'Apps' }, @{ Name = 'RemoveApps' }) {
            $script:Features[$Name] = [PSCustomObject]@{ FeatureId = $Name; MinVersion = $null; MaxVersion = $null }
            $path = Join-Path $TestDrive 'app-tweak.json'
            Set-Content -LiteralPath $path -Encoding UTF8 -Value ('{ "Version": "1.0", "Tweaks": [ { "Name": "DisableTelemetry", "Value": true }, { "Name": "' + $Name + '", "Value": true } ] }')

            Import-ConfigToParams -ConfigPath $path -CurrentBuild 22631 | Out-Null

            @($script:Params.Keys) | Should -Be 'DisableTelemetry'
        }

        It 'keeps -Apps when the config has no apps' {
            $script:Params = @{ RemoveApps = $true; Apps = 'Three.App' }

            Import-ConfigToParams -ConfigPath (New-AppConfig '' 0) -CurrentBuild 22631 | Out-Null

            $script:Params['Apps'] | Should -Be 'Three.App'
        }
    }
}

Describe 'Test-ConfigConsistency' {
    It 'reports an error for an empty config' {
        Test-ConfigConsistency -Config $null | Should -Match 'empty or could not be read'
    }

    It 'reports an error for a config missing a Version' {
        $config = [PSCustomObject]@{ Tweaks = @( @{ Name = 'DisableTelemetry'; Value = $true } ) }
        Test-ConfigConsistency -Config $config | Should -Match 'missing a Version'
    }

    It 'reports an error for a config with no importable data' {
        $config = [PSCustomObject]@{ Version = '1.0' }
        Test-ConfigConsistency -Config $config | Should -Match 'no importable data'
    }

    It 'reports an error for invalid app entries' {
        $config = [PSCustomObject]@{ Version = '1.0'; Apps = 42 }

        Test-ConfigConsistency -Config $config | Should -Match 'Apps entries must be strings'
    }

    It 'reports an error for malformed tweak entries' {
        $config = [PSCustomObject]@{ Version = '1.0'; Tweaks = @(@{ Value = $true }) }

        Test-ConfigConsistency -Config $config | Should -Match 'Tweaks entries must contain Name and Value properties'
    }

    It 'reports an error for deployment entries missing a required property' {
        $config = [PSCustomObject]@{ Version = '1.0'; Deployment = @(@{ Name = 'CreateRestorePoint' }) }

        Test-ConfigConsistency -Config $config | Should -Match 'Deployment entries must contain Name and Value properties'
    }

    It 'reports an error for nonnumeric deployment indexes' {
        $config = [PSCustomObject]@{
            Version = '1.0'
            Deployment = @(@{ Name = 'AppRemovalScopeIndex'; Value = 'all' })
        }

        Test-ConfigConsistency -Config $config | Should -Match 'AppRemovalScopeIndex must be a supported numeric value'
    }

    It 'reports an error for out-of-range deployment indexes' {
        $config = [PSCustomObject]@{
            Version = '1.0'
            Deployment = @(@{ Name = 'UserSelectionIndex'; Value = 3 })
        }

        Test-ConfigConsistency -Config $config | Should -Match 'UserSelectionIndex must be a supported numeric value'
    }

    It 'returns null for a consistent all-users scope' {
        $config = [PSCustomObject]@{
            Version = '1.0'
            Deployment = @(
                @{ Name = 'UserSelectionIndex'; Value = 0 }
                @{ Name = 'AppRemovalScopeIndex'; Value = 0 }
            )
        }
        Test-ConfigConsistency -Config $config | Should -BeNullOrEmpty
    }

    It 'returns null for target-user scope combined with Other User and a username' {
        $config = [PSCustomObject]@{
            Version = '1.0'
            Deployment = @(
                @{ Name = 'UserSelectionIndex'; Value = 1 }
                @{ Name = 'OtherUsername'; Value = 'jdoe' }
                @{ Name = 'AppRemovalScopeIndex'; Value = 2 }
            )
        }
        Test-ConfigConsistency -Config $config | Should -BeNullOrEmpty
    }

    It 'returns null for current-user-only scope combined with Current User' {
        $config = [PSCustomObject]@{
            Version = '1.0'
            Deployment = @(
                @{ Name = 'UserSelectionIndex'; Value = 0 }
                @{ Name = 'AppRemovalScopeIndex'; Value = 1 }
            )
        }
        Test-ConfigConsistency -Config $config | Should -BeNullOrEmpty
    }

    It 'reports an error for current-user-only scope without Current User selected' {
        $config = [PSCustomObject]@{
            Version = '1.0'
            Deployment = @(
                @{ Name = 'UserSelectionIndex'; Value = 1 }
                @{ Name = 'AppRemovalScopeIndex'; Value = 1 }
            )
        }
        Test-ConfigConsistency -Config $config | Should -Match "requires the deployment target 'Current User'"
    }

    It 'reports an error for target-user scope without Other User selected' {
        $config = [PSCustomObject]@{
            Version = '1.0'
            Deployment = @(
                @{ Name = 'UserSelectionIndex'; Value = 0 }
                @{ Name = 'AppRemovalScopeIndex'; Value = 2 }
            )
        }
        Test-ConfigConsistency -Config $config | Should -Match "requires the deployment target 'Other User'"
    }

    It 'reports an error for target-user scope with a blank username' {
        $config = [PSCustomObject]@{
            Version = '1.0'
            Deployment = @(
                @{ Name = 'UserSelectionIndex'; Value = 1 }
                @{ Name = 'OtherUsername'; Value = '   ' }
                @{ Name = 'AppRemovalScopeIndex'; Value = 2 }
            )
        }
        Test-ConfigConsistency -Config $config | Should -Match "requires an 'OtherUsername' value"
    }

    It 'reports an error for Other User without a username, whatever the app removal scope (<Text>)' -ForEach @(
        @{ Text = 'no scope, no username'; Extra = @() }
        @{ Text = 'no scope, blank username'; Extra = @(@{ Name = 'OtherUsername'; Value = '   ' }) }
        @{ Text = 'all users, no username'; Extra = @(@{ Name = 'AppRemovalScopeIndex'; Value = 0 }) }
        @{ Text = 'all users, blank username'; Extra = @(@{ Name = 'AppRemovalScopeIndex'; Value = 0 }, @{ Name = 'OtherUsername'; Value = '' }) }
    ) {
        $config = [PSCustomObject]@{ Version = '1.0'; Deployment = @(@{ Name = 'UserSelectionIndex'; Value = 1 }) + $Extra }

        Test-ConfigConsistency -Config $config | Should -Match "requires an 'OtherUsername' value"
    }

    It 'does not accept <Text> as a username' -ForEach @(
        @{ Text = 'a list'; Value = @('Ann', 'Lee') }
        @{ Text = 'true'; Value = $true }
        @{ Text = 'an object'; Value = [PSCustomObject]@{ Name = 'jdoe' } }
    ) {
        $config = [PSCustomObject]@{
            Version = '1.0'
            Deployment = @(@{ Name = 'UserSelectionIndex'; Value = 1 }, @{ Name = 'OtherUsername'; Value = $Value })
        }

        Test-ConfigConsistency -Config $config | Should -Match "requires an 'OtherUsername' value"
    }

    It 'reports an error for a null entry in <Category>' -ForEach @(@{ Category = 'Tweaks' }, @{ Category = 'Deployment' }) {
        $config = [PSCustomObject]@{ Version = '1.0'; $Category = @(@{ Name = 'Some'; Value = $true }, $null) }

        Test-ConfigConsistency -Config $config | Should -Match "$Category entries must contain Name and Value properties"
    }

    It 'does not require a username for user mode <Index>' -ForEach @(@{ Index = 0 }, @{ Index = 2 }) {
        $config = [PSCustomObject]@{
            Version = '1.0'
            Deployment = @(@{ Name = 'UserSelectionIndex'; Value = $Index }, @{ Name = 'OtherUsername'; Value = '' })
        }

        Test-ConfigConsistency -Config $config | Should -BeNullOrEmpty
    }
}

Describe 'ConvertTo-ConfigBoolean' {
    It 'returns <Expected> for the <Type> value <Text>' -ForEach @(
        @{ Type = 'boolean'; Text = 'true'; Value = $true; Expected = $true }
        @{ Type = 'boolean'; Text = 'false'; Value = $false; Expected = $false }
        @{ Type = 'string'; Text = 'true'; Value = 'true'; Expected = $true }
        @{ Type = 'string'; Text = 'True'; Value = 'True'; Expected = $true }
        @{ Type = 'string'; Text = 'false'; Value = 'false'; Expected = $false }
        @{ Type = 'string'; Text = 'FALSE'; Value = 'FALSE'; Expected = $false }
        @{ Type = 'string'; Text = 'false with spaces'; Value = ' false '; Expected = $false }
        @{ Type = 'number'; Text = '1'; Value = 1; Expected = $true }
        @{ Type = 'number'; Text = '0'; Value = 0; Expected = $false }
        @{ Type = 'decimal'; Text = '1.0'; Value = [decimal]1.0; Expected = $true }
        @{ Type = 'decimal'; Text = '0.0'; Value = [decimal]0.0; Expected = $false }
        @{ Type = 'double'; Text = '1e0'; Value = [double]1; Expected = $true }
        @{ Type = 'double'; Text = '0e0'; Value = [double]0; Expected = $false }
    ) {
        ConvertTo-ConfigBoolean $Value | Should -Be $Expected
    }

    It 'returns nothing for the <Type> value <Text>' -ForEach @(
        @{ Type = 'string'; Text = '0'; Value = '0' }
        @{ Type = 'string'; Text = 'yes'; Value = 'yes' }
        @{ Type = 'string'; Text = 'empty'; Value = '' }
        @{ Type = 'number'; Text = '2'; Value = 2 }
        @{ Type = 'decimal'; Text = '1.5'; Value = [decimal]1.5 }
        @{ Type = 'double'; Text = '0.5'; Value = [double]0.5 }
        @{ Type = 'null'; Text = 'null'; Value = $null }
        @{ Type = 'array'; Text = 'an array'; Value = @($true) }
    ) {
        ConvertTo-ConfigBoolean $Value | Should -BeNullOrEmpty
    }
}

Describe 'Import-ConfigToParams deployment flags' {
    BeforeEach {
        $script:Params = @{}
        $script:ModernStandbySupported = $false
        # A config that imports nothing is rejected, so every config below also selects one real tweak.
        $script:Features = @{ DisableTelemetry = [PSCustomObject]@{ FeatureId = 'DisableTelemetry'; MinVersion = $null; MaxVersion = $null } }
        $warnings = [System.Collections.Generic.List[string]]::new()
        Mock Write-Warning { $warnings.Add([string]$Message) }
    }

    BeforeAll {
        # Writes a config with the given JSON text for the three deployment flags and imports it.
        function Import-DeploymentFlags {
            param([string]$CreateRestorePoint, [string]$SkipRegistryBackup, [string]$RestartExplorer)

            $entries = @()
            if ($CreateRestorePoint) { $entries += '{ "Name": "CreateRestorePoint", "Value": ' + $CreateRestorePoint + ' }' }
            if ($SkipRegistryBackup) { $entries += '{ "Name": "SkipRegistryBackup", "Value": ' + $SkipRegistryBackup + ' }' }
            if ($RestartExplorer) { $entries += '{ "Name": "RestartExplorer", "Value": ' + $RestartExplorer + ' }' }
            $path = Join-Path $TestDrive 'flags.json'
            Set-Content -LiteralPath $path -Value ('{ "Version": "1.0", "Tweaks": [ { "Name": "DisableTelemetry", "Value": true } ], "Deployment": [ ' + ($entries -join ', ') + ' ] }') -Encoding UTF8

            Import-ConfigToParams -ConfigPath $path -CurrentBuild 22631 | Out-Null
        }
    }

    It 'does not turn on <Flag> when the value is the text false' -ForEach @(
        @{ Flag = 'CreateRestorePoint'; Arguments = @{ CreateRestorePoint = '"false"' } }
        @{ Flag = 'SkipRegistryBackup'; Arguments = @{ SkipRegistryBackup = '"false"' } }
        @{ Flag = 'SkipRegistryBackup'; Arguments = @{ SkipRegistryBackup = '"False"' } }
    ) {
        Import-DeploymentFlags @Arguments

        $script:Params.ContainsKey($Flag) | Should -BeFalse
        $warnings | Should -HaveCount 0
    }

    It 'turns on <Flag> for the text true and for a real boolean' -ForEach @(
        @{ Flag = 'CreateRestorePoint'; Arguments = @{ CreateRestorePoint = '"true"' } }
        @{ Flag = 'CreateRestorePoint'; Arguments = @{ CreateRestorePoint = 'true' } }
        @{ Flag = 'CreateRestorePoint'; Arguments = @{ CreateRestorePoint = '1' } }
        @{ Flag = 'CreateRestorePoint'; Arguments = @{ CreateRestorePoint = '1.0' } }
        @{ Flag = 'SkipRegistryBackup'; Arguments = @{ SkipRegistryBackup = '1e0' } }
        @{ Flag = 'SkipRegistryBackup'; Arguments = @{ SkipRegistryBackup = '"True"' } }
        @{ Flag = 'SkipRegistryBackup'; Arguments = @{ SkipRegistryBackup = 'true' } }
    ) {
        Import-DeploymentFlags @Arguments

        $script:Params[$Flag] | Should -BeTrue
    }

    It 'skips the Explorer restart only when RestartExplorer is false (<Value>)' -ForEach @(
        @{ Value = 'false'; Expected = $true }
        @{ Value = '"false"'; Expected = $true }
        @{ Value = '"False"'; Expected = $true }
        @{ Value = '0'; Expected = $true }
        @{ Value = '0.0'; Expected = $true }
        @{ Value = '0e0'; Expected = $true }
        @{ Value = '1.0'; Expected = $false }
        @{ Value = 'true'; Expected = $false }
        @{ Value = '"true"'; Expected = $false }
    ) {
        Import-DeploymentFlags -RestartExplorer $Value

        $script:Params.ContainsKey('SkipExplorerRestart') | Should -Be $Expected
    }

    It 'ignores an unrecognised <Flag> value and says so' -ForEach @(
        @{ Flag = 'CreateRestorePoint'; Arguments = @{ CreateRestorePoint = '"yes"' } }
        @{ Flag = 'SkipRegistryBackup'; Arguments = @{ SkipRegistryBackup = '"0"' } }
        @{ Flag = 'RestartExplorer'; Arguments = @{ RestartExplorer = '"no"' } }
    ) {
        Import-DeploymentFlags @Arguments

        $script:Params.Keys | Where-Object { $_ -in 'CreateRestorePoint', 'SkipRegistryBackup', 'SkipExplorerRestart' } | Should -HaveCount 0
        $warnings | Should -HaveCount 1
        $warnings[0] | Should -BeLike "Ignoring deployment setting '$Flag'*expected true or false*"
    }
}

Describe 'Get-ConfigDeploymentFlag' {
    BeforeEach {
        $warnings = [System.Collections.Generic.List[string]]::new()
        Mock Write-Warning { $warnings.Add([string]$Message) }
    }

    It 'returns nothing and does not warn when the setting is missing' {
        Get-ConfigDeploymentFlag -Lookup @{ Other = $true } -Name 'SkipRegistryBackup' | Should -BeNullOrEmpty
        $warnings | Should -HaveCount 0
    }

    It 'returns <Expected> for the value <Text> without a warning' -ForEach @(
        @{ Text = 'true'; Value = $true; Expected = $true }
        @{ Text = 'false'; Value = $false; Expected = $false }
        @{ Text = '"false"'; Value = 'false'; Expected = $false }
        @{ Text = '1.0'; Value = [decimal]1.0; Expected = $true }
    ) {
        Get-ConfigDeploymentFlag -Lookup @{ SkipRegistryBackup = $Value } -Name 'SkipRegistryBackup' | Should -Be $Expected
        $warnings | Should -HaveCount 0
    }

    It 'returns nothing and warns with the name and the value for an unsupported value' {
        Get-ConfigDeploymentFlag -Lookup @{ SkipRegistryBackup = 'yes' } -Name 'SkipRegistryBackup' | Should -BeNullOrEmpty

        $warnings | Should -HaveCount 1
        $warnings[0] | Should -BeLike "Ignoring deployment setting 'SkipRegistryBackup'*expected true or false, found 'yes'*"
    }
}
