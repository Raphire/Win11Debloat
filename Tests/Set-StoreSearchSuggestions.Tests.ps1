BeforeAll {
    function Get-UserDirectory { param($userName, $fileName) }
    function Invoke-NonBlocking { param($ScriptBlock, $ArgumentList) }
    function New-TestStoreDatabaseAcl {
        param([object[]]$Access = @())

        $acl = [PSCustomObject]@{
            Access = $Access
            AddedRules = [System.Collections.Generic.List[object]]::new()
        }
        $acl | Add-Member -MemberType ScriptMethod -Name SetAccessRule -Value {
            param($Rule)
            $this.AddedRules.Add($Rule)
        }
        return $acl
    }

    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Test-ProfilePathRedirected.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Set-StoreSearchSuggestions.ps1')
}

Describe 'Store-search suggestion all-user operations' {
    BeforeEach {
        $script:Params = @{}
        Mock Get-UserDirectory { 'C:\Users\*\AppData\Local\Packages' }
        Mock Get-ChildItem {
            @(
                [PSCustomObject]@{ FullName = 'C:\Users\Alice\AppData\Local\Packages' }
                [PSCustomObject]@{ FullName = 'C:\Users\Bob\AppData\Local\Packages' }
            )
        }
        Mock Get-StoreAppsDatabasePathForUser { 'C:\Users\Default\AppData\Local\Packages\Microsoft.WindowsStore_8wekyb3d8bbwe\LocalState\store.db' }
        Mock Set-StoreSearchSuggestionsDisabled { $true }
        Mock Set-StoreSearchSuggestionsEnabled { $true }
        Mock Write-Warning {}
    }

    It 'disables suggestions for every discovered and Default profile' {
        Set-StoreSearchSuggestionsDisabledForAllUsers | Should -BeTrue

        Should -Invoke Set-StoreSearchSuggestionsDisabled -Times 3 -Exactly
        Should -Invoke Set-StoreSearchSuggestionsDisabled -Times 1 -Exactly -ParameterFilter { $StoreAppsDatabase -match 'Users\\Default\\' }
    }

    It 'enables suggestions for every discovered and Default profile' {
        Set-StoreSearchSuggestionsEnabledForAllUsers | Should -BeTrue

        Should -Invoke Set-StoreSearchSuggestionsEnabled -Times 3 -Exactly
        Should -Invoke Set-StoreSearchSuggestionsEnabled -Times 1 -Exactly -ParameterFilter { $StoreAppsDatabase -match 'Users\\Default\\' }
    }

    It 'updates the other profiles and throws on disable when the Default profile cannot be resolved' {
        Mock Get-StoreAppsDatabasePathForUser { throw 'Unable to find user directory path for user Default' }

        { Set-StoreSearchSuggestionsDisabledForAllUsers } | Should -Throw '*for user Default'

        Should -Invoke Set-StoreSearchSuggestionsDisabled -Times 2 -Exactly
    }

    It 'updates the other profiles and throws on enable when the Default profile cannot be resolved' {
        Mock Get-StoreAppsDatabasePathForUser { throw 'Unable to find user directory path for user Default' }

        { Set-StoreSearchSuggestionsEnabledForAllUsers } | Should -Throw '*for user Default'

        Should -Invoke Set-StoreSearchSuggestionsEnabled -Times 2 -Exactly
    }

    It 'returns false when any profile cannot be updated' {
        Mock Set-StoreSearchSuggestionsDisabled { $false } -ParameterFilter { $StoreAppsDatabase -match 'Users\\Bob\\' }

        Set-StoreSearchSuggestionsDisabledForAllUsers | Should -BeFalse
        Should -Invoke Set-StoreSearchSuggestionsDisabled -Times 3 -Exactly
    }

}

