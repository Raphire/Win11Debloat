BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Resolve-UserProfilePath.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Test-UserProfileExists.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-UserDirectory.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Test-ModernStandbySupport.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Invoke-RestartExplorer.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Threading\Invoke-DoEvents.ps1')

    function powercfg { $script:PowerCfgOutput }
    function Wait-ForKeyPress {}
}

Describe 'Resolve-UserProfilePath helper fallbacks' {
    BeforeEach {
        $script:ResolvedUserSidCache = @{}
        $script:MachineDomainJoinStateKnown = $null
        $script:MachineIsDomainJoined = $false
        $script:MachineNetBiosDomain = ''
    }

    It 'uses strict normalized equality on workgroup machines' {
        Mock Test-MachineIsDomainJoined { $false }

        (Test-UserNameMatch -UserNameA ' Alice ' -UserNameB 'alice') | Should -BeTrue
        (Test-UserNameMatch -UserNameA 'alice' -UserNameB 'alice.CONTOSO') | Should -BeFalse
    }

    It 'matches domain-qualified names to domain-suffixed profile folders' {
        Mock Test-MachineIsDomainJoined { $true }
        Mock Get-ProfileFolderDomainSuffix { 'CONTOSO' }

        Test-UserNameMatchesProfileLeaf -UserName 'CONTOSO\alice' -ProfileLeaf 'alice.CONTOSO' | Should -BeTrue
    }

    It 'returns null for a SID cache miss and does not cache blank SIDs' {
        Get-CachedResolvedUserSid -Candidates @('missing') | Should -BeNullOrEmpty
        Set-ResolvedUserSidCache -Candidates @('Alice') -Sid ''
        $script:ResolvedUserSidCache.Count | Should -Be 0
    }

    It 'falls back to an exact profile directory when SID resolution is unavailable' {
        Mock Resolve-UserSid { $null }
        Mock Test-Path { $true }

        $context = Resolve-UserProfileContext -UserName 'Alice'

        $context.UserName | Should -Be 'Alice'
        $context.UserSid | Should -BeNullOrEmpty
        $context.ProfilePath | Should -Match 'Alice$'
    }
}

Describe 'Test-UserProfileExists' {
    BeforeEach {
        Mock Resolve-UserProfileContext {
            [PSCustomObject]@{ ProfilePath = 'C:\Users\Alice'; UserSid = 'S-1-5-21-1000' }
        }
        Mock Wait-ForKeyPress {}
        Mock Write-Error {}
    }

    It 'rejects blank and path-unsafe user names before resolving a profile' {
        Test-UserProfileExists -userName '' | Should -BeFalse
        Test-UserProfileExists -userName 'Alice[1]' | Should -BeFalse
        Should -Invoke Resolve-UserProfileContext -Times 0 -Exactly
    }

    It 'accepts a resolved ordinary user and the Default profile without a SID' {
        Test-UserProfileExists -userName ' Alice ' | Should -BeTrue
        Mock Resolve-UserProfileContext { [PSCustomObject]@{ ProfilePath = 'C:\Users\Default'; UserSid = $null } }
        Test-UserProfileExists -userName 'Default' | Should -BeTrue
    }

    It 'returns a resolved profile path and optionally appends a file name' {
        Mock Test-Path { $true }

        Get-UserDirectory -userName 'Alice' | Should -Be 'C:\Users\Alice'
        Get-UserDirectory -userName 'Alice' -fileName 'AppData\Local' | Should -Be 'C:\Users\Alice\AppData\Local'
    }
}

Describe 'Test-ModernStandbySupport' {
    BeforeEach {
        $script:Params = @{}
        Mock Write-Host {}
    }

    It 'detects S0 Modern Standby from powercfg output' {
        $script:PowerCfgOutput = @('The following sleep states are available on this system:', '    Standby (S0 Low Power Idle) Network Connected')

        Test-ModernStandbySupport | Should -BeTrue
    }

    It 'assumes support without waiting for a key when powercfg fails' {
        Mock powercfg { throw 'powercfg failed' }

        Test-ModernStandbySupport | Should -BeTrue

        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '*powercfg command failed' }
        Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -like 'Press any key*' }
    }

    It 'does not restart Explorer for WhatIf or an explicit skip' {
        Mock Stop-Process {}
        $script:Params = @{ WhatIf = $true }
        Invoke-RestartExplorer
        $script:Params = @{ SkipExplorerRestart = $true }
        Invoke-RestartExplorer

        Should -Invoke Stop-Process -Times 0 -Exactly
    }

    It 'treats NoRestartExplorer as a backward-compatible alias for SkipExplorerRestart' {
        # Verify the alias is declared on Win11Debloat.ps1's canonical parameter,
        # so legacy callers using -NoRestartExplorer continue to work without code duplication.
        $command = Get-Command (Join-Path $PSScriptRoot '..\Win11Debloat.ps1')
        $skipParam = $command.Parameters['SkipExplorerRestart']
        $skipParam | Should -Not -BeNullOrEmpty
        $skipParam.Aliases | Should -Contain 'NoRestartExplorer'
    }

    It 'restarts Explorer when allowed' {
        Mock Stop-Process {}

        Invoke-RestartExplorer

        Should -Invoke Stop-Process -Times 1 -Exactly -ParameterFilter { $processName -eq 'Explorer' -and $Force }
    }
}

