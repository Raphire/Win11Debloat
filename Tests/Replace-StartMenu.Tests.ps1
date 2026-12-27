BeforeAll {
    function Get-UserDirectory { param($userName, $fileName, $throwIfPathNotFound) }

    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-JsonFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Test-ProfilePathRedirected.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Replace-StartMenu.ps1')
    $script:LanguagesPath = Join-Path $PSScriptRoot '..\Config\Languages'
    $script:Lang = Import-LanguageFile -LanguageCode 'en-US'
}

Describe 'Get-StartMenuUserNameFromPath' {
    BeforeEach {
        Mock Write-Host {}
        # Restore copies are named to the second; clear them so tests sharing $TestDrive cannot see each other's copy
        Get-ChildItem -LiteralPath $TestDrive -Filter 'Win11Debloat-StartRestore-*.bak' | Remove-Item -Force
    }

    It 'extracts a user name from a start-menu path and falls back for unknown paths' {
        Get-StartMenuUserNameFromPath -StartMenuBinFile 'C:\Users\Alice\AppData\Local\Packages\Start\start2.bin' | Should -Be 'Alice'
        Get-StartMenuUserNameFromPath -StartMenuBinFile 'C:\Temp\start2.bin' | Should -Be 'unknown'
    }

    It 'returns the latest current-user start-menu backup' {
        Mock Get-ChildItem {
            @(
                [PSCustomObject]@{ Name = 'Win11Debloat-StartBackup-20260101_120000.bak'; FullName = 'C:\Backups\older.bak' }
                [PSCustomObject]@{ Name = 'Win11Debloat-StartBackup-20260102_120000.bak'; FullName = 'C:\Backups\newer.bak' }
            )
        }

        Get-StartMenuBackupPath -Scope CurrentUser | Should -Be 'C:\Backups\newer.bak'
    }

    It 'returns the first available all-users start-menu backup' {
        $script:allUsersPath = 'C:\Users\*\AppData\Local\Packages\Start\LocalState'
        Mock Get-UserDirectory { $script:allUsersPath }
        Mock Get-ChildItem {
            param($Path)
            if ($Path -eq $script:allUsersPath) {
                return [PSCustomObject]@{ FullName = 'C:\Users\Alice\AppData\Local\Packages\Start\LocalState' }
            }

            return [PSCustomObject]@{ Name = 'Win11Debloat-StartBackup-20260103_120000.bak'; FullName = 'C:\Users\Alice\backup.bak' }
        }

        Get-StartMenuBackupPath -Scope AllUsers | Should -Be 'C:\Users\Alice\backup.bak'
    }

    It 'restores a start menu backup and preserves the replaced file' {
        $script:Params = @{}
        $startMenuFile = Join-Path $TestDrive 'start2.bin'
        $backupFile = Join-Path $TestDrive 'Win11Debloat-StartBackup-20260101_120000.bak'
        Set-Content -LiteralPath $startMenuFile -Value 'current'
        Set-Content -LiteralPath $backupFile -Value 'backup'

        $result = Restore-StartMenuFromBackup -StartMenuBinFile $startMenuFile -BackupFilePath $backupFile

        $result.Result | Should -BeTrue
        Get-Content -LiteralPath $startMenuFile -Raw | Should -Match 'backup'
        @(Get-ChildItem -LiteralPath $TestDrive -Filter 'Win11Debloat-StartRestore-*.bak').Count | Should -Be 1
    }

    It 'reports a missing backup without changing the start-menu file' {
        $script:Params = @{}
        $startMenuFile = Join-Path $TestDrive 'start2.bin'
        Set-Content -LiteralPath $startMenuFile -Value 'current'

        $result = Restore-StartMenuFromBackup -StartMenuBinFile $startMenuFile -BackupFilePath (Join-Path $TestDrive 'missing.bak')

        $result.Result | Should -BeFalse
        Get-Content -LiteralPath $startMenuFile -Raw | Should -Match 'current'
    }

    It 'puts the current layout back when the backup cannot be read' {
        $script:Params = @{}
        $testDirectory = Join-Path $TestDrive 'Users\LockedBackup\AppData\Local\LocalState'
        New-Item -ItemType Directory -Path $testDirectory -Force | Out-Null
        $startMenuFile = Join-Path $testDirectory 'start2.bin'
        $backupFile = Join-Path $testDirectory 'Win11Debloat-StartBackup-20260101_120000.bak'
        Set-Content -LiteralPath $startMenuFile -Value 'current'
        Set-Content -LiteralPath $backupFile -Value 'backup'

        $handle = [System.IO.File]::Open($backupFile, 'Open', 'Read', 'None')
        try {
            $result = Restore-StartMenuFromBackup -StartMenuBinFile $startMenuFile
        }
        finally {
            $handle.Dispose()
        }

        $result.Result | Should -BeFalse
        Get-Content -LiteralPath $startMenuFile | Should -Be 'current'
        @(Get-ChildItem -LiteralPath $testDirectory).Count | Should -Be 2
    }

    It 'changes nothing when a <Case> already has the name of the safety copy' -ForEach @(
        @{ Case = 'file'; ItemType = 'File' }
        @{ Case = 'folder'; ItemType = 'Directory' }
    ) {
        $script:Params = @{}
        Mock Get-Date { '20260103_120000' } -ParameterFilter { $Format }
        $testDirectory = Join-Path $TestDrive "Users\Taken$Case\AppData\Local\LocalState"
        New-Item -ItemType Directory -Path $testDirectory -Force | Out-Null
        $startMenuFile = Join-Path $testDirectory 'start2.bin'
        $safetyCopy = Join-Path $testDirectory 'Win11Debloat-StartRestore-20260103_120000.bak'
        Set-Content -LiteralPath $startMenuFile -Value 'current'
        Set-Content -LiteralPath (Join-Path $testDirectory 'Win11Debloat-StartBackup-20260101_120000.bak') -Value 'backup'
        New-Item -ItemType $ItemType -Path $safetyCopy | Out-Null

        $result = Restore-StartMenuFromBackup -StartMenuBinFile $startMenuFile

        $result.Result | Should -BeFalse
        $result.Message | Should -Match 'safety copy .* already exists'
        Get-Content -LiteralPath $startMenuFile | Should -Be 'current'
        if ($ItemType -eq 'File') { (Get-Item -LiteralPath $safetyCopy).Length | Should -Be 0 }
        else { Get-ChildItem -LiteralPath $safetyCopy | Should -BeNullOrEmpty }
    }

    It 'keeps and names the safety copy when the current layout cannot be put back' {
        $script:Params = @{}
        $startMenuFile = Join-Path $TestDrive 'start2.bin'
        $backupFile = Join-Path $TestDrive 'Win11Debloat-StartBackup-20260101_120000.bak'
        Set-Content -LiteralPath $startMenuFile -Value 'current'
        Set-Content -LiteralPath $backupFile -Value 'backup'
        Mock Copy-Item { throw 'disk full' }
        Mock Move-Item { throw 'cannot move back' } -ParameterFilter { $Destination -eq $startMenuFile }

        $result = Restore-StartMenuFromBackup -StartMenuBinFile $startMenuFile -BackupFilePath $backupFile

        $result.Result | Should -BeFalse
        $result.Message | Should -Match 'disk full'
        $restoreCopies = @(Get-ChildItem -LiteralPath $TestDrive -Filter 'Win11Debloat-StartRestore-*.bak')
        $restoreCopies.Count | Should -Be 1
        Get-Content -LiteralPath $restoreCopies[0].FullName -Raw | Should -Match 'current'
        $result.Message | Should -Match ([regex]::Escape($restoreCopies[0].Name))
    }

    It 'leaves the original layout in place when it cannot be moved for restore' {
        $script:Params = @{}
        $startMenuFile = Join-Path $TestDrive 'start2.bin'
        $backupFile = Join-Path $TestDrive 'Win11Debloat-StartBackup-20260101_120000.bak'
        Set-Content -LiteralPath $startMenuFile -Value 'current'
        Set-Content -LiteralPath $backupFile -Value 'backup'
        Mock Move-Item { throw 'locked' }

        $result = Restore-StartMenuFromBackup -StartMenuBinFile $startMenuFile -BackupFilePath $backupFile

        $result.Result | Should -BeFalse
        $result.Message | Should -Match 'locked'
        Get-Content -LiteralPath $startMenuFile -Raw | Should -Match 'current'
    }

    It 'delegates current-user restore to the common backup operation' {
        $script:Params = @{}
        Mock Restore-StartMenuFromBackup { [PSCustomObject]@{ Result = $true } }

        Restore-StartMenu -BackupFilePath 'C:\Backups\backup.bak' | Should -Not -BeNullOrEmpty
        Should -Invoke Restore-StartMenuFromBackup -Times 1 -Exactly -ParameterFilter { $BackupFilePath -eq 'C:\Backups\backup.bak' }
    }

    It 'restores every discovered user and removes the default-profile start menu' {
        $script:Params = @{}
        $script:allUsersStartPath = 'C:\Users\*\LocalState'
        $script:defaultStartPath = Join-Path $TestDrive 'Users\Default\AppData\Local\LocalState'
        $backupFile = Join-Path $TestDrive 'chosen.bak'
        Set-Content -LiteralPath $backupFile -Value 'backup'
        $defaultBin = Join-Path $script:defaultStartPath 'start2.bin'
        New-Item -ItemType Directory -Path $script:defaultStartPath -Force | Out-Null
        Set-Content -LiteralPath $defaultBin -Value 'template'
        Mock Get-UserDirectory { param($userName) if ($userName -eq '*') { $script:allUsersStartPath } else { $script:defaultStartPath } }
        Mock Get-ChildItem { param($Path) if ($Path -eq $script:allUsersStartPath) { [PSCustomObject]@{ FullName = 'C:\Users\Alice\LocalState' } } }
        Mock Restore-StartMenuFromBackup { [PSCustomObject]@{ UserName = 'Alice'; Result = $true; Message = 'Restored' } }

        $result = @(Restore-StartMenuForAllUsers -BackupFilePath $backupFile)

        $result.Count | Should -Be 2
        Should -Invoke Restore-StartMenuFromBackup -Times 1 -Exactly
        Test-Path -LiteralPath $defaultBin | Should -BeFalse
        Get-Content -Path (Join-Path $script:defaultStartPath 'Win11Debloat-StartRestore-*.bak') | Should -Be 'template'
    }

    It 'keeps the results of restored users when the Default profile cannot be found' {
        $script:Params = @{}
        Mock Get-UserDirectory { param($userName) if ($userName -eq '*') { 'C:\Users\*\LocalState' } else { throw 'Default not found' } }
        Mock Get-ChildItem { [PSCustomObject]@{ FullName = 'C:\Users\Alice\LocalState' } }
        Mock Restore-StartMenuFromBackup { [PSCustomObject]@{ UserName = 'Alice'; Result = $true; Message = 'Restored' } }

        $result = @(Restore-StartMenuForAllUsers)

        $result.UserName | Should -Be 'Alice', 'Default'
        $result.Result | Should -Be $true, $false
        $result[1].Message | Should -Match 'Failed to restore start menu for user Default\..*Default not found'
    }

    It 'reports a layout that is in use and leaves it unchanged' {
        $script:Params = @{}
        $testDirectory = Join-Path $TestDrive 'Users\InUse\AppData\Local\LocalState'
        New-Item -ItemType Directory -Path $testDirectory -Force | Out-Null
        $startMenuFile = Join-Path $testDirectory 'start2.bin'
        $backupFile = Join-Path $testDirectory 'Win11Debloat-StartBackup-20260101_120000.bak'
        Set-Content -LiteralPath $startMenuFile -Value 'current'
        Set-Content -LiteralPath $backupFile -Value 'backup'

        # The file can be written but not moved, so a copy without the move would lose the current layout
        $handle = [System.IO.File]::Open($startMenuFile, 'Open', 'Read', 'ReadWrite')
        try {
            $result = Restore-StartMenuFromBackup -StartMenuBinFile $startMenuFile -BackupFilePath $backupFile
        }
        finally {
            $handle.Dispose()
        }

        $result.Result | Should -BeFalse
        # Refused by the move itself, not by one of the checks before it
        $result.Message | Should -Match 'Failed to restore start menu'
        $result.Message | Should -Not -Match 'redirected|verified'
        Get-Content -LiteralPath $startMenuFile | Should -Be 'current'
    }
}

