BeforeAll {
    function Invoke-NonBlocking { param($ScriptBlock, $ArgumentList, $TimeoutSeconds) }

    . (Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Test-ChromiumUninstallSuccess.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Invoke-ForceRemoveEdge.ps1')

    function Get-TestRegistryRoot {
        return [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:testSubKey, $true)
    }

    function Set-TestUninstaller {
        $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey("$script:testSubKey\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge")
        try { $key.SetValue('UninstallString', 'setup.exe --uninstall') }
        finally { $key.Close() }
    }

    function Get-TestEdgeUpdateKey {
        return [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("$script:testSubKey\SOFTWARE\Microsoft\EdgeUpdateDev")
    }

    function New-TestEdgeUpdateKey {
        param([hashtable]$Values)

        $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey("$script:testSubKey\SOFTWARE\Microsoft\EdgeUpdateDev")
        try {
            foreach ($name in $Values.Keys) { $key.SetValue($name, $Values[$name]) }
        }
        finally { $key.Close() }
    }
}

Describe 'Test-ChromiumUninstallSuccess' {
    It 'returns <Expected> for <Code>' -ForEach @(
        @{ Code = 0; Expected = $true }
        @{ Code = 19; Expected = $true }
        @{ Code = '29'; Expected = $true }
        @{ Code = 20; Expected = $false }
        @{ Code = '119'; Expected = $false }
        @{ Code = '3221225477'; Expected = $false }
        @{ Code = $null; Expected = $false }
    ) {
        Test-ChromiumUninstallSuccess $Code | Should -Be $Expected
    }
}

Describe 'Invoke-ForceRemoveEdge' {
    BeforeEach {
        $script:Params = @{}
        $script:testSubKey = "Software\Win11Debloat\Tests\ForceRemoveEdge-$([guid]::NewGuid().ToString('N'))"
        [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($script:testSubKey).Close()

        # Redirect every filesystem location the function touches into a per-test TestDrive folder
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:originalEnv = @{}
        foreach ($name in 'SystemRoot', 'ProgramData', 'APPDATA', 'PUBLIC', 'USERPROFILE') {
            $script:originalEnv[$name] = [Environment]::GetEnvironmentVariable($name)
            $path = Join-Path $testRoot $name
            New-Item -Path $path -ItemType Directory -Force | Out-Null
            [Environment]::SetEnvironmentVariable($name, $path)
        }
        New-Item -Path (Join-Path $env:SystemRoot 'SystemApps') -ItemType Directory -Force | Out-Null

        $script:edgeStub = Join-Path $env:SystemRoot 'SystemApps\Microsoft.MicrosoftEdge_8wekyb3d8bbwe'
        $script:edgeStubExe = Join-Path $script:edgeStub 'MicrosoftEdge.exe'
        $script:stateDuringUninstall = $null

        Mock Get-EdgeRegistryRoot { Get-TestRegistryRoot }
        Mock Remove-EdgeAutostartValue { $true }
        Mock Write-Host {}
        Mock Write-Warning {}
        Mock Invoke-NonBlocking {
            $edgeUpdateKey = Get-TestEdgeUpdateKey
            try {
                $script:stateDuringUninstall = @{
                    StubExeExists  = Test-Path -Path $script:edgeStubExe
                    AllowUninstall = ($null -ne $edgeUpdateKey) -and ($null -ne $edgeUpdateKey.GetValue('AllowUninstall'))
                }
            }
            finally { if ($edgeUpdateKey) { $edgeUpdateKey.Close() } }
            return 0
        }
    }

    AfterEach {
        foreach ($name in $script:originalEnv.Keys) {
            [Environment]::SetEnvironmentVariable($name, $script:originalEnv[$name])
        }
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($script:testSubKey, $false)
    }

    It 'honors WhatIf without touching the registry or filesystem' {
        $script:Params = @{ WhatIf = $true }

        Invoke-ForceRemoveEdge | Should -BeTrue

        Should -Invoke Get-EdgeRegistryRoot -Times 0 -Exactly
        Test-Path -Path $script:edgeStub | Should -BeFalse
    }

    It 'creates the temporary state for the uninstaller and removes all of it after success' {
        Set-TestUninstaller

        Invoke-ForceRemoveEdge | Should -BeTrue

        $script:stateDuringUninstall.StubExeExists | Should -BeTrue
        $script:stateDuringUninstall.AllowUninstall | Should -BeTrue
        Should -Invoke Invoke-NonBlocking -Times 1 -Exactly -ParameterFilter { $ArgumentList -eq 'setup.exe --uninstall --force-uninstall' }
        Test-Path -Path $script:edgeStub | Should -BeFalse
        Get-TestEdgeUpdateKey | Should -BeNullOrEmpty
        Should -Invoke Write-Warning -Times 0 -Exactly
    }

    It 'cleans up the temporary state when the uninstaller cannot be found' {
        Invoke-ForceRemoveEdge | Should -BeFalse

        Should -Invoke Invoke-NonBlocking -Times 0 -Exactly
        Test-Path -Path $script:edgeStub | Should -BeFalse
        Get-TestEdgeUpdateKey | Should -BeNullOrEmpty
    }

    It 'cleans up the temporary state when the uninstaller fails' {
        Set-TestUninstaller
        Mock Invoke-NonBlocking { 1 }

        Invoke-ForceRemoveEdge | Should -BeFalse

        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*exit code 1*' }
        Test-Path -Path $script:edgeStub | Should -BeFalse
        Get-TestEdgeUpdateKey | Should -BeNullOrEmpty
    }

    It 'treats uninstaller exit code <ExitCode> as success and removes the leftovers' -ForEach @(
        @{ ExitCode = 0 }
        @{ ExitCode = 19 }
        @{ ExitCode = 29 }
    ) {
        Set-TestUninstaller
        $shortcut = Join-Path $env:PUBLIC 'Desktop\Microsoft Edge.lnk'
        New-Item -Path $shortcut -ItemType File -Force | Out-Null
        Mock Invoke-NonBlocking { $ExitCode }

        Invoke-ForceRemoveEdge | Should -BeTrue

        Test-Path -Path $shortcut | Should -BeFalse
        Should -Invoke Remove-EdgeAutostartValue -Times 4 -Exactly
        Should -Invoke Remove-EdgeAutostartValue -Times 2 -Exactly -ParameterFilter { $Name -eq 'MicrosoftEdgeAutoLaunch_*' }
        Should -Invoke Write-Warning -Times 0 -Exactly
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq 'Microsoft Edge was uninstalled' }
        Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -like '*restart*' }
    }

    It 'keeps leftovers on uninstaller exit code <ExitCode>' -ForEach @(
        @{ ExitCode = 20 }
        @{ ExitCode = 21 }
        @{ ExitCode = 93 }
    ) {
        Set-TestUninstaller
        $shortcut = Join-Path $env:PUBLIC 'Desktop\Microsoft Edge.lnk'
        New-Item -Path $shortcut -ItemType File -Force | Out-Null
        Mock Invoke-NonBlocking { $ExitCode }

        Invoke-ForceRemoveEdge | Should -BeFalse

        Test-Path -Path $shortcut | Should -BeTrue
        Should -Invoke Remove-EdgeAutostartValue -Times 0 -Exactly
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -eq "Microsoft Edge uninstaller failed with exit code $ExitCode." }
    }

    It 'reports failure even if the uninstaller already removed its registry entry' {
        Set-TestUninstaller
        Mock Invoke-NonBlocking {
            [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree("$script:testSubKey\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge", $true)
            return 93
        }

        Invoke-ForceRemoveEdge | Should -BeFalse

        Should -Invoke Remove-EdgeAutostartValue -Times 0 -Exactly
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*exit code 93*' }
    }

    It 'cleans up the temporary state when an exception is thrown' {
        Set-TestUninstaller
        Mock Invoke-NonBlocking { throw 'boom' }

        Invoke-ForceRemoveEdge | Should -BeFalse

        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*boom*' }
        Test-Path -Path $script:edgeStub | Should -BeFalse
        Get-TestEdgeUpdateKey | Should -BeNullOrEmpty
    }

    It 'only warns when the temporary stub cannot be removed after a successful uninstall' {
        Set-TestUninstaller
        Mock Remove-Item { throw 'locked' } -ParameterFilter { $Path -eq $script:edgeStub }

        Invoke-ForceRemoveEdge | Should -BeTrue

        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*temporary Edge stub*locked*' -and $WarningAction -eq 'Continue' }
        Get-TestEdgeUpdateKey | Should -BeNullOrEmpty
    }

    It 'leaves a pre-existing stub directory and executable untouched' {
        Set-TestUninstaller
        New-Item -Path $script:edgeStub -ItemType Directory | Out-Null
        Set-Content -Path $script:edgeStubExe -Value 'real'

        Invoke-ForceRemoveEdge | Should -BeTrue

        Get-Content -Path $script:edgeStubExe | Should -Be 'real'
    }

    It 'creates a missing executable in a pre-existing stub directory and removes only that file' {
        Set-TestUninstaller
        New-Item -Path $script:edgeStub -ItemType Directory | Out-Null
        Set-Content -Path (Join-Path $script:edgeStub 'other.txt') -Value 'keep'

        Invoke-ForceRemoveEdge | Should -BeTrue

        $script:stateDuringUninstall.StubExeExists | Should -BeTrue
        Test-Path -Path $script:edgeStubExe | Should -BeFalse
        Get-Content -Path (Join-Path $script:edgeStub 'other.txt') | Should -Be 'keep'
    }

    It 'keeps a pre-existing AllowUninstall value' {
        Set-TestUninstaller
        New-TestEdgeUpdateKey -Values @{ AllowUninstall = 'keep' }

        Invoke-ForceRemoveEdge | Should -BeTrue

        $key = Get-TestEdgeUpdateKey
        try { $key.GetValue('AllowUninstall') | Should -Be 'keep' }
        finally { $key.Close() }
    }

    It 'removes only its own AllowUninstall value from a pre-existing EdgeUpdateDev key' {
        Set-TestUninstaller
        New-TestEdgeUpdateKey -Values @{ Other = 'keep' }

        Invoke-ForceRemoveEdge | Should -BeTrue

        $script:stateDuringUninstall.AllowUninstall | Should -BeTrue
        $key = Get-TestEdgeUpdateKey
        try {
            $key | Should -Not -BeNullOrEmpty
            $key.GetValueNames() | Should -Not -Contain 'AllowUninstall'
            $key.GetValue('Other') | Should -Be 'keep'
        }
        finally { if ($key) { $key.Close() } }
    }

    It 'keeps a pre-existing empty EdgeUpdateDev key' {
        Set-TestUninstaller
        New-TestEdgeUpdateKey -Values @{}

        Invoke-ForceRemoveEdge | Should -BeTrue

        $key = Get-TestEdgeUpdateKey
        try {
            $key | Should -Not -BeNullOrEmpty
            $key.ValueCount | Should -Be 0
        }
        finally { if ($key) { $key.Close() } }
    }
}
