BeforeAll {
    function Test-StoreSearchSuggestionsDisabledForAllUsers { $false }
    function Test-StoreSearchSuggestionsDisabled { param($StoreAppsDatabase) $false }
    function Get-StoreAppsDatabasePathForUser { param($UserName) 'store.db' }
    function Test-WindowsOptionalFeatureEnabled { param($FeatureName) $false }
    function Get-RegFileOperations { param($regFilePath) @() }
    function Split-RegistryPath { param($path) $null }
    function Get-RegistryRootKey { param($hiveName) $null }

    function New-CurrentStateRegistryKey {
        param([hashtable]$Values = @{}, [hashtable]$Kinds = @{})
        $key = [PSCustomObject]@{ Values = $Values; Kinds = $Kinds; Closed = $false }
        $key | Add-Member ScriptMethod GetValueNames { @($this.Kinds.Keys) }
        $key | Add-Member ScriptMethod GetValueKind { param($name) $this.Kinds[$name] }
        $key | Add-Member ScriptMethod GetValue { param($name, $defaultValue, $options) $this.Values[$name] }
        $key | Add-Member ScriptMethod Close { $this.Closed = $true }
        return $key
    }

    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-TargetProfileName.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Get-CurrentTweakState.ps1')
}

Describe 'Get-ExpectedRegistryValueKind' {
    It 'maps <ValueType> to <Expected>' -ForEach @(
        @{ ValueType = 'DWord'; Expected = [Microsoft.Win32.RegistryValueKind]::DWord }
        @{ ValueType = 'QWord'; Expected = [Microsoft.Win32.RegistryValueKind]::QWord }
        @{ ValueType = 'String'; Expected = [Microsoft.Win32.RegistryValueKind]::String }
        @{ ValueType = 'Binary'; Expected = [Microsoft.Win32.RegistryValueKind]::Binary }
        @{ ValueType = 'Hex2'; Expected = [Microsoft.Win32.RegistryValueKind]::ExpandString }
        @{ ValueType = 'Hex7'; Expected = [Microsoft.Win32.RegistryValueKind]::MultiString }
    ) {
        $operation = [PSCustomObject]@{ ValueType = $ValueType }

        Get-ExpectedRegistryValueKind -Operation $operation | Should -Be $Expected
    }

    It 'returns null for unsupported operation types' {
        Get-ExpectedRegistryValueKind -Operation ([PSCustomObject]@{ ValueType = 'Hex11' }) | Should -BeNullOrEmpty
    }
}