Describe 'Resolve-UserSid' {
    BeforeEach {
        $script:ResolvedUserSidCache = @{}
        $script:MachineDomainJoinStateKnown = $null
        $script:MachineIsDomainJoined = $false
        $script:MachineNetBiosDomain = ''
    }

    It 'builds domain-aware candidate forms and compares profile folder leaves' {
        Mock Get-ProfileFolderDomainSuffix { 'CONTOSO' }

        Get-UserNameMatchCandidates -Value 'CONTOSO\Alice' | Should -Be @('CONTOSO\Alice', 'Alice', 'Alice.CONTOSO')
        Test-UserNameMatchesProfileLeaf -UserName 'CONTOSO\Alice' -ProfileLeaf 'Alice.CONTOSO' | Should -BeTrue
    }

    It 'prefers the NetBIOS domain source and falls back to the DNS label' {
        Mock Get-CimInstance { [PSCustomObject]@{ DomainName = 'CONTOSO'; DomainControllerName = '\\dc01.contoso.com' } }
        Resolve-NetBiosDomainName -RawDomain 'contoso.com' | Should -Be 'CONTOSO'

        Mock Get-CimInstance { throw 'CIM unavailable' }
        Resolve-NetBiosDomainName -RawDomain 'contoso.com' | Should -Be 'contoso'
    }

    It 'stores and retrieves resolved SIDs through normalized cache keys' {
        Set-ResolvedUserSidCache -Candidates @('Alice', 'CONTOSO\Alice') -Sid 'S-1-5-21-1000'

        Get-CachedResolvedUserSid -Candidates @('contoso\alice') | Should -Be 'S-1-5-21-1000'
    }

    It 'returns a local-user SID before falling back to CIM' {
        Mock Get-Command { [PSCustomObject]@{ Name = 'Get-LocalUser' } } -ParameterFilter { $Name -eq 'Get-LocalUser' }
        Mock Get-LocalUser { [PSCustomObject]@{ SID = [PSCustomObject]@{ Value = 'S-1-5-21-1000' } } }
        Mock Get-CimInstance { throw 'CIM should not be queried' }

        Try-ResolveSidByLocalLookup -Candidates @('Alice') | Should -Be 'S-1-5-21-1000'
        Should -Invoke Get-CimInstance -Times 0 -Exactly
    }

    It 'recovers a workgroup SID from a matching ProfileList folder' {
        Mock Test-MachineIsDomainJoined { $false }
        Mock Get-ChildItem { [PSCustomObject]@{ PSPath = 'Registry::ProfileList\S-1-5-21-1000'; PSChildName = 'S-1-5-21-1000' } }
        Mock Get-ItemPropertyValue { 'C:\Users\Alice' }

        Try-ResolveSidFromProfileList -Candidates @('Alice') | Should -Be 'S-1-5-21-1000'
    }

    It 'constructs user contexts and resolves a workgroup SID through NTAccount' {
        $context = New-ResolvedUserContext -UserName 'Alice' -UserSid 'S-1-5-21-1000' -ProfilePath 'C:\Users\Alice'
        $context.UserName | Should -Be 'Alice'
        $context.UserSid | Should -Be 'S-1-5-21-1000'

        Mock Get-CachedResolvedUserSid { $null }
        Mock Test-MachineIsDomainJoined { $false }
        Mock Try-ResolveSidByNtAccount { 'S-1-5-21-1000' }
        Mock Set-ResolvedUserSidCache {}

        Resolve-UserSid -UserName 'Alice' | Should -Be 'S-1-5-21-1000'
        Should -Invoke Try-ResolveSidByNtAccount -Times 1 -Exactly -ParameterFilter { $UserName -eq 'Alice' }
    }

    It 'does not qualify blank names or process UI events without a GUI window' {
        Get-QualifiedProcessIdentityName -Candidate '' | Should -BeNullOrEmpty
        $script:GuiWindow = $null
        { Invoke-DoEvents } | Should -Not -Throw
    }
}