Describe 'Start menu restore of the Default profile' {
    BeforeEach {
        $script:Params = @{}
        Mock Write-Host {}

        $script:usersRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0, 8) + '\Users')
        $script:aliceState = Join-Path $script:usersRoot 'Alice\AppData\Local\LocalState'
        $script:defaultState = Join-Path $script:usersRoot 'Default\AppData\Local\LocalState'
        New-Item -ItemType Directory -Path $script:aliceState, $script:defaultState -Force | Out-Null
        $script:defaultBin = Join-Path $script:defaultState 'start2.bin'
        $script:defaultBackup = Join-Path $script:defaultState 'Win11Debloat-StartBackup-20260101_120000.bak'
        Set-Content -LiteralPath $script:defaultBin -Value 'template'

        $script:AssetsPath = Join-Path $TestDrive 'Assets'
        New-Item -ItemType Directory -Path (Join-Path $script:AssetsPath 'Start') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $script:AssetsPath 'Start\start2.bin') -Value 'blank'

        Mock Get-UserDirectory { param($userName) Join-Path $script:usersRoot "$userName\AppData\Local\LocalState" }
    }

    It 'finds and restores the backup of a <Case> Default profile' -ForEach @(
        @{ Case = 'hidden'; Attributes = 'Directory, Hidden' }
        @{ Case = 'visible'; Attributes = 'Directory' }
    ) {
        Set-Content -LiteralPath $script:defaultBackup -Value 'original'
        (Get-Item -LiteralPath (Join-Path $script:usersRoot 'Default')).Attributes = $Attributes

        Get-StartMenuBackupPath -Scope AllUsers | Should -Be $script:defaultBackup
        $result = @(Restore-StartMenuForAllUsers)

        # Alice has no backup; the Default profile is handled once, after the other users
        $result.Result | Should -Be $false, $true
        Get-Content -LiteralPath $script:defaultBin | Should -Be 'original'
    }

    It 'removes the layout when the Default profile has <Case>' -ForEach @(
        @{ Case = 'no backup'; Backup = $null }
        @{ Case = 'only a backup of the blank layout'; Backup = 'blank' }
        @{ Case = 'only a hidden backup of the blank layout'; Backup = 'blank'; Hidden = $true }
    ) {
        if ($Backup) { Set-Content -LiteralPath $script:defaultBackup -Value $Backup }
        if ($Hidden) { (Get-Item -LiteralPath $script:defaultBackup).Attributes = 'Hidden' }

        Get-StartMenuBackupPath -Scope AllUsers | Should -BeNullOrEmpty
        Restore-StartMenuForAllUsers | Out-Null

        Test-Path -LiteralPath $script:defaultBin | Should -BeFalse
        Get-Content -Path (Join-Path $script:defaultState 'Win11Debloat-StartRestore-*.bak') | Should -Be 'template'
    }

    It 'does not treat the kept layout as a backup in a later restore' {
        Restore-StartMenuForAllUsers | Out-Null
        Get-ChildItem -LiteralPath $script:defaultState | Rename-Item -NewName 'Win11Debloat-StartRestore-20260101_120000.bak'
        Get-StartMenuBackupPath -Scope AllUsers | Should -BeNullOrEmpty

        Replace-StartMenu -startMenuBinFile $script:defaultBin | Should -BeTrue
        Restore-StartMenuForAllUsers | Out-Null

        # The cleared layout is moved aside as well, and the layout from before the first restore is still there
        Test-Path -LiteralPath $script:defaultBin | Should -BeFalse
        $kept = @(Get-ChildItem -LiteralPath $script:defaultState | Sort-Object Name | ForEach-Object { Get-Content -LiteralPath $_.FullName })
        $kept | Should -Be 'template', 'blank'
    }

    It 'leaves the layout in place when its safety copy cannot be made' {
        Mock Move-Item { throw 'disk full' }

        $result = @(Restore-StartMenuForAllUsers)

        $result[1].Result | Should -BeFalse
        $result[1].Message | Should -Match 'Failed to remove start2.bin.*disk full'
        Get-Content -LiteralPath $script:defaultBin | Should -Be 'template'
    }

    It 'reports a layout that cannot be removed' {
        $handle = [System.IO.File]::Open($script:defaultBin, 'Open', 'Read', 'ReadWrite')
        try {
            $result = @(Restore-StartMenuForAllUsers)
        }
        finally {
            $handle.Dispose()
        }

        $result[1].Result | Should -BeFalse
        $result[1].Message | Should -Match 'Failed to remove start2.bin'
        Get-Content -LiteralPath $script:defaultBin | Should -Be 'template'
    }

    It 'removes the layout when a backup file was chosen for all users' {
        Set-Content -LiteralPath $script:defaultBackup -Value 'original'
        $chosenBackup = Join-Path $TestDrive 'chosen.bak'
        Set-Content -LiteralPath $chosenBackup -Value 'chosen'

        Restore-StartMenuForAllUsers -BackupFilePath $chosenBackup | Out-Null

        Get-Content -LiteralPath (Join-Path $script:aliceState 'start2.bin') | Should -Be 'chosen'
        Test-Path -LiteralPath $script:defaultBin | Should -BeFalse
    }

    It 'restores the original layout after it was cleared and then replaced' {
        $customTemplate = Join-Path $TestDrive 'custom.bin'
        Set-Content -LiteralPath $customTemplate -Value 'custom'
        Set-Content -LiteralPath $script:defaultBin -Value 'original'
        Replace-StartMenu -startMenuBinFile $script:defaultBin | Should -BeTrue
        Replace-StartMenu -startMenuBinFile $script:defaultBin -startMenuTemplate $customTemplate | Should -BeTrue

        Restore-StartMenuForAllUsers | Out-Null

        Get-Content -LiteralPath $script:defaultBin | Should -Be 'original'
    }

    It 'restores the newest backup when that backup is hidden' {
        Set-Content -LiteralPath $script:defaultBackup -Value 'older'
        Set-Content -LiteralPath $script:defaultBin -Value 'original'
        (Get-Item -LiteralPath $script:defaultBin).Attributes = 'Hidden'
        Replace-StartMenu -startMenuBinFile $script:defaultBin | Should -BeTrue

        Restore-StartMenuForAllUsers | Out-Null

        Get-Content -LiteralPath $script:defaultBin -Force | Should -Be 'original'
    }

    It 'reports a folder that cannot be read and leaves the layout alone' {
        Set-Content -LiteralPath (Join-Path $script:aliceState 'start2.bin') -Value 'current'
        Mock Get-ChildItem { throw [System.UnauthorizedAccessException]'access denied' } -ParameterFilter { $LiteralPath }

        Get-StartMenuBackupPath -Scope AllUsers | Should -BeNullOrEmpty
        $result = @(Restore-StartMenuForAllUsers)

        $result.Result | Should -Be $false, $false
        $result.Message | ForEach-Object { $_ | Should -Match 'Failed to restore.*access denied' }
        Get-Content -LiteralPath $script:defaultBin | Should -Be 'template'
    }

    It 'leaves the layout alone when the <Case> cannot be read for the comparison' -ForEach @(
        @{ Case = 'blank layout' }
        @{ Case = 'backup' }
    ) {
        Set-Content -LiteralPath $script:defaultBackup -Value 'original'
        $newerBackup = Join-Path $script:defaultState 'Win11Debloat-StartBackup-20260102_120000.bak'
        Set-Content -LiteralPath $newerBackup -Value 'blank'
        $lockedFile = if ($Case -eq 'backup') { $newerBackup } else { Join-Path $script:AssetsPath 'Start\start2.bin' }

        $handle = [System.IO.File]::Open($lockedFile, 'Open', 'Read', 'None')
        try {
            $result = @(Restore-StartMenuForAllUsers)
        }
        finally {
            $handle.Dispose()
        }

        $result[1].Result | Should -BeFalse
        $result[1].Message | Should -Match 'Failed to restore start menu for user Default'
        Get-Content -LiteralPath $script:defaultBin | Should -Be 'template'
    }

    It 'changes no profile when the chosen backup is <Case>' -ForEach @(
        @{ Case = 'missing'; IsFolder = $false }
        @{ Case = 'a folder'; IsFolder = $true }
    ) {
        $chosenBackup = Join-Path $script:usersRoot 'invalid.bak'
        if ($IsFolder) { New-Item -ItemType Directory -Path $chosenBackup | Out-Null }
        $aliceBin = Join-Path $script:aliceState 'start2.bin'
        Set-Content -LiteralPath $aliceBin -Value 'current'

        $result = @(Restore-StartMenuForAllUsers -BackupFilePath $chosenBackup)

        $result.Result | Should -Be $false, $false
        Get-Content -LiteralPath $aliceBin | Should -Be 'current'
        Get-Content -LiteralPath $script:defaultBin | Should -Be 'template'
    }

    It 'refuses a linked backup without reading it, also when the layout is blank' {
        Set-Content -LiteralPath $script:defaultBackup -Value 'blank'
        Mock Test-ProfilePathRedirected { $Path -eq $script:defaultBackup }
        Mock Get-FileHash {} -ParameterFilter { $LiteralPath -eq $script:defaultBackup }

        $result = @(Restore-StartMenuForAllUsers)

        $result[1].Result | Should -BeFalse
        $result[1].Message | Should -Match 'could not be verified'
        Should -Invoke Get-FileHash -Times 0 -Exactly -ParameterFilter { $LiteralPath -eq $script:defaultBackup }
        Get-Content -LiteralPath $script:defaultBin | Should -Be 'template'
    }

    It 'does not remove a layout in a redirected folder' {
        Mock Test-ProfilePathRedirected { $true }

        $result = @(Restore-StartMenuForAllUsers)

        $result[1].Result | Should -BeFalse
        $result[1].Message | Should -Match 'redirected'
        Get-Content -LiteralPath $script:defaultBin | Should -Be 'template'
    }

    It 'does not change the Default profile in WhatIf mode' {
        $script:Params = @{ WhatIf = $true }
        Set-Content -LiteralPath $script:defaultBackup -Value 'original'

        Restore-StartMenuForAllUsers | Out-Null

        Get-Content -LiteralPath $script:defaultBin | Should -Be 'template'
    }
}

