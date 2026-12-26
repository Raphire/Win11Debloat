BeforeDiscovery {
    # Test data for -ForEach is built while Pester discovers the tests, before BeforeAll runs.
    $abcHash = 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
    $otherHash = 'f' * 64
}

BeforeAll {
    # Load only the launcher functions under test; dot-sourcing Get.ps1 would download and run the script.
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\Scripts\Get.ps1'), [ref]$tokens, [ref]$parseErrors)
    $parseErrors | Should -BeNullOrEmpty
    foreach ($functionName in 'Get-ExpectedFileHash', 'Test-FileHashMatch') {
        $function = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $functionName
        }, $true)
        $function | Should -Not -BeNullOrEmpty
        . ([scriptblock]::Create($function.Extent.Text))
    }

    # SHA-256 of the three ASCII bytes "abc" (FIPS 180-2 test vector).
    $script:AbcHash = 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
    $script:OtherHash = 'f' * 64
}

Describe 'Get-ExpectedFileHash' {
    It 'reads a hash written by sha256sum in <Case>' -ForEach @(
        @{ Case = 'text mode'; Line = "$($abcHash)  Win11Debloat.zip" }
        @{ Case = 'binary mode'; Line = "$($abcHash) *Win11Debloat.zip" }
        @{ Case = 'single space'; Line = "$($abcHash) Win11Debloat.zip" }
        @{ Case = 'upper case digits'; Line = "$($abcHash.ToUpperInvariant())  Win11Debloat.zip" }
    ) {
        Get-ExpectedFileHash $Line 'Win11Debloat.zip' | Should -BeExactly $script:AbcHash
    }

    It 'picks the requested file out of several lines with CRLF or LF endings' -ForEach @(
        @{ Newline = "`r`n" }
        @{ Newline = "`n" }
    ) {
        $text = "$($script:OtherHash)  Get.ps1$Newline$($script:AbcHash)  Win11Debloat.zip$Newline"

        Get-ExpectedFileHash $text 'Win11Debloat.zip' | Should -BeExactly $script:AbcHash
        Get-ExpectedFileHash $text 'Get.ps1' | Should -BeExactly $script:OtherHash
    }

    It 'returns nothing for <Case>' -ForEach @(
        @{ Case = 'a file that is not listed'; Text = "$($abcHash)  Get.ps1" }
        @{ Case = 'a name that only ends with the requested one'; Text = "$($abcHash)  old-Win11Debloat.zip" }
        @{ Case = 'a name that differs in case'; Text = "$($abcHash)  win11debloat.zip" }
        @{ Case = 'a hash that is too short'; Text = "$('a' * 63)  Win11Debloat.zip" }
        @{ Case = 'a hash with non-hex digits'; Text = "$('g' * 64)  Win11Debloat.zip" }
        @{ Case = 'empty text'; Text = '' }
    ) {
        Get-ExpectedFileHash $Text 'Win11Debloat.zip' | Should -BeNullOrEmpty
    }
}

Describe 'Test-FileHashMatch' {
    BeforeAll {
        $script:AbcFile = Join-Path $TestDrive 'abc [1].bin'
        [System.IO.File]::WriteAllBytes($script:AbcFile, [System.Text.Encoding]::ASCII.GetBytes('abc'))
    }

    It 'accepts the matching hash in lower and upper case' {
        Test-FileHashMatch $script:AbcFile $script:AbcHash | Should -BeTrue
        Test-FileHashMatch $script:AbcFile $script:AbcHash.ToUpperInvariant() | Should -BeTrue
    }

    It 'rejects a different hash' {
        Test-FileHashMatch $script:AbcFile $script:OtherHash | Should -BeFalse
    }

}

