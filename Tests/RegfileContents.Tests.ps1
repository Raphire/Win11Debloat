BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\Helpers\Get-RegFileOperations.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\Features\Invoke-Changes.ps1')
    $script:RegfilesPath = Join-Path $PSScriptRoot '..\Regfiles'
    $features = (Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\Config\Features.json') -Raw | ConvertFrom-Json).Features

    function Get-Operations {
        param([string]$RelativePath)
        @(Get-RegFileOperations -regFilePath (Join-Path $script:RegfilesPath $RelativePath))
    }

    function Format-Operation {
        param($Operation)
        "$($Operation.OperationType) [$($Operation.KeyPath)] '$($Operation.ValueName)' $($Operation.ValueType):$(@($Operation.ValueData) -join ',')"
    }

    $script:UndoableFeatures = @(
        foreach ($feature in $features | Where-Object { $_.RegistryKey -and $_.RegistryUndoKey }) {
            [PSCustomObject]@{
                FeatureId = $feature.FeatureId
                Apply = Get-Operations $feature.RegistryKey
                Undo = Get-Operations (Resolve-UndoRegFilePath $feature.RegistryUndoKey)
            }
        }
    )
}

Describe 'Registry file contents' {
    It 'makes every Sysprep file do the same as its main file, in the default user hive' {
        # Windows can overwrite some defaults when it creates a profile, so Sysprep files may also set them through RunOnce.
        $runOnceKey = 'hkey_users\default\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'
        $problems = @(
            foreach ($file in Get-ChildItem -LiteralPath $script:RegfilesPath -Filter '*.reg' -File) {
                $sysprepPath = Join-Path 'Sysprep' $file.Name
                if ((Get-Content -LiteralPath (Join-Path $script:RegfilesPath $sysprepPath) -Raw) -match 'HKEY_CURRENT_USER') {
                    "$($file.Name): Sysprep file contains HKEY_CURRENT_USER"
                }

                $expected = @(Get-Operations $file.Name | ForEach-Object { (Format-Operation $_) -replace '\[HKEY_CURRENT_USER\\', '[hkey_users\default\' })
                $actual = @(Get-Operations $sysprepPath | Where-Object { $_.KeyPath -ne $runOnceKey -or $_.OperationType -ne 'SetValue' } | ForEach-Object { Format-Operation $_ })
                Compare-Object $expected $actual | ForEach-Object { "$($file.Name): $($_.SideIndicator) $($_.InputObject)" }
            }
        )

        $problems | Should -HaveCount 0 -Because ($problems -join "`n")
    }

    It 'covers every value and key that apply touches in the undo file' {
        $intended = @(
            # Apply only clears a policy that would override the setting. Undo must not set that policy.
            "HideDesktopSpotlightIcon: DeleteValue [HKEY_CURRENT_USER\Software\Policies\Microsoft\Windows\CloudContent] 'DisableSpotlightCollectionOnDesktop' :"
        )
        $problems = @(
            foreach ($feature in $script:UndoableFeatures) {
                foreach ($operation in $feature.Apply) {
                    $covered = @($feature.Undo | Where-Object {
                        if ($operation.OperationType -eq 'DeleteKey') {
                            # Only setting a value brings a deleted key back.
                            $_.OperationType -eq 'SetValue' -and $_.KeyPath -eq $operation.KeyPath
                        }
                        elseif ($_.OperationType -eq 'DeleteKey') {
                            "$($operation.KeyPath)\".StartsWith("$($_.KeyPath)\", [System.StringComparison]::OrdinalIgnoreCase)
                        }
                        else {
                            $_.KeyPath -eq $operation.KeyPath -and $_.ValueName -eq $operation.ValueName
                        }
                    })
                    if ($covered.Count -eq 0) { "$($feature.FeatureId): $(Format-Operation $operation)" }
                }
            }
        ) | Where-Object { $intended -notcontains $_ }

        $problems | Should -HaveCount 0 -Because ($problems -join "`n")
    }

    It 'only deletes whole keys in undo for the listed features' {
        # These undo files remove the whole key on purpose, including anything that was already in it.
        # Undo must delete single values everywhere else, otherwise it also removes settings from the user or other apps.
        $allowedKeyDeletions = @(
            # Per-user overrides of system COM classes. An empty override left behind could still affect Windows.
            'RevertContextMenu: HKEY_CURRENT_USER\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}'
            'RevertContextMenu: HKEY_CURRENT_USER\Software\Classes\CLSID\{51668040-5e31-4023-bbe3-149163bd80f1}'
            # Placeholder commands for the Game Bar links
            'DisableGameBarIntegration: HKEY_CLASSES_ROOT\ms-gamebar\shell\open\command'
            'DisableGameBarIntegration: HKEY_CLASSES_ROOT\ms-gamebarservices\shell\open\command'
        )
        $problems = @(
            foreach ($feature in $script:UndoableFeatures) {
                $feature.Undo |
                    Where-Object { $_.OperationType -eq 'DeleteKey' } |
                    ForEach-Object { "$($feature.FeatureId): $($_.KeyPath)" }
            }
        ) | Where-Object { $allowedKeyDeletions -notcontains $_ }

        $problems | Should -HaveCount 0 -Because ($problems -join "`n")
    }

    It 'has at least one operation in every undo file' {
        # Key headers without values are no operation, so the fallback import and the backup would skip them.
        $empty = @(
            Get-ChildItem -LiteralPath (Join-Path $script:RegfilesPath 'Undo') -Filter '*.reg' -File |
                Where-Object { (Get-Operations (Join-Path 'Undo' $_.Name)).Count -eq 0 } |
                ForEach-Object { $_.Name }
        )

        $empty | Should -HaveCount 0 -Because ($empty -join ', ')
    }

    It 'stores text with environment variables as an expandable string' {
        # Windows leaves %SystemRoot% in a plain string as it is, so a command with it is not found.
        # Expandable strings are written as hex(2) in registry files.
        $problems = @(
            foreach ($file in Get-ChildItem -LiteralPath $script:RegfilesPath -Filter '*.reg' -File -Recurse) {
                Get-RegFileOperations -regFilePath $file.FullName |
                    Where-Object { $_.ValueType -eq 'String' -and $_.ValueData -match '%[^%]+%' } |
                    ForEach-Object { "$($file.Directory.Name)\$($file.Name): $(Format-Operation $_)" }
            }
        )

        $problems | Should -HaveCount 0 -Because ($problems -join "`n")
    }

    It 'opens both Game Bar links with the systray.exe placeholder' {
        $feature = $script:UndoableFeatures | Where-Object { $_.FeatureId -eq 'DisableGameBarIntegration' }
        $commands = @($feature.Apply | Where-Object { $_.KeyPath -like '*\shell\open\command' } | ForEach-Object { Format-Operation $_ })

        $commands | Should -Be @(
            "SetValue [HKEY_CLASSES_ROOT\ms-gamebar\shell\open\command] '' Hex2:%SystemRoot%\System32\systray.exe"
            "SetValue [HKEY_CLASSES_ROOT\ms-gamebarservices\shell\open\command] '' Hex2:%SystemRoot%\System32\systray.exe"
        )
    }

    It 'only sets two empty default values when undo brings back a folder: <FeatureId>' -ForEach @(
        @{ FeatureId = 'Hide3dObjects' }
        @{ FeatureId = 'HideMusic' }
    ) {
        $undo = ($script:UndoableFeatures | Where-Object { $_.FeatureId -eq $FeatureId }).Undo

        $undo | Should -HaveCount 2
        foreach ($operation in $undo) {
            $operation.OperationType | Should -Be 'SetValue'
            $operation.ValueName | Should -BeNullOrEmpty
            $operation.ValueType | Should -Be 'String'
            $operation.ValueData | Should -BeExactly ''
        }
    }

    It 'only changes the Windows setting for Store suggestions in search' {
        # IsWebSuggestionsEnabled in the same key controls web results, which this feature must leave alone.
        $feature = $script:UndoableFeatures | Where-Object { $_.FeatureId -eq 'DisableStoreSearchSuggestions' }
        $value = "SetValue [HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\SearchSettings] 'IsStoreSuggestionsEnabled' DWord"

        @($feature.Apply | ForEach-Object { Format-Operation $_ }) | Should -Be "${value}:0"
        @($feature.Undo | ForEach-Object { Format-Operation $_ }) | Should -Be "${value}:1"
    }

    It 'only changes the cloud search policy, which no other feature touches' {
        # DisableBing uses the same key, so both features must leave each other's values alone.
        $keyPath = 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\Windows Search'
        $feature = $script:UndoableFeatures | Where-Object { $_.FeatureId -eq 'DisableCloudSearch' }

        @($feature.Apply | ForEach-Object { Format-Operation $_ }) | Should -Be "SetValue [$keyPath] 'AllowCloudSearch' DWord:0"
        $ownFiles = 'Disable_Cloud_Search.reg', 'Enable_Cloud_Search.reg'
        $otherFiles = @(Get-ChildItem -LiteralPath $script:RegfilesPath -Filter '*.reg' -File -Recurse | Where-Object { $ownFiles -notcontains $_.Name })
        $otherFiles | Should -Not -BeNullOrEmpty
        $problems = @(
            foreach ($file in $otherFiles) {
                Get-RegFileOperations -regFilePath $file.FullName | Where-Object {
                    $_.ValueName -eq 'AllowCloudSearch' -or
                    ($_.OperationType -eq 'DeleteKey' -and "$keyPath\".StartsWith("$($_.KeyPath)\", [System.StringComparison]::OrdinalIgnoreCase))
                } | ForEach-Object { "$($file.FullName): $(Format-Operation $_)" }
            }
        )
        $problems | Should -HaveCount 0 -Because ($problems -join "`n")
    }

    It 'only deletes the values that apply sets in undo: <FeatureId>' -ForEach @(
        @{ FeatureId = 'DisableBraveBloat' }
        @{ FeatureId = 'DisableCloudSearch' }
        @{ FeatureId = 'DisableEdgeAI' }
        @{ FeatureId = 'DisableModernStandbyNetworking' }
        @{ FeatureId = 'DisableOfficeCopilot' }
        @{ FeatureId = 'DisableStartWebView2' }
    ) {
        $feature = $script:UndoableFeatures | Where-Object { $_.FeatureId -eq $FeatureId }
        $expected = @($feature.Apply | ForEach-Object { "DeleteValue [$($_.KeyPath)] '$($_.ValueName)'" } | Sort-Object)
        $actual = @($feature.Undo | ForEach-Object { "$($_.OperationType) [$($_.KeyPath)] '$($_.ValueName)'" } | Sort-Object)

        $expected | Should -Not -BeNullOrEmpty
        $actual | Should -Be $expected
    }
}