Describe 'Restore-StartMenuFromBackup with a linked backup' {
    BeforeEach {
        $script:Params = @{}
        Mock Write-Host {}
        $localState = Join-Path $TestDrive ("Users\Alice-" + [guid]::NewGuid().ToString('N').Substring(0, 8) + '\AppData\Local\LocalState')
        New-Item -ItemType Directory -Path $localState -Force | Out-Null
        $script:startMenuFile = Join-Path $localState 'start2.bin'
        $script:backupFile = Join-Path $localState 'Win11Debloat-StartBackup-20260101_120000.bak'
        Set-Content -LiteralPath $script:startMenuFile -Value 'current'

        # A junction can be made without administrator rights and has the same attribute as a file link
        $target = Join-Path $TestDrive 'LinkTarget'
        New-Item -ItemType Directory -Path $target -Force | Out-Null
        New-Item -ItemType Junction -Path $script:backupFile -Target $target | Out-Null
    }

    AfterEach {
        # Remove the junction itself, never its target, before TestDrive is cleaned up
        [System.IO.Directory]::Delete($script:backupFile, $false)
    }

    It 'refuses an automatically found backup that is a link' {
        Mock Copy-Item {}

        $result = Restore-StartMenuFromBackup -StartMenuBinFile $script:startMenuFile

        $result.Result | Should -BeFalse
        $result.Message | Should -Match 'could not be verified'
        Should -Invoke Copy-Item -Times 0 -Exactly
        Get-Content -LiteralPath $script:startMenuFile | Should -Be 'current'
    }

    It 'accepts a normal backup that is newer than the link' {
        $newerBackup = Join-Path (Split-Path $script:startMenuFile) 'Win11Debloat-StartBackup-20260102_120000.bak'
        Set-Content -LiteralPath $newerBackup -Value 'backup'

        (Restore-StartMenuFromBackup -StartMenuBinFile $script:startMenuFile).Result | Should -BeTrue
        Get-Content -LiteralPath $script:startMenuFile | Should -Be 'backup'
    }

    It 'does not move the current layout through a link at the name of the safety copy' {
        Mock Get-Date { '20260103_120000' } -ParameterFilter { $Format }
        $localState = Split-Path $script:startMenuFile
        Set-Content -LiteralPath (Join-Path $localState 'Win11Debloat-StartBackup-20260102_120000.bak') -Value 'backup'
        $link = Join-Path $localState 'Win11Debloat-StartRestore-20260103_120000.bak'
        $linkTarget = Join-Path $TestDrive 'SafetyCopyTarget'
        New-Item -ItemType Directory -Path $linkTarget | Out-Null
        New-Item -ItemType Junction -Path $link -Target $linkTarget | Out-Null
        try {
            $result = Restore-StartMenuFromBackup -StartMenuBinFile $script:startMenuFile

            $result.Result | Should -BeFalse
            $result.Message | Should -Match 'safety copy'
            Get-Content -LiteralPath $script:startMenuFile | Should -Be 'current'
            Get-ChildItem -LiteralPath $linkTarget | Should -BeNullOrEmpty
        }
        finally {
            [System.IO.Directory]::Delete($link, $false)
        }
    }

    It 'does not follow a link through a backup name with wildcard characters' {
        # As a pattern, 9[!].bak also matches 9!.bak, and it is the first in the restore order
        $localState = Split-Path $script:startMenuFile
        $link = Join-Path $localState 'Win11Debloat-StartBackup-9!.bak'
        Set-Content -LiteralPath (Join-Path $localState 'Win11Debloat-StartBackup-9[!].bak') -Value 'checked file'
        New-Item -ItemType Junction -Path $link -Target (Join-Path $TestDrive 'LinkTarget') | Out-Null
        try {
            (Restore-StartMenuFromBackup -StartMenuBinFile $script:startMenuFile).Result | Should -BeTrue
            Get-Content -LiteralPath $script:startMenuFile | Should -Be 'checked file'
        }
        finally {
            [System.IO.Directory]::Delete($link, $false)
        }
    }
}

