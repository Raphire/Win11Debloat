<#
    .SYNOPSIS
        Maps a .reg file value type string to its RegistryValueKind enum.

    .PARAMETER Operation
        A parsed .reg operation object containing a ValueType property.
#>
function Get-ExpectedRegistryValueKind {
    param(
        [Parameter(Mandatory)]
        $Operation
    )

    switch ([string]$Operation.ValueType) {
        'DWord' { return [Microsoft.Win32.RegistryValueKind]::DWord }
        'QWord' { return [Microsoft.Win32.RegistryValueKind]::QWord }
        'String' { return [Microsoft.Win32.RegistryValueKind]::String }
        'Binary' { return [Microsoft.Win32.RegistryValueKind]::Binary }
        'Hex2' { return [Microsoft.Win32.RegistryValueKind]::ExpandString }
        'Hex7' { return [Microsoft.Win32.RegistryValueKind]::MultiString }
        default { return $null }
    }
}

<#
    .SYNOPSIS
        Returns the Appx package names whose absence means Widgets are disabled.
#>
function Get-WidgetsAppIds {
    return @(
        'Microsoft.StartExperiencesApp',
        'MicrosoftWindows.Client.WebExperience',
        'Microsoft.WidgetsPlatformRuntime'
    )
}

<#
    .SYNOPSIS
        Returns the Windows optional features that tweak state detection reads.
#>
function Get-TweakStateOptionalFeatureNames {
    return @(
        'Containers-DisposableClientVM',
        'Microsoft-Windows-Subsystem-Linux',
        'VirtualMachinePlatform'
    )
}

<#
    .SYNOPSIS
        Tests that none of the given Appx packages is installed for any user.

    .DESCRIPTION
        Stops at the first installed package. A failed query (for example access denied
        without elevation) counts as not absent: every query error is made terminating
        and caught here rather than left to the caller, which would not catch it when
        this runs as the script of a background runspace. A name that matches no package
        is not an error.

        Start-TweakStateProbe runs this function's body in a fresh runspace, so it must
        stay self-contained: call only built-in cmdlets, never other Win11Debloat functions.

    .PARAMETER AppIds
        The Appx package names to look for.
#>
function Test-AppxPackagesAbsentForAllUsers {
    param (
        [Parameter(Mandatory)]
        [string[]]$AppIds
    )

    try {
        foreach ($appId in $AppIds) {
            if (Get-AppxPackage -Name $appId -AllUsers -ErrorAction Stop) {
                return $false
            }
        }
    }
    catch {
        return $false
    }

    return $true
}

<#
    .SYNOPSIS
        Starts the slow tweak-state queries (DISM optional features and all-user Appx
        packages) in background runspaces.

    .DESCRIPTION
        These queries take seconds, while every other state check is a registry or file
        read. Starting them early lets them run alongside window construction; the DISM
        and Appx queries also run alongside each other. Collect the results with
        Receive-TweakStateProbe, or discard them with Stop-TweakStateProbe.

    .OUTPUTS
        System.Collections.Hashtable. One pending runspace per query, keyed by result name.
#>
function Start-TweakStateProbe {
    $queries = @(
        @{ Name = 'OptionalFeatures'; Function = 'Get-WindowsOptionalFeatureEnabledStates'; Parameters = @{ FeatureNames = [string[]](Get-TweakStateOptionalFeatureNames) } }
        @{ Name = 'WidgetsPackagesAbsent'; Function = 'Test-AppxPackagesAbsentForAllUsers'; Parameters = @{ AppIds = [string[]](Get-WidgetsAppIds) } }
    )

    $probe = @{}
    foreach ($query in $queries) {
        # Background runspaces do not inherit dot-sourced functions, so run the function's own body.
        $definition = Get-Command -Name $query.Function -CommandType Function -ErrorAction SilentlyContinue
        if (-not $definition) { continue }

        $ps = [powershell]::Create()
        try {
            $null = $ps.AddScript($definition.ScriptBlock.ToString())
            foreach ($parameter in $query.Parameters.GetEnumerator()) {
                $null = $ps.AddParameter($parameter.Key, $parameter.Value)
            }
            $probe[$query.Name] = @{ PowerShell = $ps; Handle = $ps.BeginInvoke() }
        }
        catch {
            $ps.Dispose()
        }
    }

    return $probe
}

<#
    .SYNOPSIS
        Tests whether every query of a probe started by Start-TweakStateProbe has finished.

    .PARAMETER Probe
        The value returned by Start-TweakStateProbe.
#>
function Test-TweakStateProbeComplete {
    param (
        [hashtable]$Probe
    )

    if (-not $Probe) { return $true }

    foreach ($job in @($Probe.Values)) {
        if (-not $job.Handle.IsCompleted) { return $false }
    }

    return $true
}