Describe 'Test-FeatureApplied - special features' {
    BeforeEach {
        $script:Params = @{}
        $script:Features = @{
            DisableWidgets = [PSCustomObject]@{}
            DisableStoreSearchSuggestions = [PSCustomObject]@{}
            EnableWindowsSandbox = [PSCustomObject]@{}
            EnableWindowsSubsystemForLinux = [PSCustomObject]@{}
        }
        Mock Get-AppxPackage { $null }
        Mock Test-StoreSearchSuggestionsDisabledForAllUsers { $true }
        Mock Test-StoreSearchSuggestionsDisabled { $true }
        Mock Get-StoreAppsDatabasePathForUser { 'store.db' }
        Mock Test-WindowsOptionalFeatureEnabled { $true }
    }

    It '<Case>' -ForEach @(
        @{ Case = 'treats Widgets as disabled when all related packages are absent'; PresentPackage = $null; Expected = $true; ExpectedCalls = 3 }
        @{ Case = 'treats Widgets as enabled when a related package is present'; PresentPackage = 'MicrosoftWindows.Client.WebExperience'; Expected = $false; ExpectedCalls = 2 }
    ) {
        Mock Get-AppxPackage { param($Name) if ($Name -eq $PresentPackage) { [PSCustomObject]@{ Name = $Name } } }

        Test-FeatureApplied -FeatureId 'DisableWidgets' | Should -Be $Expected
        Should -Invoke Get-AppxPackage -Times $ExpectedCalls -Exactly
    }

    It 'uses <Case> Store detection' -ForEach @(
        @{ Case = 'all-user'; Params = @{ Sysprep = $true }; AllUsersCalls = 1; UserCalls = 0 }
        @{ Case = 'user-specific'; Params = @{}; AllUsersCalls = 0; UserCalls = 1 }
    ) {
        $script:Params = $Params
        Test-FeatureApplied -FeatureId 'DisableStoreSearchSuggestions' | Should -BeTrue
        Should -Invoke Test-StoreSearchSuggestionsDisabledForAllUsers -Times $AllUsersCalls -Exactly
        Should -Invoke Test-StoreSearchSuggestionsDisabled -Times $UserCalls -Exactly -ParameterFilter { $StoreAppsDatabase -eq 'store.db' }
    }

    It 'checks the Store database of <Case>' -ForEach @(
        @{ Case = 'the running user without passing a name'; Params = @{}; Expected = '' }
        @{ Case = 'the user passed with -User'; Params = @{ User = 'Bob' }; Expected = 'Bob' }
    ) {
        $script:Params = $Params
        Test-FeatureApplied -FeatureId 'DisableStoreSearchSuggestions' | Should -BeTrue
        Should -Invoke Get-StoreAppsDatabasePathForUser -Times 1 -Exactly -ParameterFilter { "$UserName" -eq $Expected }
    }

    It 'checks the expected optional feature for Windows Sandbox' {
        Test-FeatureApplied -FeatureId 'EnableWindowsSandbox' | Should -BeTrue
        Should -Invoke Test-WindowsOptionalFeatureEnabled -Times 1 -Exactly -ParameterFilter { $FeatureName -eq 'Containers-DisposableClientVM' }
    }

    It '<Case>' -ForEach @(
        @{ Case = 'reports WSL applied when both optional features are enabled'; DisabledFeature = $null; Expected = $true }
        @{ Case = 'reports WSL not applied when VirtualMachinePlatform is disabled'; DisabledFeature = 'VirtualMachinePlatform'; Expected = $false }
    ) {
        Mock Test-WindowsOptionalFeatureEnabled { param($FeatureName) $FeatureName -ne $DisabledFeature }
        Test-FeatureApplied -FeatureId 'EnableWindowsSubsystemForLinux' | Should -Be $Expected
    }
}

Describe 'Test-FeatureApplied - Store search suggestions' {
    BeforeAll {
        # Compare with the real catalog entry and registry file
        . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-RegFileOperations.ps1')
        . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Registry-PathHelpers.ps1')
        $catalog = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\Config\Features.json') -Raw | ConvertFrom-Json
        $script:storeFeature = $catalog.Features | Where-Object FeatureId -eq 'DisableStoreSearchSuggestions'
    }

    BeforeEach {
        $script:Params = @{}
        $script:RegfilesPath = Join-Path $PSScriptRoot '..\Regfiles'
        $script:Features = @{ DisableStoreSearchSuggestions = $script:storeFeature }
    }

    It 'returns <Expected> when store.db is blocked: <Blocked>, and the setting is: <Setting>' -ForEach @(
        @{ Blocked = $false; Setting = 0; Expected = $true }
        @{ Blocked = $false; Setting = 1; Expected = $false }
        @{ Blocked = $false; Setting = $null; Expected = $false }
        @{ Blocked = $false; Setting = 'missing key'; Expected = $false }
        @{ Blocked = $true; Setting = 0; Expected = $true }
        @{ Blocked = $true; Setting = 1; Expected = $true }
        @{ Blocked = $true; Setting = $null; Expected = $true }
    ) {
        $key = if ($Setting -eq 'missing key') { $null }
        elseif ($null -eq $Setting) { New-CurrentStateRegistryKey }
        else {
            New-CurrentStateRegistryKey -Values @{ IsStoreSuggestionsEnabled = $Setting } -Kinds @{ IsStoreSuggestionsEnabled = [Microsoft.Win32.RegistryValueKind]::DWord }
        }
        $root = [PSCustomObject]@{ Key = $key }
        $root | Add-Member ScriptMethod OpenSubKey { param($path, $writable) if ($path -eq 'Software\Microsoft\Windows\CurrentVersion\SearchSettings') { $this.Key } }
        Mock Get-RegistryRootKey { $root }
        Mock Test-StoreSearchSuggestionsDisabled { $Blocked }

        Test-FeatureApplied -FeatureId 'DisableStoreSearchSuggestions' | Should -Be $Expected
    }
}