Describe 'Restore-StartMenuFromBackup backup file check' {
    BeforeEach {
        $script:Params = @{}
        Mock Write-Host {}
        $localState = Join-Path $TestDrive ("Users\Alice-" + [guid]::NewGuid().ToString('N').Substring(0, 8) + '\AppData\Local\LocalState')
        New-Item -ItemType Directory -Path $localState -Force | Out-Null
        $script:startMenuFile = Join-Path $localState 'start2.bin'
        $script:backupFile = Join-Path $localState 'Win11Debloat-StartBackup-20260101_120000.bak'
        Set-Content -LiteralPath $script:startMenuFile -Value 'current'
    }

    It 'checks an automatically found file for links, but not an explicitly chosen one' {
        Set-Content -LiteralPath $script:backupFile -Value 'backup'
        Mock Test-ProfilePathRedirected { $Path -eq $script:backupFile }

        $automatic = Restore-StartMenuFromBackup -StartMenuBinFile $script:startMenuFile
        $automatic.Result | Should -BeFalse
        $automatic.Message | Should -Match 'could not be verified'
        Get-Content -LiteralPath $script:startMenuFile | Should -Be 'current'

        (Restore-StartMenuFromBackup -StartMenuBinFile $script:startMenuFile -BackupFilePath $script:backupFile).Result | Should -BeTrue
        Get-Content -LiteralPath $script:startMenuFile | Should -Be 'backup'
    }

    It 'refuses an automatically found symbolic link to a file' {
        $target = Join-Path $TestDrive 'link-target.txt'
        Set-Content -LiteralPath $target -Value 'secret'
        try {
            New-Item -ItemType SymbolicLink -Path $script:backupFile -Target $target -ErrorAction Stop | Out-Null
        }
        catch {
            Set-ItResult -Skipped -Because 'creating a symbolic link needs administrator rights'
            return
        }

        $result = Restore-StartMenuFromBackup -StartMenuBinFile $script:startMenuFile
        [System.IO.File]::Delete($script:backupFile)

        $result.Result | Should -BeFalse
        Get-Content -LiteralPath $script:startMenuFile | Should -Be 'current'
    }

    It 'refuses a folder as the <Case> backup' -ForEach @(
        @{ Case = 'automatically found'; Explicit = $false }
        @{ Case = 'chosen'; Explicit = $true }
    ) {
        New-Item -ItemType Directory -Path $script:backupFile | Out-Null
        $chosen = if ($Explicit) { $script:backupFile } else { $null }

        $result = Restore-StartMenuFromBackup -StartMenuBinFile $script:startMenuFile -BackupFilePath $chosen

        $result.Result | Should -BeFalse
        $result.Message | Should -Match 'could not be verified'
        Get-Content -LiteralPath $script:startMenuFile | Should -Be 'current'
    }
}

