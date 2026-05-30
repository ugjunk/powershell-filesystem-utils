# Define the target directory (Change this to your specific path, or use "." for current directory)
$targetDir = "."

# Get all .zip files in the directory
$zipFiles = Get-ChildItem -Path $targetDir -Filter "*.zip" -File

# Initialize a flag to track if conflicts were found
$conflictFound = $false

Write-Host "Scanning for naming conflicts..." -ForegroundColor Cyan
Write-Host "----------------------------------"

foreach ($zip in $zipFiles) {
    # Get the name of the zip without the .zip extension
    $zipBaseName = $zip.BaseName
    
    # Construct the potential directory path
    $potentialDirPath = Join-Path -Path $targetDir -ChildPath $zipBaseName
    
    # Check if a directory with that name already exists
    if (Test-Path -Path $potentialDirPath -PathType Container) {
        Write-Host "CONFLICT FOUND: '$($zip.Name)' matches existing directory '$zipBaseName\'" -ForegroundColor Yellow
        $conflictFound = $true
    }
}

if (-not $conflictFound) {
    Write-Host "All clear! No conflicting directories found." -ForegroundColor Green
}