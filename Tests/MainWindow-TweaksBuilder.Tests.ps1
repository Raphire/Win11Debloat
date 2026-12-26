BeforeAll {
    Add-Type -AssemblyName PresentationFramework
    function Import-JsonFile { param($filePath, $expectedVersion) }
    function Start-TweakStateProbe { }
    function Receive-TweakStateProbe { param($Probe) }
    function Test-TweakStateProbeComplete { param($Probe) $true }
    function Test-FeatureApplied { param($FeatureId, $ProbeResults) $false }
    function Get-CurrentGroupActiveIndex { param($Group, $ProbeResults) 0 }

    . (Join-Path $PSScriptRoot '..\Scripts\GUI\MainWindow-TweaksBuilder.ps1')
}

Describe 'Update-CurrentTweakSystemState' {
    BeforeEach {
        $script:UiControlMappings = @{ Feature_One_Combo = @{ Type = 'feature'; FeatureId = 'One' } }
        $script:Features = @{ One = [PSCustomObject]@{ FeatureId = 'One' } }
        $script:PendingTweakStateProbe = $null
        $script:TweakStateProbeResults = $null
        $script:ResultsSeenDuringUpdate = $null

        Mock Import-JsonFile { [PSCustomObject]@{ UiGroups = @([PSCustomObject]@{ GroupId = 'GroupOne' }) } }
        Mock Start-TweakStateProbe { @{ Source = 'fresh' } }
        Mock Receive-TweakStateProbe { [PSCustomObject]@{ Source = $Probe.Source } }
        Mock Update-TweakControlSystemStates { $script:ResultsSeenDuringUpdate = $ProbeResults }
    }

    It 'collects the probe started at launch once and reuses its results on later refreshes' {
        $script:PendingTweakStateProbe = @{ Source = 'launch' }

        Update-CurrentTweakSystemState -Window $null
        $script:ResultsSeenDuringUpdate.Source | Should -Be 'launch'
        $script:PendingTweakStateProbe | Should -BeNullOrEmpty

        $script:ResultsSeenDuringUpdate = $null
        Update-CurrentTweakSystemState -Window $null
        $script:ResultsSeenDuringUpdate.Source | Should -Be 'launch'
        Should -Invoke Receive-TweakStateProbe -Times 1 -Exactly
        Should -Invoke Start-TweakStateProbe -Times 0 -Exactly
        Should -Invoke Update-TweakControlSystemStates -Times 2 -Exactly -ParameterFilter { $GroupMap.ContainsKey('GroupOne') }
    }
}

Describe 'Update-TweakControlSystemStates' {
    It 'passes probe results to the feature and group checks' {
        $window = [System.Windows.Window]::new()
        [System.Windows.NameScope]::SetNameScope($window, [System.Windows.NameScope]::new())
        $checkBox = [System.Windows.Controls.CheckBox]::new()
        $combo = [System.Windows.Controls.ComboBox]::new()
        $window.RegisterName('Feature_One_Check', $checkBox)
        $window.RegisterName('Group_GroupOneCombo', $combo)
        $script:UiControlMappings = @{
            Feature_One_Check   = @{ Type = 'feature'; FeatureId = 'One' }
            Group_GroupOneCombo = @{ Type = 'group'; GroupId = 'GroupOne' }
        }
        $script:Features = @{ One = [PSCustomObject]@{ FeatureId = 'One' } }
        $script:ExpectedProbeResults = [PSCustomObject]@{ OptionalFeatures = @{}; WidgetsPackagesAbsent = $true }
        Mock Test-FeatureApplied { $true }
        Mock Get-CurrentGroupActiveIndex { 2 }

        Update-TweakControlSystemStates -Window $window -GroupMap @{ GroupOne = [PSCustomObject]@{ GroupId = 'GroupOne' } } -ProbeResults $script:ExpectedProbeResults

        $checkBox.SystemState | Should -BeTrue
        $combo.SystemIndex | Should -Be 2
        Should -Invoke Test-FeatureApplied -Times 1 -Exactly -ParameterFilter { [object]::ReferenceEquals($ProbeResults, $script:ExpectedProbeResults) }
        Should -Invoke Get-CurrentGroupActiveIndex -Times 1 -Exactly -ParameterFilter { [object]::ReferenceEquals($ProbeResults, $script:ExpectedProbeResults) }
    }
}