Describe 'Set-StoreSearchSuggestionsDisabled' {
    BeforeEach {
        $script:Params = @{ WhatIf = $true }
        Mock Test-Path { throw 'WhatIf should return before filesystem access.' }
        Mock Get-Acl { throw 'WhatIf should return before ACL access.' }
        Mock Set-Acl { throw 'WhatIf should return before ACL access.' }
        Mock Write-Host {}
    }

    It 'does not touch the filesystem in WhatIf mode' {
        Set-StoreSearchSuggestionsDisabled -StoreAppsDatabase 'C:\Users\Alice\AppData\Local\Packages\store.db' | Should -BeTrue

        Should -Invoke Test-Path -Times 0 -Exactly
        Should -Invoke Get-Acl -Times 0 -Exactly
        Should -Invoke Set-Acl -Times 0 -Exactly
    }

    It 'creates a missing database and parent directory before applying the deny rule' {
        $script:Params = @{}
        $acl = New-TestStoreDatabaseAcl
        Mock Test-Path { $false }
        Mock New-Item {}
        Mock Get-Acl { $acl }
        Mock Set-Acl {}

        Set-StoreSearchSuggestionsDisabled -StoreAppsDatabase 'C:\Users\Alice\AppData\Local\Packages\store.db' | Should -BeTrue

        Should -Invoke New-Item -Times 2 -Exactly
        Should -Invoke New-Item -Times 1 -Exactly -ParameterFilter { $ItemType -eq 'Directory' }
        Should -Invoke New-Item -Times 1 -Exactly -ParameterFilter { $ItemType -eq 'File' }
        Should -Invoke New-Item -Times 1 -Exactly -ParameterFilter { $Path -eq 'C:\Users\Alice\AppData\Local\Packages' -and $ItemType -eq 'Directory' -and $Force }
        Should -Invoke New-Item -Times 1 -Exactly -ParameterFilter { $Path -eq 'C:\Users\Alice\AppData\Local\Packages\store.db' -and $ItemType -eq 'File' -and $Force }
        Should -Invoke Set-Acl -Times 1 -Exactly -ParameterFilter { $LiteralPath -eq 'C:\Users\Alice\AppData\Local\Packages\store.db' -and $AclObject -eq $acl }
        $acl.AddedRules | Should -HaveCount 1
    }

    It 'updates the ACL without creating anything when the database already exists' {
        $script:Params = @{}
        $acl = New-TestStoreDatabaseAcl
        Mock Test-Path { $true }
        Mock New-Item { throw 'Existing database must not be recreated.' }
        Mock Get-Acl { $acl }
        Mock Set-Acl {}

        Set-StoreSearchSuggestionsDisabled -StoreAppsDatabase 'C:\Users\Alice\AppData\Local\Packages\store.db' | Should -BeTrue

        Should -Invoke New-Item -Times 0 -Exactly
        Should -Invoke Get-Acl -Times 1 -Exactly
        Should -Invoke Set-Acl -Times 1 -Exactly
        $acl.AddedRules | Should -HaveCount 1
    }

    It 'warns and does not report success when reading the ACL fails' {
        $script:Params = @{}
        Mock Test-Path { $true }
        Mock Get-Acl { throw 'access denied' }
        Mock Set-Acl { throw 'ACL must not be written after a read failure.' }
        Mock Write-Warning {}

        Set-StoreSearchSuggestionsDisabled -StoreAppsDatabase 'C:\Users\Alice\AppData\Local\Packages\store.db' | Should -BeFalse

        Should -Invoke Write-Warning -Times 1 -Exactly
        Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -like 'Disabled Microsoft Store search suggestions*' }
        Should -Invoke Set-Acl -Times 0 -Exactly
    }

    It 'warns and does not report success when writing the ACL fails' {
        $script:Params = @{}
        $acl = New-TestStoreDatabaseAcl
        Mock Test-Path { $true }
        Mock Get-Acl { $acl }
        Mock Set-Acl { throw 'access denied' }
        Mock Write-Warning {}

        Set-StoreSearchSuggestionsDisabled -StoreAppsDatabase 'C:\Users\Alice\AppData\Local\Packages\store.db'

        Should -Invoke Write-Warning -Times 1 -Exactly
        Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -like 'Disabled Microsoft Store search suggestions*' }
    }
}

