BeforeAll {
    $wingetListScriptPath = Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Test-AppInWingetList.ps1'
    . $wingetListScriptPath
}

Describe 'Test-AppInWingetList' {
    BeforeAll {
        $installedApps = @(
            [PSCustomObject]@{ Id = 'Microsoft.Copilot' }
            [PSCustomObject]@{ Id = 'Microsoft.Edge.Dev' }
            [PSCustomObject]@{ Id = 'MSIX\Microsoft.Edge.GameAssist_1.0.3590.0_x64__8wekyb3d8bbwe' }
            [PSCustomObject]@{ Id = 'MSIX\Contoso.Notes_1.0.0.0_x64__8wekyb3d8bbwe' }
            [PSCustomObject]@{ Id = 'MSIX\ContosoLLC.562882FEEB491_1.0.0.0_x64__8wekyb3d8bbwe' }
            [PSCustomObject]@{ Id = 'MSIX\1234Contoso.Music-Player_1.0.0.0_x64__8wekyb3d8bbwe' }
            [PSCustomObject]@{ Id = 'MSIX\Contoso.TerminalPreview_1.0.0.0_x64__8wekyb3d8bbwe' }
        )
    }

    It 'matches an exact winget ID' {
        Test-AppInWingetList -appId 'Microsoft.Copilot' -InstalledList $installedApps | Should -BeTrue
    }

    It '<Case>' -ForEach @(
        @{ Case = 'matches a whole word of a local ID'; AppId = 'Music'; Expected = $true }
        @{ Case = 'does not match part of a word of a local ID'; AppId = 'Contoso.Terminal'; Expected = $false }
        @{ Case = 'matches a local ID with a publisher'; AppId = 'Contoso.Notes'; Expected = $true }
        @{ Case = 'matches a local ID by its publisher only'; AppId = 'ContosoLLC'; Expected = $true }
        @{ Case = 'does not match Edge when only a preview version and Game Assist are installed'; AppId = 'Microsoft.Edge'; Expected = $false }
    ) {
        Test-AppInWingetList -appId $AppId -InstalledList $installedApps | Should -Be $Expected
    }

    It 'returns false for <Case>' -ForEach @(
        @{ Case = 'an empty installed-app list'; AppId = 'Microsoft.Copilot'; InstalledList = @() }
        @{ Case = 'an app that is not installed'; AppId = 'Missing.App'; InstalledList = $null }
    ) {
        $list = if ($null -eq $InstalledList) { $installedApps } else { $InstalledList }
        Test-AppInWingetList -appId $AppId -InstalledList $list | Should -BeFalse
    }
}

Describe 'Test-AppInShortenedWingetId' {
    It 'returns <Expected> for <AppId> when the ID is <Id>' -ForEach @(
        @{ Id = 'MSIX\Microsoft.Ed~'; AppId = 'Microsoft.Edge'; Expected = $true }
        @{ Id = 'MSIX\Contoso.Flip~'; AppId = 'Flipboard'; Expected = $true }
        @{ Id = 'ARP\Machine\X86\~'; AppId = 'Microsoft.Edge'; Expected = $true }
        @{ Id = 'Microsoft.Ed~'; AppId = 'Microsoft.Edge'; Expected = $true }
        @{ Id = 'Contoso.Micro~'; AppId = 'Microsoft.Edge'; Expected = $false }
        @{ Id = 'Microsoft.Edge~'; AppId = 'Microsoft.Edge'; Expected = $false }
        @{ Id = 'MSIX\Microsoft.MicrosoftSolitaire~'; AppId = 'Microsoft.Edge'; Expected = $false }
        @{ Id = 'MSIX\Contoso.Notes_1.0.~'; AppId = 'Microsoft.Edge'; Expected = $false }
        @{ Id = 'ARP\Machine\X64\{1A2B3C4D-~'; AppId = 'Microsoft.Edge'; Expected = $false }
        @{ Id = 'ARP\Machine\X64\O365BusinessRetail - en-~'; AppId = 'Microsoft.Edge'; Expected = $false }
        @{ Id = 'ARP\Machine\X64\Notepad++ (~'; AppId = 'Microsoft.Edge'; Expected = $false }
        @{ Id = 'MSIX\Contoso.Runtime.~'; AppId = 'Microsoft.Edge'; Expected = $false }
        @{ Id = 'MSIX\Contoso.Runtime.M~'; AppId = 'Microsoft.Edge'; Expected = $false }
        @{ Id = 'ARP\Machine\X64\Steam A~'; AppId = 'ARP\Machine\X86\Microsoft Copilot'; Expected = $false }
        @{ Id = 'ARP\Machine\X64\Contoso App 1.0 (x~'; AppId = 'XP9CXNGPPJ97XX'; Expected = $false }
        @{ Id = 'ARP\Machine\X86\Micro~'; AppId = 'ARP\Machine\X86\Microsoft Copilot'; Expected = $true }
        @{ Id = 'MSIX\Microsoft.~'; AppId = 'Microsoft.Edge'; Expected = $true }
        @{ Id = 'Microsoft.Ed'; AppId = 'Microsoft.Edge'; Expected = $false }
    ) {
        $list = @([PSCustomObject]@{ Id = $Id.Replace('~', [string][char]0x2026) })
        Test-AppInShortenedWingetId -appId $AppId -InstalledList $list | Should -Be $Expected
    }
}
