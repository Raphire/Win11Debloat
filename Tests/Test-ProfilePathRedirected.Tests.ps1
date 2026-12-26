BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Test-ProfilePathRedirected.ps1')
}

Describe 'Test-ProfilePathRedirected' {
    BeforeEach {
        $script:profileRoot = Join-Path $TestDrive ("Users\Alice-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:target = Join-Path $TestDrive ("Target-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:localState = Join-Path $script:profileRoot 'AppData\Local\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState'
        New-Item -ItemType Directory -Path $script:target -Force | Out-Null
        $script:junction = $null
    }

    AfterEach {
        # Remove the junction itself, never its target, before TestDrive is cleaned up
        if ($script:junction -and (Test-Path -LiteralPath $script:junction)) {
            [System.IO.Directory]::Delete($script:junction, $false)
        }
    }

    It 'returns false for a normal profile path' {
        New-Item -ItemType Directory -Path $script:localState -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $script:localState 'start2.bin') -Value 'layout'

        Test-ProfilePathRedirected -Path (Join-Path $script:localState 'start2.bin') | Should -BeFalse
    }

    It 'returns false when the path does not exist yet' {
        Test-ProfilePathRedirected -Path (Join-Path $script:localState 'start2.bin') | Should -BeFalse
    }

    It 'returns true when a part of the path cannot be inspected' {
        # An invalid name gives an error other than "not found"
        Test-ProfilePathRedirected -Path "$script:localState\start|2.bin" | Should -BeTrue
    }

    It 'returns true for a path outside any profile AppData folder' {
        # TestDrive itself usually lies below the current user's AppData, so use a literal path
        Test-ProfilePathRedirected -Path 'D:\Data\start2.bin' | Should -BeTrue
    }

    It 'returns true when <Name> is a junction' -ForEach @(
        @{ Name = 'LocalState'; Relative = 'AppData\Local\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState' }
        @{ Name = 'the package folder'; Relative = 'AppData\Local\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy' }
        @{ Name = 'AppData'; Relative = 'AppData' }
    ) {
        $script:junction = Join-Path $script:profileRoot $Relative
        New-Item -ItemType Directory -Path (Split-Path -Path $script:junction -Parent) -Force | Out-Null
        New-Item -ItemType Junction -Path $script:junction -Target $script:target | Out-Null

        Test-ProfilePathRedirected -Path (Join-Path $script:localState 'start2.bin') | Should -BeTrue
    }
}

Describe 'Assert-ProfilePathNotRedirected' {
    It 'accepts normal paths' {
        Mock Test-ProfilePathRedirected { $false }

        { Assert-ProfilePathNotRedirected -Path 'C:\first', 'C:\second' } | Should -Not -Throw
        Should -Invoke Test-ProfilePathRedirected -Times 2 -Exactly
    }

    It 'throws and names the path when any of the paths is redirected' {
        Mock Test-ProfilePathRedirected { $Path -eq 'C:\second' }

        { Assert-ProfilePathNotRedirected -Path 'C:\first', 'C:\second' } | Should -Throw "*'C:\second' is redirected*"
    }
}
