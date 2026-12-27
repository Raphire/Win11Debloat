BeforeAll {
    $repoRoot = Join-Path $PSScriptRoot '..'
    foreach ($file in @(
        'AppRemoval\Get-PrimaryAppId', 'AppRemoval\Remove-SelectedApps', 'AppRemoval\Remove-Edge', 'Helpers\Windows-BuildHelpers', 'Helpers\Get-TweakAppRemovalSummary',
        'Helpers\Get-RebootFeatureLabels', 'Features\Backup-RegistryFeatureSelection', 'Features\Feature-Actions', 'Features\Invoke-Changes'
    )) {
        . (Join-Path $repoRoot "Scripts\$file.ps1")
    }
    function Invoke-ForceRemoveEdge { $true }
    function Get-WingetInstalledApps { param($TimeOut, [switch]$NonBlocking) }
    function Test-AppInWingetList { param($appId, $InstalledList) }
    function Reset-InstalledAppxNameCache {}
    function Get-FriendlyTargetUserName { 'all users' }
    function Get-TargetUserForAppRemoval { 'AllUsers' }
    function Generate-AppsList { @('Microsoft.Edge', 'XPFFTQ037JWMHS') }
    function Get-Translation { param($Key, $Field, $Section, $FormatArgs) $Key }
}

Describe 'Request-EdgeForceRemove' {
    BeforeEach {
        $script:Params = @{}
        $script:GuiWindow = $null
        $script:Silent = $false
        Mock Invoke-ForceRemoveEdge { $true }
        Mock Read-Host { 'n' }
        Mock Write-Host {}
        Mock Write-Warning {}
    }

    It 'does not prompt in a silent run and names the option' {
        $script:Silent = $true

        Request-EdgeForceRemove | Should -BeFalse

        Should -Invoke Read-Host -Times 0 -Exactly
        Should -Invoke Invoke-ForceRemoveEdge -Times 0 -Exactly
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*-ForceRemoveEdge*' }
    }

    It 'follows the answer <Answer> in the CLI' -ForEach @(@{ Answer = 'y'; Expected = $true }, @{ Answer = 'n'; Expected = $false }) {
        Mock Read-Host { $Answer }

        Request-EdgeForceRemove | Should -Be $Expected

        Should -Invoke Read-Host -Times 1 -Exactly
    }
}

Describe 'Edge app removal in a run' {
    BeforeEach {
        $script:GuiWindow = $null
        $script:UndoParams = @{}
        $script:ControlParams = @('Silent')
        $script:CancelRequested = $false
        $script:ApplyProgressCallback = $null
        $script:ApplySubStepCallback = $null
        $script:WingetInstalled = $true
        $script:AppRemovalAliases = @{ 'XPFFTQ037JWMHS' = 'Microsoft.Edge' }
        $script:Features = @{
            RemoveApps = [PSCustomObject]@{ FeatureId = 'RemoveApps'; ApplyFunction = 'Remove-UserSelectedApps' }
            ForceRemoveEdge = [PSCustomObject]@{ FeatureId = 'ForceRemoveEdge'; ApplyFunction = 'Remove-EdgeForcefully' }
        }
        $script:Silent = $false
        $script:Params = [System.Collections.Generic.Dictionary[string, object]]::new()
        Mock Test-RunningAsSystem { $false }
        Mock Get-CurrentWindowsBuild { 26200 }
        Mock Get-AppRemovalFunction { 'Remove-Edge' }
        # WinGet leaves Edge installed, as it does outside the EEA
        Mock Remove-WinGetApp { New-AppRemovalOutcome -AppId $app -NeedsWinGetVerification $true }
        Mock Get-WingetInstalledApps { return ,@('Edge') }
        Mock Test-AppInWingetList { $true }
        Mock Read-Host { 'y' }
        Mock Write-Host {}
        Mock Write-Warning {}
    }

    It 'removes and reports Edge once with -ForceRemoveEdge, without a prompt (<First> first, success: <Succeeds>)' -ForEach @(
        @{ First = 'RemoveApps'; Second = 'ForceRemoveEdge'; Succeeds = $true }
        @{ First = 'RemoveApps'; Second = 'ForceRemoveEdge'; Succeeds = $false }
        @{ First = 'ForceRemoveEdge'; Second = 'RemoveApps'; Succeeds = $true }
        @{ First = 'ForceRemoveEdge'; Second = 'RemoveApps'; Succeeds = $false }
    ) {
        Mock Invoke-ForceRemoveEdge { $Succeeds }
        $script:Params.Add($First, $true)
        $script:Params.Add($Second, $true)

        Invoke-AllChanges

        Should -Invoke Read-Host -Times 0 -Exactly
        Should -Invoke Invoke-ForceRemoveEdge -Times 1 -Exactly
        $script:FeatureFailures + $script:AppRemovalFailures | Should -Be $(if ($Succeeds) { 0 } else { 1 })
    }

    It 'reports a failed app removal in a silent run without -ForceRemoveEdge' {
        $script:Silent = $true
        $script:Params.Add('RemoveApps', $true)

        Invoke-AllChanges

        Should -Invoke Read-Host -Times 0 -Exactly
        $script:FeatureFailures | Should -Be 0
        $script:AppRemovalFailures | Should -Be 1
    }
}
