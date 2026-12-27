BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Resolve-UserProfilePath.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Test-UserProfileExists.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Test-TargetUserName.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-UserDirectory.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-JsonFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1')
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

    It 'fits a profile folder <Folder> to alice: <Expected>' -ForEach @(
        @{ Folder = 'Alice'; Expected = $true }
        @{ Folder = 'alice.CONTOSO'; Expected = $true }
        @{ Folder = 'alice.000'; Expected = $true }
        @{ Folder = 'alice.CONTOSO.001'; Expected = $true }
        @{ Folder = 'alice.smith'; Expected = $false }
        @{ Folder = 'aliceXCONTOSO'; Expected = $false }
    ) {
        Mock Get-ProfileFolderDomainSuffix { 'CONTOSO' }

        Test-ProfileFolderFitsUserName -FolderName $Folder -UserName 'alice' | Should -Be $Expected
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

    It 'builds domain-aware candidate forms' {
        Mock Get-ProfileFolderDomainSuffix { 'CONTOSO' }

        Get-UserNameMatchCandidates -Value 'CONTOSO\Alice' | Should -Be @('CONTOSO\Alice', 'Alice', 'Alice.CONTOSO')
    }

    It 'prefers the NetBIOS domain source and falls back to the DNS label' {
        Mock Get-CimInstance { [PSCustomObject]@{ DomainName = 'CONTOSO'; DomainControllerName = '\\dc01.contoso.com' } }
        Resolve-NetBiosDomainName -RawDomain 'contoso.com' | Should -Be 'CONTOSO'

        Mock Get-CimInstance { throw 'CIM unavailable' }
        Resolve-NetBiosDomainName -RawDomain 'contoso.com' | Should -Be 'contoso'
    }

    It 'looks up a name only once, ignoring case and extra spaces' {
        Mock Try-ResolveSidByNtAccount { 'S-1-5-21-1000' }

        Resolve-UserSid -UserName 'CONTOSO\Alice' | Should -Be 'S-1-5-21-1000'
        Resolve-UserSid -UserName ' contoso\alice ' | Should -Be 'S-1-5-21-1000'

        Should -Invoke Try-ResolveSidByNtAccount -Times 1 -Exactly
    }

    It 'does not select a local user with a wildcard' {
        Mock Test-MachineIsDomainJoined { $false }
        Mock Try-ResolveSidByNtAccount {}
        Mock Get-LocalUser { [PSCustomObject]@{ Name = 'bob'; SID = [PSCustomObject]@{ Value = 'S-1-5-21-1000' } } }
        Mock Get-CimInstance {}
        Mock Get-ChildItem {}

        Resolve-UserSid -UserName 'b*' | Should -BeNullOrEmpty
        Resolve-UserSid -UserName 'BOB' | Should -Be 'S-1-5-21-1000'
    }

    It 'returns a local-user SID before falling back to CIM' {
        Mock Get-Command { [PSCustomObject]@{ Name = 'Get-LocalUser' } } -ParameterFilter { $Name -eq 'Get-LocalUser' }
        Mock Get-LocalUser { [PSCustomObject]@{ Name = 'Alice'; SID = [PSCustomObject]@{ Value = 'S-1-5-21-1000' } } }
        Mock Get-CimInstance { throw 'CIM should not be queried' }

        Try-ResolveSidByLocalLookup -UserName 'Alice' | Should -Be 'S-1-5-21-1000'
        Should -Invoke Get-CimInstance -Times 0 -Exactly
    }

    It 'recovers a workgroup SID from a matching ProfileList folder' {
        Mock Test-MachineIsDomainJoined { $false }
        Mock Get-ChildItem { [PSCustomObject]@{ PSPath = 'Registry::ProfileList\S-1-5-21-1000'; PSChildName = 'S-1-5-21-1000' } }
        Mock Get-ItemPropertyValue { 'C:\Users\Alice' }

        Try-ResolveSidFromProfileList -UserName 'Alice' | Should -Be 'S-1-5-21-1000'
    }

    It 'constructs user contexts and resolves a workgroup SID through NTAccount' {
        $context = New-ResolvedUserContext -UserName 'Alice' -UserSid 'S-1-5-21-1000' -ProfilePath 'C:\Users\Alice'
        $context.UserName | Should -Be 'Alice'
        $context.UserSid | Should -Be 'S-1-5-21-1000'

        Mock Test-MachineIsDomainJoined { $false }
        Mock Try-ResolveSidByNtAccount { 'S-1-5-21-1000' }

        Resolve-UserSid -UserName 'Alice' | Should -Be 'S-1-5-21-1000'
        Should -Invoke Try-ResolveSidByNtAccount -Times 1 -Exactly -ParameterFilter { $UserName -eq 'Alice' }
    }

    It 'does not qualify blank names or process UI events without a GUI window' {
        Get-MatchingProcessSid -Candidate '' | Should -BeNullOrEmpty
        $script:GuiWindow = $null
        { Invoke-DoEvents } | Should -Not -Throw
    }
}

