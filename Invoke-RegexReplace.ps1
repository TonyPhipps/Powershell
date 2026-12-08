<#
.SYNOPSIS
    Finds and replaces text matching a regular expression across files in a folder.

.DESCRIPTION
    Scans files under a specified root folder (optionally recursively) for matching
    file types, evaluates a regular expression pattern against file contents, and
    replaces matches with a replacement expression. Supports -WhatIf and -Confirm
    via ShouldProcess.

.PARAMETER Path
    Root folder to search. Defaults to the current directory.

.PARAMETER Pattern
    Regular expression pattern to search for.

.PARAMETER Replacement
    Replacement string or regex substitution expression (for example, '$1' or '${name}').

.PARAMETER FileType
    One or more file extensions or filter patterns to include (for example, '.ps1',
    '*.txt', 'json', or '*.cs'). Leading dots or wildcards are normalized automatically.

.PARAMETER Recurse
    Include subdirectories under Path when specified.

.PARAMETER Encoding
    File encoding used when reading and writing files. Defaults to 'utf8'.

.EXAMPLE
    .\Invoke-RegexReplace.ps1 -Path "C:\src\app" -Pattern "foo_(\d+)" -Replacement "bar_$1" -FileType ".ps1", ".psm1" -Recurse

.EXAMPLE
    .\Invoke-RegexReplace.ps1 -Path ".\logs" -Pattern "error-\d+" -Replacement "incident-redacted" -FileType "*.log" -WhatIf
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
    [ValidateNotNullOrEmpty()]
    [string]$Encoding = "utf8"
)

Set-StrictMode -Version Latest

if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
    throw "Root folder '$Path' does not exist or is not a directory."
}

$resolvedRoot = (Resolve-Path -LiteralPath $Path).ProviderPath

# Normalize file types so '.txt', 'txt', '*.txt', and comma-separated lists all work cleanly
[string[]]$includeFilters = @(
    foreach ($entry in $FileType) {
        foreach ($ft in ($entry -split ",")) {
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
    }
)

if ($includeFilters.Count -eq 0) {
    $includeFilters = @("*")
}

$regex = [System.Text.RegularExpressions.Regex]::new(
    $Pattern,
    [System.Text.RegularExpressions.RegexOptions]::Multiline
)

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
$totalFilesModified = 0
$totalReplacements = 0

foreach ($file in $files) {
    $totalFilesScanned++

    try {
        $content = Get-Content -LiteralPath $file.FullName -Raw -Encoding $Encoding
    }
    catch {
        Write-Warning "Skipping '$($file.FullName)': failed to read file ($($_.Exception.Message))"
        continue
    }

    if ($null -eq $content) {
        continue
    }

    $matchesInFile = $regex.Matches($content)
    if ($matchesInFile.Count -eq 0) {
        continue
    }

    $updatedContent = $regex.Replace($content, $Replacement)

    if ($PSCmdlet.ShouldProcess($file.FullName, "Replace $($matchesInFile.Count) match(es)")) {
        try {
            Set-Content -LiteralPath $file.FullName -Value $updatedContent -NoNewline -Encoding $Encoding
            $totalFilesModified++
            $totalReplacements += $matchesInFile.Count
            Write-Verbose "Updated '$($file.FullName)' ($($matchesInFile.Count) replacement(s))."
        }
        catch {
            Write-Warning "Failed to write '$($file.FullName)': $($_.Exception.Message)"
        }
    }
}

[PSCustomObject]@{
    RootFolder        = $resolvedRoot
    Pattern           = $Pattern
    FilesScanned      = $totalFilesScanned
    FilesModified     = $totalFilesModified
    TotalReplacements = $totalReplacements
}