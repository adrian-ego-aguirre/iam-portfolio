#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Immediate (out-of-cycle) termination for one employee.

.DESCRIPTION
    Used when access must be removed now and cannot wait for the next HR feed,
    for example an involuntary termination or a suspected compromised account.
    Runs the same Leaver steps as the sync (disable, reset password, remove groups,
    stamp description, move to Disabled Users) and requires a ticket number for the audit trail.

.EXAMPLE
    .\Invoke-EmergencyLeaver.ps1 -EmployeeId E10016 -Ticket SEC-1042 -Reason 'Involuntary termination' -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [ValidatePattern('^E\d{5}$')] [string]$EmployeeId,
    [Parameter(Mandatory)] [string]$Ticket,
    [string]$Reason = 'Immediate termination',
    [string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\jml-config.psd1')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module ActiveDirectory
Import-Module (Join-Path $PSScriptRoot 'MeridianJML.psm1') -Force
$config = Import-JMLConfig -ConfigPath $ConfigPath

$user = Get-JMLUserByEmployeeId -EmployeeId $EmployeeId
if (-not $user) {
    Write-JMLLog -Action Leaver -EmployeeId $EmployeeId -Result Error -Detail "Emergency leaver: no account found (ticket $Ticket)"
    return
}
if ($user.DistinguishedName -like "*,$($config.DisabledOU)") {
    Write-JMLLog -Action Leaver -EmployeeId $EmployeeId -SamAccountName $user.SamAccountName -Result Skipped -Detail 'Already in Disabled Users'
    return
}

Invoke-JMLLeaver -User $user -EmployeeId $EmployeeId -Reason "Emergency: $Reason" -Ticket $Ticket -WhatIf:$WhatIfPreference

# Note for production: disabling an on-premises account does not end sessions that are already
# signed in. In a hybrid environment you would also revoke cloud sessions
# (Revoke-MgUserSignInSession in Microsoft Graph PowerShell) and wipe or lock devices as policy requires.
