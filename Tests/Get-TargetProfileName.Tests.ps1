BeforeAll {
    $repoRoot = Join-Path $PSScriptRoot '..'
    foreach ($file in @(
        'FileIO\Import-JsonFile', 'FileIO\Import-LanguageFile', 'Helpers\Resolve-UserProfilePath', 'Helpers\Get-UserName',
        'Helpers\Get-UserDirectory', 'Helpers\Get-TargetProfileName', 'Helpers\Test-ProfilePathRedirected',
        'Features\Replace-StartMenu', 'Features\Set-StoreSearchSuggestions', 'Features\Feature-Actions', 'Features\Invoke-Changes'
    )) {
        . (Join-Path $repoRoot "Scripts\$file.ps1")
    }
    function Wait-ForKeyPress { param([int]$ExitCode) }
    function Import-RegistryFile { param($message, $path) $true }

    $script:LanguagesPath = Join-Path $repoRoot 'Config\Languages'
    $script:Lang = Import-LanguageFile -LanguageCode 'en-US'
    $script:Features = @{}
    foreach ($feature in (Get-Content (Join-Path $repoRoot 'Config\Features.json') -Raw -Encoding UTF8 | ConvertFrom-Json).Features) {
        $script:Features[$feature.FeatureId] = $feature
    }
    $script:startMenuFile = 'Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState\start2.bin'
    $script:storeFile = 'Packages\Microsoft.WindowsStore_8wekyb3d8bbwe\LocalState\store.db'
}

Describe 'Get-TargetProfileName' {
    It 'returns <Expected> for <Case>' -ForEach @(
        @{ Case = 'Sysprep'; Params = @{ Sysprep = $true }; Expected = 'Default' }
        @{ Case = 'Sysprep with a user'; Params = @{ Sysprep = $true; User = 'Alice' }; Expected = 'Default' }
        @{ Case = 'another user'; Params = @{ User = 'Alice' }; Expected = 'Alice' }
        @{ Case = 'the running user'; Params = @{}; Expected = $null }
    ) {
        $script:Params = $Params
        Get-TargetProfileName | Should -Be $Expected
    }
}

