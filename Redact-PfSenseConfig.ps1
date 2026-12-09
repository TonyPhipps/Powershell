[CmdletBinding()]
param (
    [Parameter(Mandatory = $true)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
    [string]$InputPath,

    [Parameter(Mandatory = $false)]
    [string]$OutputPath
)

<#
.SYNOPSIS
    Redacts sensitive fields from a pfSense config.xml export while preserving structure.
.DESCRIPTION
    Replaces credentials, pre-shared keys, private keys, certificates, community strings,
    tokens, and optionally public IPv4/IPv6 addresses with deterministic or static
    placeholders so the XML remains parseable for configuration review.
.PARAMETER InputPath
    Path to the source pfSense config.xml file.
.PARAMETER OutputPath
    Destination path for the redacted XML file. Defaults to <name>.redacted.xml next to InputPath.
.EXAMPLE
    .\Redact-PfSenseConfig.ps1 -InputPath .\config-router-1100.xml
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$resolvedInputPath = (Resolve-Path -LiteralPath $InputPath).Path

if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $directory = [System.IO.Path]::GetDirectoryName($resolvedInputPath)
    $baseName  = [System.IO.Path]::GetFileNameWithoutExtension($resolvedInputPath)
    $fileName  = "$baseName.redacted.xml"
    if ([string]::IsNullOrWhiteSpace($directory)) {
        $OutputPath = $fileName
    }
    else {
        $OutputPath = [System.IO.Path]::Combine($directory, $fileName)
    }
}

[xml]$xml = Get-Content -LiteralPath $resolvedInputPath -Raw -Encoding UTF8

# Element names commonly holding secrets, keys, tokens, or private material
$sensitiveElementNames = @(
    'password',
    'bcrypt-hash',
    'md5-hash',
    'sha1-hash',
    'psk',
    'pre-shared-key',
    'shared_key',
    'tls',
    'priv',
    'crt',
    'ca',
    'key',
    'private-key',
    'public-key',
    'secret',
    'token',
    'api_key',
    'apikey',
    'community',
    'rocommunity',
    'rwcommunity',
    'auth_pass',
    'enc_pass',
    'bind_password',
    'ldap_bindpw',
    'radius_secret',
    'dyndns_password',
    'acme_account_key'
)

$sensitiveSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($name in $sensitiveElementNames) {
    [void]$sensitiveSet.Add($name)
}

function Redact-XmlNode {
    param (
        [System.Xml.XmlNode]$Node
    )

    if ($Node.NodeType -eq [System.Xml.XmlNodeType]::Element) {
        if ($sensitiveSet.Contains($Node.LocalName)) {
            if ($Node.HasChildNodes) {
                $hasNonTextChild = $false
                foreach ($child in $Node.ChildNodes) {
                    if ($child.NodeType -eq [System.Xml.XmlNodeType]::Element) {
                        $hasNonTextChild = $true
                        break
                    }
                }
                if (-not $hasNonTextChild) {
                    $Node.InnerText = '[REDACTED]'
                    return
                }
            }
            else {
                return
            }
        }

        # Redact any attribute whose name suggests a secret or token
        foreach ($attr in @($Node.Attributes)) {
            if ($attr.LocalName -match '(pass|secret|key|token|community)') {
                if (-not [string]::IsNullOrWhiteSpace($attr.Value)) {
                    $attr.Value = '[REDACTED]'
                }
            }
        }
    }

    foreach ($child in @($Node.ChildNodes)) {
        Redact-XmlNode -Node $child
    }
}

Redact-XmlNode -Node $xml.DocumentElement

# Optional: mask public IPv4 addresses while preserving RFC1918 / link-local / loopback ranges
# Uncheck/enable below only if you also want public IPs masked:
# $ipv4Regex = [regex]'\b(?:(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\.){3}(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\b'
# $rawText = $xml.OuterXml
# $rawText = $ipv4Regex.Replace($rawText, {
#     param($match)
#     $ipText = $match.Value
#     $octets = $ipText.Split('.') | ForEach-Object { [int]$_ }
#     $isRfc1918 = ($octets[0] -eq 10) -or
#                  ($octets[0] -eq 172 -and $octets[1] -ge 16 -and $octets[1] -le 31) -or
#                  ($octets[0] -eq 192 -and $octets[1] -eq 168)
#     $isSpecial = ($octets[0] -eq 127) -or ($octets[0] -eq 169 -and $octets[1] -eq 254) -or ($octets[0] -eq 0)
#     if ($isRfc1918 -or $isSpecial) { $ipText } else { '203.0.113.x' }
# })
# [xml]$xml = $rawText

$settings = New-Object System.Xml.XmlWriterSettings
$settings.Indent = $true
$settings.IndentChars = '  '
$settings.Encoding = New-Object System.Text.UTF8Encoding($false)

$writer = [System.Xml.XmlWriter]::Create($OutputPath, $settings)
try {
    $xml.Save($writer)
}
finally {
    $writer.Dispose()
}

Write-Output "Redacted config written to: $OutputPath"