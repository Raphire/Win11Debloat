BeforeAll {
    function Get-TargetUserForAppRemoval { 'AllUsers' }
    function Get-WingetInstalledApps { param($TimeOut, [switch]$NonBlocking) return ,@() }
    function Invoke-NonBlocking { param($ScriptBlock, $ArgumentList, $TimeoutSeconds) }
    function Get-UserName { 'Alice' }
    function Get-Translation { param($Key, $FormatArgs) if ($FormatArgs) { return "$Key $($FormatArgs -join ' ')" }; return $Key }
    function Invoke-ForceRemoveEdge {}
    function Show-MessageBox { 'No' }
    function Invoke-WithTargetUserHive { param($TargetUserName, $ScriptBlock, $ArgumentObject) }
    function Invoke-RegistryOperation { param($Operation, $RegFilePath) }
    function Resolve-UserProfileContext { param($UserName) $null }
    function Resolve-UserSid { param($UserName) 'S-1-5-21-0-0-0-1002' }

    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-AppDetailsFromJson.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Test-AppInWingetList.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Get-PrimaryAppId.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Remove-SelectedApps.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Remove-OneDrive.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Remove-Edge.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Test-ChromiumUninstallSuccess.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Invoke-ForceRemoveEdge.ps1')
}

Describe 'Remove-SelectedApps' {
    BeforeAll { $script:RealRemoveWinGetApp = (Get-Command Remove-WinGetApp).ScriptBlock }

    BeforeEach {
        $script:Params = @{}
        $script:CancelRequested = $false
        $script:ApplySubStepCallback = $null
        $script:WingetInstalled = $true
        $script:WingetDeferredRemovals = @{}
        $script:AppRemovalFailures = 0
        $script:AppRemovalIssues = @{}
        Mock Get-TargetUserForAppRemoval { 'AllUsers' }
        Mock Get-AppRemovalFunction { 'Remove-AppxApp' }
        Mock Remove-WinGetApp { New-AppRemovalOutcome -AppId $app -NeedsWinGetVerification $true }
        Mock Remove-AppxApp { New-AppRemovalOutcome -AppId $app }
        Mock Test-AppInWingetList { $false }
        Mock Get-WingetInstalledApps { return ,@() }
        Mock Request-EdgeForceRemove {}
        Mock Write-Host {}
    }

    It 'succeeds without removing anything for an empty list' {
        Remove-SelectedApps @() | Should -BeTrue
        Should -Invoke Remove-WinGetApp -Times 0 -Exactly
        Should -Invoke Remove-AppxApp -Times 0 -Exactly
        $script:AppRemovalFailures | Should -Be 0
    }

    It 'honors WhatIf without invoking either removal backend' {
        $script:Params = @{ WhatIf = $true }
        Remove-SelectedApps -appsList @('One.App', 'Two.App')
        Should -Invoke Remove-WinGetApp -Times 0 -Exactly
        Should -Invoke Remove-AppxApp -Times 0 -Exactly
        Should -Invoke Write-Host -Times 2 -Exactly -ParameterFilter { $Object -like '*WhatIf*Remove App*' }
    }

    It 'dispatches each app to its configured removal function' {
        Mock Get-AppRemovalFunction { param($appId) if ($appId -eq 'Winget.App') { 'Remove-WinGetApp' } else { 'Remove-AppxApp' } }
        Remove-SelectedApps -appsList @('Winget.App', 'Appx.App')
        Should -Invoke Remove-WinGetApp -Times 1 -Exactly -ParameterFilter { $app -eq 'Winget.App' }
        Should -Invoke Remove-AppxApp -Times 1 -Exactly -ParameterFilter { $app -eq 'Appx.App' }
    }

    It 'verifies WinGet removals against the fetched Winget list' {
        Mock Get-AppRemovalFunction { 'Remove-WinGetApp' }
        Mock Get-WingetInstalledApps { return ,@([PSCustomObject]@{ Id = 'Other.App' }) }
        Remove-SelectedApps -appsList @('Winget.App')
        Should -Invoke Test-AppInWingetList -Times 1 -Exactly -ParameterFilter { $appId -eq 'Winget.App' -and $InstalledList[0].Id -eq 'Other.App' }
    }

    It 'skips immediate inventory verification for a deferred WinGet uninstall' {
        Mock Get-AppRemovalFunction { 'Remove-WinGetApp' }
        Mock Remove-WinGetApp {
            $script:WingetDeferredRemovals[$app] = 'AllUsers'
            return (New-AppRemovalOutcome -AppId $app)
        }

        Remove-SelectedApps -appsList @('Winget.App') | Should -BeTrue

        Should -Invoke Get-WingetInstalledApps -Times 0 -Exactly
    }

    It 'skips an already deferred app within a list and across removal calls' {
        Mock Get-AppRemovalFunction { 'Remove-WinGetApp' }
        Mock Remove-WinGetApp {
            $script:WingetDeferredRemovals[$app] = 'AllUsers'
            return (New-AppRemovalOutcome -AppId $app)
        }

        Remove-SelectedApps -appsList @('One.App', 'One.App') | Should -BeTrue
        Remove-SelectedApps -appsList @('One.App') | Should -BeTrue

        Should -Invoke Remove-WinGetApp -Times 1 -Exactly -ParameterFilter { $app -eq 'One.App' }
        Should -Invoke Get-WingetInstalledApps -Times 0 -Exactly
        $script:WingetDeferredRemovals['One.App'] | Should -Be 'AllUsers'
        $script:AppRemovalFailures | Should -Be 0
    }

    It 'continues removing and verifying other apps while preserving deferrals' {
        $script:WingetDeferredRemovals = @{ 'One.App' = 'AllUsers'; 'Other.App' = 'Bob' }
        Mock Get-AppRemovalFunction { 'Remove-WinGetApp' }

        Remove-SelectedApps -appsList @('One.App', 'New.App') | Should -BeTrue

        Should -Invoke Remove-WinGetApp -Times 1 -Exactly -ParameterFilter { $app -eq 'New.App' }
        Should -Invoke Test-AppInWingetList -Times 1 -Exactly -ParameterFilter { $appId -eq 'New.App' }
        $script:WingetDeferredRemovals['One.App'] | Should -Be 'AllUsers'
        $script:WingetDeferredRemovals['Other.App'] | Should -Be 'Bob'
    }

    It 'stops before the first removal when cancellation is requested' {
        $script:CancelRequested = $true
        Remove-SelectedApps -appsList @('One.App')
        Should -Invoke Remove-WinGetApp -Times 0 -Exactly
        Should -Invoke Remove-AppxApp -Times 0 -Exactly
    }

    It 'counts failed Appx removals and reports them' {
        Mock Remove-AppxApp { New-AppRemovalOutcome -AppId $app -Failed $true }

        Remove-SelectedApps -appsList @('One.App')

        $script:AppRemovalFailures | Should -Be 1
    }

    It 'drops the installed-Appx cache even when cancellation follows a removal' {
        $script:InstalledAppxNameCache = @{ 'One.App' = $true }
        Mock Remove-AppxApp {
            # Invalidation must happen after removal, not just before the loop.
            $script:InstalledAppxNameCache.ContainsKey('One.App') | Should -BeTrue
            $script:CancelRequested = $true
            return (New-AppRemovalOutcome -AppId $app)
        }

        Remove-SelectedApps -appsList @('One.App', 'Two.App') | Should -BeFalse

        ($null -eq $script:InstalledAppxNameCache) | Should -BeTrue
        Should -Invoke Remove-AppxApp -Times 1 -Exactly
    }

    It 'counts a failed WinGet removal' {
        Mock Get-AppRemovalFunction { 'Remove-WinGetApp' }
        Mock Remove-WinGetApp { New-AppRemovalOutcome -AppId $app -Failed $true -NeedsWinGetVerification $true }
        Mock Test-AppInWingetList { $true }
        Mock Write-Host {}

        Remove-SelectedApps -appsList @('One.App')

        $script:AppRemovalFailures | Should -Be 1
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq 'Unable to uninstall One.App via WinGet' -and $ForegroundColor -eq 'Red' }
    }

    It 'does not report an app that is gone after the WinGet command <Case>' -ForEach @(
        @{ Case = 'throws'; Command = { throw 'winget failed' } }
        @{ Case = 'returns an error'; Command = { [PSCustomObject]@{ ExitCode = -1978335184; Output = @() } } }
    ) {
        Mock Get-AppRemovalFunction { 'Remove-WinGetApp' }
        Mock Remove-WinGetApp { & $script:RealRemoveWinGetApp -app $app }
        Mock Invoke-NonBlocking $Command

        Remove-SelectedApps -appsList @('One.App') | Should -BeTrue

        $script:AppRemovalFailures | Should -Be 0
        $script:AppRemovalIssues.Count | Should -Be 0
    }

    It 'records <Status> when <App> is not in the app list after WinGet <Case>' -ForEach @(
        @{ App = 'Microsoft.OneDrive'; Case = 'cannot search its source'; ExitCode = -1978335212; Source = ': winget'; Status = 'Unverified' }
        @{ App = 'Microsoft.OneDrive'; Case = 'cannot search another source'; ExitCode = -1978335212; Source = ': msstore'; Status = $null }
        @{ App = 'XP9CXNGPPJ97XX'; Case = 'cannot search its source'; ExitCode = -1978335212; Source = ": 'msstore'"; Status = 'Unverified' }
        @{ App = 'XP9CXNGPPJ97XX'; Case = 'cannot search another source'; ExitCode = -1978335212; Source = ': winget'; Status = $null }
        @{ App = 'XP9CXNGPPJ97XX'; Case = 'does not find it'; ExitCode = -1978335212; Source = ''; Status = $null }
        @{ App = 'XP9CXNGPPJ97XX'; Case = 'uninstalls it'; ExitCode = 0; Source = ': msstore'; Status = $null }
        @{ App = 'XP9CXNGPPJ97XX'; Case = 'fails to uninstall it'; ExitCode = -1978335184; Source = ''; Status = 'Failed' }
        @{ App = 'XP9CXNGPPJ97XX'; Case = 'times out'; ExitCode = $null; Source = ''; Status = 'Failed' }
        @{ App = 'XP9CXNGPPJ97XX'; Case = 'reports Chromium exit code 19'; ExitCode = -1978335184; Source = ''; Code = ': 19'; Status = $null }
        @{ App = 'XP9CXNGPPJ97XX'; Case = 'reports Chromium exit code 29'; ExitCode = -1978335184; Source = ''; Code = ': 29'; Status = $null }
        @{ App = 'XP9CXNGPPJ97XX'; Case = 'reports exit code 119'; ExitCode = -1978335184; Source = ''; Code = ': 119'; Status = 'Failed' }
        @{ App = 'XP9CXNGPPJ97XX'; Case = 'reports a crashed uninstaller'; ExitCode = -1978335184; Source = ''; Code = ': 3221225477'; Status = 'Failed' }
    ) {
        $script:exitCode = $ExitCode
        $script:output = @('The `msstore` source requires that you view the agreements.', "Fout bij het doorzoeken van de bron$Source", "Verwijderen mislukt met afsluitcode$Code", 'No installed package found matching input criteria.')
        Mock Get-AppRemovalFunction { 'Remove-WinGetApp' }
        Mock Remove-WinGetApp { & $script:RealRemoveWinGetApp -app $app }
        Mock Invoke-NonBlocking {
            if ($null -eq $script:exitCode) { throw 'Operation timed out after 120 seconds' }
            [PSCustomObject]@{ ExitCode = $script:exitCode; Output = $script:output }
        }
        Mock Write-Error {}

        Remove-SelectedApps -appsList @($App) | Should -Be ($null -eq $Status)

        $script:AppRemovalIssues[$App] | Should -Be $Status
    }

    It 'records a failed direct uninstall when WinGet is not installed' {
        $script:WingetInstalled = $false
        Mock Get-AppRemovalFunction { 'Remove-WinGetApp' }
        Mock Remove-WinGetApp { & $script:RealRemoveWinGetApp -app $app }
        Mock Write-Error {}

        Remove-SelectedApps -appsList @('XP9CXNGPPJ97XX') | Should -BeFalse

        $script:AppRemovalIssues['XP9CXNGPPJ97XX'] | Should -Be 'Failed'
    }

    It 'counts no failure for the Store ID of Edge when <Case>' -ForEach @(
        @{ Case = 'Edge is gone'; Installed = $false }
        @{ Case = 'forced removal succeeds'; Installed = $true }
    ) {
        $script:edgeInstalled = $Installed
        Mock Get-AppRemovalFunction { 'Remove-Edge' }
        Mock Remove-WinGetApp { New-AppRemovalOutcome -AppId $app -NeedsWinGetVerification $true -CommandFailed $true -AbsenceInconclusive ($app -like 'XP*') }
        Mock Test-AppInWingetList { $script:edgeInstalled -and $appId -eq 'Microsoft.Edge' }
        Mock Request-EdgeForceRemove { $true }

        Remove-SelectedApps -appsList @('Microsoft.Edge', 'XPFFTQ037JWMHS') | Should -BeTrue

        $script:AppRemovalIssues.Count | Should -Be 0
    }

    It 'counts a failed WinGet scheduling result for a target user' {
        $script:Params = @{ User = 'Alice' }
        Mock Get-AppRemovalFunction { 'Remove-WinGetApp' }
        Mock Remove-WinGetApp { New-AppRemovalOutcome -AppId $app -Failed $true -NeedsWinGetVerification $true }
        Mock Test-AppInWingetList { $false }

        Remove-SelectedApps -appsList @('One.App') | Should -BeFalse

        $script:AppRemovalFailures | Should -Be 1
    }

    It 'counts a WinGet removal that remains installed after a successful command' {
        Mock Get-AppRemovalFunction { 'Remove-WinGetApp' }
        Mock Test-AppInWingetList { $true }

        Remove-SelectedApps -appsList @('One.App')

        $script:AppRemovalFailures | Should -Be 1
        $script:AppRemovalIssues['One.App'] | Should -Be 'Failed'
    }

    It 'records <Status> without an inventory when the WinGet command <Case>' -ForEach @(
        @{ Case = 'succeeds'; Command = { [PSCustomObject]@{ ExitCode = 0; Output = @() } }; Status = 'Unverified' }
        @{ Case = 'finds no installed package'; Command = { [PSCustomObject]@{ ExitCode = -1978335212; Output = @() } }; Status = 'Unverified' }
        @{ Case = 'returns an error'; Command = { [PSCustomObject]@{ ExitCode = -1978335184; Output = @() } }; Status = 'Failed' }
        @{ Case = 'times out'; Command = { throw 'Operation timed out after 120 seconds' }; Status = 'Failed' }
    ) {
        Mock Get-AppRemovalFunction { 'Remove-WinGetApp' }
        Mock Remove-WinGetApp { & $script:RealRemoveWinGetApp -app $app }
        Mock Invoke-NonBlocking $Command
        Mock Get-WingetInstalledApps { $null }
        Mock Write-Error {}

        Remove-SelectedApps -appsList @('One.App') | Should -BeFalse

        $script:AppRemovalIssues['One.App'] | Should -Be $Status
        Should -Invoke Test-AppInWingetList -Times 0 -Exactly
    }

    It 'records <Status> when a shortened ID <Case> and the WinGet command exits with <ExitCode>' -ForEach @(
        @{ Case = 'could be the app'; Id = 'MSIX\One.A'; ExitCode = -1978335184; Status = 'Failed' }
        @{ Case = 'could be the app'; Id = 'MSIX\One.A'; ExitCode = 0; Status = 'Unverified' }
        @{ Case = 'is another app'; Id = 'MSIX\Other.A'; ExitCode = 0; Status = $null }
        @{ Case = 'of another app ends in punctuation'; Id = 'ARP\Machine\X64\Other - en-'; ExitCode = -1978335184; Status = $null }
    ) {
        $script:shortId = $Id + [char]0x2026
        $script:exitCode = $ExitCode
        Mock Get-AppRemovalFunction { 'Remove-WinGetApp' }
        Mock Remove-WinGetApp { & $script:RealRemoveWinGetApp -app $app }
        Mock Invoke-NonBlocking { [PSCustomObject]@{ ExitCode = $script:exitCode; Output = @() } }
        Mock Get-WingetInstalledApps { return ,@([PSCustomObject]@{ Id = $script:shortId }) }

        Remove-SelectedApps -appsList @('One.App') | Should -Be ($null -eq $Status)

        $script:AppRemovalIssues['One.App'] | Should -Be $Status
    }

    It 'clears successful Appx retries for <Target> without losing failures from other batches' -ForEach @(
        @{ Target = 'AllUsers' }
        @{ Target = 'CurrentUser' }
    ) {
        Mock Get-TargetUserForAppRemoval { $Target }
        Mock Remove-AppxApp { New-AppRemovalOutcome -AppId $app -Failed $true }
        Remove-SelectedApps @('One.App', 'Two.App') | Should -BeFalse
        Mock Remove-AppxApp { New-AppRemovalOutcome -AppId $app }
        Remove-SelectedApps @('Two.App') | Should -BeTrue
        $script:AppRemovalIssues.Count | Should -Be 1
        $script:AppRemovalIssues['One.App'] | Should -Be 'Failed'
    }

    It 'retains earlier failures and records the app that threw' {
        Mock Remove-AppxApp {
            if ($app -eq 'Two.App') { throw 'Interrupted' }
            New-AppRemovalOutcome -AppId $app -Failed $true
        }
        { Remove-SelectedApps @('One.App', 'Two.App', 'Three.App') } | Should -Throw '*Interrupted*'
        $script:AppRemovalIssues['One.App'] | Should -Be 'Failed'
        $script:AppRemovalIssues['Two.App'] | Should -Be 'Failed'
        $script:AppRemovalFailures | Should -Be 2
        $script:AppRemovalIssues.ContainsKey('Three.App') | Should -BeFalse
    }

    It 'records a confirmed Edge failure even if its fallback throws' {
        Mock Get-AppRemovalFunction { 'Remove-Edge' }
        Mock Test-AppInWingetList { $true }
        Mock Request-EdgeForceRemove { throw 'No prompt available' }
        { Remove-SelectedApps @('Microsoft.Edge') } | Should -Throw '*No prompt available*'
        $script:AppRemovalIssues['Microsoft.Edge'] | Should -Be 'Failed'
    }

    It 'prompts for forced Edge removal at most once after failed winget removals' {
        Mock Get-AppRemovalFunction { 'Remove-Edge' }
        Mock Test-AppInWingetList { $true }
        Remove-SelectedApps -appsList @('Microsoft.Edge', 'XPFFTQ037JWMHS') | Should -BeFalse
        Should -Invoke Request-EdgeForceRemove -Times 1 -Exactly
        Should -Invoke Get-WingetInstalledApps -Times 1 -Exactly
        Should -Invoke Write-Host -Times 2 -Exactly -ParameterFilter { $Object -eq 'Unable to uninstall Microsoft Edge via WinGet' }
        $script:AppRemovalFailures | Should -Be 2
    }

    It 'counts no failure for either Edge ID when forced removal succeeds' {
        Mock Get-AppRemovalFunction { 'Remove-Edge' }
        Mock Test-AppInWingetList { $true }
        Mock Request-EdgeForceRemove { $true }
        Remove-SelectedApps -appsList @('Microsoft.Edge', 'XPFFTQ037JWMHS') | Should -BeTrue
        Should -Invoke Request-EdgeForceRemove -Times 1 -Exactly
        $script:AppRemovalFailures | Should -Be 0
    }

    It 'does not offer forced Edge removal when <Case>' -ForEach @(
        @{ Case = 'Edge is gone'; InventoryAvailable = $true; Failures = 0 }
        @{ Case = 'the app list is unavailable'; InventoryAvailable = $false; Failures = 1 }
    ) {
        Mock Get-AppRemovalFunction { 'Remove-Edge' }
        if (-not $InventoryAvailable) { Mock Get-WingetInstalledApps { $null } }
        $null = Remove-SelectedApps -appsList @('Microsoft.Edge')
        Should -Invoke Request-EdgeForceRemove -Times 0 -Exactly
        $script:AppRemovalFailures | Should -Be $Failures
    }

    It 'verifies all WinGet-based removals with one query after the last removal' {
        $script:calls = [System.Collections.Generic.List[string]]::new()
        Mock Get-AppRemovalFunction { param($appId) @{ 'Microsoft.OneDrive' = 'Remove-OneDrive'; 'Microsoft.Edge' = 'Remove-Edge'; 'Winget.App' = 'Remove-WinGetApp' }[$appId] }
        Mock Remove-WinGetApp { $script:calls.Add($app); New-AppRemovalOutcome -AppId $app -NeedsWinGetVerification $true }
        Mock Get-WingetInstalledApps { $script:calls.Add('inventory'); return ,@() }
        Mock Get-CimInstance {}

        Remove-SelectedApps -appsList @('Microsoft.OneDrive', 'Microsoft.Edge', 'Winget.App') | Should -BeTrue

        $script:calls | Should -Be @('Microsoft.OneDrive', 'Microsoft.Edge', 'Winget.App', 'inventory')
    }

    It 'removes a repeated ID once, ignoring case and keeping the order' {
        $script:removed = [System.Collections.Generic.List[string]]::new()
        Mock Remove-AppxApp { $script:removed.Add($app); New-AppRemovalOutcome -AppId $app -Failed $true }

        Remove-SelectedApps -appsList @('Two.App', 'One.App', 'two.app', 'Two.App') | Should -BeFalse

        $script:removed | Should -Be @('Two.App', 'One.App')
        $script:AppRemovalFailures | Should -Be 2
    }

    It 'does nothing for an empty selection' -ForEach @(
        @{ Apps = $null }
        @{ Apps = @() }
    ) {
        Remove-SelectedApps -appsList $Apps | Should -BeTrue
        Should -Invoke Remove-AppxApp -Times 0 -Exactly
        Should -Invoke Get-WingetInstalledApps -Times 0 -Exactly
    }

    It 'ignores stray output from the WinGet step of an Edge removal and continues' {
        Mock Get-AppRemovalFunction { param($appId) if ($appId -eq 'Microsoft.Edge') { 'Remove-Edge' } else { 'Remove-AppxApp' } }
        Mock Remove-WinGetApp { 'stray output'; New-AppRemovalOutcome -AppId $app -NeedsWinGetVerification $true }
        Mock Test-AppInWingetList { $true }
        Mock Request-EdgeForceRemove { $true }

        Remove-SelectedApps -appsList @('Microsoft.Edge', 'One.App') | Should -BeTrue

        Should -Invoke Request-EdgeForceRemove -Times 1 -Exactly
        Should -Invoke Remove-AppxApp -Times 1 -Exactly -ParameterFilter { $app -eq 'One.App' }
    }

    It 'treats a fallback that writes stray output before failing as failed' {
        Mock Get-AppRemovalFunction { 'Remove-Edge' }
        Mock Test-AppInWingetList { $true }
        Mock Request-EdgeForceRemove { 'stray output'; $false }
        Remove-SelectedApps -appsList @('Microsoft.Edge') | Should -BeFalse
        $script:AppRemovalFailures | Should -Be 1
    }

    It 'ignores stray output from a removal function' {
        Mock Get-AppRemovalFunction { 'Remove-WinGetApp' }
        Mock Remove-WinGetApp { 'stray output'; New-AppRemovalOutcome -AppId $app -NeedsWinGetVerification $true }

        Remove-SelectedApps -appsList @('One.App') | Should -BeTrue

        Should -Invoke Test-AppInWingetList -Times 1 -Exactly
        Should -Invoke Test-AppInWingetList -Times 1 -Exactly -ParameterFilter { $appId -eq 'One.App' }
    }

    It 'announces the WinGet verification <Times> time(s) when <Case>' -ForEach @(
        @{ Case = 'WinGet removed several apps'; Function = 'Remove-WinGetApp'; Installed = $true; Deferred = $false; Times = 1 }
        @{ Case = 'only Appx apps were removed'; Function = 'Remove-AppxApp'; Installed = $true; Deferred = $false; Times = 0 }
        @{ Case = 'every uninstall was deferred'; Function = 'Remove-WinGetApp'; Installed = $true; Deferred = $true; Times = 0 }
        @{ Case = 'WinGet is not installed'; Function = 'Remove-WinGetApp'; Installed = $false; Deferred = $false; Times = 0 }
    ) {
        $script:WingetInstalled = $Installed
        $script:removalFunction = $Function
        $script:needsVerification = -not $Deferred
        Mock Get-AppRemovalFunction { $script:removalFunction }
        Mock Remove-WinGetApp { New-AppRemovalOutcome -AppId $app -NeedsWinGetVerification $script:needsVerification }

        $null = Remove-SelectedApps -appsList @('One.App', 'Two.App')

        Should -Invoke Write-Host -Times $Times -Exactly -ParameterFilter { $Object -eq 'Verifying app removal via WinGet...' }
        Should -Invoke Get-WingetInstalledApps -Times $Times -Exactly
    }

    It 'fails an app with an unsupported removal function and continues with the next one' {
        Mock Get-AppRemovalFunction { param($appId) if ($appId -eq 'Bad.App') { $null } else { 'Remove-AppxApp' } }
        Remove-SelectedApps -appsList @('Bad.App', 'Good.App') | Should -BeFalse
        $script:AppRemovalFailures | Should -Be 1
        Should -Invoke Remove-AppxApp -Times 1 -Exactly -ParameterFilter { $app -eq 'Good.App' }
    }
}

