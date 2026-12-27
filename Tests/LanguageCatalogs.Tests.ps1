BeforeDiscovery {
    # Inspect every folder, including incomplete ones that language discovery would exclude.
    $languageCases = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot '..\Config\Languages') -Directory |
        Sort-Object Name | ForEach-Object {
            @{ LanguageCode = $_.Name }
        })
}

BeforeAll {
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-JsonFile.ps1')
    . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1')
    $script:LanguagesPath = Join-Path $PSScriptRoot '..\Config\Languages'
    $featureConfig = Import-JsonFile -filePath (Join-Path $PSScriptRoot '..\Config\Features.json')

    function Add-CatalogValues {
        param($Catalog, [string]$Prefix, [hashtable]$Values)

        foreach ($property in $Catalog.PSObject.Properties) {
            $path = "$Prefix.$($property.Name)"
            if ($property.Value -is [PSCustomObject]) {
                Add-CatalogValues -Catalog $property.Value -Prefix $path -Values $Values
            }
            else {
                $Values[$path] = $property.Value
            }
        }
    }

    $baselineValues = @{}
    foreach ($catalog in (Get-LanguageCatalogNames)) {
        $content = Get-Content -LiteralPath (Join-Path $script:LanguagesPath "en-US/$catalog.json") -Raw -Encoding UTF8 |
            ConvertFrom-Json -ErrorAction Stop
        Add-CatalogValues -Catalog $content -Prefix $catalog -Values $baselineValues
    }
}

Describe 'Shipped language catalogs: <LanguageCode>' -ForEach $languageCases {
    BeforeAll {
        $lang = Import-LanguageFile -LanguageCode $LanguageCode -LanguagesPath $script:LanguagesPath
        $catalogs = @{}
        $translationValues = @{}
        foreach ($catalog in (Get-LanguageCatalogNames)) {
            $catalogs[$catalog] = Get-Content -LiteralPath (Join-Path $script:LanguagesPath "$LanguageCode/$catalog.json") -Raw -Encoding UTF8 |
                ConvertFrom-Json -ErrorAction Stop
            Add-CatalogValues -Catalog $catalogs[$catalog] -Prefix $catalog -Values $translationValues
        }
    }

    It 'names the App Removal tab in the scope descriptions, which are shown on another tab' {
        foreach ($key in 'AppRemovalScopeDescriptionCurrentUser', 'AppRemovalScopeDescriptionTargetUser') {
            # Missing keys are allowed, because they fall back to English
            if (-not $translationValues.ContainsKey("Chrome.$key") -or -not $translationValues.ContainsKey('Chrome.AppRemovalTabHeader')) { continue }
            $translationValues["Chrome.$key"].Contains($translationValues['Chrome.AppRemovalTabHeader']) | Should -BeTrue -Because $key
        }
    }

    It 'is discoverable and loads all required catalogs without falling back' {
        @(Get-AvailableLanguageFolders -LanguagesPath $script:LanguagesPath | Select-Object -ExpandProperty Name) |
            Should -Contain $LanguageCode
        $lang.LanguageCode | Should -Be $LanguageCode
        foreach ($section in @('Chrome', 'Features', 'UiGroups', 'Categories', 'Apps')) {
            $lang.$section | Should -Not -BeNullOrEmpty -Because "$LanguageCode must load $section"
        }
        if ($LanguageCode -ne 'en-US') {
            $lang.Fallback.LanguageCode | Should -Be 'en-US'
        }
    }

    It 'has nonempty translations with the same format placeholders as English' {
        $pattern = '\{\d+(?:,[^{}]+)?(?::[^{}]+)?\}'
        # Assert once for all keys, because an assertion per key is slow and only shows the first problem
        $problems = foreach ($key in ($translationValues.Keys | Sort-Object)) {
            $value = $translationValues[$key]
            if ($value -isnot [string]) { "$LanguageCode/$key must be text"; continue }
            if ([string]::IsNullOrWhiteSpace($value)) { "$LanguageCode/$key must not be blank"; continue }
            $referenceKey = $key
            if (-not $baselineValues.ContainsKey($key) -and $key -match '^(Chrome\..+)_(zero|one|two|few|many|other)$') {
                $referenceKey = "$($Matches[1])_other"
            }
            if (-not $baselineValues.ContainsKey($referenceKey)) { "$LanguageCode/$key needs an English reference"; continue }
            $expected = @([regex]::Matches($baselineValues[$referenceKey], $pattern).Value | Sort-Object)
            $actual = @([regex]::Matches($value, $pattern).Value | Sort-Object)
            if (($actual -join ',') -ne ($expected -join ',')) { "$LanguageCode/$key must preserve placeholders" }
        }
        $problems -join "`n" | Should -BeNullOrEmpty
    }

    It 'preserves UTF-8 UI and app names when loading the catalogs' {
        $lang.Chrome.SettingsTitle | Should -BeExactly $catalogs.Chrome.SettingsTitle
        $lang.Apps.'Microsoft.WindowsCalculator'.FriendlyName |
            Should -BeExactly $catalogs.Apps.'Microsoft.WindowsCalculator'.FriendlyName
    }

    It 'displays translated labels instead of internal IDs for all UI features' {
        foreach ($feature in @($featureConfig.Features | Where-Object { $_.Category })) {
            $label = Get-Translation -Key $feature.FeatureId -Field 'Label' -Section 'Features' -Lang $lang
            $label | Should -Not -BeNullOrEmpty -Because "$LanguageCode/$($feature.FeatureId) needs a label"
            $label | Should -Not -Be $feature.FeatureId
        }
    }
}

