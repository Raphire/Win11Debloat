<#
    .SYNOPSIS
    Returns a list of installed apps from winget as structured objects.

    .DESCRIPTION
    Runs `winget list` and parses the output into PSCustomObject arrays.
    Use -NonBlocking to keep the UI responsive in GUI mode; otherwise
    runs synchronously with an optional timeout.

    Reads the columns at the positions of the header. A row that does not
    line up with the header is split on two or more spaces instead.

    .PARAMETER TimeOut
    Maximum seconds to wait for winget to complete. Default is 10.

    .PARAMETER NonBlocking
    When set, runs via Invoke-NonBlocking so the GUI thread stays responsive.

    .OUTPUTS
    PSCustomObject[] with Name and Id properties. Returns $null on
    failure, or an empty array when winget succeeds but lists no apps.
#>
function Get-WingetInstalledApps {
    param (
        [int]$TimeOut = 10,
        [switch]$NonBlocking
    )

    if (-not $script:WingetInstalled) { return $null }

    $fetchBlock = {
        param($timeOut)
        $job = Start-Job {
            $rawOutput = $null
            try {
                $originalEncoding = [Console]::OutputEncoding
                [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new()
                try {
                    $rawOutput = winget list --accept-source-agreements --disable-interactivity
                }
                finally {
                    [Console]::OutputEncoding = $originalEncoding
                }
                return $rawOutput
            }
            catch {
                return $null
            }
        }

        $done = $job | Wait-Job -Timeout $timeOut
        if ($done) {
            $result = Receive-Job -Job $job
            Remove-Job -Job $job -ErrorAction SilentlyContinue

            if (-not $result) { return $null }

            # winget list outputs:
            #   [progress line] / [blank] / header / --- separator / data rows
            $textOutput = $result -join "`n"
            $lines = $textOutput -split "`r`n|`n"

            # Find the separator line to know where data starts
            $dataStart = -1
            $header = ''
            for ($i = 0; $i -lt $lines.Count; $i++) {
                if ($lines[$i] -match '^-{3,}') {
                    $dataStart = $i + 1
                    if ($i -gt 0) { $header = $lines[$i - 1] }
                    break
                }
            }

            # A missing table separator means the output is malformed or empty
            if ($dataStart -lt 0) {
                return $null
            }

            if ($dataStart -ge $lines.Count) {
                return ,@()
            }

            $apps = [System.Collections.Generic.List[object]]::new()

            # WinGet aligns the columns by display width. Give each full-width character a second
            # position and combining marks none, so that a position in the text is a column.
            $toColumns = {
                param($text)
                $text = $text -replace '[\p{M}\u200D]', ''
                [regex]::Replace($text, '[\u1100-\u115F\u2E80-\u303E\u3041-\uA4CF\uA960-\uA97F\uAC00-\uD7A3\uF900-\uFAFF\uFE30-\uFE6F\uFF00-\uFF60\uFFE0-\uFFE6]', "`$0`0")
            }

            # The first three columns are Name, Id and Version. A translated label can contain a single space.
            $columnStarts = @([regex]::Matches((& $toColumns $header), '\S+(?: \S+)*') | ForEach-Object { $_.Index })
            $idStart = $columnStarts[1]
            $versionStart = $columnStarts[2]

            for ($i = $dataStart; $i -lt $lines.Count; $i++) {
                $line = $lines[$i]
                if ($line.Trim() -eq '') { continue }

                try {
                    $row = & $toColumns $line
                    if ($versionStart -and $row.Length -gt $versionStart -and $row[$idStart] -ne ' ' -and
                        $row[$idStart - 1] -eq ' ' -and $row[$versionStart - 1] -eq ' ' -and
                        # A joined emoji shifts the row, which can put the end of the name and its padding in the ID
                        $row.Substring($idStart, $versionStart - $idStart).Trim() -notmatch '\s{2}') {
                        $name = $row.Substring(0, $idStart).Replace("`0", '').Trim()
                        $id   = $row.Substring($idStart, $versionStart - $idStart).Replace("`0", '').Trim()
                    }
                    else {
                        # The row does not line up with the header, so split on 2+ spaces instead.
                        $fields = [regex]::Split($line.Trim(), '\s{2,}')
                        if ($fields.Count -lt 2) { continue }

                        $name = $fields[0].Trim()
                        $id   = $fields[1].Trim()
                    }

                    if (-not $id) { continue }

                    $null = $apps.Add([PSCustomObject]@{
                        Name = $name
                        Id   = $id
                    })
                }
                catch {
                    # Skip lines that can't be parsed
                }
            }

            return ,@($apps)
        }

        Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
        return $null
    }

    if ($NonBlocking) {
        return Invoke-NonBlocking -ScriptBlock $fetchBlock -ArgumentList $TimeOut
    }
    else {
        return & $fetchBlock $TimeOut
    }
}
