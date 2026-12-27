BeforeAll {
    $repoRoot = Join-Path $PSScriptRoot '..'
    foreach ($file in @(
        'AppRemoval\Get-PrimaryAppId', 'AppRemoval\Test-AppInWingetList', 'AppRemoval\Test-ChromiumUninstallSuccess', 'AppRemoval\Remove-SelectedApps',
        'AppRemoval\Remove-Copilot', 'Helpers\Windows-BuildHelpers', 'Helpers\Get-TweakAppRemovalSummary', 'Helpers\Get-RebootFeatureLabels', 'Features\Backup-RegistryFeatureSelection',
        'Features\Feature-Actions', 'Features\Invoke-Changes'
    )) {
        . (Join-Path $repoRoot "Scripts\$file.ps1")
    }
    function Invoke-NonBlocking { param($ScriptBlock, $ArgumentList, $TimeoutSeconds) }
    function Get-WingetInstalledApps { param($TimeOut, [switch]$NonBlocking) }
    function Reset-InstalledAppxNameCache {}
    function Get-FriendlyTargetUserName { 'all users' }
    function Get-TargetUserForAppRemoval { 'AllUsers' }
    function Get-UserName { 'Alice' }
    function Resolve-UserSid { param($UserName) 'S-1-5-21-0-0-0-1002' }
    function Generate-AppsList { @('XP9CXNGPPJ97XX', 'Microsoft.Copilot', 'ARP\Machine\X86\Microsoft Copilot') }
    function Get-Translation { param($Key, $Field, $Section, $FormatArgs) $Key }

    $script:AppsListFilePath = Join-Path $repoRoot 'Config\Apps.json'
    $script:NotFound = -1978335212
}

