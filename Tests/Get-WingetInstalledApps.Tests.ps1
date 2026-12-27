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

    It 'rejects the entire inventory for <Case>' -ForEach @(
        @{ Case = 'no rows'; Rows = @() }
        @{ Case = 'only a malformed row'; Rows = @('malformed-row') }
        @{ Case = 'a partial table'; Rows = @('Contoso App  Contoso.App  1.0', 'malformed-row') }
        @{ Case = 'a missing ID with a source'; Rows = @('Contoso App               1.0      winget') }
        @{ Case = 'a missing version with a source'; Rows = @('Contoso App  Contoso.App           winget') }
        @{ Case = 'a shifted ID with a missing version and a source'; Rows = @(('{0,-14}{1,-12}{2,-12}winget' -f 'Other', 'Other.App', '')) }
        @{ Case = 'a missing version'; Rows = @('Contoso App  Contoso.App') }
        @{ Case = 'a missing version after a double space in the name'; Rows = @('Contoso App  Contoso.App  1.0', 'Some  App    Microsoft.Ed') }
        @{ Case = 'a version shifted into the ID field'; Rows = @('Microsoft Edge Microsoft.Edge  131.0   winget') }
        @{ Case = 'a version joined to the ID'; Rows = @('Microsoft Edge  Microsoft.Edge 131.0   winget') }
        @{ Case = 'a version joined to an aligned ID'; Rows = @(('{0,-13}{1,-13}winget' -f 'Contoso App', 'Test.App 1.0')) }
    ) {
        $script:table = @('Name         Id           Version', '---------------------------------') + $Rows
        $script:WingetTestJob = New-WingetTestJob
        Mock Start-Job { $script:WingetTestJob }
        Mock Wait-Job { $script:WingetTestJob }
        Mock Receive-Job { $script:table }

        $null -eq (Get-WingetInstalledApps) | Should -BeTrue
    }

    It 'rejects valid-looking output when winget list exits with an error inside the job' {
        $script:startJobCommand = Get-Command Start-Job -CommandType Cmdlet
        Mock Start-Job {
            $script:WingetTestJob = & $script:startJobCommand -ScriptBlock $ScriptBlock -InitializationScript {
                function winget {
                    $global:LASTEXITCODE = 1
                    'Name         Id           Version'
                    '---------------------------------'
                    'Contoso App  Contoso.App  1.0'
                }
            }
            $script:WingetTestJob
        }

        $null -eq (Get-WingetInstalledApps) | Should -BeTrue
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
            # Older WinGet versions shorten long IDs
            Case = 'app with a shortened ID'; Names = @('Contoso', 'Solitaire'); Ids = @('Contoso.App', "MSIX\Contoso.Sol$([char]0x2026)")
            Table = @(
                'Name      Id                Version'
                '-----------------------------------'
                'Contoso   Contoso.App       1.0'
                "Solitaire MSIX\Contoso.Sol$([char]0x2026) 4.2"
            )
        }
        @{
            # A star is one character that takes two columns
            Case = 'app with a star in its name'; Names = @('Contoso', "$([char]0x2B50) Notes"); Ids = @('Contoso.App', 'Contoso.Notes')
            Table = @(
                'Name     Id            Version'
                '------------------------------'
                'Contoso  Contoso.App   1.0'
                "$([char]0x2B50) Notes Contoso.Notes 1.0"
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
