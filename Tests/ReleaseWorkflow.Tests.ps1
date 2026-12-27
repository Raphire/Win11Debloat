BeforeAll {
    $repositoryRoot = Split-Path -Parent $PSScriptRoot
    $gitExecutable = (Get-Command git -CommandType Application | Select-Object -First 1).Source
    $workflow = Get-Content -LiteralPath (Join-Path $repositoryRoot '.github/workflows/release.yml') -Raw
    # Both jobs share the version step through a YAML anchor. Put its text back where the alias is.
    $versionStep = [regex]::Match($workflow, '(?ms)^      - &update-version\r?\n(?<step>.*?)(?=^      - )').Groups['step'].Value
    $workflow = $workflow.Replace('      - *update-version', $versionStep)
    $testJob, $packageJob = $workflow -split '(?m)^  package:\r?$'
    function Get-RunBlocks([string]$Job) {
        [regex]::Matches($Job, '(?m)^        run: \|\r?\n(?<body>(?:          [^\r\n]*(?:\r?\n|$))+)') | ForEach-Object {
            [scriptblock]::Create(($_.Groups['body'].Value -replace '(?m)^          ', ''))
        }
    }
    $testBlocks = @(Get-RunBlocks $testJob)
    $packageBlocks = @(Get-RunBlocks $packageJob)
}

Describe 'Release workflow permissions' {
    It 'gives the test job read access only and no token' {
        $testJob | Should -Match '(?m)^      contents: read\r?$'
        $testJob | Should -Not -Match 'contents: write|github\.token|secrets\.'
        $packageJob | Should -Match '(?m)^      contents: write\r?$'
    }

    It 'runs both jobs only on master, and the package job only after passing tests' {
        foreach ($job in $testJob, $packageJob) {
            # The exact condition: always() or !cancelled() would also run the package job after failed tests.
            $job | Should -Match "(?m)^    if: github\.ref == 'refs/heads/master'\r?$"
            $job | Should -Match '(?m)^          persist-credentials: false\r?$'
            $job | Should -Not -Match 'continue-on-error'
        }
    }

    It 'passes only the commit SHA to the package job and runs no tests there' {
        $packageJob | Should -Match '(?m)^    needs: test\r?$'
        $testJob | Should -Match '(?m)^      - id: checkout\r?$'
        $testJob | Should -Match '(?m)^      commit: \$\{\{ steps\.checkout\.outputs\.commit \}\}\r?$'
        $packageJob | Should -Match '(?m)^      TESTED_COMMIT: \$\{\{ needs\.test\.outputs\.commit \}\}\r?$'
        $packageJob | Should -Match '(?m)^          ref: \$\{\{ needs\.test\.outputs\.commit \}\}\r?$'
        $packageJob | Should -Not -Match 'Run-Tests|download-artifact|actions/cache'
    }
}

Describe 'Release workflow version validation' {
    BeforeEach {
        $locationPushed = $false
        $originalTag = $env:RELEASE_TAG
        $checkoutPath = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $checkoutPath -Force | Out-Null
        $scriptPath = Join-Path $checkoutPath 'Win11Debloat.ps1'
        $originalSource = '$script:Version = "2026.08.24"'
        [IO.File]::WriteAllText($scriptPath, $originalSource)
        # Version validation needs no repository or external authentication.
        function git {}
        function gh {}
        Mock git { $global:LASTEXITCODE = 0 }
        Mock gh { $global:LASTEXITCODE = 0 }
        Push-Location $checkoutPath
        $locationPushed = $true
    }

    AfterEach {
        if ($locationPushed) { Pop-Location }
        $env:RELEASE_TAG = $originalTag
    }

    It 'rejects invalid release version <InvalidVersion> before changing the source or calling external tools' -ForEach @(
        @{ InvalidVersion = '2026.02.30-r2' }
        @{ InvalidVersion = '2026.10.23-r0' }
        @{ InvalidVersion = '2026.10.23-r' }
        @{ InvalidVersion = '2026.10.23-r2-extra' }
    ) {
        $env:RELEASE_TAG = $InvalidVersion
        { & $testBlocks[0] } | Should -Throw
        [IO.File]::ReadAllText($scriptPath) | Should -BeExactly $originalSource
        Should -Invoke git -Times 0 -Exactly
        Should -Invoke gh -Times 0 -Exactly
    }

    It 'accepts a single-digit revision and updates the source version' {
        $env:RELEASE_TAG = '2026.10.23-r2'
        & $testBlocks[0]
        [IO.File]::ReadAllText($scriptPath) | Should -BeExactly '$script:Version = "2026.10.23-r2"'
    }
}