Describe 'Users with the same name on a domain-joined PC' {
    BeforeAll {
        $environment = @{ COMPUTERNAME = $env:COMPUTERNAME; USERDOMAIN = $env:USERDOMAIN }
        $accounts = @{ 'PC\bob' = 'S-local'; 'CONTOSO\bob' = 'S-contoso'; 'FABRIKAM\bob' = 'S-fabrikam' }
        $folders = @{ 'S-local' = 'C:\Users\bob'; 'S-contoso' = 'C:\Users\bob.CONTOSO' }
    }

    BeforeEach {
        $script:ResolvedUserSidCache = @{}
        $script:MachineNetBiosDomain = 'CONTOSO'
        $env:COMPUTERNAME = 'PC'
        $env:USERDOMAIN = 'CONTOSO'
        $runBy = 'CONTOSO\admin'
        $profiles = @('S-local', 'S-contoso')

        Mock Test-MachineIsDomainJoined { $true }
        Mock Get-QualifiedProcessIdentityName { if ($Candidate -eq ($runBy -split '\\')[1]) { $runBy } }
        Mock Try-ResolveSidByNtAccount { $accounts[$UserName] }
        Mock Get-CimInstance {}
        Mock Get-ChildItem {
            foreach ($sid in $profiles) {
                if ($LiteralPath -like 'Registry::*') { [PSCustomObject]@{ PSPath = "ProfileList\$sid"; PSChildName = $sid } }
                else { [PSCustomObject]@{ Name = Split-Path $folders[$sid] -Leaf; FullName = $folders[$sid] } }
            }
        }
        Mock Get-ItemPropertyValue { $folders[(Split-Path $LiteralPath -Leaf)] }
        Mock Test-Path {
            if ($LiteralPath -like 'Registry::*') { $profiles -contains ($LiteralPath -split '\\')[-1] }
            else { $LiteralPath -like '?:\Users' -or @($profiles | ForEach-Object { $folders[$_] }) -contains $LiteralPath }
        }
    }

    AfterEach {
        foreach ($name in $environment.Keys) { [System.Environment]::SetEnvironmentVariable($name, $environment[$name]) }
    }

    It 'resolves <Name> to its own account' -ForEach @(
        @{ Name = 'CONTOSO\bob'; Sid = 'S-contoso'; Folder = 'C:\Users\bob.CONTOSO' }
        @{ Name = 'PC\bob'; Sid = 'S-local'; Folder = 'C:\Users\bob' }
        @{ Name = '.\bob'; Sid = 'S-local'; Folder = 'C:\Users\bob' }
    ) {
        $context = Resolve-UserProfileContext -UserName $Name

        $context.UserSid | Should -Be $Sid
        $context.ProfilePath | Should -Be $Folder
    }

    It 'refuses a bare name when both a local and a domain user have a profile' {
        { Resolve-UserProfileContext -UserName 'bob' } | Should -Throw "*local and a domain user are named 'bob'*CONTOSO\bob or PC\bob"
        { Get-UserDirectory -userName 'bob' } | Should -Throw '*Use the full name*'
    }

    It 'uses the user who runs the script for their own bare name (<Runner>)' -ForEach @(
        @{ Runner = 'CONTOSO\bob'; Sid = 'S-contoso' }
        @{ Runner = 'PC\bob'; Sid = 'S-local' }
    ) {
        $runBy = $Runner

        Resolve-UserSid -UserName 'bob' | Should -Be $Sid
    }

    It 'does not use the profile of the local bob for <Name>, <Case>' -ForEach @(
        @{ Name = 'CONTOSO\bob'; Case = 'who never signed in' }
        @{ Name = 'FABRIKAM\bob'; Case = 'who never signed in' }
        @{ Name = 'CONTSO\bob'; Case = 'which does not exist' }
        @{ Name = 'bob@fabrikam.com'; Case = 'which can not be looked up' }
    ) {
        $profiles = @('S-local')

        Resolve-UserProfileContext -UserName $Name | Should -BeNullOrEmpty
    }

    It 'finds the local bob by name when the domain bob never signed in' {
        $profiles = @('S-local')

        $context = Resolve-UserProfileContext -UserName 'bob'

        $context.UserSid | Should -Be 'S-local'
        $context.ProfilePath | Should -Be 'C:\Users\bob'
    }

    It 'keeps the domain bob apart after bob was looked up by the local bob' {
        $runBy = 'PC\bob'

        Resolve-UserSid -UserName 'bob' | Should -Be 'S-local'
        Resolve-UserSid -UserName 'CONTOSO\bob' | Should -Be 'S-contoso'
    }

    It 'finds a domain user by name when a local administrator runs the script' {
        $env:USERDOMAIN = 'PC'
        $runBy = 'PC\admin'
        $profiles = @('S-contoso')

        (Resolve-UserProfileContext -UserName 'bob').UserSid | Should -Be 'S-contoso'
    }

    It 'compares <A> and <B> as <Expected>' -ForEach @(
        @{ A = 'CONTOSO\bob'; B = 'FABRIKAM\bob'; Expected = $false }
        @{ A = 'PC\bob'; B = 'bob'; Expected = $false }
        @{ A = 'CONTOSO\bob'; B = 'bob'; Expected = $true }
        @{ A = 'bob.CONTOSO'; B = 'bob'; Expected = $true }
    ) {
        $runBy = 'CONTOSO\bob'

        Test-UserNameMatch -UserNameA $A -UserNameB $B | Should -Be $Expected
    }
}

Describe 'Get-QualifiedUserName' {
    It 'returns the full name of the resolved account' {
        Mock Resolve-UserSid { 'S-1-5-18' }
        $expected = ([System.Security.Principal.SecurityIdentifier]'S-1-5-18').Translate([System.Security.Principal.NTAccount]).Value

        Get-QualifiedUserName -UserName 'bob' | Should -Be $expected
    }

    It 'returns the given name when it can not be resolved' {
        Mock Resolve-UserSid {}

        Get-QualifiedUserName -UserName 'bob' | Should -Be 'bob'
    }
}