Describe 'Test-FeatureApplied - cloud search policy' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-RegFileOperations.ps1')
        . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Registry-PathHelpers.ps1')
        $catalog = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\Config\Features.json') -Raw | ConvertFrom-Json
        $script:cloudFeature = $catalog.Features | Where-Object FeatureId -eq 'DisableCloudSearch'
    }

    It 'returns <Expected> when AllowCloudSearch is: <Setting>' -ForEach @(
        @{ Setting = 0; Expected = $true }
        @{ Setting = 1; Expected = $false }
        @{ Setting = 2; Expected = $false } # The "User Selected" policy option
        @{ Setting = $null; Expected = $false }
    ) {
        $script:Params = @{}
        $script:RegfilesPath = Join-Path $PSScriptRoot '..\Regfiles'
        $script:Features = @{ DisableCloudSearch = $script:cloudFeature }
        # The Bing tweak alone must not count as this tweak
        $values = @{ AllowCortana = 0; CortanaConsent = 0 }
        if ($null -ne $Setting) { $values.AllowCloudSearch = $Setting }
        $kinds = @{}
        foreach ($name in $values.Keys) { $kinds[$name] = [Microsoft.Win32.RegistryValueKind]::DWord }
        $root = [PSCustomObject]@{ Key = New-CurrentStateRegistryKey -Values $values -Kinds $kinds }
        $root | Add-Member ScriptMethod OpenSubKey { param($path, $writable) if ($path -eq 'SOFTWARE\Policies\Microsoft\Windows\Windows Search') { $this.Key } }
        Mock Get-RegistryRootKey { if ($hiveName -eq 'HKEY_LOCAL_MACHINE') { $root } }

        Test-FeatureApplied -FeatureId 'DisableCloudSearch' | Should -Be $Expected
    }
}

Describe 'Test-FeatureApplied - registry preconditions' {
    BeforeEach {
        $script:Params = @{}
        $script:RegfilesPath = $TestDrive
        $script:Features = @{
            NoRegistry = [PSCustomObject]@{ RegistryKey = '' }
            MissingFile = [PSCustomObject]@{ RegistryKey = 'missing.reg' }
            EmptyOperations = [PSCustomObject]@{ RegistryKey = 'empty.reg' }
        }
    }

    It 'returns false for <Case>' -ForEach @(
        @{ Case = 'a feature without registry data'; FeatureId = 'NoRegistry'; ParserBehavior = 'None' }
        @{ Case = 'a missing registry file'; FeatureId = 'MissingFile'; ParserBehavior = 'None' }
        @{ Case = 'an empty registry operation set'; FeatureId = 'EmptyOperations'; ParserBehavior = 'Empty' }
        @{ Case = 'a registry operation parse failure'; FeatureId = 'EmptyOperations'; ParserBehavior = 'Throw' }
    ) {
        if ($ParserBehavior -ne 'None') {
            '' | Set-Content -LiteralPath (Join-Path $TestDrive 'empty.reg')
            if ($ParserBehavior -eq 'Empty') { Mock Get-RegFileOperations { @() } }
            if ($ParserBehavior -eq 'Throw') { Mock Get-RegFileOperations { throw 'parse failed' } }
        }

        Test-FeatureApplied -FeatureId $FeatureId | Should -BeFalse
    }
}

