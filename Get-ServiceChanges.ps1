<#
.SYNOPSIS
    Queries Windows event logs for service configuration, installation, and state changes with actor attribution.
.DESCRIPTION
    Collects Service Control Manager and Security service-creation events (7040, 7045, 7036, 4697)
    using Get-WinEvent, resolves the actor account where logged, and correlates 7040 start-type
    changes against Security Event ID 4657 (registry value modified) if registry auditing is enabled.

    The following are required to get proper user attribution:

    auditpol /set /subcategory:"Registry" /success:enable

    $regPath = 'HKLM:\SYSTEM\CurrentControlSet\Services'
    $acl = Get-Acl -Path $regPath
    $identity = [System.Security.Principal.NTAccount]'Everyone'
    $rights = [System.Security.AccessControl.RegistryRights]::SetValue
    $inheritance = [System.Security.AccessControl.InheritanceFlags]::ContainerInherit
    $propagation = [System.Security.AccessControl.PropagationFlags]::None
    $auditType = [System.Security.AccessControl.AuditFlags]::Success

    $rule = New-Object System.Security.AccessControl.RegistryAuditRule(
        $identity,
        $rights,
        $inheritance,
        $propagation,
        $auditType
    )

    $acl.AddAuditRule($rule)
    Set-Acl -Path $regPath -AclObject $acl


.PARAMETER DaysBack
    Number of days back from the current time to search. Defaults to 7.
.PARAMETER ServiceFilter
    Optional regex or keyword filter applied against service names and event messages.
.PARAMETER MaxEventsPerId
    Maximum events retrieved per Event ID before time/service filtering. Defaults to 500.
.PARAMETER IncludeStateChanges
    Includes noisy Event ID 7036 (running/stopped state changes). Off by default unless specified.
.EXAMPLE
    .\Get-ServiceChanges.ps1 -DaysBack 14 -ServiceFilter 'Spooler|wuauserv'
.EXAMPLE
    .\Get-ServiceChanges.ps1 -DaysBack 3 -IncludeStateChanges | Format-Table TimeCreated, EventId, ServiceName, ChangedBy, Detail
#>
[CmdletBinding()]
param(
    [ValidateRange(1, 3650)]
    [int]$DaysBack = 7,

    [string]$ServiceFilter,

    [ValidateRange(1, 100000)]
    [int]$MaxEventsPerId = 500,

    [switch]$IncludeStateChanges
)

function Resolve-SidToAccount {
    param([System.Security.Principal.SecurityIdentifier]$Sid)
    if (-not $Sid) { return $null }
    try {
        return $Sid.Translate([System.Security.Principal.NTAccount]).Value
    }
    catch {
        return $Sid.Value
    }
}

function Get-EventDataMap {
    param([System.Diagnostics.Eventing.Reader.EventRecord]$EventRecord)
    $xml = [xml]$EventRecord.ToXml()
    $map = @{}
    foreach ($node in $xml.Event.EventData.Data) {
        if ($node.Name) {
            $map[$node.Name] = $node.'#text'
        }
    }
    return $map
}

$startTime = (Get-Date).AddDays(-$DaysBack)
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)

# Pre-load Security 4657 (Registry value modified) events under CurrentControlSet\Services
# to attribute 7040 start-type changes to the real caller when registry auditing is configured.
$regAuditEvents = @()
if ($isAdmin) {
    try {
        $raw4657 = Get-WinEvent -FilterHashtable @{
            LogName   = 'Security'
            Id        = 4657
            StartTime = $startTime
        } -MaxEvents 2000 -ErrorAction Stop

        foreach ($r in $raw4657) {
            $d = Get-EventDataMap -EventRecord $r
            if ($d['ObjectName'] -match '\\Services\\([^\\]+)$' -and $d['ObjectValueName'] -eq 'Start') {
                $actor = if ($d['SubjectDomainName']) { "$($d['SubjectDomainName'])\$($d['SubjectUserName'])" } else { $d['SubjectUserName'] }
                $regAuditEvents += [PSCustomObject]@{
                    TimeCreated = $r.TimeCreated
                    ServiceName = $Matches[1]
                    Actor       = $actor
                    ProcessName = $d['ProcessName']
                }
            }
        }
    }
    catch {
        # Security 4657 unavailable or no matching registry audit events found
    }
}

