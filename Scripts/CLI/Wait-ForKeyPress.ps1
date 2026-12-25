<#
    .SYNOPSIS
    Waits for user acknowledgement, then exits the script.

    .PARAMETER ExitCode
    Process exit code to return after acknowledgement. Defaults to 0.
#>
function Wait-ForKeyPress {
    param(
        [int]$ExitCode = 0
    )

    # Suppress prompt if Silent parameter was passed
    if (-not $Silent) {
        # Callers can discard or capture the output, so write directly to the console
        Write-Host ""
        Write-Host "Press any key to exit..."
        $null = [System.Console]::ReadKey()
    }

    Stop-Transcript
    Exit $ExitCode
}
