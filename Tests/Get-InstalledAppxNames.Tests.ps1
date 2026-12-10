BeforeAll {
    # Count how many times the enumeration actually runs, so the cache can be
    # asserted rather than assumed.
    $script:AppxEnumerationCount = 0

    function Get-AppxPackage {
        [CmdletBinding()]
        param ()

        $script:AppxEnumerationCount++

        if ($script:AppxEnumerationThrows) {
            throw 'enumeration failed'
        }
        if ($script:AppxEnumerationEmpty) { return @() }
        if ($script:AppxEnumerationPartialFailure) {
            [PSCustomObject]@{ Name = 'Contoso.Example.One' }
            Write-Error 'partial enumeration failed'
            return
        }

        return @(
            [PSCustomObject]@{ Name = 'Contoso.Example.One' }
            [PSCustomObject]@{ Name = 'Contoso.Example.Two' }
            [PSCustomObject]@{ Name = $null }
            [PSCustomObject]@{ Name = '' }
        )
    }

    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-JsonFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-AppDetailsFromJson.ps1')

    $script:LanguagesPath = Join-Path $PSScriptRoot '..\Config\Languages'
    $script:Lang = Import-LanguageFile -LanguageCode 'en-US'
}

Describe 'Get-InstalledAppxNameSet' {
    BeforeEach {
        Reset-InstalledAppxNameCache
        $script:AppxEnumerationCount = 0
        $script:AppxEnumerationThrows = $false
        $script:AppxEnumerationEmpty = $false
        $script:AppxEnumerationPartialFailure = $false
    }

    It 'enumerates the packages once and caches the result' {
        $first = Get-InstalledAppxNameSet
        $countAfterFirst = $script:AppxEnumerationCount

        $second = Get-InstalledAppxNameSet

        $countAfterFirst | Should -Be 1 -Because 'the first call enumerates'
        $script:AppxEnumerationCount | Should -Be 1 -Because 'the second call reuses the cache'
        [object]::ReferenceEquals($first, $second) | Should -BeTrue
    }

    It 'returns the package names and skips entries without a usable name' {
        $names = Get-InstalledAppxNameSet

        $names.ContainsKey('Contoso.Example.One') | Should -BeTrue
        $names.ContainsKey('Contoso.Example.Two') | Should -BeTrue
        $names.Count | Should -Be 2 -Because 'null and empty names are not package names'
    }

    It 'caches a successfully empty enumeration' {
        $script:AppxEnumerationEmpty = $true
        $first = Get-InstalledAppxNameSet
        $second = Get-InstalledAppxNameSet
        $first | Should -BeOfType 'hashtable'
        $first.Count | Should -Be 0
        [object]::ReferenceEquals($first, $second) | Should -BeTrue
        $script:AppxEnumerationCount | Should -Be 1
    }

    It 'discards partial output after a non-terminating error and retries' {
        $script:AppxEnumerationPartialFailure = $true
        $failed = Get-InstalledAppxNameSet -WarningAction SilentlyContinue
        ($null -eq $failed) | Should -BeTrue
        ($null -eq $script:InstalledAppxNameCache) | Should -BeTrue

        $script:AppxEnumerationPartialFailure = $false
        (Get-InstalledAppxNameSet).Count | Should -Be 2
        $script:AppxEnumerationCount | Should -Be 2
    }

    It 're-enumerates after the cache is reset' {
        $null = Get-InstalledAppxNameSet
        $script:AppxEnumerationCount | Should -Be 1

        Reset-InstalledAppxNameCache
        $null = Get-InstalledAppxNameSet

        $script:AppxEnumerationCount | Should -Be 2 -Because 'a reset discards the cached enumeration'
    }

    It 'returns null when the enumeration fails' {
        $script:AppxEnumerationThrows = $true

        $names = Get-InstalledAppxNameSet -WarningAction SilentlyContinue

        ($null -eq $names) | Should -BeTrue
    }

    It 'does not cache a failed enumeration, so the next call retries' {
        $script:AppxEnumerationThrows = $true
        $null = Get-InstalledAppxNameSet -WarningAction SilentlyContinue
        $script:AppxEnumerationCount | Should -Be 1

        # Recover, then ask again: the failure must not have been remembered.
        $script:AppxEnumerationThrows = $false
        $names = Get-InstalledAppxNameSet

        $script:AppxEnumerationCount | Should -Be 2 -Because 'a failure is retried rather than cached'
        $names.ContainsKey('Contoso.Example.One') | Should -BeTrue
    }
}

