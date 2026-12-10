BeforeAll {
    function Invoke-NonBlocking { param($ScriptBlock, $ArgumentList) }
    function Enable-WindowsOptionalFeature {
        param([switch]$Online, $FeatureName, [switch]$All, [switch]$NoRestart)
        [void]$global:OptionalFeatureCalls.Add([PSCustomObject]@{ Action = 'Enable'; Online = $Online; FeatureName = $FeatureName; All = $All; NoRestart = $NoRestart })
    }
    function Disable-WindowsOptionalFeature {
        param([switch]$Online, $FeatureName, [switch]$NoRestart)
        [void]$global:OptionalFeatureCalls.Add([PSCustomObject]@{ Action = 'Disable'; Online = $Online; FeatureName = $FeatureName; All = $false; NoRestart = $NoRestart })
    }
    function Get-WindowsOptionalFeature {
        param([switch]$Online, $FeatureName, $ErrorAction)
        [void]$global:OptionalFeatureQueryCalls.Add([PSCustomObject]@{ Online = $Online; FeatureName = $FeatureName; ErrorAction = $ErrorAction })
        if ($global:OptionalFeatureQueryThrows) {
            throw 'feature service unavailable'
        }
        return [PSCustomObject]@{ State = $global:OptionalFeatureQueryState }
    }

    . (Join-Path $PSScriptRoot '..\Scripts\Features\Windows-OptionalFeatures.ps1')
}

Describe 'Enable-WindowsFeature' {
    BeforeEach {
        Mock Write-Warning {}
        $script:Params = @{}
        Mock Invoke-NonBlocking { [PSCustomObject]@{ Success = $true; Output = $null; Error = $null } }
        Mock Write-Host {}
    }

    It 'schedules the requested feature with the non-blocking runner' {
        Enable-WindowsFeature -FeatureName 'Feature.One' | Should -BeTrue

        Should -Invoke Invoke-NonBlocking -Times 1 -Exactly -ParameterFilter { $ArgumentList -eq 'Feature.One' }
    }

    It 'calls Enable-WindowsOptionalFeature with the expected arguments' {
        $global:OptionalFeatureCalls = [System.Collections.Generic.List[object]]::new()
        Mock Invoke-NonBlocking {
            param($ScriptBlock, $ArgumentList)
            $script:optionalFeatureBlock = $ScriptBlock
            $script:optionalFeatureArguments = $ArgumentList
        }
        Enable-WindowsFeature -FeatureName 'Feature.One' | Should -BeFalse
        & $script:optionalFeatureBlock $script:optionalFeatureArguments

        $global:OptionalFeatureCalls | Should -HaveCount 1
        $global:OptionalFeatureCalls[0].Action | Should -Be 'Enable'
        $global:OptionalFeatureCalls[0].Online | Should -BeTrue
        $global:OptionalFeatureCalls[0].FeatureName | Should -Be 'Feature.One'
        $global:OptionalFeatureCalls[0].All | Should -BeTrue
        $global:OptionalFeatureCalls[0].NoRestart | Should -BeTrue
    }

    It 'writes optional-feature output while returning true' {
        Mock Invoke-NonBlocking {
            param($ScriptBlock, $ArgumentList)
            & $ScriptBlock $ArgumentList
        }
        Mock Enable-WindowsOptionalFeature { [PSCustomObject]@{ State = 'Enabled'; RestartNeeded = $false } }

        Enable-WindowsFeature -FeatureName 'Feature.One' | Should -BeTrue

        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -match 'Enabled' }
    }

    It 'reports the worker error and returns false' {
        Mock Invoke-NonBlocking { [PSCustomObject]@{ Success = $false; Output = $null; Error = 'feature servicing failed' } }

        Enable-WindowsFeature -FeatureName 'Feature.One' | Should -BeFalse

        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -match 'feature servicing failed' }
    }

    It 'does not schedule changes in WhatIf mode' {
        $script:Params = @{ WhatIf = $true }

        Enable-WindowsFeature -FeatureName 'Feature.One'

        Should -Invoke Invoke-NonBlocking -Times 0 -Exactly
    }

    It 'surfaces an optional-feature enable failure from the scheduled script block' {
        Mock Invoke-NonBlocking {
            param($ScriptBlock, $ArgumentList)
            $script:optionalFeatureBlock = $ScriptBlock
            $script:optionalFeatureArguments = $ArgumentList
        }
        Mock Enable-WindowsOptionalFeature { throw 'feature servicing failed' }

        Enable-WindowsFeature -FeatureName 'Feature.One'

        (& $script:optionalFeatureBlock $script:optionalFeatureArguments).Success | Should -BeFalse
    }
}