Describe 'Set-StoreSearchSuggestionsEnabled' {
    BeforeEach {
        $script:Params = @{}
        Mock Write-Host {}
        Mock Write-Warning {}
        $script:storeFolder = Join-Path $TestDrive ("Users\Alice-" + [guid]::NewGuid().ToString('N').Substring(0, 8) + '\AppData\Local\LocalState')
        New-Item -ItemType Directory -Path $script:storeFolder -Force | Out-Null
        $script:storeDatabase = Join-Path $script:storeFolder 'store.db'
    }

    It 'does nothing when the Store database does not exist' {
        Set-StoreSearchSuggestionsEnabled -StoreAppsDatabase $script:storeDatabase | Should -BeTrue

        Should -Invoke Write-Warning -Times 0 -Exactly
    }

    It 'does not touch an existing database in WhatIf mode' {
        $script:Params = @{ WhatIf = $true }
        Set-Content -LiteralPath $script:storeDatabase -Value 'database'

        Set-StoreSearchSuggestionsEnabled -StoreAppsDatabase $script:storeDatabase | Should -BeTrue

        Test-Path -LiteralPath $script:storeDatabase | Should -BeTrue
    }

    It 'removes a database that denies everyone access' {
        Set-Content -LiteralPath $script:storeDatabase -Value 'database'
        Set-StoreSearchSuggestionsDisabled -StoreAppsDatabase $script:storeDatabase | Should -BeTrue
        { [System.IO.File]::ReadAllText($script:storeDatabase) } | Should -Throw

        Set-StoreSearchSuggestionsEnabled -StoreAppsDatabase $script:storeDatabase | Should -BeTrue

        Test-Path -LiteralPath $script:storeDatabase | Should -BeFalse
    }

    It 'applies, detects and undoes the tweak in a folder with brackets in its name' {
        $folder = Join-Path $script:storeFolder 'Folder[1]'
        [System.IO.Directory]::CreateDirectory($folder) | Out-Null
        $database = Join-Path $folder 'store.db'
        [System.IO.File]::WriteAllText($database, 'database')

        Set-StoreSearchSuggestionsDisabled -StoreAppsDatabase $database | Should -BeTrue
        Test-StoreSearchSuggestionsDisabled -StoreAppsDatabase $database | Should -BeTrue
        Set-StoreSearchSuggestionsEnabled -StoreAppsDatabase $database | Should -BeTrue

        Test-Path -LiteralPath $database | Should -BeFalse
    }

    It 'returns false when the database cannot be removed' {
        Set-Content -LiteralPath $script:storeDatabase -Value 'database'
        $handle = [System.IO.File]::Open($script:storeDatabase, 'Open', 'Read', 'None')
        try {
            Set-StoreSearchSuggestionsEnabled -StoreAppsDatabase $script:storeDatabase | Should -BeFalse
        }
        finally {
            $handle.Dispose()
        }

        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -match 'Failed to remove' }
    }
}

Describe 'Store folder check before each change' {
    BeforeEach {
        $script:Params = @{}
        Mock Write-Host {}
        Mock Write-Warning {}
        Mock Get-Acl { New-TestStoreDatabaseAcl }
        Mock Set-Acl {}
        Mock New-Item {}
        $script:storeDatabase = 'C:\Users\Alice\AppData\Local\LocalState\store.db'
        $script:checks = 0
    }

    It 'stops when check <FailingCheck> fails while the database <State>' -ForEach @(
        @{ FailingCheck = 2; State = 'and its folder are missing'; Exists = $false; NewItems = 0 }
        @{ FailingCheck = 3; State = 'and its folder are missing'; Exists = $false; NewItems = 1 }
        @{ FailingCheck = 4; State = 'and its folder are missing'; Exists = $false; NewItems = 2 }
        @{ FailingCheck = 2; State = 'exists'; Exists = $true; NewItems = 0 }
    ) {
        Mock Test-Path { $Exists }
        Mock Test-ProfilePathRedirected { $script:checks++; $script:checks -ge $FailingCheck }

        Set-StoreSearchSuggestionsDisabled -StoreAppsDatabase $script:storeDatabase | Should -BeFalse

        Should -Invoke New-Item -Times $NewItems -Exactly
        Should -Invoke Set-Acl -Times 0 -Exactly
    }

    It 'does not remove the database when the folder changes after the first check' {
        $database = Join-Path $TestDrive 'Users\Bob\AppData\Local\store.db'
        [System.IO.Directory]::CreateDirectory((Split-Path $database)) | Out-Null
        Set-Content -LiteralPath $database -Value 'database'
        Mock Test-ProfilePathRedirected { $script:checks++; $script:checks -gt 1 }

        Set-StoreSearchSuggestionsEnabled -StoreAppsDatabase $database | Should -BeFalse

        Test-Path -LiteralPath $database | Should -BeTrue
    }
}