Describe 'Test-FeatureApplied - registry state comparison' {
    BeforeEach {
        $script:Params = @{}
        $script:RegfilesPath = $TestDrive
        $script:Features = @{ RegistryFeature = [PSCustomObject]@{ RegistryKey = 'feature.reg' } }
        '' | Set-Content -LiteralPath (Join-Path $TestDrive 'feature.reg')
        Mock Split-RegistryPath { [PSCustomObject]@{ Hive = 'HKEY_CURRENT_USER'; SubKey = 'Software\Example' } }
    }

    It 'matches set values by kind and normalized unsigned data and closes the key' {
        $key = New-CurrentStateRegistryKey -Values @{ Large = -1L } -Kinds @{ Large = [Microsoft.Win32.RegistryValueKind]::QWord }
        $root = [PSCustomObject]@{ Key = $key }
        $root | Add-Member ScriptMethod OpenSubKey { param($path, $writable) $this.Key }
        Mock Get-RegistryRootKey { $root }
        Mock Get-RegFileOperations { @([PSCustomObject]@{ OperationType = 'SetValue'; KeyPath = 'HKEY_CURRENT_USER\Software\Example'; ValueName = 'Large'; ValueType = 'QWord'; ValueData = [uint64]::MaxValue }) }

        Test-FeatureApplied -FeatureId 'RegistryFeature' | Should -BeTrue
        $key.Closed | Should -BeTrue
    }

    It 'returns false for a value-kind or data mismatch' -ForEach @(
        @{ ActualKind = [Microsoft.Win32.RegistryValueKind]::String; ActualData = '1'; ExpectedType = 'DWord'; ExpectedData = 1 }
        @{ ActualKind = [Microsoft.Win32.RegistryValueKind]::DWord; ActualData = 2; ExpectedType = 'DWord'; ExpectedData = 1 }
    ) {
        $key = New-CurrentStateRegistryKey -Values @{ Enabled = $ActualData } -Kinds @{ Enabled = $ActualKind }
        $root = [PSCustomObject]@{ Key = $key }
        $root | Add-Member ScriptMethod OpenSubKey { param($path, $writable) $this.Key }
        Mock Get-RegistryRootKey { $root }
        Mock Get-RegFileOperations { @([PSCustomObject]@{ OperationType = 'SetValue'; KeyPath = 'HKEY_CURRENT_USER\Software\Example'; ValueName = 'Enabled'; ValueType = $ExpectedType; ValueData = $ExpectedData }) }

        Test-FeatureApplied -FeatureId 'RegistryFeature' | Should -BeFalse
        $key.Closed | Should -BeTrue
    }

    It 'compares binary data in order: <Case>' -ForEach @(
        @{ Case = 'identical bytes'; Actual = @(1, 2, 3); Expected = @(1, 2, 3); Result = $true }
        @{ Case = 'the same bytes in a different order'; Actual = @(1, 2, 3); Expected = @(3, 2, 1); Result = $false }
        @{ Case = 'a different length'; Actual = @(1, 2, 3); Expected = @(1, 2); Result = $false }
        @{ Case = 'a single byte that matches'; Actual = @(1); Expected = 1; Result = $true }
        @{ Case = 'a single zero byte that matches'; Actual = @(0); Expected = 0; Result = $true }
        @{ Case = 'a longer value against a single expected byte'; Actual = @(1, 2); Expected = 1; Result = $false }
        @{ Case = 'an empty value on both sides'; Actual = @(); Expected = $null; Result = $true }
    ) {
        $key = New-CurrentStateRegistryKey -Values @{ Mask = [byte[]]$Actual } -Kinds @{ Mask = [Microsoft.Win32.RegistryValueKind]::Binary }
        $root = [PSCustomObject]@{ Key = $key }
        $root | Add-Member ScriptMethod OpenSubKey { param($path, $writable) $this.Key }
        Mock Get-RegistryRootKey { $root }
        Mock Get-RegFileOperations { @([PSCustomObject]@{ OperationType = 'SetValue'; KeyPath = 'HKEY_CURRENT_USER\Software\Example'; ValueName = 'Mask'; ValueType = 'Binary'; ValueData = $Expected }) }

        Test-FeatureApplied -FeatureId 'RegistryFeature' | Should -Be $Result
    }

    It 'compares multi-string data in order: <Case>' -ForEach @(
        @{ Case = 'identical strings'; Actual = @('one', 'two'); Expected = @('one', 'two'); Result = $true }
        @{ Case = 'the same strings in a different order'; Actual = @('one', 'two'); Expected = @('two', 'one'); Result = $false }
        @{ Case = 'a different length'; Actual = @('one', 'two'); Expected = 'one'; Result = $false }
        @{ Case = 'a single string that matches'; Actual = @('one'); Expected = 'one'; Result = $true }
        @{ Case = 'single strings sharing their first character'; Actual = @('other'); Expected = 'one'; Result = $false }
        @{ Case = 'an empty value on both sides'; Actual = @(); Expected = $null; Result = $true }
    ) {
        $key = New-CurrentStateRegistryKey -Values @{ Items = [string[]]$Actual } -Kinds @{ Items = [Microsoft.Win32.RegistryValueKind]::MultiString }
        $root = [PSCustomObject]@{ Key = $key }
        $root | Add-Member ScriptMethod OpenSubKey { param($path, $writable) $this.Key }
        Mock Get-RegistryRootKey { $root }
        Mock Get-RegFileOperations { @([PSCustomObject]@{ OperationType = 'SetValue'; KeyPath = 'HKEY_CURRENT_USER\Software\Example'; ValueName = 'Items'; ValueType = 'Hex7'; ValueData = $Expected }) }

        Test-FeatureApplied -FeatureId 'RegistryFeature' | Should -Be $Result
        $key.Closed | Should -BeTrue
    }

    It 'treats missing keys and values as successful delete operations' -ForEach @(
        @{ OperationType = 'DeleteKey'; ReturnKey = $false }
        @{ OperationType = 'DeleteValue'; ReturnKey = $true }
    ) {
        $key = New-CurrentStateRegistryKey
        $root = [PSCustomObject]@{ Key = $key; ReturnKey = $ReturnKey }
        $root | Add-Member ScriptMethod OpenSubKey { param($path, $writable) if ($this.ReturnKey) { $this.Key } else { $null } }
        Mock Get-RegistryRootKey { $root }
        Mock Get-RegFileOperations { @([PSCustomObject]@{ OperationType = $OperationType; KeyPath = 'HKEY_CURRENT_USER\Software\Example'; ValueName = 'Gone' }) }

        Test-FeatureApplied -FeatureId 'RegistryFeature' | Should -BeTrue
    }
}

