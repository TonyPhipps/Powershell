<#
.SYNOPSIS
    Renames files by replacing text matching a regular expression in their file names.

.DESCRIPTION
    Scans files under a specified root folder (optionally recursively) for matching
    file types, evaluates a regular expression pattern against each file's name
    (including extension) or base name, and renames matching files using a replacement
    expression. Supports -WhatIf and -Confirm via ShouldProcess.

.PARAMETER Path
    Root folder to search. Defaults to the current directory.

.PARAMETER Pattern
    Regular expression pattern to match in the file name.

.PARAMETER Replacement
    Replacement string or regex substitution expression (for example, '$1' or '${name}').

.PARAMETER FileType
    One or more file extensions or filter patterns to include (for example, '.ps1',
    '*.txt', 'json', or '*.log'). Leading dots or wildcards are normalized automatically.

.PARAMETER Recurse
    Include subdirectories under Path when specified.

.PARAMETER ExcludeExtension
    When specified, matches and replaces against the file name without its extension,
    preserving the original extension unchanged.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param (
    [Parameter(Position = 0)]
    [ValidateNotNullOrEmpty()]
    [string]$Path = ".",

    [Parameter(Mandatory = $true, Position = 1)]
    [ValidateNotNullOrEmpty()]
    [string]$Pattern,

    [Parameter(Mandatory = $true, Position = 2)]
    [AllowEmptyString()]
    [string]$Replacement,

    [Parameter(Position = 3)]
    [string[]]$FileType = @("*"),

    [Parameter()]
    [switch]$Recurse,

    [Parameter()]
    [switch]$ExcludeExtension
)

Set-StrictMode -Version Latest

if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
    throw "Root folder '$Path' does not exist or is not a directory."
}

$resolvedRoot = (Resolve-Path -LiteralPath $Path).ProviderPath

# Normalize file types so '.txt', 'txt', and '*.txt' all work cleanly
$includeFilters = foreach ($ft in $FileType) {
    $trimmed = $ft.Trim()
    if ([string]::IsNullOrWhiteSpace($trimmed)) { continue }

    if ($trimmed.Contains("*") -or $trimmed.Contains("?")) {
        $trimmed
    }
    elseif ($trimmed.StartsWith(".")) {
        "*$trimmed"
    }
    else {
        "*.$trimmed"
    }
}

if (-not $includeFilters -or $includeFilters.Count -eq 0) {
    $includeFilters = @("*")
}

$regex = [System.Text.RegularExpressions.Regex]::new($Pattern)
$invalidChars = [System.IO.Path]::GetInvalidFileNameChars()

$gciParams = @{
    LiteralPath = $resolvedRoot
    File        = $true
    Include     = $includeFilters
}
if ($Recurse) {
    $gciParams.Recurse = $true
}

$files = Get-ChildItem @gciParams
$totalFilesScanned = 0
$totalFilesRenamed = 0
$totalReplacements = 0

foreach ($file in $files) {
    $totalFilesScanned++

    if ($ExcludeExtension) {
        $targetName = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
    }
    else {
        $targetName = $file.Name
    }

    $matchesInName = $regex.Matches($targetName)
    if ($matchesInName.Count -eq 0) {
        continue
    }

    $replacedPart = $regex.Replace($targetName, $Replacement)
    $newFileName = if ($ExcludeExtension) {
        "$replacedPart$($file.Extension)"
    }
    else {
        $replacedPart
    }

    if ([string]::IsNullOrWhiteSpace($newFileName)) {
        Write-Warning "Skipping '$($file.FullName)': replacement produced an empty file name."
        continue
    }

    if ($newFileName.IndexOfAny($invalidChars) -ge 0) {
        Write-Warning "Skipping '$($file.FullName)': '$newFileName' contains invalid file name characters."
        continue
    }

    if ($newFileName -ceq $file.Name) {
        continue
    }

    $destinationPath = Join-Path -Path $file.DirectoryName -ChildPath $newFileName
    if ((Test-Path -LiteralPath $destinationPath) -and ($newFileName -cne $file.Name)) {
        Write-Warning "Skipping '$($file.FullName)': target '$destinationPath' already exists."
        continue
    }

    if ($PSCmdlet.ShouldProcess($file.FullName, "Rename to '$newFileName'")) {
        try {
            Rename-Item -LiteralPath $file.FullName -NewName $newFileName -ErrorAction Stop
            $totalFilesRenamed++
            $totalReplacements += $matchesInName.Count
            Write-Verbose "Renamed '$($file.Name)' -> '$newFileName' ($($matchesInName.Count) replacement(s))."
        }
        catch {
            Write-Warning "Failed to rename '$($file.FullName)': $($_.Exception.Message)"
        }
    }
}

[PSCustomObject]@{
    RootFolder        = $resolvedRoot
    FilesScanned      = $totalFilesScanned
    FilesRenamed      = $totalFilesRenamed
    TotalReplacements = $totalReplacements
}