BeforeAll {
    Add-Type -AssemblyName PresentationFramework
    function Get-AppUsesDarkMode { $false }
    function ConvertTo-LocalizedXaml { param($Xaml) $Xaml -replace '%LANG:\w+%', 'text' }
    function Set-WindowThemeResources { param($window, $usesDarkMode) }
    function Get-Translation { param($Key) $Key }
    function Show-MessageBox { param($Message, $Title, $Button, $Icon, $Owner) }
    function Get-WingetInstalledApps { param($TimeOut, [switch]$NonBlocking) }
    function Import-AppDetailsFromJson { param([switch]$OnlyInstalled, $InstalledList, [switch]$InitialCheckedFromJson) }
    function Attach-ShiftClickBehavior { param($checkbox, $appsPanel, $lastSelectedCheckboxRef) }

    # The real function, except that it runs an action instead of showing the window
    $source = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\Scripts\GUI\Show-AppSelectionWindow.ps1') -Raw
    . ([scriptblock]::Create($source.Replace('$window.ShowDialog()', '(& $script:WhileDialogIsOpen)')))
}

Describe 'Show-AppSelectionWindow' {
    It 'lists every app once and hides the loading indicator when WinGet fails' {
        $script:AppSelectionSchema = Join-Path $PSScriptRoot '..\Schemas\AppSelectionWindow.xaml'
        $script:GuiWindow = $null
        $script:WingetInstalled = $true
        Mock Show-MessageBox { }
        Mock Get-WingetInstalledApps { $null }
        Mock Import-AppDetailsFromJson {
            foreach ($id in 'App.One', 'App.Two') {
                [PSCustomObject]@{ AppId = @($id); AppIdDisplay = $id; DisplayName = $id; IsChecked = $false; Description = $id }
            }
        }
        $script:WhileDialogIsOpen = {
            Load-Apps
            $onlyInstalledBox.IsChecked = $true
            $script:UncheckedInsideEvent = -not $onlyInstalledBox.IsChecked
            $window.Dispatcher.Invoke([System.Windows.Threading.DispatcherPriority]::Background, [action]{ })
            $script:Listed = @($appsPanel.Children | ForEach-Object { $_.Tag })
            $script:OnlyInstalled = $onlyInstalledBox.IsChecked
            $script:LoadingVisibility = $loadingIndicator.Visibility
        }

        Show-AppSelectionWindow

        Should -Invoke Show-MessageBox -Times 1 -Exactly -ParameterFilter { $Message -eq 'AppSelectionWinGetLoadFailedMessage' }
        $script:Listed | Should -Be @('App.One', 'App.Two')
        $script:OnlyInstalled | Should -BeFalse
        # Unchecking it inside its own Checked event would leave the tick on screen
        $script:UncheckedInsideEvent | Should -BeFalse
        $script:LoadingVisibility | Should -Be 'Collapsed'
    }
}