Describe 'Release workflow version commit' {
    BeforeEach {
        $locationPushed = $false
        $originalTag = $env:RELEASE_TAG
        $originalSummary = $env:GITHUB_STEP_SUMMARY
        $originalToken = $env:GH_TOKEN
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $checkoutPath = Join-Path $testRoot 'checkout'
        $remotePath = Join-Path $testRoot 'origin.git'
        foreach ($directory in 'Scripts', 'Tools') {
            New-Item -ItemType Directory -Path (Join-Path $checkoutPath $directory) -Force | Out-Null
        }
        git init --bare --quiet $remotePath
        git init --quiet --initial-branch master $checkoutPath
        git -C $checkoutPath config user.name 'Release test'
        git -C $checkoutPath config user.email 'release-test@example.invalid'
        git -C $checkoutPath config commit.gpgsign false
        git -C $checkoutPath config tag.gpgsign false
        git -C $checkoutPath config core.autocrlf false
        [IO.File]::WriteAllText((Join-Path $checkoutPath 'Win11Debloat.ps1'), '$script:Version = "2026.08.24"')
        foreach ($name in 'Tools/Build-Release.ps1', 'Scripts/Get.ps1') {
            Copy-Item -LiteralPath (Join-Path $repositoryRoot $name) -Destination (Join-Path $checkoutPath $name)
        }
        [IO.File]::WriteAllText((Join-Path $checkoutPath 'Tools/Run-Tests.ps1'), @'
param([switch]$Bootstrap)
$text = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../Win11Debloat.ps1'))
if ($text -notmatch [regex]::Escape($env:RELEASE_TAG)) { throw 'Tests did not see the updated version.' }
'@)
        git -C $checkoutPath add .
        git -C $checkoutPath commit --quiet -m initial
        git -C $checkoutPath remote add origin $remotePath
        git -C $checkoutPath push --quiet origin master
        if ($LASTEXITCODE -ne 0) { throw 'Unable to prepare isolated Git fixture.' }
        $initialCommit = git -C $checkoutPath rev-parse HEAD
        $env:RELEASE_TAG = '2026.10.23'
        $env:GITHUB_STEP_SUMMARY = Join-Path $testRoot 'summary.txt'
        $originalTestedCommit = $env:TESTED_COMMIT
        $env:GH_TOKEN = $null
        $env:TESTED_COMMIT = $initialCommit
        $script:uploadedFiles = @()
        $script:gitAuthenticationConfigured = $false

        function git {
            if ($env:GH_TOKEN -and $args[0] -in 'ls-remote', 'push' -and -not $script:gitAuthenticationConfigured) {
                throw 'The package job must configure Git authentication before contacting the remote.'
            }
            & $gitExecutable @args
            $global:LASTEXITCODE = $LASTEXITCODE
        }

        # Real local Git commits/pushes; all GitHub operations stay inside this fixture.
        function gh {
            if (-not $env:GH_TOKEN) { throw 'The test job has no GH_TOKEN.' }
            $global:LASTEXITCODE = 0
            if ($args[0] -eq 'auth' -and $args[1] -eq 'setup-git') {
                $script:gitAuthenticationConfigured = $true
                return
            }
            if ($args[1] -eq 'create') { return }
            if ($args[1] -eq 'view') { return '{"isDraft":true}' }
            if ($args[1] -eq 'upload') {
                $script:uploadedFiles = @($args | Select-Object -Skip 3)
                foreach ($file in $script:uploadedFiles) {
                    if (-not (Test-Path -LiteralPath $file)) { throw "Missing upload: $file" }
                }
                return
            }
            throw 'Unexpected GitHub CLI operation.'
        }
        function curl.exe {
            $headerIndex = [array]::IndexOf($args, '--header')
            if ($headerIndex -lt 0 -or $args[$headerIndex + 1] -cne "Authorization: Bearer $env:GH_TOKEN") {
                throw 'The source download must authenticate with GH_TOKEN.'
            }
            $outputIndex = [array]::IndexOf($args, '--output') + 1
            $commit = ($args[-1] -split '/')[-1]
            git archive --format=zip --prefix=tagged-source/ -o $args[$outputIndex] $commit
            if ($LASTEXITCODE -ne 0) { throw 'Unable to prepare mock source download.' }
        }
        # Like the package job: a new detached checkout of the tested commit, with GH_TOKEN.
        function Enter-PackageJob {
            $packagePath = Join-Path $testRoot 'package'
            git clone --quiet --config core.autocrlf=false $remotePath $packagePath
            git -C $packagePath config commit.gpgsign false
            git -C $packagePath config tag.gpgsign false
            git -C $packagePath checkout --quiet --detach $env:TESTED_COMMIT
            if ($LASTEXITCODE -ne 0) { throw 'Unable to prepare the package checkout.' }
            Set-Location $packagePath
            $env:GH_TOKEN = 'release-workflow-test-token'
        }
        function Push-OtherCommit {
            git -C $checkoutPath commit --quiet --allow-empty -m 'Other change'
            git -C $checkoutPath push --quiet origin HEAD:refs/heads/master
            if ($LASTEXITCODE -ne 0) { throw 'Unable to move master.' }
            git -C $checkoutPath rev-parse HEAD
        }
        Push-Location $checkoutPath
        $locationPushed = $true
    }

    AfterEach {
        if ($locationPushed) { Pop-Location }
        $env:RELEASE_TAG = $originalTag
        $env:TESTED_COMMIT = $originalTestedCommit
        $env:GITHUB_STEP_SUMMARY = $originalSummary
        $env:GH_TOKEN = $originalToken
    }

    It 'commits and packages release version <ReleaseVersion> from the same tagged commit' -ForEach @(
        @{ ReleaseVersion = '2026.10.23' }
        @{ ReleaseVersion = '2026.10.23-r10' }
    ) {
        $env:RELEASE_TAG = $ReleaseVersion
        foreach ($block in $testBlocks) { & $block }
        Enter-PackageJob
        foreach ($block in $packageBlocks) { & $block }
        $releaseCommit = git rev-parse HEAD
        $releaseCommit | Should -Not -Be $initialCommit
        (git --git-dir $remotePath rev-parse refs/heads/master) | Should -Be $releaseCommit
        (git --git-dir $remotePath rev-parse "refs/tags/$env:RELEASE_TAG") | Should -Be $releaseCommit
        $versionPattern = '\$script:Version = "' + [regex]::Escape($ReleaseVersion) + '"'
        (git show HEAD:Win11Debloat.ps1) | Should -Match $versionPattern
        $script:uploadedFiles | Should -HaveCount 3
        $summaryBytes = [IO.File]::ReadAllBytes($env:GITHUB_STEP_SUMMARY)
        $summaryBytes[0] | Should -Be ([byte][char]'P')
        $summaryBytes | Should -Not -Contain 0
        $unpacked = Join-Path $testRoot 'unpacked'
        Expand-Archive -LiteralPath release-assets/Win11Debloat.zip -DestinationPath $unpacked
        [IO.File]::ReadAllText((Join-Path $unpacked "Win11Debloat-$ReleaseVersion/Win11Debloat.ps1")) |
            Should -Match $versionPattern
    }

    It 'does not commit or push a release when tests fail' {
        [IO.File]::WriteAllText((Join-Path $checkoutPath 'Tools/Run-Tests.ps1'), 'exit 1')
        { foreach ($block in $testBlocks) { & $block } } | Should -Throw '*Release tests failed*'
        (git --git-dir $remotePath rev-parse refs/heads/master) | Should -Be $initialCommit
        (git ls-remote --tags origin "refs/tags/$env:RELEASE_TAG") | Should -BeNullOrEmpty
    }

    It 'clears a stale native exit code before running successful tests' {
        & $testBlocks[0]
        $global:LASTEXITCODE = 7
        { & $testBlocks[1] } | Should -Not -Throw
        $LASTEXITCODE | Should -Be 0
    }

    It 'rejects an existing tag before modifying the source version' {
        git tag $env:RELEASE_TAG
        git push --quiet origin "refs/tags/$env:RELEASE_TAG"
        { & $testBlocks[0] } | Should -Throw '*tag already exists*'
        [IO.File]::ReadAllText((Join-Path $checkoutPath 'Win11Debloat.ps1')) | Should -Match '2026\.08\.24'
        Enter-PackageJob
        { foreach ($block in $packageBlocks) { & $block } } | Should -Throw '*tag already exists*'
        (git --git-dir $remotePath rev-parse refs/heads/master) | Should -Be $initialCommit
    }

    It 'rejects <Value> as the tested commit' -ForEach @(
        @{ Value = '' }
        @{ Value = 'master' }
        @{ Value = 'refs/pull/1/head' }
        @{ Value = '0123456789abcdef' }
    ) {
        $env:TESTED_COMMIT = $Value
        { & $packageBlocks[0] } | Should -Throw '*valid commit SHA*'
    }

    It 'stops before changing anything when master is not the tested commit' {
        $otherCommit = Push-OtherCommit
        Enter-PackageJob
        { foreach ($block in $packageBlocks) { & $block } } | Should -Throw '*not the tested commit*'
        (git --git-dir $remotePath rev-parse refs/heads/master) | Should -Be $otherCommit
        (git ls-remote --tags origin) | Should -BeNullOrEmpty
    }

    It 'pushes neither commit nor tag when master moves just before the push and the version is <ReleaseVersion>' -ForEach @(
        @{ ReleaseVersion = '2026.10.23' }
        # Already in the source, so there is no version commit
        @{ ReleaseVersion = '2026.08.24' }
    ) {
        $env:RELEASE_TAG = $ReleaseVersion
        Enter-PackageJob
        foreach ($block in $packageBlocks[0..2]) { & $block }
        $otherCommit = Push-OtherCommit
        { & $packageBlocks[3] } | Should -Throw '*Unable to push version commit and tag*'
        (git --git-dir $remotePath rev-parse refs/heads/master) | Should -Be $otherCommit
        (git ls-remote --tags origin) | Should -BeNullOrEmpty
    }
}
