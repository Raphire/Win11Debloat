<#
    .SYNOPSIS
    Checks whether an exit code of the Chromium uninstaller means that the app was uninstalled.

    .DESCRIPTION
    Edge and Copilot use this uninstaller. It returns 19 for a successful uninstall and 29 when
    a restart is required. 0 also counts as success. Codes such as 20 (failed) and 21 (cancelled)
    are failures.

    .PARAMETER ExitCode
    The exit code of the uninstaller, as a number or text. It has no type, because a missing code
    would otherwise become 0.

    .OUTPUTS
    System.Boolean.
#>
function Test-ChromiumUninstallSuccess {
    param($ExitCode)

    return $ExitCode -in 0, 19, 29
}
