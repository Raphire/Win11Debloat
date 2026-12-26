BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-TargetUserForAppRemoval.ps1')
    function Get-QualifiedUserName { param($UserName) "CONTOSO\$UserName" }
}

Describe 'Get-TargetUserForAppRemoval' {
    It '<Case>' -ForEach @(
        @{ Case = 'defaults to all users'; Params = @{}; Expected = 'AllUsers' }
        @{ Case = 'returns an explicit scope unchanged'; Params = @{ AppRemovalTarget = 'CurrentUser' }; Expected = 'CurrentUser' }
        @{ Case = 'returns the full name of a user'; Params = @{ AppRemovalTarget = 'Alice' }; Expected = 'CONTOSO\Alice' }
    ) {
        $script:Params = $Params
        Get-TargetUserForAppRemoval | Should -Be $Expected
    }
}
