Describe 'Run.bat launch commands' {
    BeforeAll {
        # Only runs the PowerShell commands from Run.bat, with a mocked Start-Process. Quoted variables such as the ones that an
        # older version pasted into the command are filled in here, as cmd.exe would do.
        $commands = @(
            [regex]::Matches((Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\Run.bat') -Raw), '-Command "([^"]+)"') |
                ForEach-Object { $_.Groups[1].Value }
        )
        function Expand-BatchVariable([string]$Command) {
            [regex]::Replace($Command, "%(\w+):'=''%", { param($match) [Environment]::GetEnvironmentVariable($match.Groups[1].Value).Replace("'", "''") })
        }
    }

    BeforeEach {
        $previousScriptPath = $env:SCRIPT_PATH
        $previousTerminalPath = $env:wtPath
        Mock Start-Process {}
    }

    AfterEach {
        $env:SCRIPT_PATH = $previousScriptPath
        $env:wtPath = $previousTerminalPath
    }

    It 'starts the script and Windows Terminal from a folder with <Name>' -ForEach @(
        @{ Name = 'a plain name'; Folder = 'C:\Tools\Win11Debloat\' }
        @{ Name = 'a straight apostrophe'; Folder = "C:\Jeff's files\" }
        @{ Name = 'a curly apostrophe'; Folder = "C:\Jeff$([char]0x2019)s files\" }
        @{ Name = 'a dollar sign and parentheses'; Folder = 'C:\$(files)\' }
    ) {
        $env:SCRIPT_PATH = "${Folder}Win11Debloat.ps1"
        $env:wtPath = "${Folder}wt.exe"
        $commands | Should -HaveCount 2

        foreach ($command in $commands) { & ([scriptblock]::Create((Expand-BatchVariable $command))) }

        Should -Invoke Start-Process -Times 2 -Exactly -ParameterFilter {
            "$ArgumentList".EndsWith("-NoProfile -ExecutionPolicy Bypass -File `"$env:SCRIPT_PATH`"") -and $Verb -eq 'RunAs'
        }
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -eq $env:wtPath }
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -eq 'PowerShell' }
    }
}
