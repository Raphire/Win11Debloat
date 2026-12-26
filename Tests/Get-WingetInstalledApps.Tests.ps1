BeforeAll {
    function Invoke-NonBlocking { param($ScriptBlock, $ArgumentList) }
    function New-WingetTestJob { Microsoft.PowerShell.Core\Start-Job -ScriptBlock {} }

    . (Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Get-WingetInstalledApps.ps1')
}

Describe 'Get-WingetInstalledApps' {
    BeforeEach {
        $script:WingetInstalled = $true
        $script:WingetTestJob = $null
        Mock Remove-Job {}
    }

    AfterEach {
        if ($null -ne $script:WingetTestJob) {
            Microsoft.PowerShell.Core\Remove-Job -Job $script:WingetTestJob -Force -ErrorAction SilentlyContinue
        }
    }

    It 'returns null without starting a job when winget is unavailable' {
        $script:WingetInstalled = $false
        Mock Start-Job { throw 'Winget should not be started.' }

        Get-WingetInstalledApps | Should -BeNullOrEmpty

        Should -Invoke Start-Job -Times 0 -Exactly
    }

    It 'delegates to the non-blocking runner when requested' {
        Mock Invoke-NonBlocking { @([PSCustomObject]@{ Name = 'App'; Id = 'Contoso.App' }) }

        $result = @(Get-WingetInstalledApps -NonBlocking)

        $result | Should -HaveCount 1
        $result[0].Id | Should -Be 'Contoso.App'
        Should -Invoke Invoke-NonBlocking -Times 1 -Exactly
    }

    It 'returns null when winget output has no table separator' {
        $script:WingetTestJob = New-WingetTestJob
        Mock Start-Job { $script:WingetTestJob }
        Mock Wait-Job { $script:WingetTestJob }
        Mock Receive-Job { @('Name  Id', 'No parseable table') }

        Get-WingetInstalledApps | Should -BeNullOrEmpty
        Should -Invoke Remove-Job -Times 1 -Exactly -ParameterFilter { -not $Force }
    }

    It 'returns an empty collection for a valid table with no data rows' {
        $script:WingetTestJob = New-WingetTestJob
        Mock Start-Job { $script:WingetTestJob }
        Mock Wait-Job { $script:WingetTestJob }
        Mock Receive-Job {
            @(
                'Name                              Id                              Version'
                '-----------------------------------------------------------------------'
            )
        }

        $result = @(Get-WingetInstalledApps)

        $result | Should -HaveCount 1
        @($result[0]).Count | Should -Be 0
    }

    It 'parses valid rows and skips malformed rows' {
        $script:WingetTestJob = New-WingetTestJob
        Mock Start-Job { $script:WingetTestJob }
        Mock Wait-Job { $script:WingetTestJob }
        Mock Receive-Job {
            @(
                'Name                              Id                              Version'
                '-----------------------------------------------------------------------'
                'Contoso App                       Contoso.App                     1.0'
                'malformed-row'
                'Fabrikam Tools                    Fabrikam.Tools                  2.0'
            )
        }

        $result = @(Get-WingetInstalledApps)[0]

        $result | Should -HaveCount 2
        $result.Id | Should -Be @('Contoso.App', 'Fabrikam.Tools')
    }

    It 'parses localized headers and long Unicode display names' {
        $script:WingetTestJob = New-WingetTestJob
        Mock Start-Job { $script:WingetTestJob }
        Mock Wait-Job { $script:WingetTestJob }
        Mock Receive-Job {
            @(
                'Naam                              Id                              Versie'
                '-----------------------------------------------------------------------'
                'Contoso hulpmiddel voor gegevens    Contoso.DataTools                2026.07'
                'Fabrikam Café                      Fabrikam.Cafe                   1.0'
            )
        }

        $result = @(Get-WingetInstalledApps)[0]

        $result | Should -HaveCount 2
        $result[0].Name | Should -Be 'Contoso hulpmiddel voor gegevens'
        $result.Id | Should -Be @('Contoso.DataTools', 'Fabrikam.Cafe')
    }

    It 'reads the <Case>' -ForEach @(
        @{
            Case = 'app with the longest name'; Names = @('Contoso App', 'Contoso Compatibility Fix Database'); Ids = @('Contoso.App', 'ARP\Machine\X64\Fix Database')
            Table = @(
                'Name                               Id                           Version Available Source'
                '---------------------------------------------------------------------------------------'
                'Contoso App                        Contoso.App                  1.0     2.0       winget'
                'Contoso Compatibility Fix Database ARP\Machine\X64\Fix Database Unknown'
            )
        }
        @{
            # Full-width characters take two columns. The second label of the Korean header contains a space.
            Case = 'app with the longest name in full-width characters'; Names = @('Contoso', [regex]::Unescape('\uC571\uC571\uC571\uC571 App')); Ids = @('Contoso.App', 'MSIX\Contoso.Korean_1.0')
            Table = @(
                ([regex]::Unescape('\uC774\uB984') + ' ' * 9 + [regex]::Unescape('\uC7A5\uCE58 ID') + ' ' * 17 + [regex]::Unescape('\uBC84\uC804'))
                '-----------------------------------------'
                'Contoso      Contoso.App             1.0'
                ([regex]::Unescape('\uC571\uC571\uC571\uC571 App') + ' MSIX\Contoso.Korean_1.0 1.0')
            )
        }
        @{
            # Four emoji joined into one, which takes two columns
            Case = 'app with a joined emoji in its name'; Names = @('Contoso', [regex]::Unescape('\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67\u200D\uD83D\uDC66 Family App')); Ids = @('Contoso.App', 'Contoso.Family')
            Table = @(
                'Name            Id                     Version'
                '----------------------------------------------'
                'Contoso         Contoso.App            1.0'
                ([regex]::Unescape('\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67\u200D\uD83D\uDC66 Family App') + '   Contoso.Family         1.0')
            )
        }
    ) {
        $script:table = $Table
        $script:WingetTestJob = New-WingetTestJob
        Mock Start-Job { $script:WingetTestJob }
        Mock Wait-Job { $script:WingetTestJob }
        Mock Receive-Job { $script:table }

        $result = @(Get-WingetInstalledApps)[0]

        $result.Name | Should -Be $Names
        $result.Id | Should -Be $Ids
    }

    It 'returns null and force-removes the job when winget times out' {
        $script:WingetTestJob = New-WingetTestJob
        Mock Start-Job { $script:WingetTestJob }
        Mock Wait-Job { $null }

        Get-WingetInstalledApps | Should -BeNullOrEmpty

        Should -Invoke Remove-Job -Times 1 -Exactly -ParameterFilter { $Force }
    }
}