Describe 'Get-CurrentGroupActiveIndex' {
    BeforeEach { Mock Test-FeatureApplied { $false } }

    It 'returns the one-based index of the first fully applied option' {
        $group = [PSCustomObject]@{ Values = @(
            [PSCustomObject]@{ FeatureIds = @('One', 'Missing') }
            [PSCustomObject]@{ FeatureIds = @('Two', 'Three') }
        ) }
        Mock Test-FeatureApplied { param($FeatureId) $FeatureId -in @('Two', 'Three') }

        Get-CurrentGroupActiveIndex -Group $group | Should -Be 2
    }

    It 'returns zero when no option is fully applied' {
        $group = [PSCustomObject]@{ Values = @([PSCustomObject]@{ FeatureIds = @('One') }) }
        Get-CurrentGroupActiveIndex -Group $group | Should -Be 0
    }

    It 'passes probe results on to every feature check' {
        $group = [PSCustomObject]@{ Values = @([PSCustomObject]@{ FeatureIds = @('One', 'Two') }) }
        $script:ExpectedProbeResults = [PSCustomObject]@{ OptionalFeatures = @{}; WidgetsPackagesAbsent = $true }
        Mock Test-FeatureApplied { $true }

        Get-CurrentGroupActiveIndex -Group $group -ProbeResults $script:ExpectedProbeResults | Should -Be 1
        Should -Invoke Test-FeatureApplied -Times 2 -Exactly -ParameterFilter { [object]::ReferenceEquals($ProbeResults, $script:ExpectedProbeResults) }
    }
}

Describe 'Test-AppxPackagesAbsentForAllUsers' {
    It 'reports packages as present when the all-user query fails' {
        Mock Get-AppxPackage { throw [System.UnauthorizedAccessException]::new('Access denied') }

        Test-AppxPackagesAbsentForAllUsers -AppIds 'Package.One' | Should -BeFalse
    }

    It 'reports packages as present when the all-user query writes a non-terminating error' {
        Mock Get-AppxPackage { Write-Error 'Access denied' }

        Test-AppxPackagesAbsentForAllUsers -AppIds 'Package.One' | Should -BeFalse
    }

    It 'reports packages as absent when the query succeeds and finds none' {
        Mock Get-AppxPackage { }

        Test-AppxPackagesAbsentForAllUsers -AppIds 'Package.One', 'Package.Two' | Should -BeTrue
        Should -Invoke Get-AppxPackage -Times 2 -Exactly
    }
}

