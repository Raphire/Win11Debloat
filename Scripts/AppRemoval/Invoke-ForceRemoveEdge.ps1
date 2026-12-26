<#
    .SYNOPSIS
        Forcefully uninstalls Microsoft Edge and removes its leftover shortcuts and autostart entries.

    .OUTPUTS
        System.Boolean. $true when Edge is uninstalled and leftover shortcuts and autostart entries are removed; otherwise $false.
        Failing to remove the temporary uninstall state (stub and AllowUninstall value) only produces a warning.
#>
function Invoke-ForceRemoveEdge {
    if ($script:Params.ContainsKey("WhatIf")) {
        Write-Host "[WhatIf] Forcefully uninstall Microsoft Edge" -ForegroundColor Cyan
        return $true
    }

    $edgeUpdateKeyPath = 'SOFTWARE\Microsoft\EdgeUpdateDev'
    $edgeStub = "$env:SystemRoot\SystemApps\Microsoft.MicrosoftEdge_8wekyb3d8bbwe"
    $edgeStubExe = "$edgeStub\MicrosoftEdge.exe"

    # Only temporary state created by this run is cleaned up afterwards
    $createdEdgeUpdateKey = $false
    $createdAllowUninstall = $false
    $createdEdgeStub = $false
    $createdEdgeStubExe = $false

    try {
        Write-Host "> Forcefully uninstalling Microsoft Edge..."

        $hklm = Get-EdgeRegistryRoot
        $edgeUpdateKey = $hklm.OpenSubKey($edgeUpdateKeyPath, $true)
        if ($null -eq $edgeUpdateKey) {
            $edgeUpdateKey = $hklm.CreateSubKey($edgeUpdateKeyPath)
            $createdEdgeUpdateKey = $true
        }
        if ($null -eq $edgeUpdateKey.GetValue('AllowUninstall')) {
            $edgeUpdateKey.SetValue('AllowUninstall', '')
            $createdAllowUninstall = $true
        }

        # Create stub (This somehow allows uninstalling Edge)
        if (-not (Test-Path -Path $edgeStub)) {
            # No -Force: fail instead of claiming (and later deleting) a directory that already exists
            New-Item $edgeStub -ItemType Directory -ErrorAction Stop | Out-Null
            $createdEdgeStub = $true
        }
        if (-not (Test-Path -Path $edgeStubExe)) {
            New-Item $edgeStubExe -ItemType File -ErrorAction Stop | Out-Null
            $createdEdgeStubExe = $true
        }

        # Remove edge
        $uninstallRegKey = $hklm.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge')
        if ($null -eq $uninstallRegKey) {
            Write-Host "Unable to forcefully uninstall Microsoft Edge, uninstaller could not be found" -ForegroundColor Red
            return $false
        }

        Write-Host "Running uninstaller..."
        $uninstallString = $uninstallRegKey.GetValue('UninstallString') + ' --force-uninstall'
        $exitCode = Invoke-NonBlocking -ScriptBlock {
            param($cmd)
            $process = Start-Process cmd.exe "/c $cmd" -WindowStyle Hidden -Wait -PassThru
            return $process.ExitCode
        } -ArgumentList $uninstallString

        if (-not (Test-ChromiumUninstallSuccess $exitCode)) {
            Write-Warning "Microsoft Edge uninstaller failed with exit code $exitCode."
            return $false
        }

        Write-Host "Removing leftover files..."
        $cleanupSucceeded = $true

        $edgePaths = @(
            "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk",
            "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\Microsoft Edge.lnk",
            "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar\Microsoft Edge.lnk",
            "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar\Tombstones\Microsoft Edge.lnk",
            "$env:PUBLIC\Desktop\Microsoft Edge.lnk",
            "$env:USERPROFILE\Desktop\Microsoft Edge.lnk"
        )

        foreach ($path in $edgePaths) {
            if (Test-Path -Path $path) {
                try {
                    Remove-Item -Path $path -Force -Recurse -ErrorAction Stop
                    Write-Host "  Removed $path" -ForegroundColor DarkGray
                }
                catch {
                    Write-Warning "Failed to remove Edge leftover '$path': $($_.Exception.Message)"
                    $cleanupSucceeded = $false
                }
            }
        }

        Write-Host "Cleaning up registry..."
        $registryCleanupSucceeded = $true

        # Remove MS Edge from autostart. The auto-launch value name ends with a hash that differs for each profile.
        # Missing values are already-clean state, while failures to inspect or remove an existing value are reported.
        $autostartValues = @(
            @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; Name = 'MicrosoftEdgeAutoLaunch_*' },
            @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; Name = 'Microsoft Edge Update' },
            @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; Name = 'MicrosoftEdgeAutoLaunch_*' },
            @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; Name = 'Microsoft Edge Update' }
        )
        foreach ($autostartValue in $autostartValues) {
            if (-not (Remove-EdgeAutostartValue -Path $autostartValue.Path -Name $autostartValue.Name)) {
                $registryCleanupSucceeded = $false
            }
        }

        if (-not $cleanupSucceeded -or -not $registryCleanupSucceeded) {
            Write-Warning "Microsoft Edge was uninstalled, but some leftover files or autostart entries could not be removed."
            return $false
        }

        Write-Host "Microsoft Edge was uninstalled"
        return $true
    }
    catch {
        Write-Warning "Failed to forcefully uninstall Microsoft Edge: $($_.Exception.Message)"
        return $false
    }
    finally {
        # Cleanup warnings use -WarningAction Continue, so a caller's $WarningPreference = 'Stop' cannot abort the remaining cleanup
        $stubPath = if ($createdEdgeStub) { $edgeStub } elseif ($createdEdgeStubExe) { $edgeStubExe }
        if ($stubPath) {
            try {
                Remove-Item -Path $stubPath -Force -Recurse -ErrorAction Stop
            }
            catch {
                Write-Warning "Failed to remove temporary Edge stub '$stubPath': $($_.Exception.Message)" -WarningAction Continue
            }
        }

        try {
            if ($createdAllowUninstall) { $edgeUpdateKey.DeleteValue('AllowUninstall', $false) }
            if ($createdEdgeUpdateKey -and $edgeUpdateKey.ValueCount -eq 0 -and $edgeUpdateKey.SubKeyCount -eq 0) {
                $edgeUpdateKey.Dispose()
                $hklm.DeleteSubKey($edgeUpdateKeyPath, $false)
            }
        }
        catch {
            Write-Warning "Failed to remove temporary registry entry 'HKLM\$edgeUpdateKeyPath': $($_.Exception.Message)" -WarningAction Continue
        }

        if ($edgeUpdateKey) { $edgeUpdateKey.Dispose() }
        if ($uninstallRegKey) { $uninstallRegKey.Dispose() }
        if ($hklm) { $hklm.Dispose() }
    }
}

