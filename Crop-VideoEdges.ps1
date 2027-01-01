<#
.SYNOPSIS
    Crops pixels off any edge(s) of an MP4 video using FFmpeg.

.DESCRIPTION
    Calculates the target output dimensions dynamically from the source video
    dimensions (width - Left - Right, height - Top - Bottom) and re-encodes
    with H.264 while stream-copying audio. Defaults to trimming 575 pixels off
    the right edge.

.PARAMETER InputPath
    Path to the source MP4 file.

.PARAMETER OutputPath
    Path for the cropped MP4 file. Defaults to <InputName>_cropped.mp4.

.PARAMETER FfmpegPath
    Path or command name for the FFmpeg executable (default: "ffmpeg").

.PARAMETER Csr
    Constant Rate Factor (quality) for x264. Lower is higher quality (default: 18).

.PARAMETER Top
    Pixels to trim off the top edge (default: 0).

.PARAMETER Bottom
    Pixels to trim off the bottom edge (default: 0).

.PARAMETER Left
    Pixels to trim off the left edge (default: 0).

.PARAMETER Right
    Pixels to trim off the right edge (default: 575).

.PARAMETER EnsureEven
    Rounds output width and height down to the nearest even number.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$InputPath,

    [Parameter(Mandatory = $false)]
    [string]$OutputPath,

    [Parameter(Mandatory = $false)]
    [string]$FfmpegPath = "ffmpeg",

    [Parameter(Mandatory = $false)]
    [ValidateRange(0, 51)]
    [int]$Crf = 18,

    [Parameter(Mandatory = $false)]
    [ValidateRange(0, 2147483647)]
    [int]$Top = 0,

    [Parameter(Mandatory = $false)]
    [ValidateRange(0, 2147483647)]
    [int]$Bottom = 0,

    [Parameter(Mandatory = $false)]
    [ValidateRange(0, 2147483647)]
    [int]$Left = 0,

    [Parameter(Mandatory = $false)]
    [ValidateRange(0, 2147483647)]
    [int]$Right = 575,

    [Parameter(Mandatory = $false)]
    [switch]$EnsureEven
)

# Resolve FFmpeg executable (supports PATH command name or explicit file path)
$ffmpegCmd = Get-Command -Name $FfmpegPath -ErrorAction SilentlyContinue
if ($ffmpegCmd) {
    $resolvedFfmpeg = $ffmpegCmd.Source
}
elseif (Test-Path -LiteralPath $FfmpegPath -PathType Leaf) {
    $resolvedFfmpeg = (Resolve-Path -LiteralPath $FfmpegPath -ErrorAction Stop).Path
}
else {
    throw "FFmpeg was not found at '$FfmpegPath'. Provide -FfmpegPath or add ffmpeg to PATH."
}

$resolvedInput = (Resolve-Path -LiteralPath $InputPath -ErrorAction Stop).Path

if (-not $OutputPath) {
    $directory = [System.IO.Path]::GetDirectoryName($resolvedInput)
    $baseName  = [System.IO.Path]::GetFileNameWithoutExtension($resolvedInput)
    $OutputPath = Join-Path -Path $directory -ChildPath "${baseName}_cropped.mp4"
}

$cropWidthExpr  = "iw-$Left-$Right"
$cropHeightExpr = "ih-$Top-$Bottom"

if ($EnsureEven) {
    $cropWidthExpr  = "trunc(($cropWidthExpr)/2)*2"
    $cropHeightExpr = "trunc(($cropHeightExpr)/2)*2"
}

$filterGraph = "crop=${cropWidthExpr}:${cropHeightExpr}:${Left}:${Top}"

$ffmpegArgs = @(
    "-hide_banner",
    "-y",
    "-i", $resolvedInput,
    "-vf", $filterGraph,
    "-c:v", "libx264",
    "-crf", $Crf.ToString(),
    "-preset", "medium",
    "-c:a", "copy",
    "-movflags", "+faststart",
    $OutputPath
)

& $resolvedFfmpeg @ffmpegArgs

if ($LASTEXITCODE -ne 0) {
    throw "FFmpeg exited with code $LASTEXITCODE."
}

Write-Host "Saved cropped video to: $OutputPath"