Describe 'Replace-StartMenu' {
    BeforeEach {
        $script:Params = @{}
        Mock Write-Host {}
    }

    It 'backs up and replaces an existing start-menu file' {
        $startMenuFile = Join-Path $TestDrive 'start2.bin'
        $templateFile = Join-Path $TestDrive 'template.bin'
        Set-Content -LiteralPath $startMenuFile -Value 'current layout'
        Set-Content -LiteralPath $templateFile -Value 'replacement layout'

        Replace-StartMenu -startMenuBinFile $startMenuFile -startMenuTemplate $templateFile

        Get-Content -LiteralPath $startMenuFile -Raw | Should -Match 'replacement layout'
        @(Get-ChildItem -LiteralPath $TestDrive -Filter 'Win11Debloat-StartBackup-*.bak').Count | Should -Be 1
    }

    It 'keeps the layout of the user restorable when the same template is applied twice' {
        $localState = Join-Path $TestDrive 'Users\Twice\AppData\Local\LocalState'
        New-Item -ItemType Directory -Path $localState -Force | Out-Null
        $startMenuFile = Join-Path $localState 'start2.bin'
        $templateFile = Join-Path $TestDrive 'template.bin'
        Set-Content -LiteralPath $startMenuFile -Value 'my pins'
        Set-Content -LiteralPath $templateFile -Value 'blank'

        Replace-StartMenu -startMenuBinFile $startMenuFile -startMenuTemplate $templateFile | Should -BeTrue
        Replace-StartMenu -startMenuBinFile $startMenuFile -startMenuTemplate $templateFile | Should -BeTrue

        @(Get-ChildItem -LiteralPath $localState -Filter 'Win11Debloat-StartBackup-*.bak').Count | Should -Be 1
        (Restore-StartMenuFromBackup -StartMenuBinFile $startMenuFile).Result | Should -BeTrue
        Get-Content -LiteralPath $startMenuFile | Should -Be 'my pins'
    }

    It 'never overwrites a backup made in the same second' {
        $localState = Join-Path $TestDrive 'Users\SameSecond\AppData\Local\LocalState'
        New-Item -ItemType Directory -Path $localState -Force | Out-Null
        $startMenuFile = Join-Path $localState 'start2.bin'
        $templateFile = Join-Path $TestDrive 'template.bin'
        Set-Content -LiteralPath $templateFile -Value 'blank'
        Mock Get-Date { [datetime]'2026-01-01T23:59:58' } -ParameterFilter { -not $Format }

        foreach ($layout in 'first', 'second', 'third') {
            Set-Content -LiteralPath $startMenuFile -Value $layout
            Replace-StartMenu -startMenuBinFile $startMenuFile -startMenuTemplate $templateFile | Should -BeTrue
        }

        $backups = @(Get-ChildItem -LiteralPath $localState -Filter 'Win11Debloat-StartBackup-*.bak' | Sort-Object Name)
        $backups | ForEach-Object { Get-Content -LiteralPath $_.FullName } | Should -Be 'first', 'second', 'third'
        $backups[-1].Name | Should -Be 'Win11Debloat-StartBackup-20260102_000000.bak'
        (Restore-StartMenuFromBackup -StartMenuBinFile $startMenuFile).Result | Should -BeTrue
        Get-Content -LiteralPath $startMenuFile | Should -Be 'third'
    }

    It 'makes the newest backup when the clock was moved back' {
        $localState = Join-Path $TestDrive 'Users\ClockBack\AppData\Local\LocalState'
        New-Item -ItemType Directory -Path $localState -Force | Out-Null
        $startMenuFile = Join-Path $localState 'start2.bin'
        $templateFile = Join-Path $TestDrive 'template.bin'
        Set-Content -LiteralPath $templateFile -Value 'blank'
        Set-Content -LiteralPath $startMenuFile -Value 'latest pins'
        foreach ($time in '20260101_120000', '20260101_125959') {
            Set-Content -LiteralPath (Join-Path $localState "Win11Debloat-StartBackup-$time.bak") -Value 'older pins'
        }
        Mock Get-Date { [datetime]'2026-01-01T12:00:00' } -ParameterFilter { -not $Format }

        Replace-StartMenu -startMenuBinFile $startMenuFile -startMenuTemplate $templateFile | Should -BeTrue

        Test-Path -LiteralPath (Join-Path $localState 'Win11Debloat-StartBackup-20260101_130000.bak') | Should -BeTrue
        (Restore-StartMenuFromBackup -StartMenuBinFile $startMenuFile).Result | Should -BeTrue
        Get-Content -LiteralPath $startMenuFile | Should -Be 'latest pins'
    }

    It 'still makes a backup when the current layout cannot be compared' {
        $testDirectory = Join-Path $TestDrive 'unreadable-layout'
        New-Item -ItemType Directory -Path $testDirectory | Out-Null
        $startMenuFile = Join-Path $testDirectory 'start2.bin'
        $templateFile = Join-Path $TestDrive 'template.bin'
        Set-Content -LiteralPath $startMenuFile -Value 'my pins'
        Set-Content -LiteralPath $templateFile -Value 'blank'
        Mock Get-FileHash { } -ParameterFilter { $LiteralPath -eq $startMenuFile }

        Replace-StartMenu -startMenuBinFile $startMenuFile -startMenuTemplate $templateFile | Should -BeTrue

        Should -Invoke Get-FileHash -Times 1 -Exactly -ParameterFilter { $LiteralPath -eq $startMenuFile }
        $backups = @(Get-ChildItem -LiteralPath $testDirectory -Filter 'Win11Debloat-StartBackup-*.bak')
        $backups.Count | Should -Be 1
        Get-Content -LiteralPath $backups[0].FullName | Should -Be 'my pins'
    }

    It 'creates and replaces a missing start-menu file without a backup' {
        $testDirectory = Join-Path $TestDrive 'missing-layout'
        New-Item -ItemType Directory -Path $testDirectory | Out-Null
        $startMenuFile = Join-Path $testDirectory 'start2.bin'
        $templateFile = Join-Path $testDirectory 'template.bin'
        $backupCountBefore = @(Get-ChildItem -LiteralPath $testDirectory -Filter 'Win11Debloat-StartBackup-*.bak').Count
        Set-Content -LiteralPath $templateFile -Value 'replacement layout'

        Replace-StartMenu -startMenuBinFile $startMenuFile -startMenuTemplate $templateFile

        Get-Content -LiteralPath $startMenuFile -Raw | Should -Match 'replacement layout'
        @(Get-ChildItem -LiteralPath $testDirectory -Filter 'Win11Debloat-StartBackup-*.bak').Count | Should -Be $backupCountBefore
    }

    It 'does not change a start-menu file in WhatIf mode' {
        $script:Params = @{ WhatIf = $true }
        $testDirectory = Join-Path $TestDrive 'whatif-layout'
        New-Item -ItemType Directory -Path $testDirectory | Out-Null
        $startMenuFile = Join-Path $testDirectory 'start2.bin'
        $templateFile = Join-Path $testDirectory 'template.bin'
        $backupCountBefore = @(Get-ChildItem -LiteralPath $testDirectory -Filter 'Win11Debloat-StartBackup-*.bak').Count
        Set-Content -LiteralPath $startMenuFile -Value 'current layout'
        Set-Content -LiteralPath $templateFile -Value 'replacement layout'

        Replace-StartMenu -startMenuBinFile $startMenuFile -startMenuTemplate $templateFile

        Get-Content -LiteralPath $startMenuFile -Raw | Should -Match 'current layout'
        @(Get-ChildItem -LiteralPath $testDirectory -Filter 'Win11Debloat-StartBackup-*.bak').Count | Should -Be $backupCountBefore
    }
}

