# Shows the CLI app removal menu and prompts the user to select which apps to remove.
function Show-CliAppRemoval {
    Write-CliHeader "App Removal"

    Write-Output "> Opening app selection form..."

    $result = Show-AppSelectionWindow

    if ($result -eq $true) {
        $appCount = @(Get-UniqueAppIds $script:SelectedApps).Count
        Write-Output "You have selected $appCount $(if ($appCount -eq 1) { 'app' } else { 'apps' }) for removal for $(Get-FriendlyTargetUserName)"
        Add-Parameter 'RemoveApps'
        Add-Parameter 'Apps' ($script:SelectedApps -join ',')

        # Suppress prompt if Silent parameter was passed
        if (-not $Silent) {
            Write-Output ""
            Write-Output ""
            Write-Output "Press enter to remove the selected apps or press CTRL+C to quit..."
            Read-Host | Out-Null
            Write-CliHeader "App Removal"
        }

        # Save after the confirmation, so that cancelling keeps the previous settings
        Save-Settings
    }
    else {
        Write-Host "Selection was cancelled, no apps have been removed" -ForegroundColor Red
        Wait-ForKeyPress -ExitCode 3
    }
}