<#
    .SYNOPSIS
        Opens the 32-bit HKLM registry view that the Edge uninstaller uses.

    .OUTPUTS
        Microsoft.Win32.RegistryKey. The caller is responsible for disposing it.
#>
function Get-EdgeRegistryRoot {
    return [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry32)
}

<#
    .SYNOPSIS
        Removes the Edge autostart registry values that match a name, when there are any.

    .PARAMETER Path
        The registry key that contains the values.

    .PARAMETER Name
        The value name, which can contain wildcards.

    .OUTPUTS
        System.Boolean. $true when no matching value is left; $false when inspection or removal fails.
#>
function Remove-EdgeAutostartValue {
    param(
        [Parameter(Mandatory)]
        [string]$Path,
        [Parameter(Mandatory)]
        [string]$Name
    )

    try {
        $properties = Get-ItemProperty -Path $Path -ErrorAction Stop
    }
    catch [System.Management.Automation.ItemNotFoundException] {
        return $true
    }
    catch {
        Write-Warning "Failed to inspect Edge autostart entry '$Path\$Name': $($_.Exception.Message)"
        return $false
    }

    $succeeded = $true
    foreach ($valueName in @($properties.PSObject.Properties.Name) -like $Name) {
        try {
            Remove-ItemProperty -Path $Path -Name $valueName -ErrorAction Stop
        }
        catch {
            Write-Warning "Failed to remove Edge autostart entry '$Path\$valueName': $($_.Exception.Message)"
            $succeeded = $false
        }
    }
    return $succeeded
}