Describe 'English app texts' {
    # Other languages fall back to English. The language key report lists the texts that they are missing.
    It 'includes a name and description for every app in Apps.json' {
        $apps = (Import-JsonFile -filePath (Join-Path $PSScriptRoot '..\Config\Apps.json')).Apps
        $apps | Should -Not -BeNullOrEmpty
        $texts = (Import-LanguageContent -LanguageFolder 'en-US' -LanguagesPath $script:LanguagesPath).Apps
        $missing = foreach ($app in $apps) {
            $appId = @($app.AppId)[0]
            foreach ($field in 'FriendlyName', 'Description') {
                if ([string]::IsNullOrWhiteSpace($texts.$appId.$field)) { "$appId/$field" }
            }
        }
        $missing -join "`n" | Should -BeNullOrEmpty
    }
}

Describe 'Plural keys in catalogs for languages without a singular form' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\Scripts\FileIO\Import-LanguageFile.ps1')
        $script:LanguagesPath = Join-Path $PSScriptRoot '..\Config\Languages'

        # A language needs no '_one' key when Get-PluralCategory cannot return 'one'
        # for it. Probe with the counts that CLDR rules actually branch on.
        function Get-LanguageNeedsSingular {
            param([string]$LanguageCode)

            foreach ($count in @(0, 1, 2, 5, 11, 21, 100, 1000000)) {
                if ((Get-PluralCategory -LanguageCode $LanguageCode -Count $count) -eq 'one') {
                    return $true
                }
            }

            return $false
        }
    }

    It 'has no unreachable "_one" keys in <LanguageCode>' -ForEach $languageCases {
        if (Get-LanguageNeedsSingular -LanguageCode $LanguageCode) {
            Set-ItResult -Skipped -Because "$LanguageCode has a singular category"
            return
        }

        $chromePath = Join-Path $script:LanguagesPath "$LanguageCode/Chrome.json"
        $chrome = Get-Content -LiteralPath $chromePath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
        $deadKeys = @($chrome.PSObject.Properties.Name | Where-Object { $_ -like '*_one' })

        $keyList = $deadKeys -join ', '
        $deadKeys.Count | Should -Be 0 -Because "$LanguageCode never resolves the one category, so these keys are unreachable and only add translation burden: $keyList"
    }
}
