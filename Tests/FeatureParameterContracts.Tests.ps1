BeforeAll {
    $script:RepoRoot = Join-Path $PSScriptRoot '..'
    $script:FeaturesPath = Join-Path $script:RepoRoot 'Config\Features.json'
    $script:Win11DebloatPath = Join-Path $script:RepoRoot 'Win11Debloat.ps1'
    $script:GetScriptPath = Join-Path $script:RepoRoot 'Scripts\Get.ps1'
    $script:RegfilesPath = Join-Path $script:RepoRoot 'Regfiles'
    $script:Features = @((Get-Content -LiteralPath $script:FeaturesPath -Raw | ConvertFrom-Json).Features)
    $script:LauncherOnlyParameters = @('Dev', 'Verbose', 'WhatIf')

    function Get-ScriptParameterNames {
        param(
            [Parameter(Mandatory)]
            [string]$Path
        )

        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$parseErrors)
        $parseErrors | Should -BeNullOrEmpty

        @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
    }
}

Describe 'FeatureId parameter contracts' {
    It 'keeps localized text out of feature definitions and uses category names for membership' {
        $config = Get-Content -LiteralPath $script:FeaturesPath -Raw | ConvertFrom-Json
        $objects = @($config.Categories) + @($config.Features) + @($config.UiGroups) + @($config.UiGroups.Values)
        foreach ($item in $objects) {
            foreach ($field in 'Label', 'ToolTip', 'ApplyText', 'UndoLabel', 'ApplyUndoText') {
                $item.PSObject.Properties.Name | Should -Not -Contain $field
            }
        }
        foreach ($item in (@($config.Features) + @($config.UiGroups) | Where-Object { $_.Category })) {
            $config.Categories.Name | Should -Contain $item.Category
        }
        foreach ($feature in @($config.Features | Where-Object { $_.PresetCategoryIds })) {
            foreach ($presetCategoryId in $feature.PresetCategoryIds) {
                $config.Categories.CategoryId | Should -Contain $presetCategoryId -Because $feature.FeatureId
            }
        }
    }

    It 'has English text for feature operations, groups, options, and categories directly in the language catalogs' {
        $config = Get-Content -LiteralPath $script:FeaturesPath -Raw | ConvertFrom-Json
        $catalog = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'Config\Languages\en-US\Features.json') -Raw | ConvertFrom-Json
        $categories = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'Config\Languages\en-US\Categories.json') -Raw | ConvertFrom-Json
        foreach ($feature in $config.Features) {
            $entry = $catalog.Features.($feature.FeatureId)
            $entry.ApplyText | Should -Not -BeNullOrEmpty -Because $feature.FeatureId
            if ($feature.RegistryUndoKey -or $feature.FeatureId -in @('EnableWindowsSandbox', 'EnableWindowsSubsystemForLinux', 'DisableStoreSearchSuggestions')) {
                $entry.UndoLabel | Should -Not -BeNullOrEmpty -Because $feature.FeatureId
                $entry.ApplyUndoText | Should -Not -BeNullOrEmpty -Because $feature.FeatureId
            }
        }
        foreach ($group in $config.UiGroups) {
            $entry = $catalog.UiGroups.($group.GroupId)
            $entry.Label | Should -Not -BeNullOrEmpty
            $entry.ToolTip | Should -Not -BeNullOrEmpty
            foreach ($value in $group.Values) { $entry.Values.($value.FeatureIds[0]) | Should -Not -BeNullOrEmpty }
        }
        foreach ($category in $config.Categories) { $categories.($category.CategoryId).Label | Should -Not -BeNullOrEmpty }
    }

    It 'declares every FeatureId as a parameter on Win11Debloat.ps1' {
        $parameterNames = Get-ScriptParameterNames -Path $script:Win11DebloatPath
        $missing = @($script:Features.FeatureId | Where-Object { $parameterNames -notcontains $_ })

        $missing | Should -HaveCount 0 -Because ($missing -join ', ')
    }

    It 'keeps Scripts/Get.ps1 aligned with Win11Debloat.ps1 plus launcher-only switches' {
        $win11DebloatParameters = Get-ScriptParameterNames -Path $script:Win11DebloatPath
        $getParameters = Get-ScriptParameterNames -Path $script:GetScriptPath
        $missingFromGet = @($win11DebloatParameters | Where-Object { $getParameters -notcontains $_ })
        $missingLauncherOnly = @(
            $script:LauncherOnlyParameters |
                Where-Object { $getParameters -notcontains $_ }
        )
        $unexpectedOnGet = @(
            $getParameters |
                Where-Object { $win11DebloatParameters -notcontains $_ -and $script:LauncherOnlyParameters -notcontains $_ }
        )

        $missingFromGet | Should -HaveCount 0 -Because ($missingFromGet -join ', ')
        $missingLauncherOnly | Should -HaveCount 0 -Because ($missingLauncherOnly -join ', ')
        $unexpectedOnGet | Should -HaveCount 0 -Because ($unexpectedOnGet -join ', ')
    }

    It 'keeps every RegistryKey file in Regfiles and Regfiles/Sysprep' {
        $missing = @(
            foreach ($feature in $script:Features) {
                if ([string]::IsNullOrWhiteSpace($feature.RegistryKey)) { continue }

                $applyPath = Join-Path $script:RegfilesPath $feature.RegistryKey
                $sysprepPath = Join-Path (Join-Path $script:RegfilesPath 'Sysprep') $feature.RegistryKey
                if (-not (Test-Path -LiteralPath $applyPath -PathType Leaf)) {
                    "$($feature.FeatureId) missing Regfiles\$($feature.RegistryKey)"
                }
                if (-not (Test-Path -LiteralPath $sysprepPath -PathType Leaf)) {
                    "$($feature.FeatureId) missing Regfiles\Sysprep\$($feature.RegistryKey)"
                }
            }
        )

        $missing | Should -HaveCount 0 -Because ($missing -join '; ')
    }

    It 'keeps every RegistryUndoKey file in Regfiles/Undo or Regfiles' {
        $missing = @(
            foreach ($feature in $script:Features) {
                if ([string]::IsNullOrWhiteSpace($feature.RegistryUndoKey)) { continue }

                $undoPath = Join-Path (Join-Path $script:RegfilesPath 'Undo') $feature.RegistryUndoKey
                $rootPath = Join-Path $script:RegfilesPath $feature.RegistryUndoKey
                if (-not ((Test-Path -LiteralPath $undoPath -PathType Leaf) -or (Test-Path -LiteralPath $rootPath -PathType Leaf))) {
                    "$($feature.FeatureId) missing undo file $($feature.RegistryUndoKey)"
                }
            }
        )

        $missing | Should -HaveCount 0 -Because ($missing -join '; ')
    }

    It 'has an en-US Features translation with a Label for every FeatureId' {
        $enUsPath = Join-Path $script:RepoRoot 'Config\Languages\en-US\Features.json'
        $translations = (Get-Content -LiteralPath $enUsPath -Raw | ConvertFrom-Json).Features
        $missing = @(
            foreach ($feature in $script:Features) {
                $entry = $translations.PSObject.Properties[$feature.FeatureId]
                if ($null -eq $entry -or [string]::IsNullOrWhiteSpace($entry.Value.Label)) {
                    $feature.FeatureId
                }
            }
        )

        $missing | Should -HaveCount 0 -Because ($missing -join ', ')
    }

    It 'accounts for every Win11Debloat.ps1 parameter as a FeatureId or a control parameter' {
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:Win11DebloatPath, [ref]$tokens, [ref]$parseErrors)
        $parseErrors | Should -BeNullOrEmpty

        $assignment = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$script:ControlParams'
        }, $true)
        $assignment | Should -Not -BeNullOrEmpty

        $controlParameters = @(
            $assignment.Right.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) |
                ForEach-Object { $_.Value }
        )
        # Deprecated parameters that Win11Debloat.ps1 maps onto the feature that replaced them
        $deprecatedParameters = @('DisableClickToDo')
        $unaccounted = @(
            Get-ScriptParameterNames -Path $script:Win11DebloatPath |
                Where-Object { $script:Features.FeatureId -notcontains $_ -and $controlParameters -notcontains $_ -and $deprecatedParameters -notcontains $_ }
        )

        $unaccounted | Should -HaveCount 0 -Because ($unaccounted -join ', ')
    }
    It 'treats every PowerShell common parameter as a control parameter, without duplicates' {
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:Win11DebloatPath, [ref]$tokens, [ref]$parseErrors)
        $parseErrors | Should -BeNullOrEmpty

        $assignment = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$script:ControlParams'
        }, $true)
        $assignment | Should -Not -BeNullOrEmpty

        $controlParameters = @(& ([scriptblock]::Create($assignment.Right.Extent.Text)))
        $missing = @(
            [System.Management.Automation.PSCmdlet]::CommonParameters |
                Where-Object { $controlParameters -notcontains $_ }
        )
        $missing | Should -HaveCount 0 -Because ($missing -join ', ')

        # Win11Debloat.ps1 counts the control parameters that were passed, a duplicate would be counted twice
        $duplicates = @($controlParameters | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })
        $duplicates | Should -HaveCount 0 -Because ($duplicates -join ', ')
    }
}
