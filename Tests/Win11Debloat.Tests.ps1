# Win11Debloat.ps1 is never run as a whole here. These tests build small scripts from selected statements of the real file, with
# every command that waits for input, starts a process or changes the system replaced by a stand-in.
BeforeAll {
    $repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $mainAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot 'Win11Debloat.ps1'), [ref]$null, [ref]$null)
    $statementTexts = @($mainAst.EndBlock.Statements | ForEach-Object { $_.Extent.Text })
    $paramBlock = "[CmdletBinding(SupportsShouldProcess)]`r`n" + $mainAst.ParamBlock.Extent.Text

    # Returns the top-level statements from the first match of From up to and including the next match of To
    function Get-MainScriptText([string]$From, [string]$To) {
        $first = 0..($statementTexts.Count - 1) | Where-Object { $statementTexts[$_] -match $From } | Select-Object -First 1
        $first | Should -Not -BeNullOrEmpty
        $last = $first..($statementTexts.Count - 1) | Where-Object { $statementTexts[$_] -match $To } | Select-Object -First 1
        $last | Should -Not -BeNullOrEmpty
        $statementTexts[$first..$last] -join "`r`n"
    }

    # Console keys cannot be mocked, so they are read through the Read-TestKey stand-in instead
    function Edit-KeyRead([string]$Text) { $Text.Replace('[System.Console]::ReadKey()', '(Read-TestKey)') }

    # Runs script text in this process. The stand-ins can see and fill $calls, because the script is called from here.
    function Invoke-ScriptText([string]$Text, [hashtable]$Arguments = @{}) {
        $path = Join-Path $TestDrive 'excerpt.ps1'
        [System.IO.File]::WriteAllText($path, $Text, [System.Text.Encoding]::Unicode)
        $calls = [System.Collections.Generic.List[string]]::new()
        $global:LASTEXITCODE = 0
        $ErrorActionPreference = 'Continue'
        $output = & $path @Arguments *>&1
        [PSCustomObject]@{ ExitCode = $global:LASTEXITCODE; Calls = $calls; Text = ($output | Out-String -Width 4096) }
    }

    $standIns = @'
function Clear-Host {}
function Stop-Transcript {}
function Read-TestKey { $calls.Add('key') }
# The limit stops a menu that would otherwise repeat forever
function Read-Host { param($Prompt) $calls.Add('read'); if ($calls.Count -gt 20) { throw 'Too many prompts' }; $answer }
'@
}

Describe 'Restricted language mode' {
    BeforeAll {
        # Runs the start of the script, up to and including the elevation question, in a real restricted runspace
        function Invoke-RestrictedStart([switch]$Silent) {
            $text = $paramBlock, 'function Read-Host { param($Prompt) Write-Warning "asked: $Prompt" }', (Get-MainScriptText '^' 'Restart as Administrator')
            $runspace = [runspacefactory]::CreateRunspace()
            $shell = [powershell]::Create()
            try {
                $runspace.Open()
                $runspace.SessionStateProxy.LanguageMode = 'ConstrainedLanguage'
                $shell.Runspace = $runspace
                $null = $shell.AddScript((Edit-KeyRead ($text -join "`r`n")))
                if ($Silent) { $null = $shell.AddParameter('Silent') }
                $null = $shell.Invoke()
                [PSCustomObject]@{ Errors = "$($shell.Streams.Error)"; Prompts = @($shell.Streams.Warning) }
            }
            finally {
                $shell.Dispose()
                $runspace.Dispose()
            }
        }
    }

    It 'explains the restriction instead of asking to restart as administrator' {
        $result = Invoke-RestrictedStart

        $result.Errors | Should -BeLike '*restricted by security policies*'
        $result.Prompts | Should -HaveCount 1
        "$($result.Prompts)" | Should -Not -BeLike '*Administrator*'
    }

    It 'does not prompt in a silent run' {
        $result = Invoke-RestrictedStart -Silent

        $result.Errors | Should -BeLike '*restricted by security policies*'
        $result.Prompts | Should -HaveCount 0
    }
}

