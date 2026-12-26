BeforeAll {
    function Invoke-NonBlocking { param($ScriptBlock, $ArgumentList) }

    . (Join-Path $PSScriptRoot '..\Scripts\Features\Telemetry-ScheduledTasks.ps1')
}

Describe 'Get-TelemetryScheduledTasks' {
    It 'returns the expected telemetry task catalog' {
        $tasks = @(Get-TelemetryScheduledTasks)

        $tasks.Count | Should -Be 8
        @($tasks | ForEach-Object { "$($_.Path)|$($_.Name)" }) | Should -Be @(
            '\Microsoft\Windows\Application Experience\|Microsoft Compatibility Appraiser'
            '\Microsoft\Windows\Application Experience\|Microsoft Compatibility Appraiser Exp'
            '\Microsoft\Windows\Application Experience\|ProgramDataUpdater'
            '\Microsoft\Windows\Application Experience\|StartupAppTask'
            '\Microsoft\Windows\Customer Experience Improvement Program\|Consolidator'
            '\Microsoft\Windows\Customer Experience Improvement Program\|UsbCeip'
            '\Microsoft\Windows\DiskDiagnostic\|Microsoft-Windows-DiskDiagnosticDataCollector'
            '\Microsoft\Windows\Autochk\|Proxy'
        )
    }
}

