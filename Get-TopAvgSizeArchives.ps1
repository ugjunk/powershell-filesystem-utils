<#
.SYNOPSIS
    Scans all archive files under the current folder (zip, tar, gz, 7z, …),
    computes the average size of the files *inside* each archive, and returns
    the ten archives with the largest average un‑compressed file size.

.DESCRIPTION
    1️⃣ Locate every archive file (including the first part of multi‑part archives).  
    2️⃣ Treat a multi‑part series (e.g. *.7z.001, *.7z.002*) as a single logical archive.  
    3️⃣ For each archive:
        • Show progress “x/y files checked”.
        • Skip the archive early if its **compressed** size cannot beat the current
          10th‑place average (optimisation).
        • Run 7‑Zip (`7z.exe l -slt`) to list its contents.
        • If 7‑Zip reports an error (corrupt, password‑protected, missing part …) skip it.
        • Compute total un‑compressed size, file count, average size, and total
          compressed size (sum of all parts).
    4️⃣ Keep a sorted **array** of the best ten candidates.  
    5️⃣ Output a table with relative archive path, number of files, average size (GB),
       and total archived size (GB).

.NOTES
    * Requires 7‑Zip CLI at: C:\Program Files\7-Zip\7z.exe
    * Works on Windows PowerShell 5.1 **and** PowerShell 7+.
#>

# ------------------------------------------------------------
# Configuration
# ------------------------------------------------------------
$sevenZipPath = 'C:\Program Files\7-Zip\7z.exe'

# Add / remove extensions here (case‑insensitive regex)
$ExtPattern = '\.(zip|tar|gz|tgz|7z|rar|bz2|xz)$'

# ------------------------------------------------------------
# Helper – make an absolute path relative to the start folder
# ------------------------------------------------------------
function Get-RelativePath {
    param (
        [Parameter(Mandatory)][string] $AbsolutePath
    )
    try {
        # PowerShell 7+ – .NET Core method
        return [System.IO.Path]::GetRelativePath((Get-Location).ProviderPath, $AbsolutePath)
    }
    catch {
        # Windows PowerShell 5.1 fallback
        $rel = Resolve-Path -LiteralPath $AbsolutePath -Relative -ErrorAction SilentlyContinue
        if ($rel -is [string]) { return $rel } else { return $rel.Path }
    }
}

# ------------------------------------------------------------
# 1️⃣ Find every file that looks like an archive (including split parts)
# ------------------------------------------------------------
$allFiles = Get-ChildItem -Path . -File -Recurse -Force -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Name -match $ExtPattern -or $_.Name -match '\.001$|\.part01$'
            }

# ------------------------------------------------------------
# 2️⃣ Group split‑volume archives so they are treated as ONE archive
# ------------------------------------------------------------
$archiveGroups = @{}
foreach ($f in $allFiles) {
    # Detect a split part (e.g. *.7z.001* or *.part01*)
    if ($f.Name -match '^(.*?)(\.(\d{3})|\.part0?1)$') {
        $base = $Matches[1]                         # e.g. "mybackup.7z"
        if (-not $archiveGroups.ContainsKey($base)) {
            $archiveGroups[$base] = [System.Collections.Generic.List[object]]::new()
        }
        $archiveGroups[$base].Add($f)
    }
    else {
        # Single‑file archive – use its full name as a unique key
        $key = $f.FullName
        $archiveGroups[$key] = [System.Collections.Generic.List[object]]::new()
        $archiveGroups[$key].Add($f)
    }
}

# Convert the hashtable into an ordered array of archive objects
$archiveList = $archiveGroups.GetEnumerator() | ForEach-Object {
    $_.Value.Sort({ $_1.FullName.CompareTo($_2.FullName) })   # keep part order correct
    [pscustomobject]@{
        BaseKey = $_.Key
        Parts   = $_.Value
    }
}
$totalArchives = $archiveList.Count
Write-Host "`nFound $totalArchives archive file(s) to examine.`n"