<#
    .SYNOPSIS
        Waits for a probe started by Start-TweakStateProbe and returns its results.

    .DESCRIPTION
        A query that is missing or fails yields $null, which makes Test-FeatureApplied
        fall back to querying the system directly for that feature.

    .PARAMETER Probe
        The value returned by Start-TweakStateProbe.

    .OUTPUTS
        PSCustomObject. OptionalFeatures (feature name to enabled hashtable) and
        WidgetsPackagesAbsent (bool), each $null when unavailable.
#>
function Receive-TweakStateProbe {
    param (
        [Parameter(Mandatory)]
        [hashtable]$Probe
    )

    $results = @{ OptionalFeatures = $null; WidgetsPackagesAbsent = $null }

    foreach ($name in @($Probe.Keys)) {
        $job = $Probe[$name]
        try {
            $output = $job.PowerShell.EndInvoke($job.Handle)
            # Test Count, not truthiness: a collection holding only $false is falsy.
            if ($null -ne $output -and $output.Count -eq 1 -and $null -ne $output[0]) {
                $results[$name] = $output[0].psobject.BaseObject
            }
        }
        catch { }
        finally {
            $job.PowerShell.Dispose()
        }
    }

    if ($results.OptionalFeatures -isnot [hashtable]) { $results.OptionalFeatures = $null }
    if ($results.WidgetsPackagesAbsent -isnot [bool]) { $results.WidgetsPackagesAbsent = $null }

    return [PSCustomObject]$results
}

<#
    .SYNOPSIS
        Stops and disposes a probe started by Start-TweakStateProbe without reading it.

    .PARAMETER Probe
        The value returned by Start-TweakStateProbe.
#>
function Stop-TweakStateProbe {
    param (
        [hashtable]$Probe
    )

    if (-not $Probe) { return }

    foreach ($job in @($Probe.Values)) {
        try { $job.PowerShell.Stop() } catch { }
        try { $job.PowerShell.Dispose() } catch { }
    }
}

<#
    .SYNOPSIS
        Tests whether a Windows optional feature is enabled, preferring probe results.

    .DESCRIPTION
        Answers from ProbeResults when they hold the feature; otherwise queries DISM directly.

    .PARAMETER FeatureName
        The optional feature name.

    .PARAMETER ProbeResults
        Optional results from Receive-TweakStateProbe.
#>
function Test-TweakOptionalFeatureEnabled {
    param (
        [Parameter(Mandatory)]
        [string]$FeatureName,
        [object]$ProbeResults
    )

    if ($ProbeResults -and $ProbeResults.OptionalFeatures -is [hashtable] -and $ProbeResults.OptionalFeatures.ContainsKey($FeatureName)) {
        return [bool]$ProbeResults.OptionalFeatures[$FeatureName]
    }

    return (Test-WindowsOptionalFeatureEnabled -FeatureName $FeatureName)
}

<#
    .SYNOPSIS
        Tests whether a feature matches the current system state.

    .DESCRIPTION
        Num Lock and the Sticky Keys shortcut use Test-KeyboardFlags.
        Widgets, Windows Sandbox and WSL also use feature-specific checks.
        Store suggestions count as disabled when store.db is blocked or
        when the registry setting matches.

        Other features return $true only when RegistryKey points to a readable
        apply .reg file with at least one operation and all operations match.

    .PARAMETER FeatureId
        The feature identifier to test.

    .PARAMETER ProbeResults
        Optional results from Receive-TweakStateProbe. Features they answer for are not
        queried again; without them every check queries the system directly.
