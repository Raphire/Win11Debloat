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
        $script:ResultsSeenDuringUpdate = $null

        Mock Import-JsonFile { [PSCustomObject]@{ UiGroups = @([PSCustomObject]@{ GroupId = 'GroupOne' }) } }
        Mock Start-TweakStateProbe { @{ Source = 'fresh' } }
        Mock Receive-TweakStateProbe { [PSCustomObject]@{ Source = $Probe.Source } }
        Mock Update-TweakControlSystemStates { $script:ResultsSeenDuringUpdate = $ProbeResults }
    }

    It 'uses the probe started at launch once, then starts fresh probes' {
        $script:PendingTweakStateProbe = @{ Source = 'launch' }

        Update-CurrentTweakSystemState -Window $null -ApplyToUi $true
        $script:ResultsSeenDuringUpdate.Source | Should -Be 'launch'
        $script:PendingTweakStateProbe | Should -BeNullOrEmpty
        Should -Invoke Start-TweakStateProbe -Times 0 -Exactly

        Update-CurrentTweakSystemState -Window $null -ApplyToUi $false
        $script:ResultsSeenDuringUpdate.Source | Should -Be 'fresh'
        Should -Invoke Start-TweakStateProbe -Times 1 -Exactly
        Should -Invoke Update-TweakControlSystemStates -Times 1 -Exactly -ParameterFilter { $ApplyToUi -eq $false -and $GroupMap.ContainsKey('GroupOne') }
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

        Update-TweakControlSystemStates -Window $window -ApplyToUi $false -GroupMap @{ GroupOne = [PSCustomObject]@{ GroupId = 'GroupOne' } } -ProbeResults $script:ExpectedProbeResults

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
