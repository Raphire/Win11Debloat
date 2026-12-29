# How to Contribute?

We welcome contributions from the community. You can contribute to Win11Debloat by:

- Reporting issues and bugs [here](https://github.com/Raphire/Win11Debloat/issues/new?template=bug_report.yml) (report vulnerabilities [privately](SECURITY.md))
- Submitting feature requests [here](https://github.com/Raphire/Win11Debloat/issues/new?template=feature_request.yml)
- Testing Win11Debloat
- Creating a pull request
- Improving the documentation

# Testing Win11Debloat

You can help us test the latest changes and additions to the script. If you encounter any issues, please report them [here](https://github.com/Raphire/Win11Debloat/issues/new?template=bug_report.yml).

> [!NOTE]
> The prerelease version is meant for testing and may be less stable than a release. For everyday use, we recommend the latest release.

You can launch the prerelease version of Win11Debloat by running this command:

```ps1
& ([scriptblock]::Create((irm "https://debloat.raphi.re/"))) -Dev
```

# Contributing Code

## Getting Started

### Fork and Clone the Repository

1. **Fork the project** on GitHub by clicking the "Fork" button at the top right of the repository page.

2. **Clone the repository** to your local machine:

   ```powershell
   git clone https://github.com/YOUR-USERNAME/Win11Debloat.git
   cd Win11Debloat
   ```

3. **Create a new branch** for your contribution:

   ```powershell
   git checkout -b feature/your-feature-name
   ```

### Running the Script Locally

1. Open **Windows PowerShell 5.1** as an administrator. PowerShell 7 isn't supported.
2. Enable script execution if necessary:

   ```powershell
   Set-ExecutionPolicy Bypass -Scope Process -Force
   ```

3. Navigate to your Win11Debloat directory
4. Run the script:

   ```powershell
   .\Win11Debloat.ps1
   ```

   Add `-CLI` to open the command-line menu.

### Running Automated Tests

The automated tests use Pester 5 and are found in the `Tests` directory. They cover registry operations, app removal, CLI/GUI logic, and config handling. Some Windows behavior is mocked so the tests can run safely, but they do not replace manual testing on a Windows test environment.

The bootstrap option can be used to automatically install Pester on your machine and run the full suite of tests:

```powershell
.\Tools\Run-Tests.ps1 -Bootstrap
```

After the initial setup, you can simply run the full suite with:

```powershell
.\Tools\Run-Tests.ps1
```

For a focused test run during development, you can also call Pester directly:

```powershell
Invoke-Pester -Path .\Tests\Invoke-Changes.Tests.ps1 -Output Detailed
```

GitHub Actions runs the suite with Windows PowerShell 5.1 on pull requests and pushes to `master`. It also checks for PSScriptAnalyzer errors and reports missing and extra language keys for information.

## Architecture & Design

Win11Debloat is a PowerShell script with a WPF (Windows Presentation Foundation)-based GUI and command-line interface. The CLI provides an alternative to the GUI, allowing most features to be invoked directly through command-line parameters. The project uses a data-driven architecture, separating feature and application definitions from the logic that applies them.

### Entry Points

`Win11Debloat.ps1` is the main entry point and can be launched directly or through one of the provided launchers:

* `Run.bat` launches a locally downloaded copy of `Win11Debloat.ps1`.
* `Scripts/Get.ps1` downloads Win11Debloat and launches `Win11Debloat.ps1`.

Both `Get.ps1` and `Win11Debloat.ps1` support [command-line parameters](https://github.com/Raphire/Win11Debloat/wiki/Command%E2%80%90line-Interface), allowing Win11Debloat to be configured and run without using the GUI.

### High-Level Architecture

`Win11Debloat.ps1` loads the configuration and shared functions, then routes execution through either the WPF GUI or CLI. Both interfaces use the same underlying feature and app-removal engine.

```mermaid
flowchart TB
    Main[Win11Debloat.ps1] --> GUI[WPF GUI]
    Main --> CLI[CLI]

    Config["Config Files (JSON)"] --> GUI
    Config --> CLI

    GUI --> Changes[Invoke-AllChanges]
    CLI --> Changes
    Config --> Changes

    Changes --> Regfiles[Regfiles]
    Changes --> Tools[Appx / WinGet]
    Changes --> Actions[PowerShell functions]
```

### Project Structure

```text
Win11Debloat/
├── Win11Debloat.ps1             # Main PowerShell script
├── Run.bat                      # Local launcher
├── Scripts/                     # Additional PowerShell scripts and functions
│   ├── Get.ps1                  # Download-and-launch script
│   ├── AppRemoval/              # App package removal logic
│   ├── CLI/                     # Command-line interface helpers
│   ├── Features/                # Feature apply, undo, backup, and restore logic
│   ├── FileIO/                  # File input/output helpers
│   ├── GUI/                     # GUI window definitions and logic
│   ├── Helpers/                 # Shared helper functions
│   └── Threading/               # Threading utilities
├── Config/
│   ├── Apps.json                # Removable apps and app presets
│   ├── DefaultSettings.json     # Default configuration preset
│   ├── Features.json            # All features with metadata
│   └── Languages/               # GUI translation files, one folder per culture code (e.g. en-US/)
├── Regfiles/                    # Registry files for registry-backed features
│   ├── Undo/                    # Registry files for reverting features
│   └── Sysprep/                 # Registry files for Sysprep and other users
├── Schemas/                     # XAML views and shared GUI resources
├── Assets/                      # Static assets (icons, start menu templates)
├── Tools/                       # Development scripts (excluded from release packages)
│   ├── Build-Release.ps1        # Runtime release packaging
│   ├── Get-LanguageKeyReport.ps1 # Compares language catalogs with en-US (plural-aware)
│   ├── Report-LanguageKeys.ps1  # Prints the missing/extra language key report
│   └── Run-Tests.ps1            # Pester test runner (optionally bootstraps Pester)
└── Tests/                       # Pester tests for script and XAML contracts
```

By default, the script stores settings, backups and logs in `%LOCALAPPDATA%\Win11Debloat\`. If `LOCALAPPDATA` is undefined, it uses the script folder.

```text
%LOCALAPPDATA%\Win11Debloat\
├── LastUsedSettings.json        # Last used configuration
├── Preferences.json             # GUI preferences
├── Backups/                     # Registry backups
└── Logs/                        # Script logs
```

## Implementation Guidelines

### Best Practices

1. **Test Thoroughly**: Always test your changes on a Windows test environment before submitting. This includes undoing tweaks and running the script as another user and in Sysprep mode.
2. **Document Changes**: Update the `README.md`, wiki, and other relevant documentation.
3. **Follow Existing Patterns**: Look at existing implementations for guidance.
4. **Use Clear Naming**: Choose descriptive names for features, IDs, and registry files.
5. **Minimal Changes**: Registry files should only modify what's necessary. Avoid using policies where possible.
6. **Comment Your Code**: Add comments explaining your reasoning for complex logic in PowerShell scripts.
7. **Version Constraints**: Use `MinVersion` and `MaxVersion` if a feature only applies to specific Windows versions.
8. **Limit pull requests to 1 feature**: Keep pull requests limited to just one feature, this makes it easier to review your changes.

### Code Style

- Use **4 spaces** for indentation in PowerShell scripts
- Match the existing JSON indentation (2 spaces in the catalogs, 4 in `DefaultSettings.json`)
- Follow existing naming conventions
- Keep lines reasonable in length
- Use descriptive variable names
- Try to limit your indentation to a max of 4-5 levels, if possible.
- Use [Segoe Fluent Icon Assets](https://learn.microsoft.com/en-us/windows/apps/design/iconography/segoe-fluent-icons-font) for icons.

### Common Pitfalls

Avoid these common mistakes when contributing:

1. **Forgetting Get.ps1**: Declare new script parameters in both `Win11Debloat.ps1` and `Scripts/Get.ps1`. The launcher also explicitly declares `Dev`, `Verbose` and `WhatIf`.

2. **Missing Registry Files**: Every `RegistryKey` needs a matching file in `Regfiles/Sysprep/`, even if it only changes machine settings. Provide an undo file for reversible changes.

3. **Incorrect Registry Hives for Sysprep**: Replace every `HKEY_CURRENT_USER` prefix with `hkey_users\default` in the Sysprep file, including keys marked for deletion.

4. **Wrong Registry File Location**:
   - Main action files go in `Regfiles/`
   - Undo files go in `Regfiles/Undo/`
   - Sysprep files go in `Regfiles/Sysprep/`

5. **Not Testing Undo Functionality**: Always test that your undo registry file properly reverts all changes.

6. **Not Testing User/Sysprep Functionality**: Always test that your feature works when applied to another user or to the Windows default user with Sysprep. Sysprep changes can be tested by creating new users after running the script.

7. **Missing Category**: Setting `Category` to `null` leaves a feature out of the list of tweaks. Use this for options handled elsewhere, such as `CreateRestorePoint`.

8. **Hardcoded Paths**: When writing PowerShell logic, use `$PSScriptRoot` and script variables instead of hardcoded paths. This ensures the script works regardless of where it's installed.

9. **Missing Translation Entry**: New features, categories, UI groups and apps need matching [English entries](#localizing-ui-text). The tests check these even if the GUI can fall back to an ID.

10. **Catalog Version**: Keep `Version` at `"2.0"` in `Config/Apps.json` and `Config/Features.json` when adding entries. A format change also requires updating the startup checks in `Win11Debloat.ps1`.

## Implementing New Features

### Adding Support for a New App

> [!NOTE]
> The script generates the GUI app options from `Config/Apps.json`, using names and descriptions from `Config/Languages/<locale>/Apps.json` with English fallback.

To add a new app that can be removed via Win11Debloat:

1. **Find the AppId**: For an Appx app, find the package name with:

   ```powershell
   Get-AppxPackage | Select-Object Name, PackageFullName
   ```

   For a WinGet app, use `winget list` and use its `Id` value.

2. **Edit `Config/Apps.json`**: Add a new entry to the `"Apps"` array:

   ```json
   {
     "AppId": "AppPackageIdentifier",
     "SelectedByDefault": false,
     "Recommendation": "optional",
     "RemovalFunction": "Remove-AppxApp"
   }
   ```

   **Field Descriptions**:

   - `AppId`: The package name from `Get-AppxPackage` or the `Id` from
     `winget list`. Use exact IDs without wildcards. Use an array when one app
     requires multiple identifiers. Selecting the app targets all of them.
     Use the first ID as the translation key in the language catalog.
   - `SelectedByDefault`: Includes the app in the default removal list when `true`. Reserve this for widely recognized bloatware.
   - `Recommendation`: Indicates how strongly the app is recommended for removal. One of:
     - `safe` — safe to remove for most users
     - `optional` — can be safely removed if the user doesn't need the app
     - `unsafe` — should only remove if the user knows what they are doing
   - `RemovalFunction`: The PowerShell function that removes the app. One of:
     - `Remove-AppxApp` — remove as a standard Appx package via `Remove-AppxPackage` (most apps)
     - `Remove-WinGetApp` — remove via WinGet (`winget uninstall`). Use for non-Appx apps.
     - `Remove-OneDrive`, `Remove-Edge` and `Remove-Copilot` — special handling for these apps only

     If an app needs its own handling, add a function to `Scripts/AppRemoval/` that takes `-app` and `-targetUser` and returns a `New-AppRemovalOutcome` result. Import its file in `Win11Debloat.ps1` and add its name to `Get-AppRemovalFunctionNames` in `Scripts/AppRemoval/Remove-SelectedApps.ps1`.

3. **Add the English Translation Entry**: Add a user-friendly name and a short description of what the app does to `Config/Languages/en-US/Apps.json` (see [Localizing UI Text](#localizing-ui-text)).

   ```json
   {
     "AppPackageIdentifier": {
       "FriendlyName": "Display Name",
       "Description": "Brief description of the app"
     }
   }
   ```

   Other translations are optional. Missing translations fall back to English.

4. **Check app presets**: If the app belongs in a named preset such as Xbox gaming apps, add its ID to that preset's `AppIds` in `Config/Apps.json`. The GUI builds these options from `Presets` and displays each `Name` directly.

### Adding a New Feature

Features are defined in `Config/Features.json` and can modify Windows settings via registry files or PowerShell commands.

> [!NOTE]
> For simple features that just include a registry change, no actual coding is required in the main script except for adding the corresponding command-line parameters. The GUI is automatically built using the information in the Features.json file. See `DisableBackgroundApps` for an example.

#### 1a. Create the Registry File(s)

Save `.reg` files as UTF-16 LE with a BOM. For a reversible tweak, create these files under `Regfiles/`.

- **Apply file**: `Disable_YourFeature.reg`
- **Undo file**: `Undo/Enable_YourFeature.reg` (cover every affected value and avoid deleting whole keys)
- **Sysprep file**: `Sysprep/Disable_YourFeature.reg` (same filename as the main file)

Example registry file structure:

```reg
Windows Registry Editor Version 5.00

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\YourPath]
"SettingName"=dword:00000000
```

For `-Sysprep` and `-User`, repeat the same operations, replacing every `HKEY_CURRENT_USER` prefix with `hkey_users\default`. Leave machine keys unchanged. `HKEY_USERS\.DEFAULT` is a different hive.

```reg
Windows Registry Editor Version 5.00

[hkey_users\default\Software\Microsoft\Windows\CurrentVersion\YourPath]
"SettingName"=dword:00000000
```

#### 1b. Implement the Feature Logic

If your feature only imports registry files or removes a fixed list of apps, declare the applicable fields below. No custom function is needed.

For anything else, add a named function to `Scripts/Features/Feature-Actions.ps1` and set it as the feature's `ApplyFunction`. If it also needs custom undo logic, add a second function and set it as `UndoFunction`. These functions take no parameters, write their own progress header, support `-WhatIf` through `$script:Params` and return `$true` on success. Leave out the header in an `ApplyFunction` when the feature also has a `RegistryKey`, and in an `UndoFunction` when it also has a `RegistryUndoKey`, because the registry import already writes it. Add each new function to `Get-FeatureFunctionNames` in the same file.

#### 2. Add Feature to Features.json

Add your feature to the `"Features"` array in `Config/Features.json`:

```json
{
  "FeatureId": "YourFeatureId",
  "Category": "Privacy & Ads",
  "Priority": 1,
  "RegistryKey": "Disable_YourFeature.reg",
  "RegistryUndoKey": "Enable_YourFeature.reg",
  "RequiresReboot": false,
  "DisableWhenApplied": false,
  "MinVersion": null,
  "MaxVersion": null
}
```

**Field Descriptions**:

- `FeatureId`: Unique identifier matching the parameter in both entry points.
- `Category`: The category's `Name` in `Categories`, or `null` to omit the feature from the list of tweaks.
- `PresetCategoryIds`: Optional. Include a standalone checkbox in additional quick-select presets (`PrivacyAds` or `AI`) by listing their category IDs.
- `Priority`: Optional integer. Lower numbers appear first. Items without a priority follow in array order.
- `RegistryKey`: Filename to apply from `Regfiles/`, or `null` if there's no registry file.
- `RegistryUndoKey`: Undo filename without the folder, or `null` if there's no undo file. The script looks in `Regfiles/Undo/` first, then `Regfiles/`.
- `RegistryValues`: For custom registry changes, list the `Path` and `Name` of each value to back up. See `EnableNumLock`. The function writes the values.
- `ApplyFunction`: Optional. The function to run after `RegistryKey` is imported.
- `RemoveApps`: Optional. An array of unique app IDs to remove, after `ApplyFunction` has run. Undoing the feature does not reinstall them.
- `RemoveAppsForAllUsers`: Optional boolean. Set to `true` to remove these apps for all users, regardless of the selected app-removal target. Include every ID of each affected app.
- `UndoFunction`: Optional. The function to run after `RegistryUndoKey` is imported.
- `RequiresReboot`: Optional boolean. Set to `true` if the feature requires a system reboot to take effect.
- `DisableWhenApplied`: Optional boolean. Set to `true` to lock the checkbox when the GUI detects the tweak is already applied and can't undo it.
- `MinVersion` and `MaxVersion`: Inclusive Windows build numbers (e.g. `22000`), or `null` for no limit.

#### 3. Add Command-Line Parameter

Declare the `FeatureId` as a parameter in both `Win11Debloat.ps1` and `Scripts/Get.ps1`. Most features use a switch.

```powershell
[switch]$YourFeatureId,
```

For an option that controls how the script runs, such as `-Language`, add its name to `$script:ControlParams` in `Win11Debloat.ps1` instead of creating a feature entry.

#### 4. Add the English Translation Entry

Add a matching entry for your `FeatureId` to `Config/Languages/en-US/Features.json` (see [Localizing UI Text](#localizing-ui-text)). Labels, tooltips, and apply/undo messages belong only in the language catalogs.

#### 5. Add or Update Tests

Add or update Pester coverage for the new behavior, then run the full suite. `FeatureParameterContracts.Tests.ps1`, `CatalogActions.Tests.ps1` and `RegfileContents.Tests.ps1` check the definitions, actions and registry files.

### Adding a Feature to the Default Preset

> [!IMPORTANT]
> The default preset is intentionally conservative. Features added to it should be thoroughly tested and widely beneficial. When in doubt, leave the feature out of the default preset.

`Config/DefaultSettings.json` defines the tweaks for Default Mode, `-RunDefaults` and `-RunDefaultsLite`. Both switches load the same settings. Only `-RunDefaults` also selects the default app list.

**When to add a feature to the default preset:**

- The feature removes obvious bloatware or distractions
- The feature enhances privacy without breaking core functionality
- The feature is generally non-controversial and beneficial to most users
- The change can be easily reverted if needed

**When NOT to add a feature to the default preset:**

- The feature significantly changes core Windows behavior
- The feature might break applications or workflows for some users
- The feature is highly opinionated or preference-based
- The feature is experimental or not thoroughly tested

To add your feature to the default preset, edit `Config/DefaultSettings.json` and add a new entry to the `"Settings"` array:

```json
{
  "Name": "YourFeatureId",
  "Value": true
}
```

**Field Descriptions**:

- `Name`: Must exactly match the `FeatureId` from Features.json
- `Value`: Set to `true` to enable a switch. Keep the settings file's `Version` at `"1.0"`.

**Example:**

```json
{
  "Version": "1.0",
  "Settings": [
    {
      "Name": "CreateRestorePoint",
      "Value": true
    },
    {
      "Name": "DisableTelemetry",
      "Value": true
    },
    {
      "Name": "YourFeatureId",
      "Value": true
    }
  ]
}
```

### Adding a Category

To add a new category for organizing features:

- Add a new category entry to the `"Categories"` array in `Config/Features.json`:

  ```json
  {
    "CategoryId": "YourCategoryId",
    "Name": "Your Category Name",
    "Icon": "&#xE####;"
  }
  ```

  `CategoryId` is required for tweak presets and localization. `Name` must match the `Category` value on features and groups. Add the display label to `Config/Languages/en-US/Categories.json`, keyed by `CategoryId`.

  Put the category in display order. To show it directly below another category without moving the other categories to different columns, place it after that category and set the optional `PlaceBelow` to that category's `Name`. The GUI only considers categories used by at least one feature. It also builds the wiki help link from `Name`, so check that the corresponding Features heading matches.

> [!TIP]
> Use [Segoe Fluent Icon Assets](https://learn.microsoft.com/en-us/windows/apps/design/iconography/segoe-fluent-icons-font) for icon codes.

### Adding UI Groups

UI Groups allow features to be grouped together in the GUI with a combobox
(dropdown) selection. Add the group to the top-level `"UiGroups"` array in
`Config/Features.json` and use a unique `GroupId`:

```json
{
  "GroupId": "UniqueGroupId",
  "Category": "Your Category Name",
  "Priority": 1,
  "Values": [
    {
      "FeatureIds": ["FeatureId1"]
    },
    {
      "FeatureIds": ["FeatureId2"]
    }
  ]
}
```

> [!IMPORTANT]
> Define each `FeatureId` in `Features` first. Grouped features don't get separate controls. The GUI filters options by Windows build. If only one option remains, it is shown as a checkbox instead.

Add a matching entry for your `GroupId` to `Config/Languages/en-US/Features.json` (see [Localizing UI Text](#localizing-ui-text)) so the GUI shows your `Label`/`ToolTip`/option text instead of the raw `GroupId`.

### Localizing UI Text

Put GUI text in `Config/Languages/en-US/`. Use translation keys in XAML and PowerShell and keep display text out of `Config/Features.json`.

- `Config/Languages/en-US/Features.json`, under `"Features"`, keyed by `FeatureId`: `Label` describes the feature, `ToolTip` explains its impact, and `ApplyText` is the operation message. For features supporting undo, also add `UndoLabel` and `ApplyUndoText`.
- `Config/Languages/en-US/Features.json`, under `"UiGroups"`, keyed by `GroupId`. Add `Label`, `ToolTip`, and a `Values` object mapping the first feature ID in each option to its display text.
- `Config/Languages/en-US/Categories.json`, keyed by `CategoryId`. Add a `Label` for every new category.
- `Config/Languages/en-US/Apps.json`, keyed by `AppId`. Add `FriendlyName` and `Description` for every new app.
- `Config/Languages/en-US/Chrome.json`, a flat key/value map for static GUI chrome: buttons, dialog titles, tooltips not tied to a specific Feature/Category/UiGroup. Add a key here only for new static text, and reference it from XAML with a `%LANG:YourKey%` marker or from PowerShell with `Get-Translation -Key 'YourKey'`.

Check for an existing `Chrome.json` key with the same English text before adding a new one. Two keys holding identical strings is duplication waiting to drift.

Internal errors that indicate a programming mistake can stay in English.

A new language is its own pull request, not something bundled with unrelated changes.

### Adding a New Language

1. **Create the language folder**: Copy `Config/Languages/en-US/` to `Config/Languages/<culture-code>/` using a .NET culture code such as `nl-NL`. The GUI discovers folders with all four files. In Auto mode it tries the Windows display language, then a matching language prefix, then `en-US`. Traditional Chinese variants prefer `zh-TW`.

2. **Translate the four files** (`Chrome.json`, `Features.json`, `Categories.json`, `Apps.json`) in UTF-8. Preserve key names and placeholders like `{0}` and `{1}`. Omit unfinished translations so the GUI falls back to English. Blank strings fail the tests. Use the exact translated App Removal tab name in the current and target user scope descriptions.

3. **Check the plural rule** in `Get-PluralCategory` (`Scripts/FileIO/Import-LanguageFile.ps1`). The default returns `one` for 1 and `other` otherwise. Add a language prefix case only if needed. For example, Ukrainian (`uk`) uses `one`, `few` and `many`. Give each plural key in `Chrome.json` the suffixes your rule returns (see `ImportExportAppsSelected` in `uk-UA`). An extra `_other` form is allowed.

4. **Check your keys**. Compare your language with `en-US`:

   ```powershell
   .\Tools\Report-LanguageKeys.ps1 -LanguageCode 'nl-NL'
   ```

   Missing keys fall back to English. Check extra keys for typos or unused plural forms. If the report says `could not load all catalogs`, check the folder name and the four files.

5. **Test it**. Run `.\Win11Debloat.ps1 -Language '<culture-code>'` to launch the GUI in that language regardless of your Windows display language, and click through every tab, dialog, and tooltip.

## Submitting a Pull Request

1. **Commit your changes** with clear, descriptive commit messages:

   ```powershell
   git add .
   git commit -m "Add feature: Description of your changes"
   ```

2. **Push to your fork**:

   ```powershell
   git push origin feature/your-feature-name
   ```

3. **Create a Pull Request** on GitHub:

   - Go to the original Win11Debloat repository
   - Click "New Pull Request"
   - Select `Raphire/Win11Debloat` and `master` as the base, then your fork and branch as the head
   - Provide a clear description of your changes. For registry changes, include the registry keys used
   - Describe how you tested the change and reference any related issues

4. **Respond to feedback**: Be prepared to make adjustments based on code review feedback.

# Questions?

If you have questions about contributing, feel free to:

- Open a [discussion](https://github.com/Raphire/Win11Debloat/discussions)
- Comment on an existing issue
- Ask in your pull request