Describe 'Disable-WindowsFeature' {
    BeforeEach {
        Mock Write-Warning {}
        $script:Params = @{}
        Mock Invoke-NonBlocking { [PSCustomObject]@{ Success = $true; Output = $null; Error = $null } }
        Mock Write-Host {}
    }

    It 'schedules the requested feature with the non-blocking runner' {
        Disable-WindowsFeature -FeatureName 'Feature.One' | Should -BeTrue

        Should -Invoke Invoke-NonBlocking -Times 1 -Exactly -ParameterFilter { $ArgumentList -eq 'Feature.One' }
    }

    It 'calls Disable-WindowsOptionalFeature with the expected arguments' {
        $global:OptionalFeatureCalls = [System.Collections.Generic.List[object]]::new()
        Mock Invoke-NonBlocking {
            param($ScriptBlock, $ArgumentList)
            $script:optionalFeatureBlock = $ScriptBlock
            $script:optionalFeatureArguments = $ArgumentList
        }
        Disable-WindowsFeature -FeatureName 'Feature.One' | Should -BeFalse
        & $script:optionalFeatureBlock $script:optionalFeatureArguments

        $global:OptionalFeatureCalls | Should -HaveCount 1
        $global:OptionalFeatureCalls[0].Action | Should -Be 'Disable'
        $global:OptionalFeatureCalls[0].Online | Should -BeTrue
        $global:OptionalFeatureCalls[0].FeatureName | Should -Be 'Feature.One'
        $global:OptionalFeatureCalls[0].All | Should -BeFalse
        $global:OptionalFeatureCalls[0].NoRestart | Should -BeTrue
    }

    It 'writes optional-feature output while returning true' {
        Mock Invoke-NonBlocking {
            param($ScriptBlock, $ArgumentList)
            & $ScriptBlock $ArgumentList
        }
        Mock Disable-WindowsOptionalFeature { [PSCustomObject]@{ State = 'Disabled'; RestartNeeded = $false } }

        Disable-WindowsFeature -FeatureName 'Feature.One' | Should -BeTrue

        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -match 'Disabled' }
    }

    It 'reports the worker error and returns false' {
        Mock Invoke-NonBlocking { [PSCustomObject]@{ Success = $false; Output = $null; Error = 'feature servicing failed' } }

        Disable-WindowsFeature -FeatureName 'Feature.One' | Should -BeFalse

        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -match 'feature servicing failed' }
    }

    It 'does not schedule changes in WhatIf mode' {
        $script:Params = @{ WhatIf = $true }

        Disable-WindowsFeature -FeatureName 'Feature.One'

        Should -Invoke Invoke-NonBlocking -Times 0 -Exactly
    }

    It 'surfaces an optional-feature disable failure from the scheduled script block' {
        Mock Invoke-NonBlocking {
            param($ScriptBlock, $ArgumentList)
            $script:optionalFeatureBlock = $ScriptBlock
            $script:optionalFeatureArguments = $ArgumentList
        }
        Mock Disable-WindowsOptionalFeature { throw 'feature servicing failed' }

        Disable-WindowsFeature -FeatureName 'Feature.One'

        (& $script:optionalFeatureBlock $script:optionalFeatureArguments).Success | Should -BeFalse
    }
}

Describe 'Test-WindowsOptionalFeatureEnabled' {
    BeforeEach {
        $global:OptionalFeatureQueryCalls = [System.Collections.Generic.List[object]]::new()
        $global:OptionalFeatureQueryThrows = $false
        $global:OptionalFeatureQueryState = 'Disabled'
    }

    It 'returns true for an enabled optional feature' {
        $global:OptionalFeatureQueryState = 'Enabled'

        Test-WindowsOptionalFeatureEnabled -FeatureName 'Feature.One' | Should -BeTrue

        $global:OptionalFeatureQueryCalls | Should -HaveCount 1
        $global:OptionalFeatureQueryCalls[0].Online | Should -BeTrue
        $global:OptionalFeatureQueryCalls[0].FeatureName | Should -Be 'Feature.One'
        $global:OptionalFeatureQueryCalls[0].ErrorAction | Should -Be 'Stop'
    }

    It 'returns false for a non-enabled optional feature' {
        Test-WindowsOptionalFeatureEnabled -FeatureName 'Feature.One' | Should -BeFalse
    }

    It 'returns false when the optional-feature query fails' {
        $global:OptionalFeatureQueryThrows = $true

        Test-WindowsOptionalFeatureEnabled -FeatureName 'Feature.One' | Should -BeFalse
    }
}