Describe 'Replace-StartMenuForAllUsers guard paths' {
    BeforeEach {
        $script:Params = @{}
        $script:AssetsPath = $TestDrive
        Mock Get-UserDirectory { Join-Path $TestDrive 'Users' }
        Mock Get-ChildItem { @() }
        Mock Replace-StartMenu {}
        Mock New-Item {}
        Mock Write-Host {}
    }

    It 'does not touch profiles when the template is missing' {
        Replace-StartMenuForAllUsers -startMenuTemplate (Join-Path $TestDrive 'missing.bin')

        Should -Invoke Get-UserDirectory -Times 0 -Exactly
        Should -Invoke Replace-StartMenu -Times 0 -Exactly
    }

    It 'does not create or replace the Default profile in WhatIf mode' {
        $template = Join-Path $TestDrive 'template.bin'
        Set-Content -LiteralPath $template -Value 'template'
        $script:Params = @{ WhatIf = $true }
        Mock Test-Path { $LiteralPath -eq $template }

        Replace-StartMenuForAllUsers -startMenuTemplate $template

        Should -Invoke Get-UserDirectory -Times 1 -Exactly -ParameterFilter { $userName -eq 'Default' }
        Should -Invoke New-Item -Times 0 -Exactly
        Should -Invoke Replace-StartMenu -Times 0 -Exactly
    }

}

