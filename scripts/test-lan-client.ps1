# Read-only checks on Windows, under the current user's existing SMB session.
[CmdletBinding()]
param(
    [ipaddress]$Router = '192.168.1.1',
    [ValidatePattern('^[^\\/:*?"<>|]+$')][Parameter(Mandatory)][string]$Share
)
$ErrorActionPreference='Stop'
$address=$Router.IPAddressToString
if ($Router.AddressFamily -ne 'InterNetwork') { throw 'Expected an IPv4 address.' }
$path="\\$address\$Share\share\keenetic-monitor\VERSION"
$version=[IO.File]::ReadAllText($path).Trim()
$api="http://${address}:4173/cgi-bin/api.sh?action="
$health=Invoke-RestMethod -Uri (${api}+'health') -TimeoutSec 6
if (!$health.ok -or $version -ne $health.version) { throw 'SMB VERSION and running panel do not match.' }
$now=Get-Date
$lease=Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'DHCPEnabled=True' |
    Where-Object { $_.DHCPServer -eq $address -and $_.IPEnabled -and $_.DHCPLeaseObtained -and
        $_.DHCPLeaseObtained -le $now -and $_.DHCPLeaseExpires -gt $now -and $_.IPAddress.Count -gt 0 } |
    Select-Object -First 1
if (!$lease) { throw 'No active DHCP lease from this router on this PC.' }
[pscustomobject]@{
    SMBVersionFile=$version
    MatchesRunningPanel=$true
    DHCPLeaseObtained=$lease.DHCPLeaseObtained
    DHCPLeaseExpires=$lease.DHCPLeaseExpires
}