Describe 'Get-WindowsOptionalFeatureEnabledStates' {
    BeforeEach {
        Mock Test-Path { $false } -ParameterFilter { $LiteralPath -like '*Component Based Servicing*' }
        Mock Get-WindowsOptionalFeature {
            switch ($FeatureName) {
                'Feature.One' { [PSCustomObject]@{ State = 'Enabled' } }
                'Feature.Two' { [PSCustomObject]@{ State = 'EnablePending' } }
                'Feature.Three' { [PSCustomObject]@{ State = 'Disabled' } }
                default { throw 'unknown feature' }
            }
        }
    }

    It 'answers from one WMI query when no servicing reboot is pending' {
        Mock Get-CimInstance {
            @(
                [PSCustomObject]@{ Name = 'Feature.One'; InstallState = 1 }
                [PSCustomObject]@{ Name = 'Feature.Two'; InstallState = 2 }
                [PSCustomObject]@{ Name = 'Feature.Three'; InstallState = 3 }
            )
        }

        $states = Get-WindowsOptionalFeatureEnabledStates -FeatureNames 'Feature.One', 'Feature.Two', 'Feature.Three'

        $states['Feature.One'] | Should -BeTrue
        $states['Feature.Two'] | Should -BeFalse
        $states['Feature.Three'] | Should -BeFalse
        Should -Invoke Get-CimInstance -Times 1 -Exactly -ParameterFilter { $ClassName -eq 'Win32_OptionalFeature' -and $Filter -eq "Name='Feature.One' OR Name='Feature.Two' OR Name='Feature.Three'" }
        Should -Invoke Get-WindowsOptionalFeature -Times 0 -Exactly
    }

    It 'asks DISM only about features WMI did not answer for' {
        Mock Get-CimInstance { @([PSCustomObject]@{ Name = 'Feature.Three'; InstallState = 2 }; [PSCustomObject]@{ Name = 'Feature.One'; InstallState = 4 }) }

        $states = Get-WindowsOptionalFeatureEnabledStates -FeatureNames 'Feature.One', 'Feature.Three', 'Feature.Missing'

        $states['Feature.One'] | Should -BeTrue
        $states['Feature.Three'] | Should -BeFalse
        $states['Feature.Missing'] | Should -BeFalse
        Should -Invoke Get-WindowsOptionalFeature -Times 1 -Exactly -ParameterFilter { $FeatureName -eq 'Feature.One' }
        Should -Invoke Get-WindowsOptionalFeature -Times 1 -Exactly -ParameterFilter { $FeatureName -eq 'Feature.Missing' }
        Should -Invoke Get-WindowsOptionalFeature -Times 0 -Exactly -ParameterFilter { $FeatureName -eq 'Feature.Three' }
    }

    It 'discards the WMI answers when a servicing reboot becomes pending during the query' {
        $script:PendingChecks = 0
        Mock Test-Path { $script:PendingChecks++; $script:PendingChecks -gt 1 } -ParameterFilter { $LiteralPath -like '*\RebootPending' }
        Mock Get-CimInstance {
            @(
                [PSCustomObject]@{ Name = 'Feature.One'; InstallState = 1 }
                [PSCustomObject]@{ Name = 'Feature.Two'; InstallState = 1 }
            )
        }

        $states = Get-WindowsOptionalFeatureEnabledStates -FeatureNames 'Feature.One', 'Feature.Two'

        # WMI reported Feature.Two as enabled, but DISM sees it as EnablePending.
        $states['Feature.One'] | Should -BeTrue
        $states['Feature.Two'] | Should -BeFalse
        Should -Invoke Get-CimInstance -Times 1 -Exactly
        Should -Invoke Get-WindowsOptionalFeature -Times 2 -Exactly
    }

    It 'queries DISM by name when <Case>' -ForEach @(
        @{ Case = 'a servicing reboot is pending'; PendingKey = 'RebootPending'; CimThrows = $false }
        @{ Case = 'servicing packages are pending'; PendingKey = 'PackagesPending'; CimThrows = $false }
        @{ Case = 'the WMI query fails'; PendingKey = $null; CimThrows = $true }
    ) {
        if ($PendingKey) { Mock Test-Path { $true } -ParameterFilter { $LiteralPath -like "*\$PendingKey" } }
        Mock Get-CimInstance { if ($CimThrows) { throw 'WMI unavailable' }; @([PSCustomObject]@{ Name = 'Feature.Two'; InstallState = 1 }) }

        $states = Get-WindowsOptionalFeatureEnabledStates -FeatureNames 'Feature.One', 'Feature.Two', 'Feature.Missing'

        # A feature awaiting a reboot (EnablePending) is not reported as enabled.
        $states['Feature.One'] | Should -BeTrue
        $states['Feature.Two'] | Should -BeFalse
        $states['Feature.Missing'] | Should -BeFalse
        Should -Invoke Get-WindowsOptionalFeature -Times 3 -Exactly -ParameterFilter { $Online.IsPresent -and $FeatureName }
        Should -Invoke Get-WindowsOptionalFeature -Times 0 -Exactly -ParameterFilter { -not $FeatureName }
        if ($PendingKey) { Should -Invoke Get-CimInstance -Times 0 -Exactly }
    }
}
