<#
    .SYNOPSIS
    Returns a list of installed apps from winget as structured objects.

    .DESCRIPTION
    Runs `winget list` and parses the output into PSCustomObject arrays.
    Use -NonBlocking to keep the UI responsive in GUI mode; otherwise
    runs synchronously with an optional timeout.

    Reads the columns at the positions of the header. A row that does not
    line up with the header is split on two or more spaces instead. When a row
    still cannot be read reliably, the whole list is rejected, because an app
    could be missing from it.

    .PARAMETER TimeOut
    Maximum seconds to wait for winget to complete. Default is 10.

    .PARAMETER NonBlocking
    When set, runs via Invoke-NonBlocking so the GUI thread stays responsive.

    .OUTPUTS
    PSCustomObject[] with Name and Id properties. Returns $null on
    failure or when the table is incomplete. Older WinGet versions shorten
    long IDs, which then end with an ellipsis. See Test-AppInShortenedWingetId.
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
                    if ($LASTEXITCODE -ne 0) { return $null }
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
                if ($lines[$i] -match '^-{3,}\s*$') {
                    $dataStart = $i + 1
                    if ($i -gt 0) { $header = $lines[$i - 1] }
                    break
                }
            }

            # A missing table separator means the output is malformed or empty
            if ($dataStart -lt 0) {
                return $null
            }

            $apps = [System.Collections.Generic.List[object]]::new()

            # WinGet aligns the columns by display width. Give each full-width character or emoji a second
            # position and combining marks none, so that a position in the text is a column.
            $toColumns = {
                param($text)
                $text = $text -replace '[\p{M}\u200D]', ''
                [regex]::Replace($text, '[\u1100-\u115F\u231A\u231B\u23E9-\u23EC\u23F0\u23F3\u25FD\u25FE\u2614\u2615\u2648-\u2653\u267F\u2693\u26A1\u26AA\u26AB\u26BD\u26BE\u26C4\u26C5\u26CE\u26D4\u26EA\u26F2\u26F3\u26F5\u26FA\u26FD\u2705\u270A\u270B\u2728\u274C\u274E\u2753-\u2755\u2757\u2795-\u2797\u27B0\u27BF\u2B1B\u2B1C\u2B50\u2B55\u2E80-\u303E\u3041-\uA4CF\uA960-\uA97F\uAC00-\uD7A3\uF900-\uFAFF\uFE30-\uFE6F\uFF00-\uFF60\uFFE0-\uFFE6]', "`$0`0")
            }

            # The first three columns are Name, Id and Version. A translated label can contain a single space.
            $columnStarts = @([regex]::Matches((& $toColumns $header), '\S+(?: \S+)*') | ForEach-Object { $_.Index })
            if ($columnStarts.Count -lt 3) { return $null }
            $idStart = $columnStarts[1]
            $versionStart = $columnStarts[2]

            for ($i = $dataStart; $i -lt $lines.Count; $i++) {
                $line = $lines[$i]
                if ($line.Trim() -eq '') { continue }

                try {
                    $row = & $toColumns $line
                    # A split within the name must not make a short row look complete.
                    if ($row.TrimEnd().Length -le $versionStart) { return $null }
                    $idColumn = $row.Substring($idStart, $versionStart - $idStart).Trim()
                    if (-not $idColumn) { return $null }
                    if ($row[$idStart] -ne ' ' -and
                        $row[$idStart - 1] -eq ' ' -and $row[$versionStart - 1] -eq ' ' -and
                        # A joined emoji shifts the row, which can put the end of the name and its padding in the ID
                        $idColumn -notmatch '\s{2}') {
                        # A blank version must not shift Source into its place.
                        if ($row[$versionStart] -eq ' ') { return $null }
                        $name = $row.Substring(0, $idStart).Replace("`0", '').Trim()
                        $id   = $idColumn.Replace("`0", '')
                    }
                    else {
                        # A wide name may shift both columns right. Reject splits inside the name
                        # or beyond the ID column, where Version would be mistaken for the ID.
                        $fields = [regex]::Matches($row, '\S+(?: \S+)*')
                        if ($fields.Count -lt 3 -or $fields[1].Index -lt $idStart -or
                            $fields[1].Index -ge $versionStart -or $fields[2].Index -lt $versionStart) { return $null }

                        # The ID and version should shift together. Allow one column of padding
                        # difference, but do not accept Source in place of a missing version.
                        $idWidth = $fields[2].Index - $fields[1].Index
                        if ([Math]::Abs($idWidth - ($versionStart - $idStart)) -gt 1) { return $null }

                        $original = [regex]::Split($line.Trim(), '\s{2,}')
                        $name = $original[0]
                        $id   = $original[1]
                    }

                    if (-not $name -or -not $id) { return $null }
                    # Only local IDs (such as ARP\Machine\...) can contain spaces.
                    if ($id -match '\s' -and $id -notlike '*\*') { return $null }

                    $null = $apps.Add([PSCustomObject]@{
                        Name = $name
                        Id   = $id
                    })
                }
                catch {
                    return $null
                }
            }

            # A header alone cannot confirm absence, nor can a table with skipped rows.
            if ($apps.Count -eq 0) { return $null }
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