Describe '<Action>-TelemetryScheduledTasks' -ForEach @(
    @{ Action = 'Disable'; OtherAction = 'Enable'; ChangeFrom = 'Ready'; AlreadyIn = 'Disabled' }
    @{ Action = 'Enable'; OtherAction = 'Disable'; ChangeFrom = 'Disabled'; AlreadyIn = 'Ready' }
) {
    BeforeEach {
        $script:Params = @{}
        $script:CancelRequested = $false
        $script:folder = '\Microsoft\Windows\Test\'
        $script:installedTasks = @(
            [PSCustomObject]@{ TaskPath = $script:folder; TaskName = 'First'; State = $ChangeFrom }
            [PSCustomObject]@{ TaskPath = $script:folder; TaskName = 'Second'; State = $ChangeFrom }
            [PSCustomObject]@{ TaskPath = $script:folder; TaskName = 'Unrelated'; State = $ChangeFrom }
            [PSCustomObject]@{ TaskPath = '\Other\'; TaskName = 'First'; State = $ChangeFrom }
        )
        Mock Get-TelemetryScheduledTasks {
            @(
                @{ Path = $script:folder; Name = 'First' }
                @{ Path = $script:folder; Name = 'Second' }
            )
        }
        # Run the script block directly, so the tests cover the lookup, the changes and the report together
        Mock Invoke-NonBlocking { param($ScriptBlock, $ArgumentList) & $ScriptBlock @ArgumentList }
        Mock Import-Module {}
        Mock Get-ScheduledTask { $script:installedTasks }
        Mock Disable-ScheduledTask { 'cmdlet output' }
        Mock Enable-ScheduledTask { 'cmdlet output' }
        Mock Write-Host {}
        Mock Write-Warning {}
    }

    # Compare with -Be, because -BeTrue also accepts extra output next to the return value
    It 'changes only the listed tasks, with one background call and one lookup' {
        & "$Action-TelemetryScheduledTasks" | Should -Be $true

        Should -Invoke Invoke-NonBlocking -Times 1 -Exactly
        Should -Invoke Get-ScheduledTask -Times 1 -Exactly
        Should -Invoke Get-ScheduledTask -Times 1 -Exactly -ParameterFilter { -not $TaskPath -and -not $TaskName }
        Should -Invoke "$Action-ScheduledTask" -Times 2 -Exactly
        Should -Invoke "$OtherAction-ScheduledTask" -Times 0 -Exactly
        foreach ($name in 'First', 'Second') {
            Should -Invoke "$Action-ScheduledTask" -Times 1 -Exactly -ParameterFilter { $TaskPath -eq $script:folder -and $TaskName -eq $name }
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq "${Action}d Scheduled Task: $script:folder$name" }
        }
    }

    It 'does nothing after cancellation' {
        $script:CancelRequested = $true

        & "$Action-TelemetryScheduledTasks" | Should -Be $false

        Should -Invoke Invoke-NonBlocking -Times 0 -Exactly
    }

    It 'finishes and reports every task when cancelled during the step' {
        Mock Invoke-NonBlocking {
            param($ScriptBlock, $ArgumentList)
            $script:CancelRequested = $true
            & $ScriptBlock @ArgumentList
        }

        & "$Action-TelemetryScheduledTasks" | Should -Be $true

        Should -Invoke "$Action-ScheduledTask" -Times 2 -Exactly
        Should -Invoke Write-Host -Times 2 -Exactly -ParameterFilter { $Object -like "${Action}d Scheduled Task: $script:folder*" }
    }

    It 'only shows the tasks in WhatIf mode' {
        $script:Params = @{ WhatIf = $true }

        & "$Action-TelemetryScheduledTasks" | Should -Be $true

        Should -Invoke Invoke-NonBlocking -Times 0 -Exactly
        Should -Invoke Write-Host -Times 2 -Exactly -ParameterFilter { $Object -like "?WhatIf? $Action Scheduled Task: $script:folder*" }
    }

    It 'leaves a task alone that is already in the requested state' {
        $script:installedTasks[0].State = $AlreadyIn

        & "$Action-TelemetryScheduledTasks" | Should -Be $true

        Should -Invoke "$Action-ScheduledTask" -Times 1 -Exactly
        Should -Invoke "$Action-ScheduledTask" -Times 1 -Exactly -ParameterFilter { $TaskName -eq 'Second' }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq "Scheduled Task ${script:folder}First is already ${Action}d" }
    }

    It 'reports a missing task as not found, not as a failure' {
        $script:installedTasks = @($script:installedTasks | Select-Object -Skip 1)

        & "$Action-TelemetryScheduledTasks" | Should -Be $true

        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq "Scheduled Task ${script:folder}First not found" }
        Should -Invoke "$Action-ScheduledTask" -Times 1 -Exactly
        Should -Invoke "$Action-ScheduledTask" -Times 1 -Exactly -ParameterFilter { $TaskName -eq 'Second' }
    }

    It 'continues with the other tasks when one fails, and returns false' {
        Mock "$Action-ScheduledTask" { Write-Error 'access denied' } -ParameterFilter { $TaskName -eq 'First' }

        & "$Action-TelemetryScheduledTasks" | Should -Be $false

        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq "Failed to $Action Scheduled Task: ${script:folder}First - access denied" }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq "${Action}d Scheduled Task: ${script:folder}Second" }
    }

    # A missing command also has the category ObjectNotFound, so it must not be read as a missing task
    It 'reports every task as failed, never as not found, when <Case>' -ForEach @(
        @{ Case = 'the lookup fails'; Command = 'Get-ScheduledTask'; Reason = 'scheduler unavailable'; ExceptionType = [System.InvalidOperationException] }
        @{ Case = 'the module cannot load'; Command = 'Import-Module'; Reason = 'module unavailable'; ExceptionType = [System.IO.FileNotFoundException] }
        @{ Case = 'the lookup command is missing'; Command = 'Get-ScheduledTask'; Reason = 'command unavailable'; ExceptionType = [System.Management.Automation.CommandNotFoundException] }
    ) {
        $script:lookupError = [System.Management.Automation.ErrorRecord]::new($ExceptionType::new($Reason), 'LookupFailed', 'ObjectNotFound', $null)
        Mock $Command { throw $script:lookupError }

        & "$Action-TelemetryScheduledTasks" | Should -Be $false

        Should -Invoke Write-Host -Times 2 -Exactly -ParameterFilter { $Object -like "Failed to $Action Scheduled Task: $script:folder* - $Reason" }
        Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -like '*not found*' }
        Should -Invoke "$Action-ScheduledTask" -Times 0 -Exactly
    }

    It 'reports every task as failed when the lookup stops halfway' {
        Mock Get-ScheduledTask {
            $script:installedTasks[0]
            Write-Error 'lookup interrupted'
        }

        & "$Action-TelemetryScheduledTasks" | Should -Be $false

        Should -Invoke Write-Host -Times 2 -Exactly -ParameterFilter { $Object -like "Failed to $Action Scheduled Task: $script:folder* - lookup interrupted" }
        Should -Invoke "$Action-ScheduledTask" -Times 0 -Exactly
    }

    It 'warns for every task and returns false when the background call throws' {
        Mock Invoke-NonBlocking { throw 'runspace unavailable' }

        & "$Action-TelemetryScheduledTasks" | Should -Be $false

        Should -Invoke Write-Warning -Times 2 -Exactly -ParameterFilter { $Message -match 'runspace unavailable' }
    }

    It 'warns for every task and returns false when the background call returns nothing' {
        Mock Invoke-NonBlocking { $null }

        & "$Action-TelemetryScheduledTasks" | Should -Be $false

        Should -Invoke Write-Warning -Times 2 -Exactly
    }

    It 'reads the results of a separate runspace, as used by the GUI' {
        $script:runspaceSetup = "`$state = '$AlreadyIn'" + {
            function Import-Module {}
            function Get-ScheduledTask { [PSCustomObject]@{ TaskPath = '\Microsoft\Windows\Test\'; TaskName = 'First'; State = $state } }
            function Disable-ScheduledTask { throw 'must not run' }
            function Enable-ScheduledTask { throw 'must not run' }
        }.ToString()
        Mock Invoke-NonBlocking {
            param($ScriptBlock, $ArgumentList)
            $ps = [powershell]::Create()
            try {
                $null = $ps.AddScript($script:runspaceSetup).AddStatement().AddScript($ScriptBlock.ToString())
                foreach ($argument in $ArgumentList) { $null = $ps.AddArgument($argument) }
                $ps.Invoke()[0]
            }
            finally { $ps.Dispose() }
        }

        & "$Action-TelemetryScheduledTasks" | Should -Be $true

        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '*First is already*' }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '*Second not found' }
    }
}