Describe 'Test-FeatureApplied - probe results' {
    BeforeEach {
        $script:Params = @{}
        $script:Features = @{
            DisableWidgets = [PSCustomObject]@{}
            EnableWindowsSandbox = [PSCustomObject]@{}
            EnableWindowsSubsystemForLinux = [PSCustomObject]@{}
        }
        Mock Get-AppxPackage { [PSCustomObject]@{ Name = $Name } }
        Mock Test-WindowsOptionalFeatureEnabled { $false }
    }

    It 'answers optional-feature and Widgets checks from the probe without querying the system' {
        $probeResults = [PSCustomObject]@{
            OptionalFeatures = @{ 'Containers-DisposableClientVM' = $true; 'Microsoft-Windows-Subsystem-Linux' = $true; 'VirtualMachinePlatform' = $true }
            WidgetsPackagesAbsent = $true
        }

        Test-FeatureApplied -FeatureId 'EnableWindowsSandbox' -ProbeResults $probeResults | Should -BeTrue
        Test-FeatureApplied -FeatureId 'EnableWindowsSubsystemForLinux' -ProbeResults $probeResults | Should -BeTrue
        Test-FeatureApplied -FeatureId 'DisableWidgets' -ProbeResults $probeResults | Should -BeTrue
        Should -Invoke Test-WindowsOptionalFeatureEnabled -Times 0 -Exactly
        Should -Invoke Get-AppxPackage -Times 0 -Exactly
    }

    It 'queries the system for anything the probe did not return' {
        $probeResults = [PSCustomObject]@{
            OptionalFeatures = @{ 'Microsoft-Windows-Subsystem-Linux' = $true }
            WidgetsPackagesAbsent = $null
        }
        Mock Test-WindowsOptionalFeatureEnabled { $true }

        Test-FeatureApplied -FeatureId 'EnableWindowsSubsystemForLinux' -ProbeResults $probeResults | Should -BeTrue
        Test-FeatureApplied -FeatureId 'DisableWidgets' -ProbeResults $probeResults | Should -BeFalse
        Should -Invoke Test-WindowsOptionalFeatureEnabled -Times 1 -Exactly -ParameterFilter { $FeatureName -eq 'VirtualMachinePlatform' }
        Should -Invoke Get-AppxPackage -Times 1 -Exactly
    }
}