Describe 'Users with the same name on a domain-joined PC' {
    BeforeAll {
        # Loaded here, because the file checks are mocked in the tests
        $script:LanguagesPath = Join-Path $PSScriptRoot '..\Config\Languages'
        $languages = @{}
        foreach ($language in (Get-ChildItem -LiteralPath $script:LanguagesPath -Directory).Name) { $languages[$language] = Import-LanguageFile -LanguageCode $language }

        $environment = @{ COMPUTERNAME = $env:COMPUTERNAME; USERDOMAIN = $env:USERDOMAIN; USERNAME = $env:USERNAME }
        $accounts = @{ 'PC\bob' = 'S-local'; 'CONTOSO\bob' = 'S-contoso'; 'FABRIKAM\bob' = 'S-fabrikam'; 'CONTOSO\bob.smith' = 'S-smith'; 'CONTOSO\robert' = 'S-renamed' }
        $folders = @{ 'S-local' = 'C:\Users\bob'; 'S-contoso' = 'C:\Users\bob.CONTOSO'; 'S-fabrikam' = 'C:\Users\bob.FABRIKAM'; 'S-smith' = 'C:\Users\bob.smith'; 'S-renamed' = 'C:\Users\bob' }
    }

    BeforeEach {
        $script:ResolvedUserSidCache = @{}
        $script:MachineNetBiosDomain = 'CONTOSO'
        $env:COMPUTERNAME = 'PC'
        $env:USERDOMAIN = 'CONTOSO'
        $env:USERNAME = 'admin'
        $runBy = 'CONTOSO\admin'
        $profiles = @('S-local', 'S-contoso')

        Mock Test-MachineIsDomainJoined { $true }
        # Accounts that Windows can not look up, by name or by SID
        $unreachable = @()
        Mock Get-MatchingProcessSid { if ($Candidate -eq ($runBy -split '\\')[1]) { $accounts[$runBy] } }
        Mock Try-ResolveSidByNtAccount { if ($unreachable -notcontains $UserName) { $accounts[$UserName] } }
        Mock Try-ResolveNameBySid { $accounts.Keys | Where-Object { $accounts[$_] -eq $Sid -and $unreachable -notcontains $_ } }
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

    It 'refuses a bare name when more than one user has a profile: <Case>' -ForEach @(
        @{ Case = 'a local and a domain user'; Sids = 'S-local', 'S-contoso'; Offline = $false; Users = 'PC\bob, CONTOSO\bob' }
        @{ Case = 'the domain is out of reach'; Sids = 'S-local', 'S-contoso'; Offline = $true; Users = 'PC\bob, C:\Users\bob.CONTOSO' }
        @{ Case = 'an unknown user with a numbered folder'; Sids = 'S-local', 'S-contoso'; Offline = $true; Folder = 'C:\Users\bob.CONTOSO.000'; Users = 'PC\bob, C:\Users\bob.CONTOSO.000' }
        @{ Case = 'a user from another domain'; Sids = 'S-local', 'S-fabrikam'; Offline = $false; Users = 'PC\bob, FABRIKAM\bob' }
    ) {
        $profiles = $Sids
        if ($Folder) { $folders = $folders.Clone(); $folders['S-contoso'] = $Folder }
        if ($Offline) { $unreachable = @('CONTOSO\bob') }

        { Resolve-UserProfileContext -UserName 'bob' } | Should -Throw "More than one user named 'bob' has a profile on this PC: $Users. Use the full name*"
        { Get-UserDirectory -userName 'bob' } | Should -Throw '*Use the full name*'
    }

    It 'asks for the full name when more than one user has a profile, in <Language>' -ForEach @(
        (Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot '..\Config\Languages') -Directory | ForEach-Object { @{ Language = $_.Name } })
    ) {
        $script:Lang = $languages[$Language]
        Mock Write-Error {}
        Mock Write-Warning {}

        $result = Test-TargetUserName -UserName ' bob '

        $result.IsValid | Should -BeFalse
        $result.UserName | Should -Be 'bob'
        $result.Message | Should -Be ($script:Lang.Chrome.UsernameValidationAmbiguous -f 'PC', 'bob')
        $result.Message | Should -Match '\bPC\\bob\b.*\w\\bob\b'
        Should -Invoke Write-Error -Times 0 -Exactly
        Should -Invoke Write-Warning -Times 0 -Exactly
    }

    It 'accepts the full name <Name> when more than one user has a profile' -ForEach @(@{ Name = 'PC\bob' }, @{ Name = 'CONTOSO\bob' }) {
        Mock Get-Translation { $Key }

        $result = Test-TargetUserName -UserName $Name

        $result.IsValid | Should -BeTrue
        $result.Message | Should -Be 'UsernameValidationFound'
    }

    It 'still reports <Case> as a user that was not found' -ForEach @(
        @{ Case = 'an unknown name'; Failure = $null }
        @{ Case = 'another lookup error'; Failure = 'More than one user, but another error' }
    ) {
        Mock Get-Translation { $Key }
        Mock Write-Error {}
        Mock Resolve-UserProfileContext { if ($Failure) { throw $Failure } }

        $result = Test-TargetUserName -UserName 'carol'

        $result.IsValid | Should -BeFalse
        $result.Message | Should -Be 'UsernameValidationNotFound'
    }

    It 'finds the domain bob by profile folder when the domain is out of reach' {
        $profiles = @('S-contoso', 'S-smith')
        $unreachable = @('CONTOSO\bob', 'CONTOSO\bob.smith')

        # The local bob never signed in
        Resolve-UserSid -UserName 'bob' | Should -Be 'S-contoso'
        # Another account could have this name, so apps are not removed without the full name
        { Get-QualifiedUserName -UserName 'bob' } | Should -Throw '*Unable to look up the account*'
    }

    It 'does not use the folder bob of a user who is now called robert' {
        $profiles = @('S-renamed')
        # There is no other bob
        $unreachable = @('CONTOSO\bob', 'PC\bob')

        Resolve-UserProfileContext -UserName 'bob' | Should -BeNullOrEmpty
        (Resolve-UserProfileContext -UserName 'CONTOSO\robert').ProfilePath | Should -Be 'C:\Users\bob'
    }

    It 'finds a user by the name of the profile folder' {
        (Resolve-UserProfileContext -UserName 'bob.CONTOSO').UserSid | Should -Be 'S-contoso'

        $folders = $folders.Clone()
        $folders['S-contoso'] = 'C:\Users\bob.CONTOSO.000'
        (Resolve-UserProfileContext -UserName 'bob.CONTOSO.000').UserSid | Should -Be 'S-contoso'
    }

    It 'uses a folder without a known owner' {
        $profiles = @()
        $unreachable = @('CONTOSO\bob', 'PC\bob')
        Mock Test-Path { $LiteralPath -like '?:\Users' -or $LiteralPath -eq 'C:\Users\bob' }

        (Resolve-UserProfileContext -UserName 'bob').ProfilePath | Should -Be 'C:\Users\bob'
    }

    It 'does not see bob.smith as bob' {
        $profiles = @('S-local', 'S-smith')

        Resolve-UserSid -UserName 'bob' | Should -Be 'S-local'
    }

    It 'does not use the folder of the local bob for bob.CONTOSO' {
        $profiles = @('S-local')

        Resolve-UserProfileContext -UserName 'bob.CONTOSO' | Should -BeNullOrEmpty
    }

    It 'uses the user who runs the script for their own bare name (<Runner>)' -ForEach @(
        @{ Runner = 'CONTOSO\bob'; Sid = 'S-contoso' }
        @{ Runner = 'PC\bob'; Sid = 'S-local' }
    ) {
        $runBy = $Runner
        $unreachable = @('CONTOSO\bob')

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

    It 'does not see an ambiguous name as the user who runs the script' {
        $accounts['PC\bob.CONTOSO'] = 'S-other'
        $runBy = 'PC\bob.CONTOSO'

        try { Test-UserNameMatch -UserNameA 'bob' -UserNameB 'bob.CONTOSO' | Should -BeFalse }
        finally { $accounts.Remove('PC\bob.CONTOSO') }
    }

    It 'compares <A> and <B> as <Expected>' -ForEach @(
        @{ A = 'CONTOSO\bob'; B = 'FABRIKAM\bob'; Expected = $false }
        @{ A = 'PC\bob'; B = 'bob'; Expected = $false }
        @{ A = 'CONTSO\bob'; B = 'bob'; Expected = $false }
        @{ A = 'CONTOSO\bob'; B = 'bob'; Expected = $true }
        @{ A = 'bob.CONTOSO'; B = 'bob'; Expected = $true }
    ) {
        $runBy = 'CONTOSO\bob'

        Test-UserNameMatch -UserNameA $A -UserNameB $B | Should -Be $Expected
    }
}

Describe 'Get-QualifiedUserName' {
    It 'keeps the full name <Name> as <Expected>' -ForEach @(
        @{ Name = 'CONTOSO\robert'; Expected = 'CONTOSO\robert' }
        @{ Name = 'bob@contoso.test'; Expected = 'bob@contoso.test' }
        @{ Name = '.\bob'; Expected = "$env:COMPUTERNAME\bob" }
    ) {
        Mock Resolve-UserSid { throw 'A full name does not need a lookup' }

        Get-QualifiedUserName -UserName $Name | Should -Be $Expected
    }

    It 'adds advice for an unknown full name on a domain-joined PC (<Joined>)' -ForEach @(@{ Joined = $true }, @{ Joined = $false }) {
        Mock Resolve-UserProfileContext {}
        Mock Test-MachineIsDomainJoined { $Joined }

        $message = try { Get-UserDirectory -userName 'CONTOSO\bob' } catch { "$_" }

        $message | Should -BeLike 'Unable to find user directory path for user CONTOSO\bob*'
        $message -like '*signed in since the last restart*' | Should -Be $Joined
    }

    It 'returns the full name of the resolved account' {
        Mock Resolve-UserSid { 'S-1-5-18' }
        $expected = ([System.Security.Principal.SecurityIdentifier]'S-1-5-18').Translate([System.Security.Principal.NTAccount]).Value

        Get-QualifiedUserName -UserName 'bob' | Should -Be $expected
    }

    It 'returns the given name when it can not be resolved on a PC without a domain' {
        Mock Resolve-UserSid {}
        Mock Test-MachineIsDomainJoined { $false }

        Get-QualifiedUserName -UserName 'bob' | Should -Be 'bob'
    }
}
