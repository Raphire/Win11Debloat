<#
    .SYNOPSIS
    Enables a Windows optional feature and pipes its output to the console.

    .OUTPUTS
    System.Boolean. $true when enabling succeeds or is previewed; otherwise $false.
#>
function Enable-WindowsFeature {
    param (
        [string]$FeatureName
    )

    if ($script:Params.ContainsKey("WhatIf")) {
        Write-Host "[WhatIf] Enable Windows feature: $FeatureName" -ForegroundColor Cyan
        return $true
    }

    try {
        $result = Invoke-NonBlocking -ScriptBlock {
            param($name)
            try {
                $output = Enable-WindowsOptionalFeature -Online -FeatureName $name -All -NoRestart -ErrorAction Stop
                return [PSCustomObject]@{
                    Success = $true
                    Output = if ($output) { ($output | Out-String).Trim() } else { $null }
                    Error = $null
                }
            }
            catch {
                return [PSCustomObject]@{
                    Success = $false
                    Output = $null
                    Error = $_.Exception.Message
                }
            }
        } -ArgumentList $FeatureName
    }
    catch {
        Write-Warning "Failed to enable Windows feature '$FeatureName': $($_.Exception.Message)"
        return $false
    }

    if (-not $result -or -not $result.Success) {
        $details = if ($result -and $result.Error) { ": $($result.Error)" } else { '' }
        Write-Warning "Failed to enable Windows feature '$FeatureName'$details"
        return $false
    }

    if ($result.Output) { Write-Host $result.Output }
    return $true
}

<#
    .SYNOPSIS
    Disables a Windows optional feature and pipes its output to the console.

    .OUTPUTS
    System.Boolean. $true when disabling succeeds or is previewed; otherwise $false.
#>
function Disable-WindowsFeature {
    param (
        [string]$FeatureName
    )

    if ($script:Params.ContainsKey("WhatIf")) {
        Write-Host "[WhatIf] Disable Windows feature: $FeatureName" -ForegroundColor Cyan
        return $true
    }

    try {
        $result = Invoke-NonBlocking -ScriptBlock {
            param($name)
            try {
                $output = Disable-WindowsOptionalFeature -Online -FeatureName $name -NoRestart -ErrorAction Stop
                return [PSCustomObject]@{
                    Success = $true
                    Output = if ($output) { ($output | Out-String).Trim() } else { $null }
                    Error = $null
                }
            }
            catch {
                return [PSCustomObject]@{
                    Success = $false
                    Output = $null
                    Error = $_.Exception.Message
                }
            }
        } -ArgumentList $FeatureName
    }
    catch {
        Write-Warning "Failed to disable Windows feature '$FeatureName': $($_.Exception.Message)"
        return $false
    }

    if (-not $result -or -not $result.Success) {
        $details = if ($result -and $result.Error) { ": $($result.Error)" } else { '' }
        Write-Warning "Failed to disable Windows feature '$FeatureName'$details"
        return $false
    }

    if ($result.Output) { Write-Host $result.Output }
    return $true
}

function Test-WindowsOptionalFeatureEnabled {
    param (
        [Parameter(Mandatory)]
        [string]$FeatureName
    )

    try {
        $feature = Get-WindowsOptionalFeature -Online -FeatureName $FeatureName -ErrorAction Stop
    }
    catch {
        return $false
    }

    return ($feature.State -eq 'Enabled')
}

<#
    .SYNOPSIS
    Reports whether each of several Windows optional features is enabled.

    .DESCRIPTION
    Uses the same rule as Test-WindowsOptionalFeatureEnabled: only DISM's 'Enabled' state
    counts, and a failed query counts as not enabled.

    Each DISM query opens its own servicing session (about 0.7 s), so the states are first
    read with one Win32_OptionalFeature query (under 1 s for all features). That class has no
    pending states: a feature awaiting a reboot to finish enabling (DISM 'EnablePending')
    reports as enabled there. Such states only exist while component servicing has a reboot
    pending, so WMI is used only when neither the RebootPending nor the PackagesPending key
    exists, both before and after the WMI query. Any feature WMI cannot answer for, or every
    feature when a reboot is pending, is queried through DISM by name. Named DISM queries are
    far faster than enumerating every feature of the online image.

    Start-TweakStateProbe runs this function's body in a fresh runspace, so it must stay
    self-contained: call only built-in cmdlets, never other Win11Debloat functions.

    .PARAMETER FeatureNames
    The optional feature names to look up.

    .OUTPUTS
    System.Collections.Hashtable. Each requested feature name mapped to $true when enabled.
#>
function Get-WindowsOptionalFeatureEnabledStates {
    param (
        [Parameter(Mandatory)]
        [string[]]$FeatureNames
    )

    $states = @{}

    $servicingKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing'
    $testRebootPending = {
        (Test-Path -LiteralPath "$servicingKey\RebootPending") -or (Test-Path -LiteralPath "$servicingKey\PackagesPending")
    }

    if (-not (& $testRebootPending)) {
        try {
            $filter = ($FeatureNames | ForEach-Object { "Name='$($_ -replace "'", "''")'" }) -join ' OR '
            foreach ($feature in @(Get-CimInstance -ClassName Win32_OptionalFeature -Filter $filter -ErrorAction Stop)) {
                # InstallState: 1 Enabled, 2 Disabled, 3 Absent; anything else is left to DISM.
                $installState = [int]$feature.InstallState
                if ($installState -in 1, 2, 3) {
                    $states[[string]$feature.Name] = ($installState -eq 1)
                }
            }
        }
        catch {
            $states = @{}
        }

        # A servicing operation that finished during the WMI query may have left a pending
        # state WMI reports as enabled, so trust WMI only if no reboot became pending meanwhile.
        if (& $testRebootPending) { $states = @{} }
    }

    foreach ($name in $FeatureNames) {
        if ($states.ContainsKey($name)) { continue }

        try {
            $states[$name] = ((Get-WindowsOptionalFeature -Online -FeatureName $name -ErrorAction Stop).State -eq 'Enabled')
        }
        catch {
            $states[$name] = $false
        }
    }

    return $states
}