Describe 'Restart as administrator' {
    BeforeAll {
        function Invoke-NotElevated([hashtable]$Arguments, $answer = 'y') {
            $text = $paramBlock, $standIns, @'
$isAdmin = $false
function Start-Process {
    param($FilePath, $ArgumentList, $Verb, [switch]$PassThru)
    $calls.Add("start $ArgumentList")
    if ($PassThru) { [PSCustomObject]@{ ExitCode = 2 } | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value { $calls.Add('wait') } -PassThru }
}
'@, (Get-MainScriptText 'Restart as Administrator' 'Restart as Administrator')
            Invoke-ScriptText ($text -join "`r`n") $Arguments
        }
    }

    It 'stops a silent run with an error and without a prompt' {
        $run = Invoke-NotElevated @{ Silent = $true }

        $run.ExitCode | Should -Be 1
        $run.Calls | Should -HaveCount 0
        $run.Text | Should -BeLike '*must be run as Administrator*'
    }

    It 'waits for the elevated process and returns its exit code' {
        $run = Invoke-NotElevated @{ DisableTelemetry = $true }

        $run.ExitCode | Should -Be 2
        $run.Calls | Should -HaveCount 3
        $run.Calls[0] | Should -Be 'read'
        $run.Calls[1] | Should -BeLike 'start *-DisableTelemetry'
        $run.Calls[2] | Should -Be 'wait'
    }

    It 'starts the elevated process without the profile' {
        $run = Invoke-NotElevated @{ DisableTelemetry = $true }

        $run.Calls[1] | Should -BeLike 'start -NoProfile *'
    }

    It 'passes on full paths and leaves other values alone' {
        Push-Location -LiteralPath $TestDrive
        try {
            $run = Invoke-NotElevated @{
                Config = '.\my [1].json'; LogPath = 'logs'; ReplaceStart = '..\a.bin'; ReplaceStartAllUsers = 'C:\Start\b.bin'; Apps = 'One.App'
            }
        }
        finally { Pop-Location }

        foreach ($expected in @(
            "-Config `"$(Join-Path $TestDrive 'my [1].json')`""
            "-LogPath `"$(Join-Path $TestDrive 'logs')`""
            "-ReplaceStart `"$(Join-Path (Split-Path $TestDrive) 'a.bin')`""
            '-ReplaceStartAllUsers "C:\Start\b.bin"'
            '-Apps "One.App"'
        )) { $run.Calls[1].Contains($expected) | Should -BeTrue -Because "$expected should be in $($run.Calls[1])" }
    }

    It 'does not turn -RemoveApps into an explicit app list' {
        $run = Invoke-NotElevated @{ RemoveApps = $true; Config = 'C:\config.json'; AppRemovalTarget = 'CurrentUser' }

        $run.Calls[1] | Should -BeLike '* -RemoveApps*'
        $run.Calls[1] | Should -BeLike '* -AppRemovalTarget "CurrentUser"*'
        $run.Calls[1] | Should -Not -BeLike '* -Apps *'
    }
}

Describe 'Log file' {
    BeforeAll {
        function Invoke-LogStart([string]$LogPath) {
            $text = @'
param([string]$LogPath)
$script:Version = '2026.01.02'
$script:LogsPath = 'C:\DefaultLogs'
$script:DefaultLogPath = 'C:\DefaultLogs\Win11Debloat.log'
function Start-Transcript { param($Path, $LiteralPath, [switch]$Append, [switch]$IncludeInvocationHeader, [switch]$Force) $calls.Add("log $Path$LiteralPath") }
'@, (Get-MainScriptText '^\$logFilePath =' '^Write-Host "Win11Debloat version')
            Invoke-ScriptText ($text -join "`r`n") @{ LogPath = $LogPath }
        }
    }

    It 'creates a missing folder, also when its name has brackets' {
        $folder = Join-Path $TestDrive 'new\logs [1]'

        $run = Invoke-LogStart $folder

        $run.Calls | Should -Be "log $folder\Win11Debloat.log"
        Test-Path -LiteralPath $folder -PathType Container | Should -BeTrue
    }

    It 'uses an existing drive root' {
        $root = [System.IO.Path]::GetPathRoot($TestDrive)

        $run = Invoke-LogStart $root

        $run.Calls | Should -Be "log ${root}Win11Debloat.log"
        $run.Text | Should -Not -BeLike '*Unable to use log folder*'
    }

    It 'warns and uses the default folder when the folder is <Case>' -ForEach @(
        @{ Case = 'on a missing drive'; Folder = 'NoSuchDrive:\logs' }
        @{ Case = 'a file'; Folder = '' }
        @{ Case = 'not a valid path'; Folder = 'C:\logs" -Silent' }
    ) {
        if (-not $Folder) {
            $Folder = Join-Path $TestDrive 'file.txt'
            Set-Content -LiteralPath $Folder -Value 'text'
        }

        $run = Invoke-LogStart $Folder

        $run.Calls | Should -Be 'log C:\DefaultLogs\Win11Debloat.log'
        $run.Text.Contains("Unable to use log folder '$Folder'") | Should -BeTrue
    }

    It 'logs the version' {
        (Invoke-LogStart '').Text | Should -BeLike '*Win11Debloat version 2026.01.02*'
    }
}

Describe 'Required files' {
    BeforeAll {
        function Invoke-FileCheck([string]$Folder, [switch]$Silent) {
            $paths = foreach ($name in @(
                'DefaultSettingsFilePath', 'AppsListFilePath', 'RegfilesPath', 'AssetsPath', 'AppSelectionSchema', 'ApplyChangesWindowSchema',
                'SharedStylesSchema', 'BubbleHintSchema', 'RestoreBackupWindowSchema', 'FeaturesFilePath', 'DefaultLanguagePath'
            )) { "`$script:$name = `$Folder" }
            $text = 'param([switch]$Silent, $Folder)', $standIns, ($paths -join "`r`n"), (Get-MainScriptText '^\$startupError =' '^if \(\$startupError\)')
            Invoke-ScriptText (Edit-KeyRead ($text -join "`r`n")).Replace('$PSScriptRoot', '$Folder') @{ Silent = $Silent; Folder = $Folder }
        }
    }

    It 'names the brackets in the folder as the problem' {
        $folder = Join-Path $TestDrive 'app [1]'
        New-Item -ItemType Directory -Path $folder | Out-Null

        $run = Invoke-FileCheck $folder

        $run.ExitCode | Should -Be 1
        $run.Text | Should -BeLike '*move it to another folder*'
        $run.Text | Should -Not -BeLike '*unable to find required files*'
        $run.Calls | Should -Be 'key'
    }

    It 'still reports missing files, without a prompt in a silent run' {
        $run = Invoke-FileCheck (Join-Path $TestDrive 'missing') -Silent

        $run.ExitCode | Should -Be 1
        $run.Text | Should -BeLike '*unable to find required files*'
        $run.Calls | Should -HaveCount 0
    }

    It 'continues when everything is found' {
        $run = Invoke-FileCheck $TestDrive

        $run.ExitCode | Should -Be 0
        $run.Calls | Should -HaveCount 0
    }
}

Describe 'Parameter handling and exit codes' {
    BeforeAll {
        $realFunctions = foreach ($file in @(
            'CLI\Wait-ForKeyPress', 'CLI\Show-CliMenuOptions', 'CLI\Show-CliLastUsedSettings', 'CLI\Show-CliDefaultModeAppRemovalOptions'
            'CLI\Show-CliDefaultModeOptions', 'CLI\Show-CliAppRemoval', 'CLI\Write-PendingChanges', 'Helpers\Get-TweakAppRemovalSummary', 'AppRemoval\Get-PrimaryAppId', 'CLI\Write-CliHeader', 'FileIO\Import-JsonFile'
            'Helpers\Add-Parameter', 'Helpers\Remove-FalseSwitchParameters', 'Helpers\Windows-BuildHelpers', 'Helpers\Get-UserName'
            'Helpers\Test-ConfigConsistency', 'Helpers\Import-ConfigToParams'
        )) {
            [System.IO.File]::ReadAllText((Join-Path $repoRoot "Scripts\$file.ps1"))
        }

        # From the WinGet check, everything after the function imports runs as it is in the real script
        $mainScript = Edit-KeyRead (@(
            $paramBlock
            $realFunctions
            $standIns
            @'
function Get-UserDirectory { param($userName) if ($userName -eq 'Missing') { throw 'Unable to find user directory path for user Missing' } }
function Get-Translation { param($Key, $Field, $Section, $FormatArgs) $Key }
function Get-AppRemovalFunction { param($appId) 'Remove-AppxApp' }
function Get-FriendlyTargetUserName { 'all users' }
function Get-TargetUserForAppRemoval { if ($behavior.UnknownAccount) { throw 'Unable to look up the account' } }
function Generate-AppsList { @('One.App') }
function Import-Settings { param($filePath, $expectedVersion) Add-Parameter 'DisableTelemetry' }
function Save-Settings {}
function Show-AppSelectionWindow { $false }
function Initialize-UiPreferences { param($Language) }
function Import-LanguageFile { param($LanguageCode) }
function Show-ConsoleWindow { $calls.Add('console') }
function Show-MainWindow { $calls.Add('gui'); if ($behavior.GuiFails) { throw 'No GUI' } }
function Invoke-RestartExplorer { $calls.Add('explorer') }
function Invoke-AllChanges {
    $calls.Add("apply $(@($script:Params.Keys | Where-Object { $script:ControlParams -notcontains $_ } | Sort-Object) -join ',')")
    Write-Host "removing '$($script:Params['Apps'])' for '$($script:Params['AppRemovalTarget'])'"
    if ($behavior.Throws) { throw 'Registry backup failed' }
    $script:FeatureFailures = [int]$behavior.FeatureFailures
    $script:AppRemovalFailures = [int]$behavior.AppRemovalFailures
    $script:AppRemovalVerificationUnavailable = [bool]$behavior.Unverified
    $script:CancelRequested = [bool]$behavior.Cancelled
    if ($behavior.Unsupported) { [void]$script:Params.Remove($behavior.Unsupported) }
}
$WinVersion = 26100
$script:ModernStandbySupported = $true
$script:WingetInstalled = -not $behavior.NoWinGet
$script:SavedSettingsFilePath = $savedSettingsPath
$script:Features = @{}
foreach ($id in 'DisableTelemetry', 'NewerTweak', 'RemoveGamingApps') { $script:Features[$id] = [PSCustomObject]@{ FeatureId = $id; MinVersion = $null; MaxVersion = $null } }
$script:Features.NewerTweak.MinVersion = 26200
'@
            Get-MainScriptText '^\$script:ControlParams =' '^\$script:ControlParams ='
            Get-MainScriptText '^if \(-not \$script:WingetInstalled' '^if \(-not \$script:WingetInstalled'
            Get-MainScriptText '^\$script:Params = \$PSBoundParameters' '^Wait-ForKeyPress$'
        ) -join "`r`n")

        function Invoke-Main([hashtable]$Arguments = @{}, [hashtable]$behavior = @{}, $answer = $null) {
            $savedSettingsPath = Join-Path $TestDrive 'LastUsedSettings.json'
            Invoke-ScriptText $mainScript $Arguments
        }

        function New-Config([string]$Tweaks, [string]$Deployment, [string]$Apps) {
            $path = Join-Path $TestDrive 'config.json'
            Set-Content -LiteralPath $path -Encoding UTF8 -Value ('{ "Version": "1.0", "Apps": [ ' + $Apps + ' ], "Tweaks": [ ' + $Tweaks + ' ], "Deployment": [ ' + $Deployment + ' ] }')
            $path
        }
        $telemetry = '{ "Name": "DisableTelemetry", "Value": true }'
        $newer = '{ "Name": "NewerTweak", "Value": true }'
    }

    Context 'Silent runs' {
        It 'exits with 1 without a prompt when only <Name> is passed' -ForEach @(
            @{ Name = '-CLI'; Arguments = @{ CLI = $true } }
            @{ Name = '-User'; Arguments = @{ User = 'bob' } }
            @{ Name = '-Sysprep'; Arguments = @{ Sysprep = $true } }
            @{ Name = '-AppRemovalTarget'; Arguments = @{ AppRemovalTarget = 'AllUsers' } }
            @{ Name = '-DisableClickToDo'; Arguments = @{ DisableClickToDo = $true } }
            @{ Name = '-Apps'; Arguments = @{ Apps = 'One.App' } }
        ) {
            $run = Invoke-Main ($Arguments + @{ Silent = $true })

            $run.ExitCode | Should -Be 1
            @($run.Calls) -notlike 'apply *' | Should -HaveCount 0
            $run.Text | Should -BeLike '*without making any changes*'
        }

        It 'does not pause for -Verbose or missing WinGet' {
            $run = Invoke-Main @{ Silent = $true; Verbose = $true; DisableTelemetry = $true } @{ NoWinGet = $true }

            $run.ExitCode | Should -Be 0
            $run.Calls | Should -Be 'apply DisableTelemetry', 'explorer'
        }

        It 'still opens the GUI for <Name>' -ForEach @(
            @{ Name = '-Silent alone'; Arguments = @{} }
            @{ Name = '-Silent with only another control parameter'; Arguments = @{ LogPath = 'C:\logs' } }
        ) {
            (Invoke-Main ($Arguments + @{ Silent = $true })).Calls | Should -Be 'gui'
        }

        It 'ignores a $Mode variable from the session' {
            $Mode = '1'

            $run = Invoke-Main @{ Config = (New-Config $telemetry ''); Silent = $true }

            $run.ExitCode | Should -Be 0
            $run.Calls | Should -Be 'apply DisableTelemetry', 'explorer'
        }

        It 'does not fall back to the menu when the GUI fails' {
            $run = Invoke-Main @{ Silent = $true } @{ GuiFails = $true }

            $run.ExitCode | Should -Be 1
            $run.Calls | Should -Be 'gui'
        }
    }

    Context 'Failing GUI' {
        It 'shows the console before it waits for a key' {
            $run = Invoke-Main @{} @{ GuiFails = $true } '2'

            $run.Calls | Should -Be 'gui', 'console', 'key', 'read', 'key'
            $run.Text | Should -BeLike '*No GUI*continue in CLI mode*'
        }

        It 'still continues in CLI mode when the console can not be restored' {
            . (Join-Path $repoRoot 'Scripts\CLI\Show-ConsoleWindow.ps1')
            Mock Add-Type { throw 'Compiler blocked' }

            { Show-ConsoleWindow } | Should -Not -Throw

            Should -Invoke Add-Type -Times 1 -Exactly
        }
    }

    Context 'Missing WinGet' {
        It 'only warns when the GUI opens' {
            $run = Invoke-Main @{} @{ NoWinGet = $true }

            $run.Calls | Should -Be 'gui'
            $run.Text | Should -BeLike '*WinGet is not installed*'
        }

        It 'asks for a key once when the run stays in the CLI' {
            $run = Invoke-Main @{ DisableTelemetry = $true } @{ NoWinGet = $true }

            $run.Calls | Should -Be 'key', 'apply DisableTelemetry', 'explorer', 'key'
            $run.Text | Should -BeLike '*WinGet is not installed*Press any key*'
        }
    }

    Context 'Exit codes' {
        It 'exits with <ExitCode> when <Case>' -ForEach @(
            @{ Case = 'everything succeeded'; Behavior = @{}; ExitCode = 0 }
            @{ Case = 'removals could not be verified'; Behavior = @{ Unverified = $true }; ExitCode = 0 }
            @{ Case = 'a feature failed'; Behavior = @{ FeatureFailures = 1 }; ExitCode = 2 }
            @{ Case = 'an app removal failed'; Behavior = @{ AppRemovalFailures = 1 }; ExitCode = 2 }
            @{ Case = 'the user cancelled'; Behavior = @{ Cancelled = $true }; ExitCode = 3 }
        ) {
            (Invoke-Main @{ DisableTelemetry = $true; Silent = $true } $Behavior).ExitCode | Should -Be $ExitCode
        }

        It 'exits with 1 and does not restart Explorer when nothing was left to apply (silent: <Silent>)' -ForEach @(@{ Silent = $false }, @{ Silent = $true }) {
            $run = Invoke-Main @{ DisableTelemetry = $true; Silent = $Silent } @{ Unsupported = 'DisableTelemetry' }

            $run.ExitCode | Should -Be 1
            $run.Calls | Should -Not -Contain 'explorer'
            $run.Text | Should -BeLike '*without making any changes*'
        }

        It 'exits with 0 when only a part of the changes could be applied' {
            (Invoke-Main @{ DisableTelemetry = $true; DisableWidgets = $true; Silent = $true } @{ Unsupported = 'DisableWidgets' }).ExitCode | Should -Be 0
        }

        It 'exits with 3 when the app selection in the menu is cancelled' {
            $run = Invoke-Main @{ CLI = $true } @{} '2'

            $run.ExitCode | Should -Be 3
            $run.Calls | Should -Be 'read', 'key'
            $run.Text | Should -BeLike '*Selection was cancelled*'
        }

        It 'shows an error that stops the changes and exits with 1' {
            $run = Invoke-Main @{ DisableTelemetry = $true } @{ Throws = $true }

            $run.ExitCode | Should -Be 1
            $run.Calls | Should -Be 'apply DisableTelemetry', 'key'
            $run.Text | Should -BeLike '*Registry backup failed*Press any key to exit*'
        }
    }

    Context 'Target user' {
        It 'refuses -User together with -Sysprep' {
            $run = Invoke-Main @{ User = 'bob'; Sysprep = $true; DisableTelemetry = $true; Silent = $true }

            $run.ExitCode | Should -Be 1
            $run.Calls | Should -HaveCount 0
            $run.Text | Should -BeLike '*-User and -Sysprep*'
        }

        It 'uses the command line instead of the user and scope in a config' {
            $config = New-Config $telemetry '{ "Name": "UserSelectionIndex", "Value": 1 }, { "Name": "OtherUsername", "Value": "Missing" }, { "Name": "AppRemovalScopeIndex", "Value": 0 }' '"One.App"'

            $run = Invoke-Main @{ User = 'bob'; AppRemovalTarget = 'bob'; Config = $config } @{} ''

            $run.ExitCode | Should -Be 0
            $run.Text | Should -BeLike "*Custom Mode*Using -User bob*instead of -User Missing*Using -AppRemovalTarget bob*instead of AllUsers*removing 'One.App' for 'bob'*"
        }

        It 'stops before any change when the account for the app removal can not be looked up' {
            $run = Invoke-Main @{ AppRemovalTarget = 'bob'; RemoveApps = $true; DisableTelemetry = $true; Silent = $true } @{ UnknownAccount = $true }

            $run.ExitCode | Should -Be 1
            $run.Calls | Should -HaveCount 0
            $run.Text | Should -BeLike '*Unable to look up the account*'
        }

        It 'checks that the user from a config exists' {
            $config = New-Config $telemetry '{ "Name": "UserSelectionIndex", "Value": 1 }, { "Name": "OtherUsername", "Value": "Missing" }'

            $run = Invoke-Main @{ Config = $config; Silent = $true }

            $run.ExitCode | Should -Be 1
            $run.Calls | Should -HaveCount 0
            $run.Text | Should -BeLike '*for user Missing*'
        }
    }

    Context 'User names with wildcard characters' {
        It 'refuses -<Parameter> <Name>' -ForEach @(
            foreach ($parameter in 'User', 'AppRemovalTarget') {
                foreach ($name in '*', ' * ', 'bo?', 'CONTOSO\*') { @{ Parameter = $parameter; Name = $name } }
            }
        ) {
            $run = Invoke-Main @{ $Parameter = $Name; RemoveApps = $true; DisableTelemetry = $true; Silent = $true }

            $run.ExitCode | Should -Be 1
            $run.Calls | Should -HaveCount 0
            $run.Text.Contains("The user name '$Name' for -$Parameter can not contain * or ?") | Should -BeTrue
        }

        It 'refuses the name in a config as <Case>' -ForEach @(
            @{ Case = 'target user'; Index = 1; Scope = 0; Parameter = 'User' }
            @{ Case = 'target user and app removal target'; Index = 1; Scope = 2; Parameter = 'User' }
        ) {
            $config = New-Config $telemetry ('{ "Name": "UserSelectionIndex", "Value": ' + $Index + ' }, { "Name": "OtherUsername", "Value": "*" }, { "Name": "AppRemovalScopeIndex", "Value": ' + $Scope + ' }') '"One.App"'

            $run = Invoke-Main @{ Config = $config; Silent = $true }

            $run.ExitCode | Should -Be 1
            $run.Calls | Should -HaveCount 0
            $run.Text.Contains("The user name '*' for -$Parameter can not contain * or ?") | Should -BeTrue
        }

        It 'accepts -AppRemovalTarget <_>' -ForEach 'AllUsers', 'CurrentUser', 'bob' {
            (Invoke-Main @{ AppRemovalTarget = $_; RemoveApps = $true; Silent = $true }).ExitCode | Should -Be 0
        }
    }

    Context 'Conflicting parameters' {
        It 'refuses -AppRemovalTarget CurrentUser with -User (apps: <RemoveApps>)' -ForEach @(@{ RemoveApps = $false }, @{ RemoveApps = $true }) {
            $run = Invoke-Main @{ User = 'bob'; AppRemovalTarget = 'CurrentUser'; RemoveApps = $RemoveApps; DisableTelemetry = $true; Silent = $true }

            $run.ExitCode | Should -Be 1
            $run.Calls | Should -HaveCount 0
            $run.Text | Should -BeLike "*changes target user 'bob'*'CurrentUser'*AllUsers or to the targeted user*"
        }

        It 'refuses -Sysprep with -AppRemovalTarget <Target>' -ForEach @(@{ Target = 'CurrentUser' }, @{ Target = 'bob' }) {
            $run = Invoke-Main @{ Sysprep = $true; AppRemovalTarget = $Target; RemoveApps = $true; Silent = $true }

            $run.ExitCode | Should -Be 1
            $run.Calls | Should -HaveCount 0
            $run.Text | Should -BeLike "*only be removed for all users in Sysprep mode*'$Target'*"
        }

        It 'accepts <Name> with -AppRemovalTarget <Target>' -ForEach @(
            @{ Name = '-User'; Arguments = @{ User = 'bob' }; Target = 'AllUsers' }
            @{ Name = '-User'; Arguments = @{ User = 'bob' }; Target = 'bob' }
            @{ Name = '-Sysprep'; Arguments = @{ Sysprep = $true }; Target = 'AllUsers' }
        ) {
            $run = Invoke-Main ($Arguments + @{ AppRemovalTarget = $Target; RemoveApps = $true; Silent = $true })

            $run.ExitCode | Should -Be 0
            $run.Text | Should -BeLike "*removing 'Default' for '$Target'*"
        }

        It 'needs -AppRemovalTarget AllUsers for -Sysprep with a config that removes apps for <Target>' -ForEach @(
            @{ Target = 'CurrentUser'; Index = 0; Scope = 1 }
            @{ Target = 'alice'; Index = 1; Scope = 2 }
        ) {
            $config = New-Config $telemetry ('{ "Name": "UserSelectionIndex", "Value": ' + $Index + ' }, { "Name": "OtherUsername", "Value": "alice" }, { "Name": "AppRemovalScopeIndex", "Value": ' + $Scope + ' }') '"One.App"'

            $refused = Invoke-Main @{ Sysprep = $true; Config = $config; Silent = $true }
            $accepted = Invoke-Main @{ Sysprep = $true; AppRemovalTarget = 'AllUsers'; Config = $config; Silent = $true }

            $refused.ExitCode | Should -Be 1
            $refused.Calls | Should -HaveCount 0
            $refused.Text | Should -BeLike "*Sysprep mode*'$Target'*Set -AppRemovalTarget to AllUsers*"
            $accepted.ExitCode | Should -Be 0
            $accepted.Text | Should -BeLike "*removing 'One.App' for 'AllUsers'*"
        }

        It 'refuses -Config with -<Preset>, also when the file is missing' -ForEach @(
            @{ Preset = 'RunDefaults' }, @{ Preset = 'RunDefaultsLite' }, @{ Preset = 'RunSavedSettings' }
        ) {
            foreach ($config in (New-Config $telemetry ''), (Join-Path $TestDrive 'missing.json')) {
                $run = Invoke-Main @{ Config = $config; $Preset = $true; Silent = $true }

                $run.ExitCode | Should -Be 1
                $run.Calls | Should -HaveCount 0
                $run.Text | Should -BeLike "*-Config parameter can not be used together with*-$Preset*"
            }
        }

        It 'refuses -Apps with a config that contains apps' {
            $run = Invoke-Main @{ RemoveApps = $true; Apps = 'Two.App'; Config = (New-Config $telemetry '' '"One.App"'); Silent = $true }

            $run.ExitCode | Should -Be 1
            $run.Calls | Should -HaveCount 0
            $run.Text | Should -BeLike '*-Apps can not be used*'
        }

        It 'refuses -AppRemovalTarget CurrentUser with a config for another user' {
            $config = New-Config $telemetry '{ "Name": "UserSelectionIndex", "Value": 1 }, { "Name": "OtherUsername", "Value": "alice" }' '"One.App"'

            $run = Invoke-Main @{ AppRemovalTarget = 'CurrentUser'; Config = $config; Silent = $true }

            $run.ExitCode | Should -Be 1
            $run.Calls | Should -HaveCount 0
            $run.Text | Should -BeLike "*changes target user 'alice'*'CurrentUser'*"
        }

        It 'limits RemoveGamingApps to the user in the config, and refuses it with -Sysprep' {
            $config = New-Config '{ "Name": "RemoveGamingApps", "Value": true }' '{ "Name": "UserSelectionIndex", "Value": 1 }, { "Name": "OtherUsername", "Value": "bob" }, { "Name": "AppRemovalScopeIndex", "Value": 2 }'

            $run = Invoke-Main @{ Config = $config; Silent = $true }
            $sysprep = Invoke-Main @{ Config = $config; Sysprep = $true; Silent = $true }

            $run.ExitCode | Should -Be 0
            $run.Text | Should -BeLike "*removing '' for 'bob'*"
            $sysprep.ExitCode | Should -Be 1
            $sysprep.Calls | Should -HaveCount 0
        }

        It 'removes <Expected> for -RemoveApps without -Apps and a config <Case>' -ForEach @(
            @{ Case = 'with apps'; Apps = '"One.App"'; Expected = 'One.App' }
            @{ Case = 'without apps'; Apps = ''; Expected = 'Default' }
        ) {
            $run = Invoke-Main @{ RemoveApps = $true; Config = (New-Config $telemetry '' $Apps); Silent = $true }

            $run.ExitCode | Should -Be 0
            $run.Text | Should -BeLike "*removing '$Expected' for ''*"
        }
    }

    Context 'Config with unsupported tweaks' {
        It 'names the skipped tweak and applies the rest' {
            $run = Invoke-Main @{ Config = (New-Config "$telemetry, $newer" ''); Silent = $true }

            $run.ExitCode | Should -Be 0
            $run.Calls | Should -Be 'apply DisableTelemetry', 'explorer'
            [regex]::Matches($run.Text, 'NewerTweak').Count | Should -Be 1
        }

        It 'shows the skipped tweak again after the header has cleared the screen' {
            $run = Invoke-Main @{ Config = (New-Config "$telemetry, $newer" '') } @{} ''

            $run.Calls | Should -Be 'read', 'apply DisableTelemetry', 'explorer', 'key'
            $run.Text | Should -BeLike '*Custom Mode*NewerTweak*will make the following changes*'
        }

        It 'exits before the confirmation when only deployment settings are left' {
            $run = Invoke-Main @{ Config = (New-Config $newer '{ "Name": "RestartExplorer", "Value": false }') }

            $run.ExitCode | Should -Be 1
            $run.Calls | Should -Be 'key'
            $run.Text | Should -BeLike '*NewerTweak*There are no changes to apply*'
            # Only the import warns about its own tweaks
            $run.Text | Should -Not -BeLike '*Skipping changes*'
        }

        It 'does not apply anything when only deployment settings are left' {
            $config = New-Config $newer '{ "Name": "RestartExplorer", "Value": false }'

            $run = Invoke-Main @{ Config = $config; Silent = $true }

            $run.ExitCode | Should -Be 1
            $run.Calls | Should -Be 'apply '
        }
    }

    Context 'Restore point, app list and Explorer' {
        It 'creates a restore point on its own without restarting Explorer (silent: <Silent>)' -ForEach @(
            @{ Silent = $false; Calls = @('apply CreateRestorePoint', 'key') }
            @{ Silent = $true; Calls = @('apply CreateRestorePoint') }
        ) {
            $run = Invoke-Main @{ CreateRestorePoint = $true; Silent = $Silent }

            $run.ExitCode | Should -Be 0
            $run.Calls | Should -Be $Calls
        }

        It 'warns that -Apps needs -RemoveApps' {
            $run = Invoke-Main @{ Apps = 'One.App' }

            $run.ExitCode | Should -Be 1
            $run.Calls | Should -Be 'apply Apps', 'key'
            $run.Text | Should -BeLike '*-Apps is ignored*-RemoveApps*without making any changes*'
        }

        It 'does not warn about -Apps together with -RemoveApps' {
            (Invoke-Main @{ Apps = 'One.App'; RemoveApps = $true; Silent = $true }).Text | Should -Not -BeLike '*-Apps is ignored*'
        }

        It 'does not restart Explorer when another user is targeted' {
            $run = Invoke-Main @{ User = 'bob'; DisableTelemetry = $true; Silent = $true }

            $run.Calls | Should -Be 'apply DisableTelemetry'
        }
    }
}

Describe 'Wait-ForKeyPress' {
    It 'shows the prompt when the caller discards the output, and exits from a try block without a transcript' {
        $text = $standIns, "function Stop-Transcript { throw 'The host is not currently transcribing.' }",
            [System.IO.File]::ReadAllText((Join-Path $repoRoot 'Scripts\CLI\Wait-ForKeyPress.ps1')),
            "try { Wait-ForKeyPress -ExitCode 1 | Out-Null } catch { 'exit was cancelled' }", "'still running'"

        $run = Invoke-ScriptText (Edit-KeyRead ($text -join "`r`n"))

        $run.ExitCode | Should -Be 1
        $run.Calls | Should -Be 'key'
        $run.Text | Should -BeLike '*Press any key to exit*'
        $run.Text | Should -Not -BeLike '*still running*'
    }
}