Describe 'Invoke-AfterTweakStateProbe' {
    BeforeEach {
        $script:PendingTweakStateProbe = @{ OptionalFeatures = @{} }
        $script:TweakStateWait = $null
        $script:ActionRuns = 0
        $script:TestWindow = New-Object System.Windows.Window
        $script:TestElement = New-Object System.Windows.Controls.Grid
    }

    AfterEach {
        Stop-TweakStateWait
        $script:PendingTweakStateProbe = $null
    }

    It 'runs the action at once when the probe has finished' {
        Mock Test-TweakStateProbeComplete { $true }

        Invoke-AfterTweakStateProbe -Window $script:TestWindow -BlockedElements @($script:TestElement) -Action { $script:ActionRuns++ }

        $script:ActionRuns | Should -Be 1
        $script:TestElement.IsHitTestVisible | Should -BeTrue
        $script:TweakStateWait | Should -BeNullOrEmpty
    }

    It 'blocks input instead of running the action while the probe is still running' {
        Mock Test-TweakStateProbeComplete { $false }

        Invoke-AfterTweakStateProbe -Window $script:TestWindow -BlockedElements @($script:TestElement, $null) -Action { $script:ActionRuns++ }

        $script:ActionRuns | Should -Be 0
        $script:TestElement.IsHitTestVisible | Should -BeFalse
        $script:TestWindow.Cursor | Should -Be ([System.Windows.Input.Cursors]::AppStarting)
        $script:TweakStateWait.Timer.IsEnabled | Should -BeTrue
    }

    It 'runs the action once, with input restored, when the dispatcher sees the probe finish' {
        $script:ProbeDone = $false
        Mock Test-TweakStateProbeComplete { $script:ProbeDone }
        $script:TestWindow.Width = 1; $script:TestWindow.Height = 1
        $script:TestWindow.Left = -10000; $script:TestWindow.Top = -10000
        $script:TestWindow.WindowStyle = 'None'; $script:TestWindow.ShowInTaskbar = $false; $script:TestWindow.ShowActivated = $false
        $script:TestWindow.Show()
        try {
            $script:InputSeenByAction = $null
            Invoke-AfterTweakStateProbe -Window $script:TestWindow -BlockedElements @($script:TestElement) -Action {
                $script:ActionRuns++
                $script:InputSeenByAction = $script:TestElement.IsHitTestVisible
            }
            $script:ActionRuns | Should -Be 0

            # Pump the dispatcher until the action has run (or a generous deadline passes, so a
            # slow runner does not fail the test), then a little longer: the 30 ms poll gets
            # several more chances to run the action again if it were going to.
            $script:ProbeDone = $true
            $pump = {
                param([TimeSpan]$Duration, [scriptblock]$Until)
                $frame = [System.Windows.Threading.DispatcherFrame]::new()
                $deadline = [DateTime]::UtcNow + $Duration
                $poll = [System.Windows.Threading.DispatcherTimer]::new()
                $poll.Interval = [TimeSpan]::FromMilliseconds(10)
                $poll.Add_Tick({
                    if ([DateTime]::UtcNow -ge $deadline -or ($Until -and (& $Until))) {
                        $poll.Stop()
                        $frame.Continue = $false
                    }
                }.GetNewClosure())
                $poll.Start()
                [System.Windows.Threading.Dispatcher]::PushFrame($frame)
            }
            & $pump ([TimeSpan]::FromSeconds(5)) { $script:ActionRuns -gt 0 }
            & $pump ([TimeSpan]::FromMilliseconds(150)) $null

            $script:ActionRuns | Should -Be 1
            $script:InputSeenByAction | Should -BeTrue
            $script:TweakStateWait | Should -BeNullOrEmpty
        }
        finally {
            $script:TestWindow.Close()
        }
    }

    It 'restores input without running the action when the wait is stopped' {
        Mock Test-TweakStateProbeComplete { $false }
        $timerHolder = @{}
        Invoke-AfterTweakStateProbe -Window $script:TestWindow -BlockedElements @($script:TestElement) -Action { $script:ActionRuns++ }
        $timerHolder.Timer = $script:TweakStateWait.Timer

        Stop-TweakStateWait

        $script:ActionRuns | Should -Be 0
        $script:TestElement.IsHitTestVisible | Should -BeTrue
        $script:TestWindow.Cursor | Should -BeNullOrEmpty
        $timerHolder.Timer.IsEnabled | Should -BeFalse
        $script:TweakStateWait | Should -BeNullOrEmpty
    }
}