#>
function Test-FeatureApplied {
    param (
        [Parameter(Mandatory)]
        [string]$FeatureId,
        [object]$ProbeResults
    )

    $feature = $script:Features[$FeatureId]

    switch ($FeatureId) {
        { $_ -in @('EnableNumLock', 'DisableNumLock') } {
            return (Test-KeyboardFlags -Feature $feature -Mask 2 -Enabled ($FeatureId -eq 'EnableNumLock'))
        }
        'DisableStickyKeys' {
            return (Test-KeyboardFlags -Feature $feature -Mask 4 -Enabled $false -RequireExisting)
        }
        'DisableWidgets' {
            # Widgets packages cannot be reinstalled automatically, so we treat their
            # absence as the applied state (checked) and presence as not-yet-applied.
            if ($ProbeResults -and $null -ne $ProbeResults.WidgetsPackagesAbsent) {
                return [bool]$ProbeResults.WidgetsPackagesAbsent
            }

            return (Test-AppxPackagesAbsentForAllUsers -AppIds (Get-WidgetsAppIds))
        }
        'DisableStoreSearchSuggestions' {
            # The store.db block alone still works with older Store versions. Newer ones remove that file,
            # so without a block the registry comparison below decides.
            $isBlocked = if ($script:Params.ContainsKey('Sysprep')) {
                Test-StoreSearchSuggestionsDisabledForAllUsers
            }
            else {
                Test-StoreSearchSuggestionsDisabled -StoreAppsDatabase (Get-StoreAppsDatabasePathForUser -UserName (Get-TargetProfileName))
            }

            if ($isBlocked) { return $true }
        }
        'EnableWindowsSandbox' {
            return (Test-TweakOptionalFeatureEnabled -FeatureName 'Containers-DisposableClientVM' -ProbeResults $ProbeResults)
        }
        'EnableWindowsSubsystemForLinux' {
            $wslEnabled = Test-TweakOptionalFeatureEnabled -FeatureName 'Microsoft-Windows-Subsystem-Linux' -ProbeResults $ProbeResults
            $vmpEnabled = Test-TweakOptionalFeatureEnabled -FeatureName 'VirtualMachinePlatform' -ProbeResults $ProbeResults
            return ($wslEnabled -and $vmpEnabled)
        }
    }

    if (-not $feature.RegistryKey) { return $false }

    $regFilePath = Join-Path $script:RegfilesPath $feature.RegistryKey
    if (-not (Test-Path $regFilePath)) { return $false }

    try {
        $operations = @(Get-RegFileOperations -regFilePath $regFilePath)
    }
    catch { return $false }

    if ($operations.Count -eq 0) { return $false }

    foreach ($op in $operations) {
        $parts = Split-RegistryPath -path $op.KeyPath
        if (-not $parts) { return $false }

        $rootKey = Get-RegistryRootKey -hiveName $parts.Hive
        if (-not $rootKey) { return $false }

        $key = $null
        try {
            $key = $rootKey.OpenSubKey($parts.SubKey, $false)

            switch ($op.OperationType) {
                'DeleteKey' {
                    if ($null -ne $key) { return $false }
                }
                'DeleteValue' {
                    if ($null -ne $key) {
                        $names = @($key.GetValueNames())
                        if ($names -icontains $op.ValueName) { return $false }
                    }
                    # key missing = value also gone = operation matches
                }
                'SetValue' {
                    if ($null -eq $key) { return $false }
                    $names = @($key.GetValueNames())
                    if (-not ($names -icontains $op.ValueName)) { return $false }

                    $actualKind = $key.GetValueKind($op.ValueName)
                    $expectedKind = Get-ExpectedRegistryValueKind -Operation $op
                    if ($null -eq $expectedKind -or $actualKind -ne $expectedKind) { return $false }
                    $actualRaw  = $key.GetValue($op.ValueName, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)

                    $actual = switch ($actualKind) {
                        ([Microsoft.Win32.RegistryValueKind]::DWord) {
                            [BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$actualRaw), 0)
                        }
                        ([Microsoft.Win32.RegistryValueKind]::QWord) {
                            [BitConverter]::ToUInt64([BitConverter]::GetBytes([int64]$actualRaw), 0)
                        }
                        ([Microsoft.Win32.RegistryValueKind]::Binary) {
                            @($actualRaw | ForEach-Object { [int]$_ })
                        }
                        ([Microsoft.Win32.RegistryValueKind]::MultiString) {
                            @($actualRaw)
                        }
                        default {
                            if ($null -ne $actualRaw) { [string]$actualRaw } else { $null }
                        }
                    }

                    $expected = $op.ValueData

                    # Binary and MultiString data is an ordered sequence. The .reg parser hands back a single-element
                    # sequence as a scalar and an empty one as $null, so normalise both sides to arrays by kind and
                    # compare them position by position (Compare-Object would treat [1,2,3] and [3,2,1] as equal).
                    $match = if ($actualKind -in @([Microsoft.Win32.RegistryValueKind]::Binary, [Microsoft.Win32.RegistryValueKind]::MultiString)) {
                        $actualItems = @(if ($null -ne $actual) { $actual })
                        $expectedItems = @(if ($null -ne $expected) { $expected })
                        $sameSequence = $actualItems.Count -eq $expectedItems.Count
                        for ($i = 0; $sameSequence -and $i -lt $actualItems.Count; $i++) {
                            if ($actualItems[$i] -ne $expectedItems[$i]) { $sameSequence = $false }
                        }
                        $sameSequence
                    } else {
                        $actual -eq $expected
                    }

                    if (-not $match) { return $false }
                }
            }
        }
        catch { return $false }
        finally {
            if ($null -ne $key) { $key.Close() }
        }
    }

    return $true
}

<#
    .SYNOPSIS
        Returns the 1-based index of the UiGroup option whose features all match
        current system state.

    .DESCRIPTION
        Returns 0 if no option fully matches, meaning the current state is unknown
        or represents "No Change".

    .PARAMETER Group
        A UiGroup object whose Values array contains options with FeatureIds.

    .PARAMETER ProbeResults
        Optional results from Receive-TweakStateProbe, passed on to Test-FeatureApplied.
#>
function Get-CurrentGroupActiveIndex {
    param (
        [Parameter(Mandatory)]
        [object]$Group,
        [object]$ProbeResults
    )

    $i = 1
    foreach ($val in $Group.Values) {
        $allApplied = $true
        foreach ($fid in $val.FeatureIds) {
            if (-not (Test-FeatureApplied -FeatureId $fid -ProbeResults $ProbeResults)) {
                $allApplied = $false
                break
            }
        }
        if ($allApplied) { return $i }
        $i++
    }

    return 0
}
