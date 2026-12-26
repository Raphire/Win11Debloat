# List of known Windows telemetry-related scheduled tasks
<#
    .SYNOPSIS
    Returns the list of known Windows telemetry-related scheduled tasks.

    .DESCRIPTION
    Returns an array of hashtables, each with a Path and Name key, representing
    scheduled tasks that collect or report telemetry data on Windows.

    .EXAMPLE
    Get-TelemetryScheduledTasks
#>
function Get-TelemetryScheduledTasks {
    return @(
        @{ Path = "\Microsoft\Windows\Application Experience\"; Name = "Microsoft Compatibility Appraiser" },
        @{ Path = "\Microsoft\Windows\Application Experience\"; Name = "Microsoft Compatibility Appraiser Exp" },
        @{ Path = "\Microsoft\Windows\Application Experience\"; Name = "ProgramDataUpdater" },
        @{ Path = "\Microsoft\Windows\Application Experience\"; Name = "StartupAppTask" },
        @{ Path = "\Microsoft\Windows\Customer Experience Improvement Program\"; Name = "Consolidator" },
        @{ Path = "\Microsoft\Windows\Customer Experience Improvement Program\"; Name = "UsbCeip" },
        @{ Path = "\Microsoft\Windows\DiskDiagnostic\"; Name = "Microsoft-Windows-DiskDiagnosticDataCollector" },
        @{ Path = "\Microsoft\Windows\Autochk\"; Name = "Proxy" }
    )
}

<#
    .SYNOPSIS
    Disables or enables the known telemetry scheduled tasks and reports one line per task.

    .DESCRIPTION
    Looks up all scheduled tasks once, then changes only the telemetry tasks that exist and
    are not in the requested state yet. A task that fails does not stop the others. The lookup
    and the changes run as one background step, so cancelling has no effect once it has started.
    Supports -WhatIf to preview changes without applying them.

    .OUTPUTS
    System.Boolean. $false when the lookup or a change failed, or when the run was already cancelled; otherwise $true.
#>
function Set-TelemetryScheduledTaskState {
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Disable', 'Enable')]
        [string]$Action
    )

    if ($script:CancelRequested) { return $false }

    $tasks = @(Get-TelemetryScheduledTasks)
    $actionName = $Action.ToLowerInvariant()

    if ($script:Params.ContainsKey("WhatIf")) {
        foreach ($task in $tasks) {
            Write-Host "[WhatIf] $Action Scheduled Task: $($task.Path)$($task.Name)" -ForegroundColor Cyan
        }
        return $true
    }

    try {
        $results = Invoke-NonBlocking -ScriptBlock {
            param($tasks, $action)

            $results = @{}
            try {
                Import-Module ScheduledTasks -ErrorAction Stop

                # Windows goes through all tasks on every lookup, also when filtering by path or name,
                # so one lookup of everything takes no longer than looking up a single task.
                $states = @{}
                foreach ($found in Get-ScheduledTask -ErrorAction Stop) {
                    $states["$($found.TaskPath)$($found.TaskName)"] = $found.State
                }
            }
            catch {
                foreach ($task in $tasks) {
                    $results["$($task.Path)$($task.Name)"] = @{ Status = 'Error'; Error = $_.Exception.Message }
                }
                return $results
            }

            foreach ($task in $tasks) {
                $fullName = "$($task.Path)$($task.Name)"
                if (-not $states.ContainsKey($fullName)) {
                    $results[$fullName] = @{ Status = 'NotFound' }
                    continue
                }
                if (($states[$fullName] -eq 'Disabled') -eq ($action -eq 'Disable')) {
                    $results[$fullName] = @{ Status = 'Unchanged' }
                    continue
                }

                try {
                    if ($action -eq 'Disable') {
                        Disable-ScheduledTask -TaskPath $task.Path -TaskName $task.Name -ErrorAction Stop | Out-Null
                    }
                    else {
                        Enable-ScheduledTask -TaskPath $task.Path -TaskName $task.Name -ErrorAction Stop | Out-Null
                    }
                    $results[$fullName] = @{ Status = 'Changed' }
                }
                catch {
                    $results[$fullName] = @{ Status = 'Error'; Error = $_.Exception.Message }
                }
            }
            return $results
        } -ArgumentList @($tasks, $Action)
    }
    catch {
        foreach ($task in $tasks) {
            Write-Warning "Failed to $actionName Scheduled Task: $($task.Path)$($task.Name) - $($_.Exception.Message)"
        }
        return $false
    }

    $success = $true
    foreach ($task in $tasks) {
        $fullName = "$($task.Path)$($task.Name)"
        $result = if ($results) { $results[$fullName] }

        switch ($result.Status) {
            'Changed'   { Write-Host "${Action}d Scheduled Task: $fullName" }
            'Unchanged' { Write-Host "Scheduled Task $fullName is already ${actionName}d" -ForegroundColor DarkGray }
            'NotFound'  { Write-Host "Scheduled Task $fullName not found" -ForegroundColor DarkGray }
            'Error'     { Write-Host "Failed to $actionName Scheduled Task: $fullName - $($result.Error)" -ForegroundColor Yellow; $success = $false }
            default     { Write-Warning "Unable to determine whether Scheduled Task $fullName was ${actionName}d."; $success = $false }
        }
    }

    return $success
}

<#
    .SYNOPSIS
    Disables the known telemetry scheduled tasks. See Set-TelemetryScheduledTaskState.
#>
function Disable-TelemetryScheduledTasks {
    Write-Host "> Disabling telemetry scheduled tasks..."
    return Set-TelemetryScheduledTaskState -Action 'Disable'
}

<#
    .SYNOPSIS
    Enables the known telemetry scheduled tasks. See Set-TelemetryScheduledTaskState.
#>
function Enable-TelemetryScheduledTasks {
    Write-Host "> Enabling telemetry scheduled tasks..."
    return Set-TelemetryScheduledTaskState -Action 'Enable'
}