Describe 'Target profile of feature actions' {
    BeforeEach {
        $script:previousLocalAppData = $env:LOCALAPPDATA
        $script:previousUserName = $env:USERNAME

        # A running user whose name does not resolve to a profile, and an empty Default profile
        $script:testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $env:USERNAME = 'PC$'
        $env:LOCALAPPDATA = Join-Path $script:testRoot 'Users\Renamed\AppData\Local'
        $script:currentStartMenu = Join-Path $env:LOCALAPPDATA $script:startMenuFile
        $script:defaultProfile = Join-Path $script:testRoot 'Users\Default'
        New-Item -ItemType File -Path $script:currentStartMenu -Force | Out-Null
        New-Item -ItemType Directory -Path $script:defaultProfile -Force | Out-Null
        Set-Content -LiteralPath $script:currentStartMenu -Value 'pins of the running user'

        $script:AssetsPath = Join-Path $script:testRoot 'Assets'
        New-Item -ItemType Directory -Path (Join-Path $script:AssetsPath 'Start') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $script:AssetsPath 'Start\start2.bin') -Value 'blank'
        $script:customTemplate = Join-Path $script:testRoot 'custom.bin'
        Set-Content -LiteralPath $script:customTemplate -Value 'custom'

        $script:Params = @{}
        $script:CompletedFeatures = [ordered]@{}
        $script:FeatureFailures = 0
        $script:AppRemovalFailures = 0
        $script:CancelRequested = $false
        $script:ApplyProgressCallback = $null

        Mock Resolve-UserProfileContext {
            if ($UserName -eq 'Default') { [PSCustomObject]@{ ProfilePath = $script:defaultProfile } }
        }
        Mock Set-StoreSearchSuggestionsDisabled { $true }
        Mock Set-StoreSearchSuggestionsEnabled { $true }
        Mock Import-RegistryFile { $true }
        Mock Wait-ForKeyPress {}
        Mock Write-Host {}
        Mock Write-Warning {}
    }

    AfterEach {
        $env:LOCALAPPDATA = $script:previousLocalAppData
        $env:USERNAME = $script:previousUserName
    }

    It '<FeatureId> changes the Default profile in Sysprep mode, not the running user' -ForEach @(
        @{ FeatureId = 'ClearStart'; Expected = 'blank' }
        @{ FeatureId = 'ReplaceStart'; Expected = 'custom' }
    ) {
        $script:Params = @{ Sysprep = $true; ReplaceStart = $script:customTemplate }

        Invoke-FeatureApply -FeatureId $FeatureId | Should -BeTrue

        Get-Content -LiteralPath (Join-Path $script:defaultProfile "AppData\Local\$script:startMenuFile") | Should -Be $Expected
        Get-Content -LiteralPath $script:currentStartMenu | Should -Be 'pins of the running user'
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '> * for user Default...' }
    }

    It '<FeatureId> changes the profile of the user given with -User' -ForEach @(
        @{ FeatureId = 'ClearStart'; Expected = 'blank' }
        @{ FeatureId = 'ReplaceStart'; Expected = 'custom' }
    ) {
        # The name in -User can differ from the name of the profile folder
        $script:Params = @{ User = 'Alice'; ReplaceStart = $script:customTemplate }
        $script:aliceProfile = Join-Path $script:testRoot 'Users\Alice.PC'
        $aliceStartMenu = Join-Path $script:aliceProfile "AppData\Local\$script:startMenuFile"
        New-Item -ItemType File -Path $aliceStartMenu -Force | Out-Null
        Mock Resolve-UserProfileContext { [PSCustomObject]@{ ProfilePath = $script:aliceProfile } } -ParameterFilter { $UserName -eq 'Alice' }

        Invoke-FeatureApply -FeatureId $FeatureId | Should -BeTrue

        Get-Content -LiteralPath $aliceStartMenu | Should -Be $Expected
        Get-Content -LiteralPath $script:currentStartMenu | Should -Be 'pins of the running user'
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '> * for user Alice...' }
    }

    It 'changes Store search suggestions of the user given with -User' {
        $script:Params = @{ User = 'Alice' }
        $script:aliceProfile = Join-Path $script:testRoot 'Users\Alice.PC'
        New-Item -ItemType Directory -Path $script:aliceProfile -Force | Out-Null
        Mock Resolve-UserProfileContext { [PSCustomObject]@{ ProfilePath = $script:aliceProfile } } -ParameterFilter { $UserName -eq 'Alice' }

        Invoke-FeatureApply -FeatureId 'DisableStoreSearchSuggestions' | Should -BeTrue

        $expected = Join-Path $script:aliceProfile "AppData\Local\$script:storeFile"
        Should -Invoke Set-StoreSearchSuggestionsDisabled -Times 1 -Exactly -ParameterFilter { $StoreAppsDatabase -eq $expected }
    }

    It '<FeatureId> works for a running user whose name cannot be resolved' -ForEach @(
        @{ FeatureId = 'ClearStart'; Expected = 'blank' }
        @{ FeatureId = 'ReplaceStart'; Expected = 'custom' }
    ) {
        $script:Params = @{ ReplaceStart = $script:customTemplate }

        Invoke-FeatureApply -FeatureId $FeatureId | Should -BeTrue

        Get-Content -LiteralPath $script:currentStartMenu | Should -Be $Expected
        Should -Invoke Resolve-UserProfileContext -Times 0 -Exactly
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '> * for user PC$...' }
    }

    It 'changes both the registry setting and the database block for Store search suggestions' {
        $script:RegfilesPath = Join-Path $PSScriptRoot '..\Regfiles'

        Invoke-FeatureApply -FeatureId 'DisableStoreSearchSuggestions' | Should -BeTrue
        Should -Invoke Import-RegistryFile -Times 1 -Exactly -ParameterFilter { $path -eq 'Disable_Store_Search_Suggestions.reg' }
        Should -Invoke Set-StoreSearchSuggestionsDisabled -Times 1 -Exactly

        Invoke-FeatureUndo -FeatureId 'DisableStoreSearchSuggestions' | Should -BeTrue
        Should -Invoke Import-RegistryFile -Times 1 -Exactly -ParameterFilter { $path -eq 'Undo\Enable_Store_Search_Suggestions.reg' }
        Should -Invoke Set-StoreSearchSuggestionsEnabled -Times 1 -Exactly
    }

    It 'changes Store search suggestions for a running user whose name cannot be resolved' {
        Invoke-FeatureApply -FeatureId 'DisableStoreSearchSuggestions' | Should -BeTrue
        Invoke-FeatureUndo -FeatureId 'DisableStoreSearchSuggestions' | Should -BeTrue

        $expected = Join-Path $env:LOCALAPPDATA $script:storeFile
        Should -Invoke Set-StoreSearchSuggestionsDisabled -Times 1 -Exactly -ParameterFilter { $StoreAppsDatabase -eq $expected }
        Should -Invoke Set-StoreSearchSuggestionsEnabled -Times 1 -Exactly -ParameterFilter { $StoreAppsDatabase -eq $expected }
        Should -Invoke Resolve-UserProfileContext -Times 0 -Exactly
    }

    It 'reports a failed lookup for -User as failed changes and continues the run' {
        $script:Params = @{ User = 'Missing'; ReplaceStart = $script:customTemplate }
        $script:Features['LastFeature'] = [PSCustomObject]@{ RegistryKey = $null; ApplyFunction = 'Stop-WidgetProcesses' }
        Mock Stop-WidgetProcesses { $true }

        Invoke-ApplyFeatures -FeatureIds 'ClearStart', 'ReplaceStart', 'DisableStoreSearchSuggestions', 'LastFeature' -StartStep 1 -TotalSteps 5
        Invoke-UndoFeatures -FeatureIds 'DisableStoreSearchSuggestions' -StartStep 5 -TotalSteps 5

        $script:FeatureFailures | Should -Be 4
        @($script:CompletedFeatures.Keys) | Should -Be 'LastFeature'
        Should -Invoke Write-Warning -Times 4 -Exactly -ParameterFilter { $Message -like 'Failed to *Unable to find user directory path for user Missing' }
        Should -Invoke Wait-ForKeyPress -Times 0 -Exactly
        Get-Content -LiteralPath $script:currentStartMenu | Should -Be 'pins of the running user'
    }

    It 'throws from Get-UserDirectory when the lookup <Case>' -ForEach @(
        @{ Case = 'finds nothing'; Result = { $null }; Expected = 'Unable to find user directory path for user Alice' }
        @{ Case = 'fails'; Result = { throw 'lookup broke' }; Expected = '*for user Alice*lookup broke' }
    ) {
        Mock Resolve-UserProfileContext $Result

        { Get-UserDirectory -userName 'Alice' -throwIfPathNotFound $false } | Should -Throw $Expected
    }
}

