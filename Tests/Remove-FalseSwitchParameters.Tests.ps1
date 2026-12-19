BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Remove-FalseSwitchParameters.ps1')

    # Stand-in with the same kind of parameters as Win11Debloat.ps1, returning what PowerShell actually binds
    function Get-BoundStandIn {
        [CmdletBinding(SupportsShouldProcess)]
        param (
            [switch]$DisableTelemetry,
            [switch]$DisableRecall,
            [string]$Apps
        )

        $PSBoundParameters
    }
}

Describe 'Remove-FalseSwitchParameters' {
    It 'removes a switch that was explicitly passed as $false' {
        $bound = Get-BoundStandIn -DisableTelemetry:$false

        $bound.ContainsKey('DisableTelemetry') | Should -BeTrue
        Remove-FalseSwitchParameters $bound

        $bound.ContainsKey('DisableTelemetry') | Should -BeFalse
    }

    It 'keeps a switch that was passed without a value' {
        $bound = Get-BoundStandIn -DisableTelemetry

        Remove-FalseSwitchParameters $bound

        $bound.ContainsKey('DisableTelemetry') | Should -BeTrue
    }

    It 'keeps a switch that was explicitly passed as $true' {
        $bound = Get-BoundStandIn -DisableTelemetry:$true

        Remove-FalseSwitchParameters $bound

        $bound.ContainsKey('DisableTelemetry') | Should -BeTrue
    }

    It 'removes -WhatIf:$false so it no longer counts as a dry run' {
        $bound = Get-BoundStandIn -WhatIf:$false -DisableTelemetry

        Remove-FalseSwitchParameters $bound

        $bound.ContainsKey('WhatIf') | Should -BeFalse
        $bound.ContainsKey('DisableTelemetry') | Should -BeTrue
    }

    It 'only removes the false switches when true, false and string parameters are mixed' {
        $bound = Get-BoundStandIn -DisableTelemetry:$false -DisableRecall -Apps 'Default'

        Remove-FalseSwitchParameters $bound

        @($bound.Keys | Sort-Object) | Should -Be @('Apps', 'DisableRecall')
        $bound['Apps'] | Should -Be 'Default'
    }

    It 'keeps a string parameter whose value is empty' {
        $bound = Get-BoundStandIn -Apps ''

        Remove-FalseSwitchParameters $bound

        $bound.ContainsKey('Apps') | Should -BeTrue
    }

    It 'does not write anything to the output' {
        $bound = Get-BoundStandIn -DisableTelemetry:$false -DisableRecall:$false

        $result = Remove-FalseSwitchParameters $bound

        $result | Should -BeNullOrEmpty
        $bound.Count | Should -Be 0
    }

    It 'works on a plain hashtable' {
        $table = @{ DisableTelemetry = [switch]$false; DisableRecall = [switch]$true; Apps = 'Default' }

        Remove-FalseSwitchParameters $table

        @($table.Keys | Sort-Object) | Should -Be @('Apps', 'DisableRecall')
    }
}
