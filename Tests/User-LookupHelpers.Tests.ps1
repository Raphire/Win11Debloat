BeforeAll {
    $userProfileScriptPath = Join-Path $PSScriptRoot '..\Scripts\Helpers\Resolve-UserProfilePath.ps1'
    . $userProfileScriptPath
}

Describe 'Normalize-UserLookupValue' {
    It 'removes zero-width characters and collapses whitespace' {
        Normalize-UserLookupValue -Value "  domain\u$([char]0x200B)ser   name  " | Should -Be 'domain\user name'
    }

    It 'escapes WQL literals and extracts local user-name segments' {
        Escape-WqlString -Value "O'Brian" | Should -Be "O''Brian"
        Get-LocalUserNameSegment -UserName 'CONTOSO\Alice' | Should -Be 'Alice'
        Get-LocalUserNameSegment -UserName 'alice@contoso.com' | Should -Be 'alice'
        Get-LocalUserNameSegment -UserName '  Alice  ' | Should -Be 'Alice'
    }
}
