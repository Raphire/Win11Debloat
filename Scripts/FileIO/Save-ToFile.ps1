<#
    .SYNOPSIS
        Serializes a configuration hashtable to a UTF-8 JSON file.

    .PARAMETER Config
        The configuration data to serialize.

    .PARAMETER FilePath
        The destination file path.

    .PARAMETER MaxDepth
        The maximum object depth passed to ConvertTo-Json.

    .OUTPUTS
        System.Boolean. $true when the file is written; otherwise $false.
#>
function Save-ToFile {
    param (
        [Parameter(Mandatory=$true)]
        [hashtable]$Config,

        [Parameter(Mandatory=$true)]
        [string]$FilePath,

        [Parameter(Mandatory=$false)]
        [int]$MaxDepth = 10
    )

    try {
        $directory = Split-Path -Parent $FilePath
        if ($directory) { [void][System.IO.Directory]::CreateDirectory($directory) }
        $Config | ConvertTo-Json -Depth $MaxDepth | Set-Content -LiteralPath $FilePath -Encoding UTF8 -ErrorAction Stop
        return $true
    }
    catch {
        Write-Error "Failed to write '$FilePath': $($_.Exception.Message)"
        return $false
    }
}
