# Win11Debloat

[![GitHub Release](https://img.shields.io/github/v/release/Raphire/Win11Debloat?style=for-the-badge&label=Latest%20release)](https://github.com/Raphire/Win11Debloat/releases/latest)
[![Join the Discussion](https://img.shields.io/badge/Join-the%20Discussion-2D9F2D?style=for-the-badge&logo=github&logoColor=white)](https://github.com/Raphire/Win11Debloat/discussions)
[![Documentation](https://img.shields.io/badge/Documentation-_?style=for-the-badge&logo=bookstack&color=grey)](https://github.com/Raphire/Win11Debloat/wiki/)

Win11Debloat is a lightweight, easy-to-use PowerShell script that helps you declutter and customize Windows 10 and 11. Remove preinstalled apps, disable telemetry, get rid of ads and suggestions, and much more. No installation required!

How much you want to change is entirely up to you. Start with the recommended settings in Default Mode or select individual changes in Custom Mode. You can always review your selection before anything is applied.

For power users and system administrators, Win11Debloat offers a command-line interface, support for Windows Audit Mode and the ability to apply changes to other user accounts. You can also export and import your settings to easily apply the same configuration across multiple PCs. See our [wiki](https://github.com/Raphire/Win11Debloat/wiki) for more information.

![Win11Debloat Menu](/Assets/Images/menu.png)

## Getting Started

> [!WARNING]
> While Win11Debloat is designed to be safe and reliable, some changes may affect Windows functionality. Always review your selected changes and use the script at your own risk.

### Quick Start

Open PowerShell or a PowerShell tab in Windows Terminal and run the following command:

```PowerShell
irm "https://debloat.raphi.re" | iex
```

Once Win11Debloat opens, follow the on-screen instructions.

> [!TIP]
> Win11Debloat supports [command-line parameters](https://github.com/Raphire/Win11Debloat/wiki/Command%E2%80%90line-Interface) to customize how the script runs.

### Alternative Methods

<details>
  <summary>Download and run Win11Debloat manually</summary>

  1. Download `Win11Debloat.zip` from the [latest release](https://github.com/Raphire/Win11Debloat/releases/latest) and extract its contents.

  2. Open the extracted folder and double-click `Run.bat`.

  3. Accept the Windows prompt to run as administrator and follow the on-screen instructions.

  If the console closes immediately, try the advanced method below.
</details>

<details>
  <summary>Run the downloaded script in PowerShell (Advanced)</summary>

  1. Download `Win11Debloat.zip` from the [latest release](https://github.com/Raphire/Win11Debloat/releases/latest) and extract its contents.

  2. Open Windows PowerShell 5.1 as an administrator.

  3. Allow scripts to run for the current PowerShell session:

     ```PowerShell
     Set-ExecutionPolicy Bypass -Scope Process -Force
     ```

  4. Navigate to the extracted folder, for example `cd C:\Win11Debloat`.

  5. Run the script and follow the on-screen instructions:

     ```PowerShell
     .\Win11Debloat.ps1
     ```
</details>

## Features

> [!NOTE]
> You can undo most changes in Win11Debloat and reinstall most removed apps through the Microsoft Store. Automatic registry backups and optional system restore points offer additional protection. See [Reverting Changes](https://github.com/Raphire/Win11Debloat/wiki/Reverting-Changes) for details.

### App Removal

- Remove [preinstalled apps](https://github.com/Raphire/Win11Debloat/wiki/App-Removal) from Microsoft and third parties.
- Remove bloatware preinstalled by PC manufacturers.
- Choose individual apps or use a preset.
- Remove apps for the current user or all users.

### Windows Tweaks

- Disable telemetry, tracking and targeted advertising.
- Remove ads, suggestions and promotional content throughout Windows.
- Disable Copilot, Recall and other AI features in Windows and supported applications.
- Disable unwanted features in Edge, Chrome and Brave.
- Configure Windows Update and automatic restarts.
- Prevent Windows from automatically installing manufacturer and device companion apps.
- Adjust Windows notifications, startup behavior and more.

### Personalization

- Customize the Start menu, taskbar and Windows Search.
- Customize how File Explorer looks and works.
- Change the Windows theme and visual effects.
- Customize how Windows handles multitasking and window snapping.

### Automation & Deployment

- Export your settings and import them on another PC.
- Automate setup with the [command-line interface](https://github.com/Raphire/Win11Debloat/wiki/Command%E2%80%90line-Interface).
- Apply changes to [another user](https://github.com/Raphire/Win11Debloat/wiki/Advanced-Features#running-as-another-user) or set defaults for new users with [Sysprep mode](https://github.com/Raphire/Win11Debloat/wiki/Advanced-Features#sysprep-mode) on Windows 11.

See the [feature guide](https://github.com/Raphire/Win11Debloat/wiki/Features) for more options and details.

## Support the Project

If Win11Debloat helped you, please consider buying me a cup of coffee to support my work.

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/M4M5C6UPC)

## Community & Contributions

- **Need help?** Take a look at our [FAQ](https://github.com/Raphire/Win11Debloat/wiki#frequently-asked-questions) or ask a question in [Discussions](https://github.com/Raphire/Win11Debloat/discussions).
- **Found a bug?** Help us improve Win11Debloat by [opening an issue](https://github.com/Raphire/Win11Debloat/issues).
- **Want to contribute?** We welcome contributions of all kinds! See our [Contributing Guidelines](https://github.com/Raphire/Win11Debloat/blob/master/.github/CONTRIBUTING.md) to get started.

## License

Win11Debloat is licensed under the MIT license. See the [LICENSE](LICENSE) file for more information.