Describe 'Invoke-AppDetailsFromJsonAsync inline CLI path' {
    BeforeEach {
        $script:PreviousGuiWindow = $script:GuiWindow
        $script:GuiWindow = $null
        Reset-InstalledAppxNameCache
        $script:AppxEnumerationCount = 0
        $script:AppxEnumerationThrows = $false
        $script:AppsListFilePath = Join-Path $TestDrive 'Apps.json'
        '{"Apps":[{"AppId":"Contoso.Example.One"},{"AppId":"Contoso.Example.Two"}]}' |
            Set-Content -LiteralPath $script:AppsListFilePath -Encoding UTF8
    }

    AfterEach {
        $script:GuiWindow = $script:PreviousGuiWindow
    }

    It 'filters correctly on the inline CLI path' {
        . (Join-Path $PSScriptRoot '..\Scripts\Threading\Invoke-NonBlocking.ps1')

        $script:LoaderPath = Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-AppDetailsFromJson.ps1'
        $script:WingetHelperPath = Join-Path $PSScriptRoot '..\Scripts\AppRemoval\Test-AppInWingetList.ps1'
        $script:LanguagePath = Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1'

        # Without a GUI window, Invoke-NonBlocking runs the scriptblock in-process, so
        # the session's Get-AppxPackage mock is visible to the worker here. The real
        # background runspace is covered by the GUI-path Describe below.
        $apps = @(Invoke-AppDetailsFromJsonAsync -OnlyInstalled -LoaderScriptPath $script:LoaderPath `
            -HelperScriptPath $script:WingetHelperPath -LanguageFileScriptPath $script:LanguagePath `
            -AppsFilePath $script:AppsListFilePath -Lang $script:Lang)

        @($apps | Where-Object { $_.AppIdDisplay -eq 'Contoso.Example.One' }).Count |
            Should -Be 1 -Because 'the name set reaches the loader intact'
        @($apps | Where-Object { $_.AppIdDisplay -eq 'Contoso.Example.Two' }).Count |
            Should -Be 1 -Because 'the second enumerated name also arrives intact'
        @($apps).Count | Should -Be 2 -Because 'both enumerated names are installed'
    }
}

