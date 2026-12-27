BeforeAll {
    Add-Type -AssemblyName PresentationFramework
    function Start-TweakStateProbe { }
    function Stop-TweakStateProbe { param($Probe) }
    function Stop-TweakStateWait { }
    . (Join-Path $PSScriptRoot '..\Scripts\GUI\MainWindow-TweaksBuilder.ps1')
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

Describe 'Search boxes' {
    BeforeAll {
        function Find-ParentScrollViewer { param($Element) }

        # The handlers are attached inside Show-MainWindow, so run them without opening the window.
        $ast = [System.Management.Automation.Language.Parser]::ParseFile(
            (Join-Path $PSScriptRoot '..\Scripts\GUI\Show-MainWindow.ps1'), [ref]$null, [ref]$null)
        function Get-TextChangedHandler {
            param([string]$SearchBox)
            $call = $ast.Find({
                param($node)
                $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
                $node.Expression.Extent.Text -eq $SearchBox -and $node.Member.Extent.Text -eq 'Add_TextChanged'
            }, $true)
            return $call.Arguments[0].ScriptBlock.GetScriptBlock()
        }
        $script:AppSearchHandler = Get-TextChangedHandler '$appSearchBox'
        $script:TweakSearchHandler = Get-TextChangedHandler '$tweakSearchBox'
        $script:PreviousCulture = [Threading.Thread]::CurrentThread.CurrentCulture

        # In the test cases, {i} is the Turkish dotless i and {I} the Turkish dotted I, because this file is ASCII.
        function ConvertTo-TurkishText {
            param([string]$Text)
            return $Text.Replace('{i}', [string][char]0x131).Replace('{I}', [string][char]0x130)
        }
    }

    AfterEach { [Threading.Thread]::CurrentThread.CurrentCulture = $script:PreviousCulture }

    It 'finds <Text> with "<Search>" when the regional settings are <Culture>' -ForEach @(
        @{ Culture = 'tr-TR'; Text = 'Instagram'; Search = ' instagram '; Found = $true }
        @{ Culture = 'tr-TR'; Text = 'Irmak'; Search = '{i}rmak'; Found = $true }
        @{ Culture = 'tr-TR'; Text = '{I}ptal'; Search = 'iptal'; Found = $true }
        @{ Culture = 'en-US'; Text = 'Instagram'; Search = 'INSTA'; Found = $true }
        # The app can be shown in Turkish while the regional settings are not
        @{ Culture = 'en-US'; Text = '{I}ptal'; Search = 'iptal'; Found = $true }
        @{ Culture = 'tr-TR'; Text = 'Instagram'; Search = 'missing'; Found = $false }
        @{ Culture = 'tr-TR'; Text = 'Instagram'; Search = '  '; Found = $false }
    ) {
        [Threading.Thread]::CurrentThread.CurrentCulture = $Culture
        $Text = ConvertTo-TurkishText $Text
        $Search = ConvertTo-TurkishText $Search

        $appSearchBox = [PSCustomObject]@{ Text = $Search }
        $appSearchPlaceholder = [PSCustomObject]@{ Visibility = $null }
        $appsPanel = [System.Windows.Controls.StackPanel]::new()
        foreach ($property in 'AppName', 'Tag', 'AppDescription') {
            $app = [System.Windows.Controls.CheckBox]::new()
            $app | Add-Member -NotePropertyName AppName -NotePropertyValue ''
            $app | Add-Member -NotePropertyName AppDescription -NotePropertyValue ''
            $app.$property = "x $Text"
            $null = $appsPanel.Children.Add($app)
        }

        & $script:AppSearchHandler

        $script:AppSearchMatches.Count | Should -Be $(if ($Found) { 3 } else { 0 })

        # A checkbox, a dropdown found by its label, and a dropdown found by one of its options
        $tweakSearchBox = [PSCustomObject]@{ Text = $Search }
        $tweakSearchPlaceholder = [PSCustomObject]@{ Visibility = $null }
        $checkBox = [System.Windows.Controls.CheckBox]@{ Content = "x $Text" }
        $panel = [System.Windows.Controls.StackPanel]::new()
        $null = $panel.Children.Add($checkBox)
        $labels = foreach ($case in @{ Label = "x $Text"; Option = 'x' }, @{ Label = 'x'; Option = "x $Text" }) {
            $label = [System.Windows.Controls.Border]@{ Name = 'Test_LabelBorder'; Child = [System.Windows.Controls.TextBlock]@{ Text = $case.Label } }
            $comboBox = [System.Windows.Controls.ComboBox]::new()
            $null = $comboBox.Items.Add([System.Windows.Controls.ComboBoxItem]@{ Content = $case.Option })
            $null = $panel.Children.Add($label)
            $null = $panel.Children.Add($comboBox)
            $label
        }
        $column = [System.Windows.Controls.StackPanel]::new()
        $column.Resources['SearchHighlightColor'] = [System.Windows.Media.Brushes]::Yellow
        $null = $column.Children.Add([System.Windows.Controls.Border]@{ Child = $panel })
        $window = [System.Windows.Window]::new()
        [System.Windows.NameScope]::SetNameScope($window, [System.Windows.NameScope]::new())
        $window.RegisterName('Column0Panel', $column)

        & $script:TweakSearchHandler

        foreach ($control in @($checkBox) + $labels) {
            ($control.Background -eq [System.Windows.Media.Brushes]::Yellow) | Should -Be $Found
        }
    }
}
