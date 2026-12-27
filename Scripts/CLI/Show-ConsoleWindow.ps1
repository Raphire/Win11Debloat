# Restores the console window, because Get.ps1 starts the script minimized when it opens the GUI
function Show-ConsoleWindow {
    # An error here would end the script before it can continue in CLI mode
    try {
        $console = Add-Type -Namespace Win11Debloat -Name ConsoleWindow -PassThru -MemberDefinition @'
            [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
            [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int command);
'@
        $restore = 9
        $null = $console::ShowWindow($console::GetConsoleWindow(), $restore)
    }
    catch {
        Write-Verbose "Unable to restore the console window: $($_.Exception.Message)"
    }
}