$queries = @(
    @{ LogName = 'System';   Id = 7040; Category = 'StartTypeChange' }
    @{ LogName = 'System';   Id = 7045; Category = 'ServiceInstalled' }
    @{ LogName = 'Security'; Id = 4697; Category = 'ServiceInstalledSecurity' }
)

if ($IncludeStateChanges) {
    $queries += @{ LogName = 'System'; Id = 7036; Category = 'StateChange' }
}

$results = foreach ($q in $queries) {
    if ($q.LogName -eq 'Security' -and -not $isAdmin) {
        Write-Warning "Skipping Security log (Event ID 4697): run PowerShell as Administrator to read the Security log."
        continue
    }

    try {
        $events = Get-WinEvent -FilterHashtable @{
            LogName   = $q.LogName
            Id        = $q.Id
            StartTime = $startTime
        } -MaxEvents $MaxEventsPerId -ErrorAction Stop
    }
    catch [System.Diagnostics.Eventing.Reader.EventLogException] {
        if ($_.Exception.Message -match 'No events were found') {
            continue
        }
        Write-Warning "Failed reading $($q.LogName) log for Event ID $($q.Id): $($_.Exception.Message)"
        continue
    }
    catch {
        Write-Warning "Error querying $($q.LogName) Event ID $($q.Id): $($_.Exception.Message)"
        continue
    }

    foreach ($ev in $events) {
        $eventData = Get-EventDataMap -EventRecord $ev

        $serviceName = switch ($ev.Id) {
            7040 { if ($eventData['param1']) { $eventData['param1'] } else { ($ev.Message -split "`n")[0] } }
            7045 { $eventData['ServiceName'] }
            4697 { $eventData['ServiceName'] }
            7036 { if ($eventData['param1']) { $eventData['param1'] } else { ($ev.Message -split "`n")[0] } }
        }

        $changedBy = switch ($ev.Id) {
            4697 {
                if ($eventData['SubjectDomainName']) {
                    "$($eventData['SubjectDomainName'])\$($eventData['SubjectUserName'])"
                } else {
                    $eventData['SubjectUserName']
                }
            }
            7040 {
                # Match against Security 4657 Start-value change within +/- 3 seconds
                $correlated = $regAuditEvents | Where-Object {
                    ([math]::Abs(($_.TimeCreated - $ev.TimeCreated).TotalSeconds) -le 3) -and
                    ($_.ServiceName -eq $serviceName -or $ev.Message -match [regex]::Escape($_.ServiceName))
                } | Select-Object -First 1

                if ($correlated) {
                    "$($correlated.Actor) (via 4657)"
                } else {
                    $sidAccount = Resolve-SidToAccount -Sid $ev.UserId
                    if ($sidAccount) { "$sidAccount (SCM)" } else { "NT AUTHORITY\SYSTEM (SCM)" }
                }
            }
            default {
                $sidAccount = Resolve-SidToAccount -Sid $ev.UserId
                if ($sidAccount) { "$sidAccount (SCM)" } else { "NT AUTHORITY\SYSTEM (SCM)" }
            }
        }

        $detail = switch ($ev.Id) {
            7040 { "StartType -> $($eventData['param2']) (from $($eventData['param3']))" }
            7045 { "ImagePath=$($eventData['ImagePath']) | StartType=$($eventData['StartType']) | Account=$($eventData['AccountName'])" }
            4697 { "ImagePath=$($eventData['ServiceFileName']) | StartType=$($eventData['ServiceStartType']) | Account=$($eventData['ServiceAccount'])" }
            7036 { "State -> $($eventData['param2'])" }
        }

        $record = [PSCustomObject]@{
            TimeCreated = $ev.TimeCreated
            LogName     = $ev.LogName
            EventId     = $ev.Id
            Category    = $q.Category
            ServiceName = $serviceName
            ChangedBy   = $changedBy
            Detail      = $detail
            Message     = ($ev.Message -replace '\s+', ' ').Trim()
        }

        if ($ServiceFilter) {
            if ($record.ServiceName -notmatch $ServiceFilter -and $record.Message -notmatch $ServiceFilter) {
                continue
            }
        }

        $record
    }
}

$results | Sort-Object TimeCreated -Descending