Describe 'Target profile check at startup' {
    BeforeAll {
        # Run the real check from Win11Debloat.ps1, with its exit replaced.
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path (Join-Path $repoRoot 'Win11Debloat.ps1')).Path, [ref]$null, [ref]$null)
        $check = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.TryStatementAst] -and $node.Body.Extent.Text -like '*Get-UserDirectory*' }, $true))
        $check.Count | Should -Be 1
        $script:startupCheck = [scriptblock]::Create($check[0].Extent.Text)
    }

    BeforeEach {
        Mock Resolve-UserProfileContext { if ($UserName -eq 'Alice') { [PSCustomObject]@{ ProfilePath = $TestDrive } } }
        Mock Write-Error {}
        Mock Wait-ForKeyPress {}
    }

    It 'stops with exit code 1 when the <Case> profile cannot be found' -ForEach @(
        @{ Case = 'Default'; Params = @{ Sysprep = $true } }
        @{ Case = '-User'; Params = @{ User = 'Missing' } }
        @{ Case = 'empty -User'; Params = @{ User = '' } }
        @{ Case = '-AppRemovalTarget'; Params = @{ User = 'Alice'; AppRemovalTarget = 'Missing' } }
    ) {
        $script:Params = $Params
        & $script:startupCheck

        Should -Invoke Write-Error -Times 1 -Exactly
        Should -Invoke Wait-ForKeyPress -Times 1 -Exactly -ParameterFilter { $ExitCode -eq 1 }
    }

    It 'continues when the targets exist' {
        $script:Params = @{ User = 'Alice'; AppRemovalTarget = 'CurrentUser' }
        & $script:startupCheck

        Should -Invoke Wait-ForKeyPress -Times 0 -Exactly
    }
}
