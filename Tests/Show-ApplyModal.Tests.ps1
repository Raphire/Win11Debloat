BeforeAll {
    Add-Type -AssemblyName PresentationFramework
    function Get-AppUsesDarkMode { $false }
    function ConvertTo-LocalizedXaml { param($Xaml) $Xaml -replace '%LANG:\w+%', 'text' }
    function Set-WindowThemeResources { param($window, $usesDarkMode) }
    function Set-SupportLinkIcon { param($Icon) }
    function Get-Translation { param($Key) $Key }
    function Get-RebootFeatureLabels { }
    function Get-DeferredAppRemovalLabels { }
    function Invoke-AllChanges { }
    function Invoke-RestartExplorer { throw 'Explorer must not be restarted by a test' }

    # The real function, except that it runs the queued work instead of showing the window
    $source = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\Scripts\GUI\Show-ApplyModal.ps1') -Raw
    . ([scriptblock]::Create($source.Replace('$applyWindow.ShowDialog()', 'Invoke-WhileModalIsOpen')))

    function Invoke-WhileModalIsOpen {
        $applyWindow.Add_Closed({ $script:ClosedCount++ })
        $frame = [System.Windows.Threading.DispatcherFrame]::new()
        $applyWindow.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::ApplicationIdle, [action]{ $frame.Continue = $false }) | Out-Null
        [System.Windows.Threading.Dispatcher]::PushFrame($frame)

        $script:AfterRun = @{ Closed = $script:ClosedCount; ButtonEnabled = $applyWindow.FindName('ApplyCancelBtn').IsEnabled }
        & $script:CloseAction
    }
}

Describe 'Show-ApplyModal closing' {
    BeforeEach {
        $script:ApplyChangesWindowSchema = Join-Path $PSScriptRoot '..\Schemas\ApplyChangesWindow.xaml'
        $script:GuiWindow = $null
        $script:CancelRequested = $false
        $script:ClosedCount = 0
        Mock Write-Host { }
        Mock Write-Warning { }
    }

    It 'requests cancellation instead of closing while changes run, and can be closed afterwards, using <Name>' -ForEach @(
        # Alt+F4 also goes through Close
        @{ Name = 'the window'; CloseAction = { $applyWindow.Close() } }
        @{ Name = 'the cancel button'; CloseAction = {
                $applyWindow.FindName('ApplyCancelBtn').RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
            }
        }
    ) {
        $script:CloseAction = $CloseAction
        Mock Invoke-AllChanges {
            & $script:CloseAction
            $script:DuringRun = @{
                Closed        = $script:ClosedCount
                Cancelled     = $script:CancelRequested
                ButtonEnabled = $applyWindow.FindName('ApplyCancelBtn').IsEnabled
            }
        }

        Show-ApplyModal

        $script:DuringRun.Closed | Should -Be 0
        $script:DuringRun.Cancelled | Should -BeTrue
        $script:DuringRun.ButtonEnabled | Should -BeFalse
        $script:AfterRun.Closed | Should -Be 0
        $script:AfterRun.ButtonEnabled | Should -BeTrue
        $script:ApplyCompletionTitleEl.Text | Should -Be 'ApplyCompletionTitleCancelled'
        $script:ClosedCount | Should -Be 1
    }

    It 'closes without requesting cancellation after the run <Name>' -ForEach @(
        @{ Name = 'succeeded'; Run = { }; Title = 'ApplyCompletionTitleSuccess' }
        @{ Name = 'failed'; Run = { throw 'Simulated failure' }; Title = 'ApplyCompletionTitleFailed' }
    ) {
        $script:CloseAction = { $applyWindow.Close() }
        Mock Invoke-AllChanges $Run

        Show-ApplyModal

        $script:ApplyCompletionTitleEl.Text | Should -Be $Title
        $script:ClosedCount | Should -Be 1
        $script:CancelRequested | Should -BeFalse
    }
}
