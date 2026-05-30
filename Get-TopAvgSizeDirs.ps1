<#
.SYNOPSIS
    Shows the 10 directories (under the current location) with the highest
    average file size, together with the total size of each directory.
    Paths are displayed **relative** to the start folder and sizes are shown
    in gigabytes.

.DESCRIPTION
    1. Recursively collect every file under the current folder.
    2. Group the files by their immediate parent directory.
    3. For each directory calculate:
       • File count
       • Total size (sum of all file lengths)
       • Average size (sum / count)
    4. Sort by average size (descending) and keep the top‑10.
    5. Output a table with relative paths and sizes formatted in GB.

.NOTES
    * Empty directories are ignored.
    * Hidden / system files are included (`-Force`). Remove `-Force` to skip them.
    * Works on Windows PowerShell 5.1 **and** PowerShell 7+.
#>

# ----------------------------------------------------------------------
# 1. Gather all files (including hidden/system) under the current folder
# ----------------------------------------------------------------------
$allFiles = Get-ChildItem -Path . -File -Recurse -Force -ErrorAction SilentlyContinue

# ----------------------------------------------------------------------
# 2. Group files by their *parent* directory (full path)
# ----------------------------------------------------------------------
$byDirectory = $allFiles | Group-Object -Property DirectoryName

# ----------------------------------------------------------------------
# Helper: Convert an absolute path to a path relative to the current location
# ----------------------------------------------------------------------
function Get-RelativePath {
    param (
        [Parameter(Mandatory)]
        [string] $AbsolutePath
    )

    try {
        # PowerShell 7+ – .NET Core method
        return [System.IO.Path]::GetRelativePath((Get-Location).ProviderPath, $AbsolutePath)
    }
    catch {
        # Windows PowerShell 5.1 fallback
        $rel = Resolve-Path -LiteralPath $AbsolutePath -Relative -ErrorAction SilentlyContinue
        if ($null -eq $rel) { return $AbsolutePath }   # should never happen

        if ($rel -is [string]) { return $rel }
        else { return $rel.Path }   # PathInfo object
    }
}

# ----------------------------------------------------------------------
# 3. Compute statistics for each directory
# ----------------------------------------------------------------------
$averages = $byDirectory | ForEach-Object {
    # Sum and average (both in bytes)
    $measure = $_.Group | Measure-Object -Property Length -Sum -Average
    $totalBytes = $measure.Sum
    $avgBytes   = $measure.Average

    if ($null -eq $avgBytes -or $totalBytes -eq 0) { return }   # safety – skip empty dirs

    [pscustomobject]@{
        Directory     = Get-RelativePath -AbsolutePath $_.Name   # relative path
        FileCount     = $_.Count
        TotalSizeBytes = [math]::Round($totalBytes)                # for possible later use
        TotalSizeGB    = $totalBytes / 1GB                         # double, formatted later
        AvgSizeBytes   = [math]::Round($avgBytes)                  # for sorting
        AvgSizeGB      = $avgBytes / 1GB
    }
} | Where-Object { $_.FileCount -gt 0 }

# ----------------------------------------------------------------------
# 4. Sort descending by average size and keep the top 10
# ----------------------------------------------------------------------
$top10 = $averages |
    Sort-Object -Property AvgSizeBytes -Descending |
    Select-Object -First 10

# ----------------------------------------------------------------------
# 5. Display the result (sizes shown in GB, two decimal places)
# ----------------------------------------------------------------------
if ($top10) {
    $top10 |
        Format-Table -AutoSize @{
            Name = 'Directory';      Expression = { $_.Directory }
        }, @{
            Name = 'Files';          Expression = { $_.FileCount }
        }, @{
            Name = 'AvgSize (GB)';   Expression = { ('{0:N2}' -f $_.AvgSizeGB) }
        }, @{
            Name = 'TotalSize (GB)'; Expression = { ('{0:N2}' -f $_.TotalSizeGB) }
        }
}
else {
    Write-Warning "No files were found under the current location."
}