Describe 'Start menu folder check before each change' {
    BeforeEach {
        $script:Params = @{}
        Mock Write-Host {}
        Mock Write-Warning {}
        $script:localState = Join-Path $TestDrive ("Users\Alice-" + [guid]::NewGuid().ToString('N').Substring(0, 8) + '\AppData\Local\LocalState')
        $script:otherFolder = Join-Path $TestDrive ('Other-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $script:localState, $script:otherFolder -Force | Out-Null
        $script:startMenuFile = Join-Path $script:localState 'start2.bin'
        $script:templateFile = Join-Path $TestDrive 'template.bin'
        Set-Content -LiteralPath $script:startMenuFile -Value 'current'
        Set-Content -LiteralPath $script:templateFile -Value 'template'

        # Puts another folder in place of the Start menu folder
        function Switch-StartMenuFolder {
            if (Test-Path -LiteralPath "$script:localState-moved") { return }
            [System.IO.Directory]::Move($script:localState, "$script:localState-moved")
            New-Item -ItemType Junction -Path $script:localState -Target $script:otherFolder | Out-Null
        }
    }

    AfterEach {
        # Remove the junction itself, never its target, before TestDrive is cleaned up
        if (Test-Path -LiteralPath "$script:localState-moved") { [System.IO.Directory]::Delete($script:localState, $false) }
    }

    It 'makes no backup or replacement when the folder changes after the first check' {
        Set-Content -LiteralPath (Join-Path $script:otherFolder 'start2.bin') -Value 'other'
        Mock Get-FileHash { Switch-StartMenuFolder; [PSCustomObject]@{ Hash = $LiteralPath } }

        Replace-StartMenu -startMenuBinFile $script:startMenuFile -startMenuTemplate $script:templateFile | Should -BeFalse

        @(Get-ChildItem -LiteralPath $script:otherFolder).Name | Should -Be 'start2.bin'
        Get-Content -LiteralPath (Join-Path $script:otherFolder 'start2.bin') | Should -Be 'other'
        Get-Content -LiteralPath "$script:localState-moved\start2.bin" | Should -Be 'current'
    }

    It 'does not copy the template when the folder changes after the backup' {
        Mock Copy-Item { Switch-StartMenuFolder } -ParameterFilter { $Destination -like '*Win11Debloat-StartBackup-*' }

        Replace-StartMenu -startMenuBinFile $script:startMenuFile -startMenuTemplate $script:templateFile | Should -BeFalse

        Get-ChildItem -LiteralPath $script:otherFolder | Should -BeNullOrEmpty
    }

    It 'does not create a missing layout when the folder changes after the first check' {
        Remove-Item -LiteralPath $script:startMenuFile
        Mock Write-Host { Switch-StartMenuFolder } -ParameterFilter { $Object -like 'Unable to find original*' }

        Replace-StartMenu -startMenuBinFile $script:startMenuFile -startMenuTemplate $script:templateFile | Should -BeFalse

        Get-ChildItem -LiteralPath $script:otherFolder | Should -BeNullOrEmpty
    }

    It 'does not move the current layout for a restore when the folder changes after the first check' {
        Set-Content -LiteralPath (Join-Path $script:otherFolder 'start2.bin') -Value 'other'
        Mock Test-Path { Switch-StartMenuFolder; $false } -ParameterFilter { $LiteralPath -like '*Win11Debloat-StartRestore-*' }

        $result = Restore-StartMenuFromBackup -StartMenuBinFile $script:startMenuFile -BackupFilePath $script:templateFile

        $result.Result | Should -BeFalse
        $result.Message | Should -Match 'redirected'
        @(Get-ChildItem -LiteralPath $script:otherFolder).Name | Should -Be 'start2.bin'
    }

    It 'neither restores nor moves back a layout when the folder changes after the safety copy' {
        Mock Move-Item { Switch-StartMenuFolder }

        $result = Restore-StartMenuFromBackup -StartMenuBinFile $script:startMenuFile -BackupFilePath $script:templateFile

        $result.Result | Should -BeFalse
        $result.Message | Should -Match 'redirected.*the previous layout is kept in Win11Debloat-StartRestore-'
        Should -Invoke Move-Item -Times 1 -Exactly
        Get-ChildItem -LiteralPath $script:otherFolder | Should -BeNullOrEmpty
    }

    It 'checks an automatic backup again before it is copied' {
        $script:backupFile = Join-Path $script:localState 'Win11Debloat-StartBackup-20260101_120000.bak'
        Set-Content -LiteralPath $script:backupFile -Value 'backup'
        $script:backupChecks = 0
        Mock Test-ProfilePathRedirected { $script:backupChecks++; $script:backupChecks -gt 1 } -ParameterFilter { $Path -eq $script:backupFile }

        $result = Restore-StartMenuFromBackup -StartMenuBinFile $script:startMenuFile

        $result.Result | Should -BeFalse
        Get-Content -LiteralPath $script:startMenuFile | Should -Be 'current'
    }

    It 'does not create the folder of the Default profile in a redirected folder' {
        Mock Get-UserDirectory { Join-Path $script:localState 'New\LocalState' }
        Mock Get-ChildItem {}
        Switch-StartMenuFolder

        Replace-StartMenuForAllUsers -startMenuTemplate $script:templateFile | Should -BeFalse

        Test-Path -LiteralPath (Join-Path $script:otherFolder 'New') | Should -BeFalse
    }
}

Describe 'Start menu file replaced by a folder' {
    BeforeEach {
        $script:Params = @{}
        Mock Write-Host {}
        Mock Write-Warning {}
        $script:usersRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0, 8) + '\Users')
        $script:localState = Join-Path $script:usersRoot 'Alice\AppData\Local\LocalState'
        $script:defaultState = Join-Path $script:usersRoot 'Default\AppData\Local\LocalState'
        $script:startMenuFile = Join-Path $script:localState 'start2.bin'
        $script:defaultFile = Join-Path $script:defaultState 'start2.bin'
        $script:templateFile = Join-Path $TestDrive 'template.bin'
        New-Item -ItemType Directory -Path $script:localState, $script:defaultState -Force | Out-Null
        Set-Content -LiteralPath $script:templateFile -Value 'template'
        Mock Get-UserDirectory { param($userName) Join-Path $script:usersRoot "$userName\AppData\Local\LocalState" }

        function Get-AllNames([string]$Folder) { @(Get-ChildItem -LiteralPath $Folder -Recurse | Sort-Object FullName).Name }
    }

    It 'does not replace the layout of a single user' {
        New-Item -ItemType Directory -Path $script:startMenuFile | Out-Null

        Replace-StartMenu -startMenuBinFile $script:startMenuFile -startMenuTemplate $script:templateFile | Should -BeFalse

        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like 'Failed to replace Start Menu*start2.bin*is a folder instead of a file*' }
        Get-AllNames $script:localState | Should -Be 'start2.bin'
    }

    It 'reports a failure for all users when only <Case> has the folder, and still replaces the other one' -ForEach @(
        @{ Case = 'another user' }
        @{ Case = 'the Default profile' }
    ) {
        $folder, $file = if ($Case -eq 'another user') { $script:startMenuFile, $script:defaultFile } else { $script:defaultFile, $script:startMenuFile }
        New-Item -ItemType Directory -Path $folder | Out-Null
        Set-Content -LiteralPath $file -Value 'current'

        Replace-StartMenuForAllUsers -startMenuTemplate $script:templateFile | Should -BeFalse

        Get-AllNames (Split-Path $folder -Parent) | Should -Be 'start2.bin'
        Get-Content -LiteralPath $file | Should -Be 'template'
    }

    It 'does not restore a layout from the <Case> backup' -ForEach @(
        @{ Case = 'automatically found'; Explicit = $false }
        @{ Case = 'chosen'; Explicit = $true }
    ) {
        New-Item -ItemType Directory -Path $script:startMenuFile | Out-Null
        $backupName = 'Win11Debloat-StartBackup-20260101_120000.bak'
        Set-Content -LiteralPath (Join-Path $script:localState $backupName) -Value 'backup'
        $chosen = if ($Explicit) { $script:templateFile } else { $null }

        $result = Restore-StartMenuFromBackup -StartMenuBinFile $script:startMenuFile -BackupFilePath $chosen

        $result.Result | Should -BeFalse
        $result.Message | Should -Match 'is a folder instead of a file'
        Get-AllNames $script:localState | Should -Be 'start2.bin', $backupName
    }

    It 'does not restore the Default profile <Case>' -ForEach @(
        @{ Case = 'with a backup'; HasBackup = $true }
        @{ Case = 'without a backup'; HasBackup = $false }
    ) {
        $script:AssetsPath = Join-Path $TestDrive 'Assets'
        New-Item -ItemType Directory -Path (Join-Path $script:AssetsPath 'Start') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $script:AssetsPath 'Start\start2.bin') -Value 'blank'
        New-Item -ItemType Directory -Path $script:defaultFile | Out-Null
        $expected = @('start2.bin')
        if ($HasBackup) {
            $expected += 'Win11Debloat-StartBackup-20260101_120000.bak'
            Set-Content -LiteralPath (Join-Path $script:defaultState $expected[1]) -Value 'backup'
        }

        $result = @(Restore-StartMenuForAllUsers)[-1]

        $result.Result | Should -BeFalse
        $result.Message | Should -Match 'is a folder instead of a file'
        Get-AllNames $script:defaultState | Should -Be $expected
    }

    It 'checks again before the template is copied' {
        Set-Content -LiteralPath $script:startMenuFile -Value 'current'
        Mock Copy-Item {
            [System.IO.File]::Move($script:startMenuFile, $Destination)
            New-Item -ItemType Directory -Path $script:startMenuFile | Out-Null
        } -ParameterFilter { $Destination -like '*Win11Debloat-StartBackup-*' }

        Replace-StartMenu -startMenuBinFile $script:startMenuFile -startMenuTemplate $script:templateFile | Should -BeFalse

        Get-ChildItem -LiteralPath $script:startMenuFile | Should -BeNullOrEmpty
    }

    It 'does not put a backup into a folder with the name of the backup' {
        Set-Content -LiteralPath $script:startMenuFile -Value 'current'
        Mock Join-Path {
            $path = "$Path\$ChildPath"
            New-Item -ItemType Directory -Path $path | Out-Null
            $path
        } -ParameterFilter { $ChildPath -like 'Win11Debloat-StartBackup-*' }

        Replace-StartMenu -startMenuBinFile $script:startMenuFile -startMenuTemplate $script:templateFile | Should -BeFalse

        Get-Content -LiteralPath $script:startMenuFile | Should -Be 'current'
        @(Get-AllNames $script:localState) | Should -HaveCount 2
    }

    It 'neither restores nor moves back a layout into a folder that appears after the safety copy' {
        Set-Content -LiteralPath $script:startMenuFile -Value 'current'
        Mock Move-Item {
            [System.IO.File]::Move($LiteralPath, $Destination)
            New-Item -ItemType Directory -Path $script:startMenuFile | Out-Null
        } -ParameterFilter { $Destination -like '*Win11Debloat-StartRestore-*' }

        $result = Restore-StartMenuFromBackup -StartMenuBinFile $script:startMenuFile -BackupFilePath $script:templateFile

        $result.Result | Should -BeFalse
        $result.Message | Should -Match 'is a folder.*the previous layout is kept in Win11Debloat-StartRestore-'
        Get-ChildItem -LiteralPath $script:startMenuFile | Should -BeNullOrEmpty
    }
}