Describe 'Tweak state probe' {
    It 'runs only functions that call nothing a fresh runspace lacks' {
        # The probe runs these functions' bodies in a fresh runspace, where Win11Debloat's own
        # functions do not exist; calling one would silently send the GUI back to the slow path.
        $scriptsRoot = Join-Path $PSScriptRoot '..\Scripts\Features'
        $definitions = @{}
        foreach ($file in 'Get-CurrentTweakState.ps1', 'Windows-OptionalFeatures.ps1') {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $scriptsRoot $file), [ref]$null, [ref]$null)
            foreach ($function in $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
                $definitions[$function.Name] = $function
            }
        }

        $probeFunctions = @($definitions['Start-TweakStateProbe'].FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.HashtableAst]
        }, $true) | ForEach-Object { $_.KeyValuePairs } |
            Where-Object { $_.Item1.Extent.Text -eq 'Function' } |
            ForEach-Object { $_.Item2.Extent.Text.Trim("'", '"') })
        $probeFunctions | Sort-Object | Should -Be @('Get-WindowsOptionalFeatureEnabledStates', 'Test-AppxPackagesAbsentForAllUsers')

        $commandNames = @(foreach ($name in $probeFunctions) {
            $definitions[$name].Body.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true) |
                ForEach-Object { $_.GetCommandName() } | Where-Object { $_ }
        }) | Sort-Object -Unique
        $commandNames | Should -Not -BeNullOrEmpty

        $ps = [powershell]::Create()
        try {
            $resolved = @($ps.AddCommand('Get-Command').AddParameter('Name', [string[]]$commandNames).AddParameter('ErrorAction', 'SilentlyContinue').Invoke() |
                ForEach-Object { $_.Name })
        }
        finally { $ps.Dispose() }

        @($commandNames | Where-Object { $_ -notin $resolved }) | Should -BeNullOrEmpty
    }

    It 'runs each query in a background runspace and returns its results' {
        # Stand-ins for the real queries; the probe runs their bodies in fresh runspaces.
        function Get-WindowsOptionalFeatureEnabledStates {
            param([string[]]$FeatureNames)
            $states = @{}
            foreach ($name in $FeatureNames) { $states[$name] = $name -eq 'VirtualMachinePlatform' }
            return $states
        }
        function Test-AppxPackagesAbsentForAllUsers { param([string[]]$AppIds) return ($AppIds.Count -eq 0) }

        $probe = Start-TweakStateProbe
        $probe.Keys | Sort-Object | Should -Be @('OptionalFeatures', 'WidgetsPackagesAbsent')

        $results = Receive-TweakStateProbe -Probe $probe

        $results.OptionalFeatures | Should -BeOfType [hashtable]
        $results.OptionalFeatures.Keys | Sort-Object | Should -Be @(Get-TweakStateOptionalFeatureNames | Sort-Object)
        $results.OptionalFeatures['VirtualMachinePlatform'] | Should -BeTrue
        $results.OptionalFeatures['Containers-DisposableClientVM'] | Should -BeFalse
        # A lone $false must survive the round trip rather than read as "no result".
        $results.WidgetsPackagesAbsent | Should -BeOfType [bool]
        $results.WidgetsPackagesAbsent | Should -BeFalse
    }

    It 'skips queries whose function is not loaded' {
        function Get-Command { param($Name, $CommandType, $ErrorAction) if ($Name -eq 'Test-AppxPackagesAbsentForAllUsers') { [PSCustomObject]@{ ScriptBlock = { $true } } } }

        $probe = Start-TweakStateProbe

        $probe.Keys | Should -Be @('WidgetsPackagesAbsent')
        (Receive-TweakStateProbe -Probe $probe).OptionalFeatures | Should -BeNullOrEmpty
    }

    It 'yields null for a query that <Case>' -ForEach @(
        @{ Case = 'throws'; Script = 'throw "query failed"' }
        @{ Case = 'returns nothing'; Script = '' }
        @{ Case = 'returns several values'; Script = '$true; $false' }
        @{ Case = 'returns the wrong type'; Script = '"yes"' }
    ) {
        $probe = @{}
        foreach ($name in 'OptionalFeatures', 'WidgetsPackagesAbsent') {
            $ps = [powershell]::Create().AddScript($Script)
            $probe[$name] = @{ PowerShell = $ps; Handle = $ps.BeginInvoke() }
        }

        $results = Receive-TweakStateProbe -Probe $probe

        $results.OptionalFeatures | Should -BeNullOrEmpty
        $results.WidgetsPackagesAbsent | Should -BeNullOrEmpty
    }

    It 'stops a probe that is never received' {
        $ps = [powershell]::Create().AddScript('Start-Sleep -Seconds 30')
        $probe = @{ OptionalFeatures = @{ PowerShell = $ps; Handle = $ps.BeginInvoke() } }

        Stop-TweakStateProbe -Probe $probe

        $ps.InvocationStateInfo.State | Should -BeIn @('Stopped', 'Completed')
        { Stop-TweakStateProbe -Probe $null } | Should -Not -Throw
    }
}

Describe 'Test-TweakStateProbeComplete' {
    It 'reports a probe complete only once every query has finished' {
        $done = [powershell]::Create().AddScript('1')
        $running = [powershell]::Create().AddScript('Start-Sleep -Seconds 30')
        try {
            $doneHandle = $done.BeginInvoke()
            $null = $doneHandle.AsyncWaitHandle.WaitOne(10000)
            $probe = @{ OptionalFeatures = @{ PowerShell = $done; Handle = $doneHandle }; WidgetsPackagesAbsent = @{ PowerShell = $running; Handle = $running.BeginInvoke() } }

            Test-TweakStateProbeComplete -Probe $probe | Should -BeFalse
            $probe.Remove('WidgetsPackagesAbsent')
            Test-TweakStateProbeComplete -Probe $probe | Should -BeTrue
            Test-TweakStateProbeComplete -Probe $null | Should -BeTrue
        }
        finally {
            $running.Stop(); $running.Dispose(); $done.Dispose()
        }
    }
}
