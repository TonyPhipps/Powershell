<#
.SYNOPSIS
    Searches Windows Application, Security, and System event logs for a keyword within a date range.

.DESCRIPTION
    Uses Get-WinEvent with FilterHashtable to filter by log channel and optional start/end timestamps
    before matching rendered event messages and raw event XML against a keyword.

.PARAMETER Keyword
    Text or substring to search for within event messages and XML data.

.PARAMETER LogName
    Target event log channels. Defaults to Application, Security, and System.

.PARAMETER StartTime
    Inclusive start timestamp for event filtering.

.PARAMETER EndTime
    Inclusive end timestamp for event filtering.

.PARAMETER ComputerName
    Target remote computer name. Defaults to the local machine.

.PARAMETER CaseSensitive
    Performs a case-sensitive match instead of a case-insensitive wildcard match.

.EXAMPLE
    .\Search-EventLogs.ps1 -Keyword 'error' -StartTime '2026-12-01' -EndTime '2026-12-07 23:59:59'

.EXAMPLE
    .\Search-EventLogs.ps1 -Keyword 'Service Control Manager' -LogName System,Application -StartTime '2026-12-06'
#>
[CmdletBinding()]
param (
    [Parameter(Mandatory, Position = 0)]
    [string]$Keyword,

    [ValidateSet('Application', 'Security', 'System')]
    [string[]]$LogName = @('Application', 'Security', 'System'),

    [datetime]$StartTime,

    [datetime]$EndTime,

    [string]$ComputerName,

    [switch]$CaseSensitive
)

$filter = @{
    LogName = $LogName
}

if ($PSBoundParameters.ContainsKey('StartTime')) {
    $filter['StartTime'] = $StartTime
}

if ($PSBoundParameters.ContainsKey('EndTime')) {
    $filter['EndTime'] = $EndTime
}

$winEventParams = @{
    FilterHashtable = $filter
    ErrorAction     = 'SilentlyContinue'
}

if ($PSBoundParameters.ContainsKey('ComputerName')) {
    $winEventParams['ComputerName'] = $ComputerName
}

Get-WinEvent @winEventParams | Where-Object {
    $msg = $_.Message
    $xml = $_.ToXml()

    if ($CaseSensitive) {
        ($msg -and $msg.Contains($Keyword)) -or ($xml -and $xml.Contains($Keyword))
    }
    else {
        ($msg -like "*$Keyword*") -or ($xml -like "*$Keyword*")
    }
} | Select-Object TimeCreated, LogName, Id, LevelDisplayName, ProviderName, Message