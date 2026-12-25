BeforeAll {
    function Start-TweakStateProbe { }
    function Stop-TweakStateProbe { param($Probe) }
    function Stop-TweakStateWait { }
    . (Join-Path $PSScriptRoot '..\Scripts\GUI\Show-MainWindow.ps1')
}

Describe 'Show-MainWindow' {
    It 'leaves no window behind for the CLI when the window fails to open' {
        $script:Lang = [PSCustomObject]@{ LanguageCode = 'en-US' }
        Mock Invoke-MainWindowSession {
            $script:MainWindow = 'window'
            $script:GuiWindow = 'window'
            throw 'Simulated GUI startup failure'
        }

        { Show-MainWindow } | Should -Throw 'Simulated GUI startup failure'

        $script:GuiWindow | Should -BeNullOrEmpty
        $script:MainWindow | Should -BeNullOrEmpty
    }
}