Describe 'Invoke-AppDetailsFromJsonAsync GUI-path runspace' {
    BeforeAll {
        # Force Invoke-NonBlocking down its real background-runspace branch. That branch
        # only pumps the UI through Invoke-DoEvents while waiting for the runspace, so the
        # test mocks the pump (same pattern as Invoke-NonBlocking.Tests.ps1) and needs no
        # real WPF dispatcher. Verify worker enumeration and publication of the
        # returned inventory in the caller, including reuse on a later refresh.
        . (Join-Path $PSScriptRoot '..\Scripts\Threading\Invoke-NonBlocking.ps1')
        . (Join-Path $PSScriptRoot '..\Scripts\Threading\Invoke-DoEvents.ps1')
        $script:PreviousGuiWindow = $script:GuiWindow
        $script:GuiWindow = [pscustomobject]@{ Title = 'test window' }

        $script:AppsListFilePath = Join-Path $TestDrive 'Apps.json'
        '{"Apps":[{"AppId":"Contoso.Example.One"},{"AppId":"Contoso.Example.Two"}]}' |
            Set-Content -LiteralPath $script:AppsListFilePath -Encoding UTF8
        $script:LoaderPath = Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-AppDetailsFromJson.ps1'
        $script:LanguagePath = Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1'
    }

    BeforeEach {
        Reset-InstalledAppxNameCache
    }

    AfterAll {
        # Don't leak the fake window into other Describes, which rely on the inline path.
        $script:GuiWindow = $script:PreviousGuiWindow
    }

    It 'enumerates off the caller thread and reuses the session cache on the next refresh' {
        Mock Invoke-DoEvents {}

        # A mock Get-AppxPackage defined in this session cannot cross into the worker's
        # fresh runspace, so inject one through the helper script the worker dot-sources.
        $helper = Join-Path $TestDrive 'MockAppxHelper.ps1'
        $counterPath = Join-Path $TestDrive 'EnumerationThreads.txt'
        $lines = @(
            'function Get-AppxPackage {'
            ('    Add-Content -LiteralPath ''{0}'' -Value ([System.Threading.Thread]::CurrentThread.ManagedThreadId)' -f $counterPath.Replace("'", "''"))
            '    return @('
            '        [PSCustomObject]@{ Name = ''Contoso.Example.One'' }'
            '        [PSCustomObject]@{ Name = ''Contoso.Example.Two'' }'
            '    )'
            '}'
        )
        Set-Content -LiteralPath $helper -Value $lines -Encoding UTF8

        $apps = @(Invoke-AppDetailsFromJsonAsync -OnlyInstalled `
            -LoaderScriptPath $script:LoaderPath -HelperScriptPath $helper `
            -LanguageFileScriptPath $script:LanguagePath -AppsFilePath $script:AppsListFilePath `
            -Lang $script:Lang)

        @($apps).Count | Should -Be 2 -Because 'both enumerated names are returned from the real runspace'
        # The caller publishes the inventory returned by the worker.
        $script:InstalledAppxNameCache['Contoso.Example.One'] | Should -Be $true
        $script:InstalledAppxNameCache['Contoso.Example.Two'] | Should -Be $true

        $second = @(Invoke-AppDetailsFromJsonAsync -OnlyInstalled `
            -LoaderScriptPath $script:LoaderPath -HelperScriptPath $helper `
            -LanguageFileScriptPath $script:LanguagePath -AppsFilePath $script:AppsListFilePath `
            -Lang $script:Lang)
        $second.Count | Should -Be 2
        $threads = @(Get-Content -LiteralPath $counterPath)
        $threads.Count | Should -Be 1
        [int]$threads[0] | Should -Not -Be ([System.Threading.Thread]::CurrentThread.ManagedThreadId)
    }

    It 'retries after a worker enumeration failure and caches the recovered inventory' {
        Mock Invoke-DoEvents {}

        $helper = Join-Path $TestDrive 'FailingAppxHelper.ps1'
        $attemptPath = Join-Path $TestDrive 'EnumerationAttempts.txt'
        $lines = @(
            'function Get-AppxPackage {'
            ('    $attemptPath = ''{0}''' -f $attemptPath.Replace("'", "''"))
            '    $firstAttempt = -not (Test-Path -LiteralPath $attemptPath)'
            '    Add-Content -LiteralPath $attemptPath -Value attempt'
            '    if ($firstAttempt) { throw ''enumeration failed'' }'
            '    [PSCustomObject]@{ Name = ''Contoso.Example.One'' }'
            '}'
        )
        Set-Content -LiteralPath $helper -Value $lines -Encoding UTF8

        # Mirror the GUI's filtering of empty results before display
        # (MainWindow-AppSelection.ps1); mirror that consumption here.
        $apps = @(Invoke-AppDetailsFromJsonAsync -OnlyInstalled `
            -LoaderScriptPath $script:LoaderPath -HelperScriptPath $helper `
            -LanguageFileScriptPath $script:LanguagePath -AppsFilePath $script:AppsListFilePath `
            -Lang $script:Lang | Where-Object { $_ -and $_.AppId })

        $apps.Count | Should -Be 0 -Because 'a failed enumeration matches no installed apps'
        ($null -eq $script:InstalledAppxNameCache) | Should -BeTrue

        $recovered = @(Invoke-AppDetailsFromJsonAsync -OnlyInstalled `
            -LoaderScriptPath $script:LoaderPath -HelperScriptPath $helper `
            -LanguageFileScriptPath $script:LanguagePath -AppsFilePath $script:AppsListFilePath `
            -Lang $script:Lang)
        $recovered.Count | Should -Be 1
        $recovered[0].AppIdDisplay | Should -Be 'Contoso.Example.One'
        $script:InstalledAppxNameCache['Contoso.Example.One'] | Should -BeTrue
        @(Get-Content -LiteralPath $attemptPath).Count | Should -Be 2
    }
}
