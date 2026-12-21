BeforeAll {
    function Invoke-NonBlocking { param($ScriptBlock, $ArgumentList, $TimeoutSeconds) }
    function Show-MessageBox { param($Message, $Title, $Button, $Icon) }
    function Enable-ComputerRestore { param($Drive) }
    function Get-ComputerRestorePoint {}
    function Checkpoint-Computer { param($Description, $RestorePointType) }
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-JsonFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Invoke-SystemRestorePoint.ps1')
    $script:LanguagesPath = Join-Path $PSScriptRoot '..\Config\Languages'
    $script:Lang = Import-LanguageFile -LanguageCode 'en-US'
}

Describe 'Invoke-SystemRestorePoint' {
    BeforeEach {
        $script:GuiWindow = $null
        $script:CancelRequested = $false
        $script:Silent = $false
        Mock Get-ItemProperty { [PSCustomObject]@{ RPSessionInterval = 1 } }
        Mock Invoke-NonBlocking { [PSCustomObject]@{ Success = $true; Message = 'System restore point created successfully' } }
        Mock Read-Host { 'y' }
        Mock Show-MessageBox { 'Yes' }
        Mock Write-Host {}
    }

    It 'creates a restore point when System Restore is already enabled' {
        Invoke-SystemRestorePoint

        Should -Invoke Invoke-NonBlocking -Times 1 -Exactly -ParameterFilter { $TimeoutSeconds -eq 90 }
        Should -Invoke Read-Host -Times 0 -Exactly
        $script:CancelRequested | Should -BeFalse
    }

    It 'returns false through the continuation flow when the System Restore state cannot be read' {
        Mock Get-ItemProperty { throw 'registry access denied' }
        Mock Read-Host { 'y' }

        Invoke-SystemRestorePoint | Should -BeFalse

        $script:CancelRequested | Should -BeFalse
        Should -Invoke Invoke-NonBlocking -Times 0 -Exactly
    }

    It 'returns false without prompting when the System Restore state cannot be read in silent mode' {
        $script:Silent = $true
        Mock Get-ItemProperty { throw 'registry access denied' }

        Invoke-SystemRestorePoint | Should -BeFalse

        $script:CancelRequested | Should -BeFalse
        Should -Invoke Read-Host -Times 0 -Exactly
    }

    It 'enables disabled System Restore before creating the point in silent mode' {
        $script:Silent = $true
        Mock Get-ItemProperty { [PSCustomObject]@{ RPSessionInterval = 0 } }
        $script:nonBlockingCalls = 0
        Mock Invoke-NonBlocking {
            $script:nonBlockingCalls++
            if ($script:nonBlockingCalls -eq 1) { return $null }
            return [PSCustomObject]@{ Success = $true; Message = 'System restore point created successfully' }
        }

        Invoke-SystemRestorePoint

        Should -Invoke Invoke-NonBlocking -Times 2 -Exactly
        Should -Invoke Read-Host -Times 0 -Exactly
    }

    It 'enables System Restore only for the Windows system drive' {
        $script:Silent = $true
        $script:nonBlockingCalls = 0
        Mock Get-ItemProperty { [PSCustomObject]@{ RPSessionInterval = 0 } }
        Mock Invoke-NonBlocking {
            param($ScriptBlock)
            $script:nonBlockingCalls++
            if ($script:nonBlockingCalls -eq 1) {
                $script:enableRestoreBlock = $ScriptBlock
                return $null
            }
            return [PSCustomObject]@{ Success = $true; Message = 'System restore point created successfully' }
        }
        Mock Enable-ComputerRestore {}

        Invoke-SystemRestorePoint
        & $script:enableRestoreBlock

        Should -Invoke Enable-ComputerRestore -Times 1 -Exactly -ParameterFilter { $Drive -eq $env:SystemDrive }
    }

    It 'reports a failure when Enable-ComputerRestore writes a non-terminating error' {
        $script:Silent = $true
        $script:nonBlockingCalls = 0
        Mock Get-ItemProperty { [PSCustomObject]@{ RPSessionInterval = 0 } }
        Mock Invoke-NonBlocking {
            param($ScriptBlock)
            $script:nonBlockingCalls++
            if ($script:nonBlockingCalls -eq 1) {
                $script:enableRestoreBlock = $ScriptBlock
                return $null
            }
            return [PSCustomObject]@{ Success = $true; Message = 'System restore point created successfully' }
        }
        function Enable-ComputerRestore {
            [CmdletBinding()]
            param($Drive)
            Write-Error 'System Restore could not be enabled.'
        }

        Invoke-SystemRestorePoint
        # Invoke-NonBlocking runs the block in a new runspace, which uses the default error action preference
        $ErrorActionPreference = 'Continue'
        $enableResult = & $script:enableRestoreBlock

        $enableResult | Should -BeLike 'Error: Failed to enable System Restore:*'
    }

    It 'creates only a MODIFY_SETTINGS restore point with the project description' {
        $script:restorePointBlock = $null
        Mock Invoke-NonBlocking {
            param($ScriptBlock)
            $script:restorePointBlock = $ScriptBlock
            return [PSCustomObject]@{ Success = $true; Message = 'System restore point created successfully' }
        }
        Mock Get-ComputerRestorePoint { @() }
        Mock Checkpoint-Computer {}

        Invoke-SystemRestorePoint
        & $script:restorePointBlock

        Should -Invoke Checkpoint-Computer -Times 1 -Exactly -ParameterFilter {
            $Description -eq 'Restore point created by Win11Debloat' -and $RestorePointType -eq 'MODIFY_SETTINGS'
        }
    }

    It 'reports a failure when Checkpoint-Computer writes a non-terminating error' {
        $script:restorePointBlock = $null
        Mock Invoke-NonBlocking {
            param($ScriptBlock)
            $script:restorePointBlock = $ScriptBlock
            return [PSCustomObject]@{ Success = $true; Message = 'System restore point created successfully' }
        }
        Mock Get-ComputerRestorePoint { @() }
        function Checkpoint-Computer {
            [CmdletBinding()]
            param($Description, $RestorePointType)
            Write-Error 'The restore point could not be created.'
        }

        Invoke-SystemRestorePoint
        # Invoke-NonBlocking runs the block in a new runspace, which uses the default error action preference
        $ErrorActionPreference = 'Continue'
        $restorePointResult = & $script:restorePointBlock

        $restorePointResult.Success | Should -BeFalse
        $restorePointResult.Message | Should -BeLike 'Error: Unable to create restore point:*'
    }

    It 'reports a failure when Get-ComputerRestorePoint writes a non-terminating error' {
        $script:restorePointBlock = $null
        $script:checkpointCalled = $false
        Mock Invoke-NonBlocking {
            param($ScriptBlock)
            $script:restorePointBlock = $ScriptBlock
            return [PSCustomObject]@{ Success = $true; Message = 'System restore point created successfully' }
        }
        function Get-ComputerRestorePoint {
            [CmdletBinding()]
            param()
            Write-Error 'The restore points could not be retrieved.'
        }
        function Checkpoint-Computer {
            [CmdletBinding()]
            param($Description, $RestorePointType)
            $script:checkpointCalled = $true
        }

        Invoke-SystemRestorePoint
        # Invoke-NonBlocking runs the block in a new runspace, which uses the default error action preference
        $ErrorActionPreference = 'Continue'
        $restorePointResult = & $script:restorePointBlock

        $restorePointResult.Success | Should -BeFalse
        $restorePointResult.Message | Should -BeLike 'Error: Unable to retrieve existing restore points:*'
        $script:checkpointCalled | Should -BeFalse
    }

    It 'cancels when an interactive user declines enabling disabled System Restore' {
        Mock Get-ItemProperty { [PSCustomObject]@{ RPSessionInterval = 0 } }
        Mock Read-Host { 'n' }

        Invoke-SystemRestorePoint

        Should -Invoke Invoke-NonBlocking -Times 0 -Exactly
        $script:CancelRequested | Should -BeTrue
    }

    It 'cancels when restore point creation fails and the CLI user declines continuation' {
        Mock Invoke-NonBlocking { [PSCustomObject]@{ Success = $false; Message = 'creation failed' } }
        Mock Read-Host { 'n' }

        Invoke-SystemRestorePoint

        $script:CancelRequested | Should -BeTrue
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq 'creation failed' }
    }

    It 'offers the CLI continuation choice when enabling System Restore fails' {
        Mock Get-ItemProperty { [PSCustomObject]@{ RPSessionInterval = 0 } }
        Mock Invoke-NonBlocking { throw 'enable failed' }
        Mock Read-Host { 'n' }

        Invoke-SystemRestorePoint

        $script:CancelRequested | Should -BeTrue
    }

    It 'continues after a GUI failure only when the dialog confirms it' {
        $script:GuiWindow = [PSCustomObject]@{}
        Mock Invoke-NonBlocking { $null }
        Mock Show-MessageBox { 'No' }

        Invoke-SystemRestorePoint

        $script:CancelRequested | Should -BeTrue
        Should -Invoke Show-MessageBox -Times 1 -Exactly
    }
}