Describe 'Remove-SelectedApps package lookup' {
    BeforeAll {
        # Load the real runner separately, because the file-level stub replaces it.
        $script:RealInvokeNonBlocking = & {
            . (Join-Path $PSScriptRoot '..\Scripts\Threading\Invoke-NonBlocking.ps1')
            (Get-Command Invoke-NonBlocking).ScriptBlock
        }
        function Invoke-DoEvents {}
    }

    AfterEach { $script:GuiWindow = $null }

    BeforeEach {
        $script:Params = @{}
        $script:CancelRequested = $false
        $script:ApplySubStepCallback = $null
        $script:WingetDeferredRemovals = @{}
        $script:AppRemovalFailures = 0
        $script:AppRemovalIssues = @{}
        $script:WinVersion = 26100
        $script:appIds = 1..6 | ForEach-Object { "Absent.App$_" }
        Mock Write-Host {}
        Mock Get-TargetUserForAppRemoval { 'AllUsers' }
        Mock Get-AppRemovalFunction { 'Remove-AppxApp' }
        Mock Invoke-NonBlocking { param($ScriptBlock, [object[]]$ArgumentList) & $ScriptBlock @ArgumentList }
        Mock Get-AppxPackage { [PSCustomObject]@{ Name = 'Vendor.Installed.App'; PackageFullName = 'Vendor.Installed.App_1.0' } }
        Mock Get-AppxProvisionedPackage { [PSCustomObject]@{ PackageName = 'Vendor.Provisioned.App_1.0' } }
        Mock Remove-AppxPackage {}
        Mock Remove-ProvisionedAppxPackage {}
    }

    It 'skips absent apps after one lookup and counts them as removed' {
        Remove-SelectedApps -appsList $script:appIds | Should -BeTrue

        Should -Invoke Get-AppxPackage -Times 1 -Exactly
        Should -Invoke Get-AppxPackage -Times 1 -Exactly -ParameterFilter { $AllUsers }
        Should -Invoke Get-AppxProvisionedPackage -Times 1 -Exactly
        $script:AppRemovalFailures | Should -Be 0
        $script:AppxRemovalPackageNames | Should -BeNullOrEmpty
    }

    It 'matches app IDs under Turkish regional settings in the CLI and GUI worker' {
        # Windows PowerShell caches patterns, so set the culture in a fresh process.
        $result = & powershell.exe -NoProfile -ExecutionPolicy Bypass -Command {
            param($root)
            $ErrorActionPreference = 'Stop'
            [Threading.Thread]::CurrentThread.CurrentCulture = 'tr-TR'
            . "$root\Scripts\AppRemoval\Test-AppInWingetList.ps1"
            . "$root\Scripts\AppRemoval\Remove-SelectedApps.ps1"
            . "$root\Scripts\Threading\Invoke-NonBlocking.ps1"
            function Invoke-DoEvents {}
            function Get-AppxPackage {
                [CmdletBinding()] param()
                [pscustomobject]@{ Name = 'Nordcurrent.CookingFever'; PackageFullName = 'Nordcurrent.CookingFever_1.0' }
            }
            function Remove-AppxPackage {
                [CmdletBinding()] param($Package)
                $script:removed = $Package
            }

            $script:AppxRemovalPackageNames = @('Other.App', 'Nordcurrent.CookingFever')
            $null = Remove-AppxApp -app 'COOKINGFEVER' -targetUser 'CurrentUser'
            $script:removed

            $script:GuiWindow = $true
            Invoke-NonBlocking -ScriptBlock {
                param($idPattern)
                [Threading.Thread]::CurrentThread.CurrentCulture = 'tr-TR'
                'Nordcurrent.CookingFever_1.0' -match $idPattern
            } -ArgumentList @(Get-AppIdPattern 'COOKINGFEVER')
            Test-AppInWingetList 'Microsoft.Edge' @([pscustomobject]@{ Id = 'MSIX\MICROSOFT.Edge_1.0' })
        } -Args (Join-Path $PSScriptRoot '..')

        $LASTEXITCODE | Should -Be 0
        $result | Should -Be @('Nordcurrent.CookingFever_1.0', $true, $true)
    }

    It 'still removes installed apps, matching part of the name and ignoring case' {
        Remove-SelectedApps -appsList ($script:appIds + 'installed.app') | Should -BeTrue

        Should -Invoke Remove-AppxPackage -Times 1 -Exactly -ParameterFilter { $Package -eq 'Vendor.Installed.App_1.0' }
    }

    It 'skips an app when only a longer name is installed' {
        Remove-SelectedApps -appsList ($script:appIds + 'Installed.Ap') | Should -BeTrue

        Should -Invoke Get-AppxPackage -Times 1 -Exactly
        Should -Invoke Remove-AppxPackage -Times 0 -Exactly
    }

    It 'still removes an app that is only provisioned' {
        Remove-SelectedApps -appsList ($script:appIds + 'Provisioned.App') | Should -BeTrue

        Should -Invoke Remove-AppxPackage -Times 0 -Exactly
        Should -Invoke Remove-ProvisionedAppxPackage -Times 1 -Exactly -ParameterFilter { $PackageName -eq 'Vendor.Provisioned.App_1.0' }
    }

    It 'looks up only the packages of a named user' {
        $sid = [System.Security.Principal.SecurityIdentifier]'S-1-5-18'
        $userName = $sid.Translate([System.Security.Principal.NTAccount]).Value
        Mock Get-TargetUserForAppRemoval { $userName }

        Remove-SelectedApps -appsList ($script:appIds + 'Installed.App') | Should -BeTrue

        Should -Invoke Get-AppxPackage -Times 2 -Exactly
        Should -Invoke Get-AppxPackage -Times 2 -Exactly -ParameterFilter { $User -eq 'S-1-5-18' -and -not $AllUsers }
        Should -Invoke Get-AppxProvisionedPackage -Times 0 -Exactly
        Should -Invoke Remove-AppxPackage -Times 1 -Exactly -ParameterFilter { $User -eq 'S-1-5-18' }
    }

    It 'looks up and removes the packages of all users when that target is passed' {
        Mock Get-TargetUserForAppRemoval { 'CurrentUser' }

        Remove-SelectedApps -appsList ($script:appIds + 'Installed.App') -targetUser 'AllUsers' | Should -BeTrue

        Should -Invoke Get-AppxPackage -Times 2 -Exactly
        Should -Invoke Get-AppxPackage -Times 2 -Exactly -ParameterFilter { $AllUsers }
        Should -Invoke Get-AppxProvisionedPackage -Times 2 -Exactly
        Should -Invoke Remove-AppxPackage -Times 1 -Exactly -ParameterFilter { $AllUsers }
    }

    It 'checks every app separately when the <Lookup> lookup fails' -ForEach @(
        @{ Lookup = 'installed' }
        @{ Lookup = 'provisioned' }
    ) {
        if ($Lookup -eq 'installed') { Mock Get-AppxPackage { Write-Error 'lookup failed' } -ParameterFilter { $ErrorAction -eq 'Stop' } }
        else { Mock Get-AppxProvisionedPackage { if ($ErrorActionPreference -eq 'Stop') { throw 'lookup failed' } } }

        Remove-SelectedApps -appsList ($script:appIds + 'Installed.App') | Should -BeTrue

        Should -Invoke Get-AppxPackage -Times 7 -Exactly -ParameterFilter { $ErrorAction -eq 'Continue' }
        Should -Invoke Remove-AppxPackage -Times 1 -Exactly
    }

    It 'removes nothing when the run is cancelled during the lookup' {
        Mock Get-AppxPackage { $script:CancelRequested = $true; [PSCustomObject]@{ Name = 'Vendor.Installed.App' } }

        Remove-SelectedApps -appsList ($script:appIds + 'Installed.App') | Should -BeFalse

        Should -Invoke Get-AppxPackage -Times 1 -Exactly
        Should -Invoke Remove-AppxPackage -Times 0 -Exactly
        $script:AppxRemovalPackageNames | Should -BeNullOrEmpty
    }

    It 'looks up only the packages of the current user' {
        Mock Get-TargetUserForAppRemoval { 'CurrentUser' }

        Remove-SelectedApps -appsList ($script:appIds + 'Installed.App') | Should -BeTrue

        Should -Invoke Get-AppxPackage -Times 2 -Exactly
        Should -Invoke Get-AppxPackage -Times 2 -Exactly -ParameterFilter { -not $User -and -not $AllUsers }
        Should -Invoke Get-AppxProvisionedPackage -Times 0 -Exactly
        Should -Invoke Remove-AppxPackage -Times 1 -Exactly
    }

    It 'makes <Lookups> package queries for <Count> absent apps' -ForEach @(
        @{ Count = 5; Lookups = 5 }
        @{ Count = 6; Lookups = 1 }
    ) {
        Remove-SelectedApps -appsList ($script:appIds | Select-Object -First $Count) | Should -BeTrue

        Should -Invoke Get-AppxPackage -Times $Lookups -Exactly
    }

    It 'returns the names from a background runspace: the lookup <Case>' -ForEach @(
        @{ Case = 'fails'; Command = "Write-Error 'lookup failed'"; Expected = $null }
        @{ Case = 'succeeds'; Command = "[PSCustomObject]@{ Name = 'One.App' }; [PSCustomObject]@{ Name = 'Two.App' }"; Expected = 'Provisioned.App_1.0,One.App,Two.App' }
    ) {
        # Run the real worker through the real GUI path, which uses its own runspace.
        $script:GuiWindow = [PSCustomObject]@{}
        Mock Invoke-NonBlocking {
            param($ScriptBlock, [object[]]$ArgumentList)
            $setup = "function Get-AppxProvisionedPackage { [CmdletBinding()] param([switch]`$Online) [PSCustomObject]@{ PackageName = 'Provisioned.App_1.0' } }
                function Get-AppxPackage { [CmdletBinding()] param([switch]`$AllUsers) $Command }"
            & $script:RealInvokeNonBlocking -ScriptBlock ([scriptblock]::Create("param(`$target)`n$setup`n& { $ScriptBlock } `$target")) -ArgumentList $ArgumentList
        }

        (Get-AppxRemovalPackageNames -targetUser 'AllUsers') -join ',' | Should -Be ([string]$Expected)
    }
}

Describe 'Get-AppRemovalFunction' {
    BeforeEach {
        $script:AppRemovalFunctionCache = $null
        $script:AppsListFilePath = Join-Path $TestDrive 'Apps.json'
    }

    It 'caches aliases and skips malformed IDs' {
        '{"Apps":[{"AppId":[" One.App ","Alias.App"],"RemovalFunction":"Remove-Edge"},{"AppId":null},{"AppId":42},{"AppId":"Two.App","RemovalFunction":"Remove-AppxApp"}]}' |
            Set-Content -LiteralPath $script:AppsListFilePath -Encoding UTF8

        Get-AppRemovalFunction -appId 'One.App' | Should -Be 'Remove-Edge'
        Get-AppRemovalFunction -appId 'Alias.App' | Should -Be 'Remove-Edge'
        $script:AppRemovalAliases['Alias.App'] | Should -Be 'One.App'
        Get-AppRemovalFunction -appId 'Two.App' | Should -Be 'Remove-AppxApp'
        Get-AppRemovalFunction -appId 'Unknown.App' | Should -Be 'Remove-AppxApp'
    }

    It 'resolves WinGet removal for non-ASCII IDs from BOM-less UTF-8 JSON' {
        $appId = 'Test.' + [char]0x00E9 + [char]0x4E2D + [char]0x0416
        $json = @{ Apps = @(@{ AppId = $appId; RemovalFunction = 'Remove-WinGetApp' }) } | ConvertTo-Json -Depth 4
        [System.IO.File]::WriteAllText($script:AppsListFilePath, $json, [System.Text.UTF8Encoding]::new($false))

        Get-AppRemovalFunction -appId $appId | Should -Be 'Remove-WinGetApp'
    }

    It 'rejects the RemovalFunction <Value>' -ForEach @(
        @{ Value = '"Stop-Computer"' }
        @{ Value = '"Remove-AppxApp; Stop-Computer"' }
        @{ Value = '"Request-EdgeForceRemove"' }
        @{ Value = '["Remove-AppxApp","Remove-Edge"]' }
        @{ Value = 'null' }
    ) {
        '{"Apps":[{"AppId":"One.App","RemovalFunction":' + $Value + '}]}' |
            Set-Content -LiteralPath $script:AppsListFilePath -Encoding UTF8
        Mock Write-Warning {}

        Get-AppRemovalFunction -appId 'One.App' | Should -BeNullOrEmpty

        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*One.App*unsupported RemovalFunction*' }
    }

    It 'warns and defaults to Appx when the catalog is malformed' {
        'not json' | Set-Content -LiteralPath $script:AppsListFilePath
        Mock Write-Warning {}
        Get-AppRemovalFunction -appId 'Unknown.App' | Should -Be 'Remove-AppxApp'
        Should -Invoke Write-Warning -Times 1 -Exactly
    }
}

Describe 'Remove-WinGetApp' {
    BeforeEach {
        $script:Params = @{}
        $script:WingetInstalled = $true
        $script:WingetDeferredRemovals = @{}
        Mock Invoke-NonBlocking { [PSCustomObject]@{ Success = $true; ExitCode = 0; Output = @() } }
        Mock Set-RunOnceWingetTask { $true }
        Mock Get-UserName { 'Alice' }
        Mock Write-Host {}
        Mock Write-Error {}
    }

    It 'reports unavailable winget without invoking or scheduling removal' {
        $script:WingetInstalled = $false
        $outcome = Remove-WinGetApp -app 'One.App'
        $outcome.CommandFailed | Should -BeTrue
        $outcome.NeedsWinGetVerification | Should -BeTrue
        Should -Invoke Invoke-NonBlocking -Times 0 -Exactly
        Should -Invoke Set-RunOnceWingetTask -Times 0 -Exactly
        Should -Invoke Write-Error -Times 1 -Exactly
    }

    It 'only schedules the uninstall for another user (<Case>)' -ForEach @(
        @{ Case = 'only the app-removal target'; Params = @{ AppRemovalTarget = 'Bob' }; Installed = $true }
        @{ Case = 'with -User'; Params = @{ User = 'Bob'; AppRemovalTarget = 'Bob' }; Installed = $true }
        @{ Case = 'without WinGet for the running account'; Params = @{ AppRemovalTarget = 'Bob' }; Installed = $false }
    ) {
        $script:Params = $Params
        $script:WingetInstalled = $Installed
        Mock Get-TargetUserForAppRemoval { 'Bob' }

        $outcome = Remove-WinGetApp -app 'One.App'

        $outcome.Failed | Should -BeFalse
        $outcome.NeedsWinGetVerification | Should -BeFalse
        $script:WingetDeferredRemovals['One.App'] | Should -Be 'Bob'
        Should -Invoke Invoke-NonBlocking -Times 0 -Exactly
        Should -Invoke Set-RunOnceWingetTask -Times 1 -Exactly -ParameterFilter { -not $Target.AllUsers -and $Target.UserName -eq 'Bob' }
    }

    It 'fails without checking the app list of this account when scheduling for another user fails' {
        Mock Set-RunOnceWingetTask { $false }

        $outcome = Remove-WinGetApp -app 'One.App' -targetUser 'Bob'

        $outcome.Failed | Should -BeTrue
        $outcome.NeedsWinGetVerification | Should -BeFalse
        $script:WingetDeferredRemovals.ContainsKey('One.App') | Should -BeFalse
    }

    It 'uninstalls directly when the named user runs the script' {
        Mock Resolve-UserSid { [Security.Principal.WindowsIdentity]::GetCurrent().User.Value }

        (Remove-WinGetApp -app 'One.App' -targetUser 'Alice').NeedsWinGetVerification | Should -BeTrue

        Should -Invoke Invoke-NonBlocking -Times 1 -Exactly
        Should -Invoke Set-RunOnceWingetTask -Times 0 -Exactly
    }

    It 'schedules for all users with -<Option> when all users are targeted (WinGet installed: <Installed>)' -ForEach @(
        @{ Option = 'User'; Installed = $true }
        @{ Option = 'User'; Installed = $false }
        @{ Option = 'Sysprep'; Installed = $true }
        @{ Option = 'Sysprep'; Installed = $false }
    ) {
        $script:Params = @{ $Option = 'Bob' }
        $script:WingetInstalled = $Installed

        (Remove-WinGetApp -app 'One.App').Failed | Should -BeFalse

        Should -Invoke Invoke-NonBlocking -Times ([int]$Installed) -Exactly
        Should -Invoke Set-RunOnceWingetTask -Times 1 -Exactly
        Should -Invoke Set-RunOnceWingetTask -Times 1 -Exactly -ParameterFilter { $Target.AllUsers }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '*for all users*' }
    }

    It 'schedules removal only for explicit user or Sysprep targets' -ForEach @(
        @{ Params = @{}; Scheduled = 0 }
        @{ Params = @{ User = 'Alice' }; Scheduled = 1 }
        @{ Params = @{ Sysprep = $true }; Scheduled = 1 }
    ) {
        $script:Params = $Params
        $outcome = Remove-WinGetApp -app 'One.App'
        Should -Invoke Invoke-NonBlocking -Times 1 -Exactly -ParameterFilter { $ArgumentList -eq 'One.App' }
        Should -Invoke Set-RunOnceWingetTask -Times $Scheduled -Exactly -ParameterFilter { $appId -eq 'One.App' }
        $script:WingetDeferredRemovals.ContainsKey('One.App') | Should -Be ([bool]$Scheduled)
        $outcome.Failed | Should -BeFalse
        $outcome.NeedsWinGetVerification | Should -Be (-not $Scheduled)
    }

    It 'limits a foreground winget uninstall to two minutes' {
        Remove-WinGetApp -app 'One.App'
        Should -Invoke Invoke-NonBlocking -Times 1 -Exactly -ParameterFilter {
            $ArgumentList -eq 'One.App' -and $TimeoutSeconds -eq 120
        }
    }

    It 'passes a specified foreground winget uninstall timeout' {
        Remove-WinGetApp -app 'One.App' -TimeoutSeconds 30
        Should -Invoke Invoke-NonBlocking -Times 1 -Exactly -ParameterFilter {
            $ArgumentList -eq 'One.App' -and $TimeoutSeconds -eq 30
        }
    }

    It 'defers a user-scope uninstall when WinGet returns the administrator-context error code' {
        $script:Params = @{ AppRemovalTarget = 'CurrentUser' }
        Mock Get-TargetUserForAppRemoval { 'CurrentUser' }
        Mock Invoke-NonBlocking { [PSCustomObject]@{ ExitCode = -1978335107; Output = @('localized WinGet error') } }

        $outcome = Remove-WinGetApp -app 'One.App'
        $outcome.Failed | Should -BeFalse
        $outcome.NeedsWinGetVerification | Should -BeFalse

        Should -Invoke Set-RunOnceWingetTask -Times 1 -Exactly -ParameterFilter {
            $appId -eq 'One.App' -and $Target.UserName -eq 'Alice'
        }
        $script:WingetDeferredRemovals['One.App'] | Should -Be 'CurrentUser'
    }

    It 'reports a timed-out winget uninstall and continues' {
        $script:Params = @{ User = 'Alice' }
        Mock Invoke-NonBlocking { throw 'Operation timed out after 120 seconds' }

        $outcome = Remove-WinGetApp -app 'One.App'
        $outcome.Failed | Should -BeTrue
        $outcome.NeedsWinGetVerification | Should -BeFalse
        Should -Invoke Set-RunOnceWingetTask -Times 1 -Exactly
        Should -Invoke Write-Error -Times 1 -Exactly -ParameterFilter {
            $Message -like 'WinGet uninstall for One.App did not complete within 120 seconds:*Operation timed out after 120 seconds*'
        }
    }

    It 'needs verification and logs WinGet output regardless of exit code' -ForEach @(
        @{ ExitCode = 0; Output = 'Successfully uninstalled One.App' }
        @{ ExitCode = 1; Output = 'Package was not found' }
        @{ ExitCode = -1978335212; Output = 'No installed package found matching input criteria.' }
    ) {
        $script:expectedExitCode = $ExitCode
        $script:expectedOutput = $Output
        Mock Invoke-NonBlocking { [PSCustomObject]@{ ExitCode = $script:expectedExitCode; Output = @($script:expectedOutput) } }
        Mock Write-Verbose {}

        $outcome = Remove-WinGetApp -app 'One.App'
        $outcome.Failed | Should -BeFalse
        $outcome.NeedsWinGetVerification | Should -BeTrue

        Should -Invoke Write-Verbose -Times 1 -Exactly -ParameterFilter { $Message -eq $script:expectedOutput }
        Should -Invoke Write-Verbose -Times 1 -Exactly -ParameterFilter { $Message -eq "WinGet uninstall for One.App returned exit code $script:expectedExitCode." }
    }

    It 'reports failed RunOnce scheduling for a target user' {
        $script:Params = @{ User = 'Alice' }
        Mock Invoke-NonBlocking { [PSCustomObject]@{ ExitCode = 1; Output = @() } }
        Mock Set-RunOnceWingetTask { $false }

        $outcome = Remove-WinGetApp -app 'One.App'
        $outcome.Failed | Should -BeTrue
        $outcome.NeedsWinGetVerification | Should -BeTrue
        $script:WingetDeferredRemovals.ContainsKey('One.App') | Should -BeFalse
    }

}

Describe 'Remove-EdgeAutostartValue' {
    BeforeEach {
        Mock Write-Warning {}
    }

    It 'treats a missing value as already cleaned up' {
        Mock Get-ItemProperty { [PSCustomObject]@{} }
        Mock Remove-ItemProperty {}

        Remove-EdgeAutostartValue -Path 'HKCU:\Software\Example' -Name 'Microsoft Edge Update' | Should -BeTrue

        Should -Invoke Remove-ItemProperty -Times 0 -Exactly
    }

    It 'treats a missing registry key as already cleaned up' {
        Mock Get-ItemProperty { throw [System.Management.Automation.ItemNotFoundException]::new('not found') }
        Mock Remove-ItemProperty {}

        Remove-EdgeAutostartValue -Path 'HKCU:\Software\Example' -Name 'Microsoft Edge Update' | Should -BeTrue

        Should -Invoke Remove-ItemProperty -Times 0 -Exactly
    }

    It 'removes an existing value' {
        Mock Get-ItemProperty { [PSCustomObject]@{ 'Microsoft Edge Update' = 'enabled' } }
        Mock Remove-ItemProperty {}

        Remove-EdgeAutostartValue -Path 'HKCU:\Software\Example' -Name 'Microsoft Edge Update' | Should -BeTrue

        Should -Invoke Remove-ItemProperty -Times 1 -Exactly -ParameterFilter { $Path -eq 'HKCU:\Software\Example' -and $Name -eq 'Microsoft Edge Update' }
    }

    It 'removes every value that matches a wildcard and continues after a failure' {
        Mock Get-ItemProperty { [PSCustomObject]@{ MicrosoftEdgeAutoLaunch_1A = 'a'; MicrosoftEdgeAutoLaunch_2B = 'b'; OneDrive = 'c' } }
        Mock Remove-ItemProperty {}
        Mock Remove-ItemProperty { throw 'access denied' } -ParameterFilter { $Name -eq 'MicrosoftEdgeAutoLaunch_1A' }

        Remove-EdgeAutostartValue -Path 'HKCU:\Software\Example' -Name 'MicrosoftEdgeAutoLaunch_*' | Should -BeFalse

        Should -Invoke Remove-ItemProperty -Times 2 -Exactly
        Should -Invoke Remove-ItemProperty -Times 1 -Exactly -ParameterFilter { $Name -eq 'MicrosoftEdgeAutoLaunch_2B' }
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*MicrosoftEdgeAutoLaunch_1A*access denied*' }
    }

    It 'returns false when an existing value cannot be removed' {
        Mock Get-ItemProperty { [PSCustomObject]@{ 'Microsoft Edge Update' = 'enabled' } }
        Mock Remove-ItemProperty { throw 'access denied' }

        Remove-EdgeAutostartValue -Path 'HKCU:\Software\Example' -Name 'Microsoft Edge Update' | Should -BeFalse

        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -match 'access denied' }
    }

    It 'returns false when the registry key cannot be inspected' {
        Mock Get-ItemProperty { throw 'access denied' }

        Remove-EdgeAutostartValue -Path 'HKCU:\Software\Example' -Name 'Microsoft Edge Update' | Should -BeFalse

        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -match 'access denied' }
    }
}

Describe 'Remove-AppxApp' {
    BeforeEach {
        $script:WinVersion = 26100
        Mock Invoke-NonBlocking { [PSCustomObject]@{ Success = $true } }
        Mock Write-Host {}
        Mock Write-Warning {}
    }

    It 'passes the app ID pattern and target user data for <Target>' -ForEach @(
        @{ Target = 'AllUsers' }
        @{ Target = 'CurrentUser' }
        @{ Target = 'Alice' }
    ) {
        Remove-AppxApp -app 'One.App' -targetUser $Target
        Should -Invoke Invoke-NonBlocking -Times 1 -Exactly -ParameterFilter {
            $ArgumentList.Count -eq 3 -and $ArgumentList[0] -is [regex] -and
                $ArgumentList[0].ToString() -eq (Get-AppIdPattern 'One.App').ToString() -and
                $ArgumentList[1] -eq $Target -and $ArgumentList[2] -eq $false
        }
    }

    It 'removes only packages that contain the app ID as a whole word for <Target>' -ForEach @(
        @{ Target = 'AllUsers'; Provisioned = 1 }
        @{ Target = 'CurrentUser'; Provisioned = 0 }
    ) {
        Mock Invoke-NonBlocking { param($ScriptBlock, $ArgumentList) & $ScriptBlock @ArgumentList }
        Mock Get-AppxPackage {
            foreach ($name in 'Vendor.Terminal', 'Vendor.TerminalPreview') { [PSCustomObject]@{ Name = $name; PackageFullName = "$($name)_1.0" } }
            [PSCustomObject]@{ Name = 'Vendor.Other'; PackageFullName = 'Vendor.Other_1.0_x64_terminal_publisher' }
        }
        Mock Get-AppxProvisionedPackage {
            foreach ($name in 'Vendor.Terminal_1.0', 'Vendor.TerminalPreview_1.0') { [PSCustomObject]@{ PackageName = $name } }
        }
        Mock Remove-AppxPackage {}
        Mock Remove-ProvisionedAppxPackage {}

        (Remove-AppxApp -app 'terminal' -targetUser $Target).Failed | Should -BeFalse

        Should -Invoke Get-AppxPackage -Times 1 -Exactly -ParameterFilter { -not $Name }
        Should -Invoke Remove-AppxPackage -Times 1 -Exactly
        Should -Invoke Remove-AppxPackage -Times 1 -Exactly -ParameterFilter { $Package -eq 'Vendor.Terminal_1.0' }
        Should -Invoke Remove-ProvisionedAppxPackage -Times $Provisioned -Exactly
        Should -Invoke Remove-ProvisionedAppxPackage -Times $Provisioned -Exactly -ParameterFilter { $PackageName -eq 'Vendor.Terminal_1.0' }
    }

    It 'refuses the app ID "<AppId>" without starting a removal' -ForEach @(
        @{ AppId = '' }
        @{ AppId = '  ' }
        @{ AppId = '*' }
        @{ AppId = 'Microsoft.*' }
        @{ AppId = 'One.Ap?' }
        @{ AppId = '[a-z]' }
    ) {
        Mock Write-Error {}

        (Remove-AppxApp -app $AppId -targetUser 'AllUsers').Failed | Should -BeTrue

        Should -Invoke Invoke-NonBlocking -Times 0 -Exactly
        Should -Invoke Write-Error -Times 1 -Exactly -ParameterFilter { $Message -like '*blank or contains wildcard characters*' }
    }

    It 'defaults to the selected app-removal target and never needs WinGet verification' {
        Mock Get-TargetUserForAppRemoval { 'CurrentUser' }
        $outcome = Remove-AppxApp -app 'One.App'
        $outcome.Failed | Should -BeFalse
        $outcome.NeedsWinGetVerification | Should -BeFalse
        Should -Invoke Invoke-NonBlocking -Times 1 -Exactly -ParameterFilter { @($ArgumentList)[1] -eq 'CurrentUser' }
    }

    It 'reports failure when package discovery reports a non-terminating error' {
        Mock Invoke-NonBlocking { param($ScriptBlock, $ArgumentList) & $ScriptBlock @ArgumentList }
        Mock Get-AppxPackage { Write-Error 'access denied' }

        (Remove-AppxApp -app 'One.App' -targetUser 'CurrentUser' 2>$null).Failed | Should -BeTrue
    }

    It 'reports failure when package removal reports a non-terminating error' {
        Mock Invoke-NonBlocking { param($ScriptBlock, $ArgumentList) & $ScriptBlock @ArgumentList }
        Mock Get-AppxPackage { [PSCustomObject]@{ Name = 'One.App'; PackageFullName = 'One.App_1.0' } }
        Mock Remove-AppxPackage { Write-Error 'access denied' }

        (Remove-AppxApp -app 'One.App' -targetUser 'CurrentUser' 2>$null).Failed | Should -BeTrue
    }

    It 'reports a terminating Appx failure' {
        Mock Invoke-NonBlocking { throw 'access denied' }
        Mock Write-Error {}

        (Remove-AppxApp -app 'One.App' -targetUser 'CurrentUser').Failed | Should -BeTrue
        Should -Invoke Write-Error -Times 1 -Exactly -ParameterFilter {
            $Message -like '*Unable to remove One.App via Appx*access denied*'
        }
    }

    It 'handles <Operation> error <Code> on build <Build> with success <Expected>' -ForEach @(
        @{ Operation = 'Appx'; Code = '0x80070002'; Build = 19045; Expected = $true }
        @{ Operation = 'Provisioned'; Code = '0x80070002'; Build = 19045; Expected = $true }
        @{ Operation = 'Appx'; Code = '0x80070002'; Build = 22000; Expected = $false }
        @{ Operation = 'Provisioned'; Code = '0x80070002'; Build = 26100; Expected = $false }
        @{ Operation = 'Appx'; Code = '0x80070005'; Build = 19045; Expected = $false }
        @{ Operation = 'Provisioned'; Code = '0x80070005'; Build = 19045; Expected = $false }
        @{ Operation = 'Appx'; Code = '0x80070002'; Build = $null; Expected = $false }
    ) {
        $script:WinVersion = $Build
        Mock Invoke-NonBlocking { param($ScriptBlock, $ArgumentList) & $ScriptBlock @ArgumentList }
        Mock Get-AppxPackage { [PSCustomObject]@{ Name = 'One.App'; PackageFullName = 'One.App_1.0' } }
        Mock Get-AppxProvisionedPackage { [PSCustomObject]@{ PackageName = 'One.App_1.0' } }
        Mock Get-AppxPackage {} -ParameterFilter { $ErrorAction -eq 'Stop' }
        Mock Get-AppxProvisionedPackage {} -ParameterFilter { $ErrorAction -eq 'Stop' }
        Mock Remove-AppxPackage {}
        Mock Remove-ProvisionedAppxPackage {}
        if ($Operation -eq 'Appx') {
            Mock Remove-AppxPackage { Write-Error "Deployment failed with HRESULT: $Code" }
        }
        else {
            Mock Remove-ProvisionedAppxPackage { Write-Error "Deployment failed with HRESULT: $Code" }
        }

        $output = @(Remove-AppxApp -app 'One.App' -targetUser 'AllUsers' 2>&1)

        $output[-1].Failed | Should -Be (-not $Expected)
        @($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] }).Count | Should -Be $(if ($Expected) { 0 } else { 1 })
        Should -Invoke Write-Host -Times $(if ($Expected) { 1 } else { 0 }) -Exactly -ParameterFilter {
            $Object -eq 'Windows 10 Appx removal reported error 0x80070002 for One.App_1.0, but the removal succeeded.'
        }
    }

    It 'recognizes a Windows 10 removal HRESULT without relying on English error text' {
        $script:WinVersion = 19045
        Mock Invoke-NonBlocking { param($ScriptBlock, $ArgumentList) & $ScriptBlock @ArgumentList }
        Mock Get-AppxPackage { [PSCustomObject]@{ Name = 'One.App'; PackageFullName = 'One.App_1.0' } }
        Mock Get-AppxPackage {} -ParameterFilter { $ErrorAction -eq 'Stop' }
        Mock Remove-AppxPackage { throw [System.Runtime.InteropServices.COMException]::new('Localized message', -2147024894) }

        $output = @(Remove-AppxApp -app 'One.App' -targetUser 'CurrentUser' 2>&1)

        $output | Should -HaveCount 1
        $output[0].Failed | Should -BeFalse
    }

    It 'verifies <Operation> removal for <Target> when the query reports <State>' -ForEach @(
        @{ Operation = 'Appx'; Target = 'CurrentUser'; State = 'Absent' }
        @{ Operation = 'Appx'; Target = 'CurrentUser'; State = 'Present' }
        @{ Operation = 'Appx'; Target = 'CurrentUser'; State = 'QueryError' }
        @{ Operation = 'Appx'; Target = 'AllUsers'; State = 'Absent' }
        @{ Operation = 'Appx'; Target = 'AllUsers'; State = 'Present' }
        @{ Operation = 'Appx'; Target = 'AllUsers'; State = 'QueryError' }
        @{ Operation = 'Appx'; Target = 'NamedUser'; State = 'Absent' }
        @{ Operation = 'Appx'; Target = 'NamedUser'; State = 'Present' }
        @{ Operation = 'Appx'; Target = 'NamedUser'; State = 'QueryError' }
        @{ Operation = 'Provisioned'; Target = 'AllUsers'; State = 'Absent' }
        @{ Operation = 'Provisioned'; Target = 'AllUsers'; State = 'Present' }
        @{ Operation = 'Provisioned'; Target = 'AllUsers'; State = 'QueryError' }
    ) {
        $script:WinVersion = 19045
        Mock Invoke-NonBlocking { param($ScriptBlock, $ArgumentList) & $ScriptBlock @ArgumentList }
        Mock Get-AppxPackage {
            if ($Operation -eq 'Appx') { [PSCustomObject]@{ Name = 'One.App'; PackageFullName = 'One.App_1.0' } }
        }
        Mock Get-AppxProvisionedPackage {
            if ($Operation -eq 'Provisioned') { [PSCustomObject]@{ PackageName = 'One.App_1.0' } }
        }
        Mock Get-AppxPackage {
            if ($State -eq 'QueryError') { Write-Error 'Verification failed' }
            if ($State -eq 'Present') { [PSCustomObject]@{ Name = 'One.App'; PackageFullName = 'One.App_1.0' } }
            [PSCustomObject]@{ Name = 'One.App'; PackageFullName = 'One.App_2.0' }
        } -ParameterFilter { $ErrorAction -eq 'Stop' }
        Mock Get-AppxProvisionedPackage {
            if ($State -eq 'QueryError') { Write-Error 'Verification failed' }
            if ($State -eq 'Present') { [PSCustomObject]@{ PackageName = 'One.App_1.0' } }
            [PSCustomObject]@{ PackageName = 'One.App_2.0' }
        } -ParameterFilter { $ErrorAction -eq 'Stop' }
        Mock Remove-AppxPackage { Write-Error 'Deployment failed with HRESULT: 0x80070002' }
        Mock Remove-ProvisionedAppxPackage { Write-Error 'Deployment failed with HRESULT: 0x80070002' }

        $targetUser = $Target
        if ($Target -eq 'NamedUser') {
            $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
            $targetUser = $identity.Name
            $expectedSid = $identity.User.Value
        }
        $output = @(Remove-AppxApp -app 'One.App' -targetUser $targetUser 2>&1)

        $output[-1].Failed | Should -Be ($State -ne 'Absent')
        $errors = @($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
        $errors.Count | Should -Be $(if ($State -eq 'Absent') { 0 } else { 1 })
        if ($errors.Count) { $errors[0].ToString() | Should -Match '0x80070002' }
        Should -Invoke Write-Warning -Times $(if ($State -eq 'QueryError') { 1 } else { 0 }) -Exactly
        if ($State -eq 'QueryError') {
            Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter {
                $Message -like '*Unable to verify removal of One.App_1.0*Verification failed*'
            }
        }
        Should -Invoke Write-Host -Times $(if ($State -eq 'Absent') { 1 } else { 0 }) -Exactly
        if ($Operation -eq 'Provisioned') {
            Should -Invoke Get-AppxProvisionedPackage -Times 1 -Exactly -ParameterFilter {
                $Online -and $ErrorAction -eq 'Stop'
            }
        }
        else {
            Should -Invoke Get-AppxPackage -Times 1 -Exactly -ParameterFilter {
                -not $Name -and $ErrorAction -eq 'Stop' -and -not $ErrorVariable -and
                (($Target -eq 'AllUsers' -and $AllUsers -and -not $User) -or
                 ($Target -eq 'CurrentUser' -and -not $AllUsers -and -not $User) -or
                 ($Target -eq 'NamedUser' -and -not $AllUsers -and $User -eq $expectedSid))
            }
        }
    }

    It 'does not ignore Windows 10 package discovery errors with the same code' {
        $script:WinVersion = 19045
        Mock Invoke-NonBlocking { param($ScriptBlock, $ArgumentList) & $ScriptBlock @ArgumentList }
        Mock Get-AppxPackage { Write-Error 'Discovery failed: 0x80070002' }

        $output = @(Remove-AppxApp -app 'One.App' -targetUser 'CurrentUser' 2>&1)

        $output[-1].Failed | Should -BeTrue
        @($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] }) | Should -HaveCount 1
    }

    It 'preserves the error handling in a background runspace on build <Build>' -ForEach @(
        @{ Build = 19045; Expected = $true }
        @{ Build = 26100; Expected = $false }
        @{ Build = 19045; Expected = $false; VerificationFails = $true }
    ) {
        $script:WinVersion = $Build
        Mock Invoke-NonBlocking {
            param($ScriptBlock, $ArgumentList)
            $script:appxWorker = $ScriptBlock.ToString()
            $script:appxWorkerArguments = $ArgumentList
            [PSCustomObject]@{ Success = $true }
        }
        $null = Remove-AppxApp -app 'One.App' -targetUser 'CurrentUser'
        $workerPowerShell = [powershell]::Create()
        try {
            $workerSetup = {
                param($worker, $workerArguments, $verificationFails)
                function Get-AppxPackage {
                    [CmdletBinding()] param()
                    if ($script:packageRemoved -and $verificationFails) { throw 'Verification failed' }
                    if (-not $script:packageRemoved) { [PSCustomObject]@{ Name = 'One.App'; PackageFullName = 'One.App_1.0' } }
                }
                function Remove-AppxPackage {
                    [CmdletBinding()] param($Package)
                    $script:packageRemoved = $true
                    Write-Error 'Deployment failed with HRESULT: 0x80070002'
                }
                & ([scriptblock]::Create($worker)) @workerArguments
            }
            $null = $workerPowerShell.AddScript($workerSetup.ToString()).AddArgument($script:appxWorker).AddArgument($script:appxWorkerArguments).AddArgument([bool]$VerificationFails)
            $output = @($workerPowerShell.Invoke())

            $output[-1].Success | Should -Be $Expected
            $workerPowerShell.Streams.Error.Count | Should -Be $(if ($Expected) { 0 } else { 1 })
            @($output[-1].IgnoredRemovalMessages).Count | Should -Be $(if ($Expected) { 1 } else { 0 })
            @($output[-1].VerificationWarnings).Count | Should -Be $(if ($VerificationFails) { 1 } else { 0 })
            if ($VerificationFails) {
                $workerPowerShell.Streams.Error[0].ToString() | Should -Match '0x80070002'
                $script:appxWorkerResult = $output[-1]
                Mock Invoke-NonBlocking { $script:appxWorkerResult }
                (Remove-AppxApp -app 'One.App' -targetUser 'CurrentUser').Failed | Should -BeTrue
                Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter {
                    $Message -like '*Unable to verify removal of One.App_1.0*Verification failed*'
                }
            }
            if ($Expected) {
                # Replay the actual worker result through the caller, where transcription runs.
                $script:appxWorkerResult = $output[-1]
                Mock Invoke-NonBlocking { $script:appxWorkerResult }
                (Remove-AppxApp -app 'One.App' -targetUser 'CurrentUser').Failed | Should -BeFalse
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter {
                    $Object -eq 'Windows 10 Appx removal reported error 0x80070002 for One.App_1.0, but the removal succeeded.'
                }
            }
        }
        finally {
            $workerPowerShell.Dispose()
        }
    }

}

Describe 'Set-RunOnceWingetTask' {
    BeforeAll {
        $captureScript = Join-Path $TestDrive 'Capture native arguments.ps1'
        '$args | ConvertTo-Json -Compress' | Set-Content -LiteralPath $captureScript -Encoding UTF8
    }

    BeforeEach {
        Mock Get-RunOnceWingetTarget { [PSCustomObject]@{ AllUsers = $false; UserName = 'Alice' } }
        Mock Invoke-WithTargetUserHive {
            param($TargetUserName, $ScriptBlock, $ArgumentObject)
            & $ScriptBlock $ArgumentObject
        }
        $script:runOnceOperation = $null
        Mock Invoke-RegistryOperation {
            param($Operation)
            $script:runOnceOperation = $Operation
        }
    }

    It 'writes a direct WinGet command with shell metacharacters kept as literals' {
        Set-RunOnceWingetTask -appId "Vendor.App&'Test"
        Should -Invoke Invoke-WithTargetUserHive -Times 1 -Exactly -ParameterFilter { $TargetUserName -eq 'Alice' }
        Should -Invoke Invoke-RegistryOperation -Times 1 -Exactly -ParameterFilter {
            $Operation.ValueName -eq "Uninstall_Vendor.App&'Test" -and
            $RegFilePath -eq '<dynamic>'
        }

        $script:runOnceOperation.ValueData | Should -BeExactly "winget.exe uninstall --accept-source-agreements --disable-interactivity --id `"Vendor.App&'Test`""
    }

    It 'quotes <AppId> as one native argument' -ForEach @(
        @{ AppId = 'Vendor.App" --all'; QuotedId = '"Vendor.App\" --all"' }
        @{ AppId = 'Vendor.App\"Test'; QuotedId = '"Vendor.App\\\"Test"' }
        @{ AppId = 'Vendor.App\'; QuotedId = '"Vendor.App\\"' }
        @{ AppId = 'Vendor.App & | < > ^ %PATH%'; QuotedId = '"Vendor.App & | < > ^ %PATH%"' }
    ) {
        Set-RunOnceWingetTask -appId $AppId | Should -BeTrue
        $script:runOnceOperation.ValueData | Should -BeExactly "winget.exe uninstall --accept-source-agreements --disable-interactivity --id $QuotedId"

        # Exercise native parsing with a harmless capture script instead of running WinGet.
        $process = [System.Diagnostics.Process]::new()
        $process.StartInfo.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $nativeArguments = $script:runOnceOperation.ValueData.Substring('winget.exe '.Length)
        $process.StartInfo.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$captureScript`" $nativeArguments"
        $process.StartInfo.UseShellExecute = $false
        $process.StartInfo.CreateNoWindow = $true
        $process.StartInfo.RedirectStandardOutput = $true
        $process.StartInfo.RedirectStandardError = $true
        try {
            $null = $process.Start()
            if (-not $process.WaitForExit(15000)) {
                $process.Kill()
                throw 'Native argument capture timed out.'
            }
            $output = $process.StandardOutput.ReadToEnd()
            $stderr = $process.StandardError.ReadToEnd()
            $process.ExitCode | Should -Be 0 -Because $stderr
            $stderr | Should -BeNullOrEmpty
            $captured = $output | ConvertFrom-Json
            $captured | Should -HaveCount 5
            $captured[3] | Should -BeExactly '--id'
            $captured[4] | Should -BeExactly $AppId
        }
        finally { $process.Dispose() }
    }

    It 'keeps a typical command within the RunOnce limit' {
        Set-RunOnceWingetTask -appId 'Microsoft.Edge' | Should -BeTrue
        Should -Invoke Invoke-RegistryOperation -Times 1 -Exactly
        $script:runOnceOperation.ValueData.Length | Should -Be 93
    }

    It 'accepts the RunOnce length limit and rejects longer commands without writing to a hive' {
        Set-RunOnceWingetTask -appId ('A' * 181) | Should -BeTrue
        $script:runOnceOperation.ValueData.Length | Should -Be 260

        Mock Write-Error {}
        Set-RunOnceWingetTask -appId ('A' * 182) | Should -BeFalse
        Should -Invoke Invoke-WithTargetUserHive -Times 1 -Exactly
        Should -Invoke Write-Error -Times 1 -Exactly -ParameterFilter { $Message -like '*exceeds 260 characters*' }
    }

    It 'schedules every resolved target but reports incomplete profile enumeration' {
        Mock Get-RunOnceWingetTargetUserNames {
            [PSCustomObject]@{ UserNames = @('Alice', 'Default'); Success = $false }
        }

        Set-RunOnceWingetTask -appId 'One.App' -Target ([PSCustomObject]@{ AllUsers = $true }) | Should -BeFalse

        Should -Invoke Invoke-WithTargetUserHive -Times 1 -Exactly -ParameterFilter { $TargetUserName -eq 'Alice' }
        Should -Invoke Invoke-WithTargetUserHive -Times 1 -Exactly -ParameterFilter { $TargetUserName -eq 'Default' }
    }

    It 'reports success when all profile targets are scheduled' {
        Mock Get-RunOnceWingetTargetUserNames {
            [PSCustomObject]@{ UserNames = @('Alice', 'Default'); Success = $true }
        }

        Set-RunOnceWingetTask -appId 'One.App' -Target ([PSCustomObject]@{ AllUsers = $true }) | Should -BeTrue

        Should -Invoke Invoke-WithTargetUserHive -Times 2 -Exactly
    }

    It 'continues scheduling other profiles after a hive failure and reports failure' {
        Mock Get-RunOnceWingetTargetUserNames {
            [PSCustomObject]@{ UserNames = @('Alice', 'Default'); Success = $true }
        }
        Mock Invoke-WithTargetUserHive { throw 'hive unavailable' } -ParameterFilter { $TargetUserName -eq 'Alice' }
        Mock Write-Error {}

        Set-RunOnceWingetTask -appId 'One.App' -Target ([PSCustomObject]@{ AllUsers = $true }) | Should -BeFalse

        Should -Invoke Invoke-WithTargetUserHive -Times 1 -Exactly -ParameterFilter { $TargetUserName -eq 'Default' }
    }
}

Describe 'Remove-OneDrive' {
    AfterAll { $script:CancelRequested = $false }

    BeforeEach {
        $script:Params = @{}
        $script:CancelRequested = $false
        $script:WingetInstalled = $true
        $script:WingetDeferredRemovals = @{}
        $script:operations = [System.Collections.Generic.List[string]]::new()
        Mock Invoke-NonBlocking { [PSCustomObject]@{ ExitCode = 0; Output = @() } }
        Mock Get-RunOnceWingetTargetUserNames {
            [PSCustomObject]@{ UserNames = @('Alice', 'Default'); Success = $true }
        }
        Mock Invoke-WithTargetUserHive {
            param($TargetUserName, $ScriptBlock, $ArgumentObject)
            $script:hiveUser = $TargetUserName
            & $ScriptBlock $ArgumentObject
        }
        Mock Invoke-RegistryOperation {
            $key = $Operation.KeyPath.Replace('HKEY_USERS\Default\SOFTWARE\Microsoft\Windows\CurrentVersion\', '')
            $script:operations.Add("$script:hiveUser $($Operation.OperationType) $key\$($Operation.ValueName)")
        }
        Mock Get-CimInstance {}
        Mock Write-Host {}
        Mock Write-Error {}
    }

    It 'removes the setup entry from <Case> after a direct uninstall for <Target>' -ForEach @(
        @{ Target = 'AllUsers'; Case = 'the Default profile'; Expected = @('Default DeleteValue Run\OneDriveSetup') }
        @{ Target = 'CurrentUser'; Case = 'no profile'; Expected = @() }
    ) {
        $outcome = Remove-OneDrive -app 'Microsoft.OneDrive' -targetUser $Target

        $outcome.Failed | Should -BeFalse
        $outcome.NeedsWinGetVerification | Should -BeTrue
        @($script:operations) | Should -Be $Expected
    }

    It 'fails when the setup entry cannot be removed from the Default profile' {
        Mock Invoke-WithTargetUserHive { throw 'hive in use' }
        Mock Write-Warning {}

        $outcome = Remove-OneDrive -app 'Microsoft.OneDrive'

        $outcome.Failed | Should -BeTrue
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*new accounts*hive in use*' }
    }

    Context 'when other users have a profile' {
        BeforeEach {
            # Any account that resolves on every PC can play the other user.
            $script:otherUser = ([Security.Principal.SecurityIdentifier]'S-1-5-18').Translate([Security.Principal.NTAccount]).Value
            $script:profiles = @(
                [PSCustomObject]@{ SID = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value; LocalPath = "$TestDrive\Admin" }
                [PSCustomObject]@{ SID = 'S-1-5-18'; LocalPath = "$TestDrive\Other" }
                [PSCustomObject]@{ SID = 'S-1-5-21-0-0-0-1001'; LocalPath = "$TestDrive\Deleted without OneDrive" }
            )
            foreach ($name in 'Admin', 'Other') {
                $null = New-Item "$TestDrive\$name\AppData\Local\Microsoft\OneDrive\OneDrive.exe" -Force
            }
            Mock Get-CimInstance { $script:profiles }
            Mock Write-Warning {}
        }

        It 'schedules the uninstall only for the other user with OneDrive when the direct one <Case>' -ForEach @(
            @{ Case = 'succeeds'; Installed = $true; Command = { [PSCustomObject]@{ ExitCode = 0; Output = @() } } }
            @{ Case = 'does not find OneDrive'; Installed = $true; Command = { [PSCustomObject]@{ ExitCode = -1978335212; Output = @() } } }
            @{ Case = 'fails'; Installed = $true; Command = { [PSCustomObject]@{ ExitCode = 1; Output = @() } } }
            @{ Case = 'times out'; Installed = $true; Command = { throw 'Operation timed out after 120 seconds' } }
            @{ Case = 'cannot run without WinGet'; Installed = $false; Command = {} }
        ) {
            $script:WingetInstalled = $Installed
            Mock Invoke-NonBlocking $Command

            $outcome = Remove-OneDrive -app 'Microsoft.OneDrive'

            $script:operations | Should -Be @(
                'Default DeleteValue Run\OneDriveSetup'
                "$script:otherUser DeleteValue Run\OneDriveSetup"
                "$script:otherUser DeleteValue Run\OneDrive"
                "$script:otherUser SetValue RunOnce\Uninstall_Microsoft.OneDrive"
            )
            $script:WingetDeferredRemovals['Microsoft.OneDrive'] | Should -Be 'OtherUsers'
            # The result for the administrator still has to be checked.
            $outcome.NeedsWinGetVerification | Should -BeTrue
            $outcome.Failed | Should -BeFalse
            Should -Invoke Write-Warning -Times 0 -Exactly
        }

        It 'reports a failure for the administrator although the uninstall is scheduled for another user' {
            $script:AppRemovalIssues = @{}
            Mock Get-AppRemovalFunction { 'Remove-OneDrive' }
            Mock Get-WingetInstalledApps { return ,@() }
            Mock Test-AppInWingetList { $true }

            Remove-SelectedApps -appsList @('Microsoft.OneDrive') | Should -BeFalse

            $script:AppRemovalIssues['Microsoft.OneDrive'] | Should -Be 'Failed'
            $script:WingetDeferredRemovals['Microsoft.OneDrive'] | Should -Be 'OtherUsers'
        }

        It 'also schedules the uninstall for the current user when WinGet cannot search its source (OneDrive present: <Present>)' -ForEach @(
            @{ Present = $true }
            @{ Present = $false }
        ) {
            if (-not $Present) { Remove-Item "$TestDrive\Admin\AppData\Local\Microsoft\OneDrive\OneDrive.exe" }
            Mock Invoke-NonBlocking { [PSCustomObject]@{ ExitCode = -1978335212; Output = @('Failed when searching source; results will not be included: winget') } }

            $outcome = Remove-OneDrive -app 'Microsoft.OneDrive'

            $script:operations | Should -Contain "$script:otherUser SetValue RunOnce\Uninstall_Microsoft.OneDrive"
            $currentUser = [Security.Principal.WindowsIdentity]::GetCurrent().Name
            @($script:operations -eq "$currentUser DeleteValue Run\OneDrive").Count | Should -Be ([int]$Present)
            @($script:operations -eq "$currentUser SetValue RunOnce\Uninstall_Microsoft.OneDrive").Count | Should -Be ([int]$Present)
            # The run cannot confirm the removal, so it must stay unverified.
            $outcome.AbsenceInconclusive | Should -BeTrue
            $outcome.NeedsWinGetVerification | Should -BeTrue
            $script:WingetDeferredRemovals['Microsoft.OneDrive'] | Should -Be 'OtherUsers'
        }

        It 'continues with the next user after <Case>' -ForEach @(
            @{ Case = 'an unknown account'; FirstSid = 'S-1-5-21-0-0-0-1002' }
            @{ Case = 'a failed registry write'; FirstSid = 'S-1-5-19' }
        ) {
            $script:profiles[1].SID = $FirstSid
            $script:profiles += [PSCustomObject]@{ SID = 'S-1-5-18'; LocalPath = "$TestDrive\Other" }
            $script:firstUser = ([Security.Principal.SecurityIdentifier]'S-1-5-19').Translate([Security.Principal.NTAccount]).Value
            Mock Invoke-WithTargetUserHive { throw 'hive in use' } -ParameterFilter { $TargetUserName -eq $script:firstUser }

            (Remove-OneDrive -app 'Microsoft.OneDrive').Failed | Should -BeTrue

            $script:operations | Should -Contain "$script:otherUser SetValue RunOnce\Uninstall_Microsoft.OneDrive"
            $script:WingetDeferredRemovals['Microsoft.OneDrive'] | Should -Be 'OtherUsers'
        }

        It 'changes no other profile when the run is cancelled during a direct uninstall that <Case>' -ForEach @(
            @{ Case = 'succeeds'; ExitCode = 0 }
            @{ Case = 'WinGet refuses'; ExitCode = -1978335107 }
            @{ Case = 'succeeds with -Sysprep'; ExitCode = 0; Options = @{ Sysprep = $true } }
        ) {
            if ($Options) { $script:Params = $Options }
            $script:exitCode = $ExitCode
            Mock Invoke-NonBlocking { $script:CancelRequested = $true; [PSCustomObject]@{ ExitCode = $script:exitCode; Output = @() } }

            (Remove-OneDrive -app 'Microsoft.OneDrive').NeedsWinGetVerification | Should -BeTrue

            $script:operations | Should -HaveCount 0
        }

        It 'schedules nothing when no other user has OneDrive' {
            Remove-Item "$TestDrive\Other\AppData\Local\Microsoft\OneDrive\OneDrive.exe"

            (Remove-OneDrive -app 'Microsoft.OneDrive').Failed | Should -BeFalse

            $script:operations | Should -Be @('Default DeleteValue Run\OneDriveSetup')
            $script:WingetDeferredRemovals.Count | Should -Be 0
        }

        It 'schedules nothing for other users when only the current user is targeted' {
            $null = Remove-OneDrive -app 'Microsoft.OneDrive' -targetUser 'CurrentUser'

            $script:operations | Should -HaveCount 0
            $script:WingetDeferredRemovals.Count | Should -Be 0
        }

        It 'fails when <Case>' -ForEach @(
            @{ Case = 'the uninstall cannot be scheduled'; Setup = { Mock Invoke-RegistryOperation { throw 'access denied' } -ParameterFilter { $Operation.OperationType -eq 'SetValue' } }; Warnings = 0 }
            @{ Case = 'the profiles cannot be listed'; Setup = { Mock Get-CimInstance { throw 'WMI is broken' } }; Warnings = 1 }
            @{ Case = 'the account of a profile with OneDrive is unknown'; Setup = { $script:profiles[1].SID = 'S-1-5-21-0-0-0-1002' }; Warnings = 1 }
            @{ Case = 'a profile cannot be read'; Setup = { Mock Test-Path { throw 'access denied' } -ParameterFilter { $LiteralPath -like '*\Other\*' -and $ErrorAction -eq 'Stop' } }; Warnings = 1 }
        ) {
            . $Setup

            (Remove-OneDrive -app 'Microsoft.OneDrive').Failed | Should -BeTrue

            $script:WingetDeferredRemovals.Count | Should -Be 0
            Should -Invoke Write-Warning -Times $Warnings -Exactly -ParameterFilter { $Message -like '*OneDrive*' }
        }
    }

    It 'removes the startup entries and schedules removal in the same profile for <Profile>' -ForEach @(
        @{ Profile = 'Default'; Options = @{ Sysprep = $true } }
        @{ Profile = 'Bob'; Options = @{ User = 'Bob' } }
    ) {
        $script:Params = $Options
        Mock Get-TargetUserForAppRemoval { $Profile }

        $outcome = Remove-OneDrive -app 'Microsoft.OneDrive'

        $outcome.Failed | Should -BeFalse
        $outcome.NeedsWinGetVerification | Should -BeFalse
        Should -Invoke Invoke-WithTargetUserHive -Times 1 -Exactly
        $script:operations | Should -Be @(
            "$Profile DeleteValue Run\OneDriveSetup"
            "$Profile DeleteValue Run\OneDrive"
            "$Profile SetValue RunOnce\Uninstall_Microsoft.OneDrive"
        )
    }

    It 'prepares every profile when WinGet blocks the user-scope uninstall for all users' {
        Mock Invoke-NonBlocking { [PSCustomObject]@{ ExitCode = -1978335107; Output = @() } }

        (Remove-OneDrive -app 'Microsoft.OneDrive').Failed | Should -BeFalse

        $script:operations | Should -Be @(
            'Alice DeleteValue Run\OneDriveSetup'
            'Alice DeleteValue Run\OneDrive'
            'Alice SetValue RunOnce\Uninstall_Microsoft.OneDrive'
            'Default DeleteValue Run\OneDriveSetup'
            'Default DeleteValue Run\OneDrive'
            'Default SetValue RunOnce\Uninstall_Microsoft.OneDrive'
        )
    }

    It 'attempts every operation for every profile and reports failure when <Failure> fails' -ForEach @(
        @{ Failure = 'DeleteValue' }
        @{ Failure = 'SetValue' }
    ) {
        Mock Invoke-NonBlocking { [PSCustomObject]@{ ExitCode = -1978335107; Output = @() } }
        Mock Invoke-RegistryOperation { throw 'access denied' } -ParameterFilter { $Operation.OperationType -eq $Failure }

        (Remove-OneDrive -app 'Microsoft.OneDrive').Failed | Should -BeTrue

        $script:WingetDeferredRemovals.ContainsKey('Microsoft.OneDrive') | Should -BeFalse
        Should -Invoke Invoke-RegistryOperation -Times 4 -Exactly -ParameterFilter { $Operation.OperationType -eq 'DeleteValue' }
        Should -Invoke Invoke-RegistryOperation -Times 2 -Exactly -ParameterFilter { $Operation.OperationType -eq 'SetValue' }
        Should -Invoke Write-Error -Times 2 -Exactly -ParameterFilter { $Message -like "*Microsoft.OneDrive*$Failure*access denied*" }
    }

    It 'does not touch the setup entry when another app is deferred' {
        Mock Get-TargetUserForAppRemoval { 'Bob' }
        $null = Remove-Edge -app 'Microsoft.Edge'
        $script:operations | Should -Be @('Bob SetValue RunOnce\Uninstall_Microsoft.Edge')
    }
}

Describe 'AllUsers deferred WinGet profile enumeration' {
    BeforeEach {
        $script:Params = @{}
        $script:WingetInstalled = $true
        $script:WingetDeferredRemovals = @{}
        $script:AppRemovalFailures = 0
        $script:CancelRequested = $false
        $script:ApplySubStepCallback = $null
        Mock Get-CimInstance {
            @(
                [PSCustomObject]@{ Special = $false; SID = 'S-1-5-18'; LocalPath = 'C:\Users\Resolved' }
                [PSCustomObject]@{ Special = $false; SID = 'S-1-5-21-0-0-0-1001'; LocalPath = 'C:\Users\Unresolved' }
            )
        }
        Mock Test-Path { $true }
        Mock Write-Warning {}
        Mock Write-Host {}
        Mock Get-AppRemovalFunction { 'Remove-WinGetApp' }
        Mock Invoke-NonBlocking { [PSCustomObject]@{ ExitCode = -1978335107; Output = @() } }
        Mock Invoke-WithTargetUserHive {}
        Mock Get-WingetInstalledApps { return ,@() }
        Mock Test-AppInWingetList { $false }
    }

    It 'defers both Edge IDs after successful Sysprep scheduling without immediate verification or a force-removal prompt' {
        $script:Params = @{ Sysprep = $true; AppRemovalTarget = 'AllUsers' }
        Mock Get-AppRemovalFunction { 'Remove-Edge' }
        Mock Invoke-NonBlocking { [PSCustomObject]@{ ExitCode = 1; Output = @() } }
        Mock Set-RunOnceWingetTask { $true }
        Mock Request-EdgeForceRemove {}
        Mock Test-AppInWingetList { $true }

        Remove-SelectedApps -appsList @('Microsoft.Edge', 'XPFFTQ037JWMHS') | Should -BeTrue

        $script:WingetDeferredRemovals.ContainsKey('Microsoft.Edge') | Should -BeTrue
        $script:WingetDeferredRemovals.ContainsKey('XPFFTQ037JWMHS') | Should -BeTrue
        $script:AppRemovalFailures | Should -Be 0
        Should -Invoke Set-RunOnceWingetTask -Times 2 -Exactly -ParameterFilter { $Target.AllUsers }
        Should -Invoke Get-WingetInstalledApps -Times 0 -Exactly
        Should -Invoke Request-EdgeForceRemove -Times 0 -Exactly
    }

    It 'keeps resolved profiles and Default while returning a SID translation failure' {
        $result = Get-RunOnceWingetTargetUserNames

        $result.Success | Should -BeFalse
        $result.UserNames.Count | Should -Be 2
        $result.UserNames | Should -Contain 'Default'
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*S-1-5-21-0-0-0-1001*will not be scheduled*' }
    }

    It 'returns failure for a profile that cannot be read' {
        Mock Test-Path { throw 'access denied' } -ParameterFilter { $LiteralPath -like '*\Resolved\*' -and $ErrorAction -eq 'Stop' }

        $result = Get-RunOnceWingetTargetUserNames

        $result.Success | Should -BeFalse
        $result.UserNames | Should -Be @('Default')
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*S-1-5-18*will not be scheduled*access denied*' }
    }

    It 'returns failure when profile enumeration fails' {
        Mock Get-CimInstance { throw 'enumeration failed' }
        Mock Write-Error {}

        $result = Get-RunOnceWingetTargetUserNames

        $result.Success | Should -BeFalse
        $result.UserNames.Count | Should -Be 0
    }

    It 'reports incomplete all-users removal even if the immediate inventory is empty' {
        Remove-SelectedApps -appsList @('One.App') | Should -BeFalse

        $script:AppRemovalFailures | Should -Be 1
        $script:WingetDeferredRemovals.ContainsKey('One.App') | Should -BeFalse
        Should -Invoke Invoke-WithTargetUserHive -Times 2 -Exactly
        Should -Invoke Invoke-WithTargetUserHive -Times 1 -Exactly -ParameterFilter { $TargetUserName -eq 'Default' }
        Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -like 'WingetAllUsersUninstallDeferred*' }
    }

    It 'reports failure when required fallback scheduling throws during <Stage>' -ForEach @(
        @{ Stage = 'profile enumeration' }
        @{ Stage = 'task scheduling' }
    ) {
        $ErrorActionPreference = 'Stop'
        switch ($Stage) {
            'profile enumeration' { Mock Get-CimInstance { throw 'enumeration failed' } }
            'task scheduling' { Mock Set-RunOnceWingetTask { throw 'scheduling failed' } }
        }

        Remove-SelectedApps -appsList @('One.App') | Should -BeFalse

        $script:AppRemovalFailures | Should -Be 1
        $script:WingetDeferredRemovals.ContainsKey('One.App') | Should -BeFalse
        Should -Invoke Get-WingetInstalledApps -Times 1 -Exactly
        Should -Invoke Invoke-WithTargetUserHive -Times 0 -Exactly
    }
}