# ------------------------------------------------------------
# 3️⃣ Initialise the Top‑10 container (always an **array**)
# ------------------------------------------------------------
$script:top10 = @()   # empty array – never $null or a single PSObject

# ------------------------------------------------------------
# 4️⃣ Process each archive, showing progress
# ------------------------------------------------------------
$processed = 0
foreach ($archive in $archiveList) {
    $processed++
    Write-Host ("{0}/{1} files checked" -f $processed, $totalArchives)

    # ---- total compressed size (sum of all parts) ----
    $totalCompressedBytes = ($archive.Parts | Measure-Object -Property Length -Sum).Sum
    $totalCompressedGB    = $totalCompressedBytes / 1GB

    # ---- early‑skip optimisation ----------------------
    if ($script:top10.Count -eq 10) {
        $smallestAvg = $script:top10[-1].AvgSizeGB   # after sorting descending the last entry is the smallest
        if ($totalCompressedGB -lt $smallestAvg) { continue }
    }

    # ---- first part is what we hand to 7‑Zip ----------
    $firstPart = $archive.Parts[0].FullName

    # ---- ask 7‑Zip for a detailed list ---------------
    $sevenZipArgs = @('l', '-slt', $firstPart)
    $output = & "$sevenZipPath" @sevenZipArgs 2>&1
    $exitCode = $LASTEXITCODE

    # ---- skip bad archives (corrupt, password‑protected, missing part, …) ----------
    if ($exitCode -ne 0 -or $output -match '(?i)Error|Wrong password|Can not open|Unexpected end of data') {
        continue
    }

    # ---- parse the SLT output -------------------------
    $totalUncompressed = 0
    $fileCount = 0
    $curSize = $null
    $curAttr = $null

    foreach ($line in $output) {
        if ($line -match '^Size\s*=\s*(\d+)$') {
            $curSize = [long]$Matches[1]
        }
        elseif ($line -match '^Attributes\s*=\s*(.+)$') {
            $curAttr = $Matches[1].Trim()
        }
        elseif ($line -match '^Path\s*=') {
            # End of a file entry – count it only if it is NOT a directory
            if ($curAttr -and $curAttr -notmatch 'D') {
                $fileCount++
                $totalUncompressed += $curSize
            }
            $curSize = $null
            $curAttr = $null
        }
    }

    # No regular files inside? → ignore this archive
    if ($fileCount -eq 0) { continue }

    $avgSizeGB = ($totalUncompressed / $fileCount) / 1GB

    # ---- build the result record -----------------------
    $relativePath = Get-RelativePath -AbsolutePath $firstPart
    $record = [pscustomobject]@{
        ArchivePath        = $relativePath
        FileCount          = $fileCount
        AvgSizeGB          = [double]$avgSizeGB
        TotalArchiveSizeGB = [double]$totalCompressedGB
    }

    # ---- insert into the top‑10 list ------------------
    $script:top10 = $script:top10 + $record               # add the new record
    # Sort and keep only the 10 best – wrap in @() so we always keep an **array**
    $script:top10 = @(
        $script:top10 |
        Sort-Object -Property AvgSizeGB -Descending |
        Select-Object -First 10
    )
}

# ------------------------------------------------------------
# 5️⃣ Final output
# ------------------------------------------------------------
if ($script:top10.Count -eq 0) {
    Write-Warning "No usable archives were found."
    return
}

Write-Host "`nTop 10 archives by average file size (un‑compressed):`n"
$script:top10 |
    Sort-Object -Property AvgSizeGB -Descending |
    Format-Table -AutoSize @{
        Name = 'Archive';          Expression = { $_.ArchivePath }
    }, @{
        Name = 'Files';            Expression = { $_.FileCount }
    }, @{
        Name = 'AvgSize (GB)';     Expression = { ('{0:N2}' -f $_.AvgSizeGB) }
    }, @{
        Name = 'TotalSize (GB)';   Expression = { ('{0:N2}' -f $_.TotalArchiveSizeGB) }
    }