Describe 'Copilot removal in a run' {
    BeforeEach {
        $script:GuiWindow = $null
        $script:UndoParams = @{}
        $script:ControlParams = @('User', 'Sysprep')
        $script:CancelRequested = $false
        $script:ApplyProgressCallback = $null
        $script:ApplySubStepCallback = $null
        $script:WingetInstalled = $true
        $script:WingetDeferredRemovals = @{}
        $script:AppRemovalFunctionCache = $null
        $script:Features = @{ RemoveApps = [PSCustomObject]@{ FeatureId = 'RemoveApps'; ApplyFunction = 'Remove-UserSelectedApps' } }
        $script:Params = @{ RemoveApps = $true }

        # The desktop version before and after the uninstall commands, as WinGet lists it, and the exit code for each ID
        $script:listAfter = @('Microsoft.365Copilot')
        $script:storeExitCode = $script:NotFound
        $script:localExitCode = $script:NotFound
        $script:output = @()
        Mock Test-RunningAsSystem { $false }
        Mock Get-CurrentWindowsBuild { 26200 }
        Mock Invoke-NonBlocking {
            $code = if ("$ArgumentList" -like 'ARP\*') { $script:localExitCode } else { $script:storeExitCode }
            if ($code -eq 'timeout') { throw 'Operation timed out after 120 seconds' }
            [PSCustomObject]@{ ExitCode = $code; Output = $script:output }
        }
        Mock Get-WingetInstalledApps { return ,@($script:listAfter | ForEach-Object { [PSCustomObject]@{ Id = $_ } }) }
        Mock Remove-AppxApp { New-AppRemovalOutcome -AppId $app }
        Mock Set-RunOnceWingetTask { $true }
        Mock Write-Host {}
        Mock Write-Warning {}
        Mock Write-Error {}
    }

    It 'removes the Store package via Appx and tries both WinGet IDs' {
        Invoke-AllChanges

        Should -Invoke Remove-AppxApp -Times 1 -Exactly
        Should -Invoke Remove-AppxApp -Times 1 -Exactly -ParameterFilter { $app -eq 'Microsoft.Copilot' -and $targetUser -eq 'AllUsers' }
        Should -Invoke Invoke-NonBlocking -Times 2 -Exactly
        Should -Invoke Invoke-NonBlocking -Times 1 -Exactly -ParameterFilter { $ArgumentList -eq 'XP9CXNGPPJ97XX' }
        Should -Invoke Invoke-NonBlocking -Times 1 -Exactly -ParameterFilter { $ArgumentList -eq 'ARP\Machine\X86\Microsoft Copilot' }
    }

    It 'reports Copilot as one app in the log and progress' {
        $progress = [System.Collections.Generic.List[string]]::new()
        $script:ApplySubStepCallback = { param($Text, $Index, $Count) $progress.Add("$Index/$Count") }

        Invoke-AllChanges
        $progress.Count | Should -Be 0
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '1 app selected for removal' }

        Mock Generate-AppsList { @('XP9CXNGPPJ97XX', 'Microsoft.Copilot', 'ARP\Machine\X86\Microsoft Copilot', 'One.App') }
        Invoke-AllChanges
        $progress | Select-Object -Unique | Should -Be @('1/2', '2/2')
    }

    It 'reports success when Copilot is gone and <Case>' -ForEach @(
        @{ Case = 'was not installed'; Store = -1978335212; Local = -1978335212 }
        @{ Case = 'the Store ID removed it'; Store = 0; Local = -1978335212 }
        @{ Case = 'only the local ID found it'; Store = -1978335212; Local = 0 }
        @{ Case = 'the Store ID failed'; Store = -1978335184; Local = 0 }
        @{ Case = 'the Store ID timed out'; Store = 'timeout'; Local = 0 }
        @{ Case = 'the msstore source could not be searched'; Store = -1978335212; Local = 0; Output = 'Failed when searching source; results will not be included: msstore' }
        @{ Case = 'no source could be searched'; Store = -1978335212; Local = -1978335212; Output = @('Failed when searching source: msstore', 'Failed when searching source: winget') }
    ) {
        $script:storeExitCode = $Store
        $script:localExitCode = $Local
        $script:output = @($Output)

        Invoke-AllChanges

        $script:AppRemovalFailures | Should -Be 0
        $script:AppRemovalVerificationUnavailable | Should -BeFalse
    }

    It 'reports one failed app when <Installed> is still installed (exit code <ExitCode>)' -ForEach @(
        @{ Installed = 'ARP\Machine\X86\Microsoft Copilot'; ExitCode = -1978335184 }
        @{ Installed = 'ARP\Machine\X86\Microsoft Copilot'; ExitCode = 0 }
        @{ Installed = 'XP9CXNGPPJ97XX'; ExitCode = -1978335184 }
    ) {
        $script:storeExitCode = $script:localExitCode = $ExitCode
        $script:listAfter += $Installed

        Invoke-AllChanges

        $script:AppRemovalFailures | Should -Be 1
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq 'Unable to uninstall Microsoft Copilot via WinGet' }
    }

    It 'reports <Failures> failed app(s) when the app list is unavailable and the local ID returned <Local> after a failed Store ID' -ForEach @(
        @{ Local = 0; Failures = 0 }
        @{ Local = -1978335184; Failures = 1 }
    ) {
        $script:storeExitCode = 'timeout'
        $script:localExitCode = $Local
        Mock Get-WingetInstalledApps { $null }

        Invoke-AllChanges

        $script:AppRemovalFailures | Should -Be $Failures
        $script:AppRemovalVerificationUnavailable | Should -Be ($Failures -eq 0)
    }

    It 'reports one failed app when only the Store package could not be removed' {
        Mock Remove-AppxApp { New-AppRemovalOutcome -AppId $app -Failed $true }

        Invoke-AllChanges

        $script:AppRemovalFailures | Should -Be 1
    }

    It 'counts <Failures> failures without WinGet when desktop Copilot is <Case>' -ForEach @(
        @{ Case = 'absent'; Lookup = { throw [System.Management.Automation.ItemNotFoundException]::new() }; Failures = 0 }
        @{ Case = 'installed'; Lookup = { [PSCustomObject]@{} }; Failures = 1 }
        @{ Case = 'unknown'; Lookup = { throw 'Access denied' }; Failures = 1 }
    ) {
        $script:WingetInstalled = $false
        Mock Get-Item $Lookup

        Invoke-AllChanges

        $script:AppRemovalFailures | Should -Be $Failures
        $script:FeatureFailures | Should -Be 0
        $script:AppRemovalVerificationUnavailable | Should -BeFalse
        Should -Invoke Remove-AppxApp -Times 1 -Exactly
        Should -Invoke Write-Error -Times $Failures -Exactly
        Should -Invoke Get-Item -Times 1 -Exactly -ParameterFilter { $LiteralPath -like 'HKLM:\SOFTWARE*\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Copilot' }
    }

    It 'handles a named <Case> without WinGet when desktop Copilot is absent' -ForEach @(
        @{ Case = 'current user'; Target = 'EXAMPLE\Alice'; Lookups = 1; Scheduled = 0 }
        @{ Case = 'other user'; Target = 'EXAMPLE\Bob'; Lookups = 0; Scheduled = 1 }
    ) {
        $script:WingetInstalled = $false
        $script:namedTarget = $Target
        Mock Get-TargetUserForAppRemoval { $script:namedTarget }
        Mock Resolve-UserSid { [Security.Principal.WindowsIdentity]::GetCurrent().User.Value } -ParameterFilter { $UserName -eq 'EXAMPLE\Alice' }
        Mock Get-Item { throw [System.Management.Automation.ItemNotFoundException]::new() }

        Invoke-AllChanges

        $script:AppRemovalFailures | Should -Be 0
        $script:FeatureFailures | Should -Be 0
        $script:AppRemovalVerificationUnavailable | Should -BeFalse
        Should -Invoke Get-Item -Times $Lookups -Exactly
        Should -Invoke Set-RunOnceWingetTask -Times $Scheduled -Exactly
    }

    It 'schedules only the local ID with -<Option> when <Case>' -ForEach @(
        foreach ($option in 'User', 'Sysprep') {
            @{ Option = $option; Case = 'the Store ID removed Copilot'; Store = 0; Local = -1978335212 }
            @{ Option = $option; Case = 'only the local ID removed Copilot'; Store = -1978335212; Local = 0 }
            @{ Option = $option; Case = 'Copilot was not installed'; Store = -1978335212; Local = -1978335212 }
            @{ Option = $option; Case = 'WinGet reported success but Copilot remains installed'; Store = 0; Local = 0; Listed = 'ARP\Machine\X86\Microsoft Copilot' }
        }
    ) {
        $script:Params[$Option] = if ($Option -eq 'User') { 'Bob' } else { $true }
        $script:storeExitCode = $Store
        $script:localExitCode = $Local
        if ($Listed) { $script:listAfter += $Listed }

        Invoke-AllChanges

        Should -Invoke Invoke-NonBlocking -Times 2 -Exactly
        Should -Invoke Set-RunOnceWingetTask -Times 1 -Exactly
        Should -Invoke Set-RunOnceWingetTask -Times 1 -Exactly -ParameterFilter { $Target.AllUsers -and $appId -eq 'ARP\Machine\X86\Microsoft Copilot' }
        Should -Invoke Get-WingetInstalledApps -Times 0 -Exactly
        $script:WingetDeferredRemovals.Keys | Should -Contain 'ARP\Machine\X86\Microsoft Copilot'
        $script:AppRemovalFailures | Should -Be 0
    }

    It 'schedules only the local ID with -Sysprep when <Case>' -ForEach @(
        @{ Case = 'WinGet is not installed'; Installed = $false; Listed = @() }
        @{ Case = 'the direct uninstall failed'; Installed = $true; Listed = 'ARP\Machine\X86\Microsoft Copilot' }
        @{ Case = 'the uninstall of a version installed by WinGet failed'; Installed = $true; Listed = 'XP9CXNGPPJ97XX' }
    ) {
        $script:listAfter += $Listed
        $script:Params['Sysprep'] = $true
        $script:WingetInstalled = $Installed
        $script:storeExitCode = $script:localExitCode = -1978335184

        Invoke-AllChanges

        Should -Invoke Set-RunOnceWingetTask -Times 1 -Exactly
        Should -Invoke Set-RunOnceWingetTask -Times 1 -Exactly -ParameterFilter { $Target.AllUsers -and $appId -eq 'ARP\Machine\X86\Microsoft Copilot' }
        $script:AppRemovalFailures | Should -Be 0
        $script:AppRemovalVerificationUnavailable | Should -BeFalse
    }

    It 'only schedules the local ID when another user is targeted' {
        Mock Get-TargetUserForAppRemoval { 'Bob' }

        Invoke-AllChanges

        Should -Invoke Invoke-NonBlocking -Times 0 -Exactly
        Should -Invoke Set-RunOnceWingetTask -Times 1 -Exactly
        Should -Invoke Set-RunOnceWingetTask -Times 1 -Exactly -ParameterFilter { $Target.UserName -eq 'Bob' -and $appId -eq 'ARP\Machine\X86\Microsoft Copilot' }
        Should -Invoke Remove-AppxApp -Times 1 -Exactly -ParameterFilter { $targetUser -eq 'Bob' }
    }
}
