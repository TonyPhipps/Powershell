[CmdletBinding(SupportsShouldProcess)]
param (
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })]
    [string]$Path,

    [Parameter()]
    [string]$FfprobePath = 'ffprobe',

    [Parameter()]
    [switch]$Recurse
)

$ffprobeCmd = Get-Command -Name $FfprobePath -ErrorAction SilentlyContinue
if (-not $ffprobeCmd) {
    throw "Unable to find '$FfprobePath'. Install FFmpeg/ffprobe or pass -FfprobePath."
}

$invalidCharsPattern = '[<>:"/\\|?*]'
$gciParams = @{
    LiteralPath = $Path
    Filter      = '*.m4b'
    File        = $true
}
if ($Recurse) {
    $gciParams['Recurse'] = $true
}

Get-ChildItem @gciParams | ForEach-Object {
    $file = $_
    $jsonOutput = & $ffprobeCmd.Source -v quiet -print_format json -show_format -- $file.FullName 2>$null
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($jsonOutput)) {
        Write-Warning "Skipping '$($file.Name)': ffprobe failed to read metadata."
        return
    }

    $metadata = $jsonOutput | ConvertFrom-Json
    $title = $metadata.format.tags.title
    if ([string]::IsNullOrWhiteSpace($title)) {
        Write-Warning "Skipping '$($file.Name)': no title tag found."
        return
    }

    # Strip "(Unabridged)" (case-insensitive), sanitize for Windows file names, and collapse whitespace
    $cleanTitle = ($title `
        -replace '\s*\(\s*unabridged\s*\)', '' `
        -replace $invalidCharsPattern, ' ' `
        -replace '\s+', ' ').Trim()

    if ([string]::IsNullOrWhiteSpace($cleanTitle)) {
        Write-Warning "Skipping '$($file.Name)': sanitized title is empty."
        return
    }

    $newName = "$cleanTitle$($file.Extension)"
    if ($newName -eq $file.Name) {
        return
    }

    $destination = Join-Path -Path $file.DirectoryName -ChildPath $newName
    if (Test-Path -LiteralPath $destination) {
        Write-Warning "Skipping '$($file.Name)': target '$newName' already exists."
        return
    }

    if ($PSCmdlet.ShouldProcess($file.FullName, "Rename to '$newName'")) {
        Rename-Item -LiteralPath $file.FullName -NewName $newName
    }
}