Describe 'Launcher download, unpack and launch flow' {
    # Runs the real Get.ps1 with every download, prompt and process start mocked, so the verification gate itself is
    # exercised (the helper tests above would still pass if the launcher stopped calling them). Nothing reaches the network:
    # the release data uses .invalid URLs and TEMP and TMP point to TestDrive. The launcher unpacks a real, small archive.
    BeforeAll {
        $getScriptPath = Join-Path $PSScriptRoot '..\Scripts\Get.ps1'
        $archiveUrl = 'https://example.invalid/download/Win11Debloat.zip'
        $checksumsUrl = 'https://example.invalid/download/SHA256SUMS'

        $packagePath = Join-Path $TestDrive 'package'
        New-Item -ItemType Directory -Path (Join-Path $packagePath 'Win11Debloat-1\Scripts') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $packagePath 'Win11Debloat-1\Win11Debloat.ps1') -Value 'downloaded'
        Set-Content -LiteralPath (Join-Path $packagePath 'Win11Debloat-1\Scripts\helper.ps1') -Value 'downloaded'
        $packageArchive = Join-Path $TestDrive 'package.zip'
        Compress-Archive -Path (Join-Path $packagePath '*') -DestinationPath $packageArchive
        $packageBytes = [System.IO.File]::ReadAllBytes($packageArchive)
        $packageSums = "$((Get-FileHash -LiteralPath $packageArchive).Hash)  Win11Debloat.zip"
    }

    BeforeEach {
        $originalTemp = $env:TEMP
        $originalTmp = $env:TMP
        $env:TEMP = $TestDrive
        $env:TMP = $TestDrive # Windows checks TMP before TEMP
        $archivePath = Join-Path $TestDrive 'win11debloat.zip'
        $workPath = Join-Path $TestDrive 'Win11Debloat'
        # Remove the files left by earlier tests
        Remove-Item -LiteralPath $archivePath, $workPath -Recurse -Force -ErrorAction SilentlyContinue

        # Mock bodies read this table, so a test changes it instead of re-creating variables.
        $state = @{
            Release   = [pscustomobject]@{
                assets = @(
                    [pscustomobject]@{ name = 'Win11Debloat.zip'; browser_download_url = $archiveUrl }
                    [pscustomobject]@{ name = 'SHA256SUMS'; browser_download_url = $checksumsUrl }
                )
            }
            SumsText     = $packageSums
            ArchiveBytes = $packageBytes
            LaunchedPath = $null
            Launched     = $null
        }

        Mock Clear-Host {}
        Mock Read-Host {}
        # Record the files the launcher would run; no process is started
        Mock Start-Process {
            $state.Arguments = "$ArgumentList"
            $state.LaunchedPath = [regex]::Match($ArgumentList, '-File "([^"]+)"').Groups[1].Value
            $helperPath = Join-Path (Split-Path -Parent $state.LaunchedPath) 'Scripts\helper.ps1'
            $state.Launched = (Get-Content -LiteralPath $state.LaunchedPath, $helperPath) -join ','
            $process = [pscustomobject]@{ ExitCode = 7 }
            $process | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value {} -PassThru
        }
        Mock Invoke-RestMethod {
            switch -Regex ([string]$Uri) {
                'releases/latest$' { return $state.Release }
                'SHA256SUMS$' { [System.IO.File]::WriteAllText($OutFile, $state.SumsText) }
                default { [System.IO.File]::WriteAllBytes($OutFile, $state.ArchiveBytes) }
            }
        }
    }

    AfterEach {
        $env:TEMP = $originalTemp
        $env:TMP = $originalTmp
    }

    It 'exits without unpacking and deletes the archive when its hash does not match' {
        $state.SumsText = "$('f' * 64)  Win11Debloat.zip"
        $global:LASTEXITCODE = 0
        $ErrorActionPreference = 'Continue'

        & $getScriptPath *> $null

        $global:LASTEXITCODE | Should -Be 1
        Test-Path -LiteralPath $archivePath | Should -BeFalse
        Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Uri -eq $archiveUrl }
        Test-Path -LiteralPath $workPath | Should -BeFalse
        Should -Invoke Start-Process -Times 0 -Exactly
    }

    It 'exits without falling back when SHA256SUMS does not list the archive' {
        $state.SumsText = "$('a' * 64)  Get.ps1"
        $global:LASTEXITCODE = 0
        $ErrorActionPreference = 'Continue'

        & $getScriptPath *> $null

        $global:LASTEXITCODE | Should -Be 1
        Test-Path -LiteralPath $archivePath | Should -BeFalse
        Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Uri -eq $checksumsUrl }
        Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Uri -eq $archiveUrl }
        Test-Path -LiteralPath $workPath | Should -BeFalse
        Should -Invoke Start-Process -Times 0 -Exactly
    }

    It 'unpacks and launches the archive from the temp folder when its hash matches, and returns the exit code of the script' {
        $ErrorActionPreference = 'Continue'

        & $getScriptPath *> $null

        $global:LASTEXITCODE | Should -Be 7
        $state.LaunchedPath | Should -Be (Join-Path $workPath 'Win11Debloat.ps1')
        $state.Launched | Should -Be 'downloaded,downloaded'
        Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Uri -eq $archiveUrl }
        Should -Invoke Start-Process -Times 1 -Exactly
        Test-Path -LiteralPath $archivePath | Should -BeFalse
    }

    It 'exits without downloading anything when the release has no <Missing> asset' -ForEach @(
        @{ Missing = 'SHA256SUMS' }
        @{ Missing = 'Win11Debloat.zip' }
    ) {
        $state.Release.assets = @($state.Release.assets | Where-Object { $_.name -ne $Missing })
        $global:LASTEXITCODE = 0
        $ErrorActionPreference = 'Continue'

        & $getScriptPath *> $null

        $global:LASTEXITCODE | Should -Be 1
        Test-Path -LiteralPath $archivePath | Should -BeFalse
        Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Uri -eq $checksumsUrl -or $Uri -eq $archiveUrl }
        Test-Path -LiteralPath $workPath | Should -BeFalse
        Should -Invoke Start-Process -Times 0 -Exactly
    }

    It 'downloads the master archive without a checksum for -Dev' {
        $ErrorActionPreference = 'Continue'

        & $getScriptPath -Dev *> $null

        Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Uri -like '*/archive/refs/heads/master.zip' }
        Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Uri -match 'releases/latest$' -or $Uri -eq $checksumsUrl -or $Uri -eq $archiveUrl }
        $state.Launched | Should -Be 'downloaded,downloaded'
    }

    It 'replaces hidden old files and keeps logs and backups' {
        New-Item -ItemType Directory -Path (Join-Path $workPath 'Scripts'), (Join-Path $workPath 'Logs'), (Join-Path $workPath 'Backups') -Force | Out-Null
        foreach ($path in 'Win11Debloat.ps1', 'Scripts\helper.ps1', 'Logs\old.log', 'Backups\old.json') {
            Set-Content -LiteralPath (Join-Path $workPath $path) -Value 'old'
        }
        foreach ($path in 'Win11Debloat.ps1', 'Scripts') {
            (Get-Item -LiteralPath (Join-Path $workPath $path)).Attributes = 'Hidden'
        }
        $ErrorActionPreference = 'Continue'

        & $getScriptPath *> $null

        $global:LASTEXITCODE | Should -Be 7
        $state.Launched | Should -Be 'downloaded,downloaded'
        @((Get-ChildItem -LiteralPath $workPath -Force).Name | Sort-Object) | Should -Be @('Backups', 'Logs')
        Get-Content -LiteralPath (Join-Path $workPath 'Logs\old.log') | Should -Be 'old'
        Get-Content -LiteralPath (Join-Path $workPath 'Backups\old.json') | Should -Be 'old'
    }

    It 'does not launch an old script that cannot be removed' {
        New-Item -ItemType Directory -Path $workPath | Out-Null
        $oldScript = Join-Path $workPath 'Win11Debloat.ps1'
        Set-Content -LiteralPath $oldScript -Value 'old'
        $global:LASTEXITCODE = 0
        $ErrorActionPreference = 'Continue'
        Mock Read-Host { throw 'PowerShell is in NonInteractive mode.' }
        $lock = [System.IO.File]::Open($oldScript, 'Open', 'Read', 'None')

        try { & $getScriptPath *> $null }
        finally { $lock.Dispose() }

        $global:LASTEXITCODE | Should -Be 1
        Test-Path -LiteralPath $archivePath | Should -BeFalse
        Should -Invoke Start-Process -Times 0 -Exactly
    }

    It 'does not launch a leftover script when unpacking fails and the session is <Session>' -ForEach @(
        @{ Session = 'interactive'; Prompt = {} }
        @{ Session = 'non-interactive'; Prompt = { throw 'PowerShell is in NonInteractive mode.' } }
    ) {
        Mock Read-Host $Prompt
        New-Item -ItemType Directory -Path $workPath | Out-Null
        Set-Content -LiteralPath (Join-Path $workPath 'Win11Debloat.ps1') -Value 'old'
        $state.ArchiveBytes = [System.Text.Encoding]::ASCII.GetBytes('abc')
        $state.SumsText = "$($script:AbcHash)  Win11Debloat.zip"
        $global:LASTEXITCODE = 0
        $ErrorActionPreference = 'Continue'

        & $getScriptPath *> $null

        $global:LASTEXITCODE | Should -Be 1
        Test-Path -LiteralPath $archivePath | Should -BeFalse
        # The old script is gone, so the launcher got past the hash check and failed on unpacking
        Get-ChildItem -LiteralPath $workPath -Force | Should -BeNullOrEmpty
        Should -Invoke Start-Process -Times 0 -Exactly
    }

    It 'does not wait for a key when a silent run fails' {
        $state.SumsText = "$('f' * 64)  Win11Debloat.zip"
        $global:LASTEXITCODE = 0
        $ErrorActionPreference = 'Continue'

        & $getScriptPath -Silent *> $null

        $global:LASTEXITCODE | Should -Be 1
        Should -Invoke Read-Host -Times 0 -Exactly
    }

    It 'starts the script without the profile and with full paths' {
        $ErrorActionPreference = 'Continue'
        Push-Location -LiteralPath $TestDrive
        try { & $getScriptPath -Silent -Config '.\my [1].json' -LogPath 'logs' -ReplaceStart '..\a.bin' -ReplaceStartAllUsers 'C:\Start\b.bin' -Apps 'One.App' *> $null }
        finally { Pop-Location }

        $state.Arguments | Should -BeLike '-NoProfile *'
        foreach ($expected in @(
            "-Config `"$(Join-Path $TestDrive 'my [1].json')`""
            "-LogPath `"$(Join-Path $TestDrive 'logs')`""
            "-ReplaceStart `"$(Join-Path (Split-Path $TestDrive) 'a.bin')`""
            '-ReplaceStartAllUsers "C:\Start\b.bin"'
            '-Apps "One.App"'
        )) { $state.Arguments.Contains($expected) | Should -BeTrue -Because "$expected should be in $($state.Arguments)" }
    }

    It 'does not launch anything when the archive has no Win11Debloat.ps1' {
        $emptyPackage = Join-Path $TestDrive 'empty\Win11Debloat-1'
        New-Item -ItemType Directory -Path $emptyPackage -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $emptyPackage 'README.md') -Value 'downloaded'
        $emptyArchive = Join-Path $TestDrive 'empty.zip'
        Compress-Archive -Path $emptyPackage -DestinationPath $emptyArchive
        $state.ArchiveBytes = [System.IO.File]::ReadAllBytes($emptyArchive)
        $state.SumsText = "$((Get-FileHash -LiteralPath $emptyArchive).Hash)  Win11Debloat.zip"
        $global:LASTEXITCODE = 0
        $ErrorActionPreference = 'Continue'

        & $getScriptPath *> $null

        $global:LASTEXITCODE | Should -Be 1
        Should -Invoke Start-Process -Times 0 -Exactly
    }

    It 'does not use files from a similar folder when the temp path contains wildcard characters' {
        $env:TEMP = $env:TMP = Join-Path $TestDrive 'temp[1]'
        New-Item -ItemType Directory -Path $env:TEMP | Out-Null
        $similarFolder = Join-Path $TestDrive 'temp1\Win11Debloat\Win11Debloat-1'
        New-Item -ItemType Directory -Path $similarFolder -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $similarFolder 'Win11Debloat.ps1') -Value 'planted'
        $ErrorActionPreference = 'Continue'

        & $getScriptPath *> $null

        $global:LASTEXITCODE | Should -Be 7
        $state.LaunchedPath | Should -Be (Join-Path $env:TEMP 'Win11Debloat\Win11Debloat.ps1')
        $state.Launched | Should -Be 'downloaded,downloaded'
        Get-ChildItem -LiteralPath $env:TEMP -Recurse -File | Should -BeNullOrEmpty
    }

    It 'uses the folder from GetTempPath when TEMP and TMP name another folder, as for the SYSTEM account' {
        # For the account that runs the tests, GetTempPath returns TMP, so the call gets a stand-in
        $systemTemp = Join-Path $TestDrive 'system-temp'
        New-Item -ItemType Directory -Path $systemTemp | Out-Null
        $scriptPath = Join-Path $TestDrive 'Get.ps1'
        $scriptText = [System.IO.File]::ReadAllText($getScriptPath).Replace('[System.IO.Path]::GetTempPath()', '$systemTemp')
        [System.IO.File]::WriteAllText($scriptPath, $scriptText)
        $ErrorActionPreference = 'Continue'

        & $scriptPath *> $null

        $state.LaunchedPath | Should -Be (Join-Path $systemTemp 'Win11Debloat\Win11Debloat.ps1')
        $state.Launched | Should -Be 'downloaded,downloaded'
        # The checksum file and the archive
        Should -Invoke Invoke-RestMethod -Times 2 -Exactly -ParameterFilter { $OutFile -and (Split-Path $OutFile) -eq $systemTemp }
        Test-Path -LiteralPath $workPath | Should -BeFalse
    }

    It 'returns the exit code of the script when the final cleanup fails' {
        Mock Start-Process {
            $state.Lock = [System.IO.File]::Open((Join-Path $workPath 'Win11Debloat.ps1'), 'Open', 'Read', 'None')
            $process = [pscustomobject]@{ ExitCode = 7 }
            $process | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value {} -PassThru
        }
        $global:LASTEXITCODE = 0
        $ErrorActionPreference = 'Stop'

        try { & $getScriptPath *> $null }
        finally { $state.Lock.Dispose() }

        $global:LASTEXITCODE | Should -Be 7
    }

    It 'stops without touching the target when the work folder is a junction' {
        $target = Join-Path $TestDrive 'junction-target'
        New-Item -ItemType Directory -Path $target | Out-Null
        Set-Content -LiteralPath (Join-Path $target 'important.txt') -Value 'keep'
        New-Item -ItemType Junction -Path $workPath -Target $target | Out-Null
        $global:LASTEXITCODE = 0
        $ErrorActionPreference = 'Continue'

        try { & $getScriptPath *> $null }
        finally { [System.IO.Directory]::Delete($workPath) } # Removes only the junction

        $global:LASTEXITCODE | Should -Be 1
        @((Get-ChildItem -LiteralPath $target -Force).Name) | Should -Be @('important.txt')
        Should -Invoke Start-Process -Times 0 -Exactly
    }
}
