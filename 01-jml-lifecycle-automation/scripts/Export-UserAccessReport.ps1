#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Exports who has what access, and why, for every Meridian account. Used as test evidence
    and as the starting point for an access review.

.DESCRIPTION
    For each user in the Staff and Disabled Users OUs, reports:
      - account state, department, title, OU, manager
      - role group(s) the user is directly in (should be exactly one for active staff)
      - resource groups inherited through the role group (effective access)
      - direct memberships outside the role model (exceptions to review)
      - a Finding column that flags anything that breaks the model

.EXAMPLE
    .\Export-UserAccessReport.ps1
    .\Export-UserAccessReport.ps1 -Label after-day2
#>
[CmdletBinding()]
param(
    [string]$Label = 'snapshot',
    [string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\jml-config.psd1')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module ActiveDirectory
Import-Module (Join-Path $PSScriptRoot 'MeridianJML.psm1') -Force
$config = Import-JMLConfig -ConfigPath $ConfigPath
$prefix = $config.RoleGroupPrefix

$groupCache = @{}
function Get-CachedGroup([string]$DN) {
    if (-not $groupCache.ContainsKey($DN)) { $groupCache[$DN] = Get-ADGroup -Identity $DN -Properties MemberOf }
    return $groupCache[$DN]
}

$users = @()
foreach ($base in $config.StaffOU, $config.DisabledOU) {
    $users += @(Get-ADUser -Filter * -SearchBase $base -Properties EmployeeID, Department, Title, Manager, MemberOf, Enabled, Description, LastLogonDate)
}

$rows = foreach ($u in $users | Sort-Object EmployeeID) {
    $direct      = @(@($u.MemberOf) | Where-Object { $_ } | ForEach-Object { Get-CachedGroup $_ })
    $roleGroups  = @($direct | Where-Object { $_.Name -like "$prefix*" })
    $otherDirect = @($direct | Where-Object { $_.Name -notlike "$prefix*" })
    $inherited   = @($roleGroups | ForEach-Object { $_.MemberOf } | Where-Object { $_ } | ForEach-Object { (Get-CachedGroup $_).Name } | Sort-Object -Unique)
    $isDisabledOU = $u.DistinguishedName -like "*,$($config.DisabledOU)"

    $findings = @()
    if ($isDisabledOU -and $u.Enabled)            { $findings += 'Enabled account in Disabled Users' }
    if ($isDisabledOU -and $direct.Count -gt 0)   { $findings += 'Leaver still has group memberships' }
    if (-not $isDisabledOU -and $u.Enabled -and $roleGroups.Count -ne 1) { $findings += "Active user has $($roleGroups.Count) role groups" }
    if ($otherDirect.Count -gt 0)                 { $findings += 'Direct non-role membership' }
    if (-not $u.EmployeeID)                       { $findings += 'No EmployeeID (possible orphan)' }

    $managerName = ''
    if ($u.Manager) { $managerName = (Get-ADUser -Identity $u.Manager).SamAccountName }

    [pscustomobject]@{
        EmployeeID       = $u.EmployeeID
        SamAccountName   = $u.SamAccountName
        Name             = $u.Name
        Enabled          = $u.Enabled
        Department       = $u.Department
        Title            = $u.Title
        Manager          = $managerName
        OU               = ($u.DistinguishedName -split '(?<!\\),', 2)[1]
        RoleGroups       = (($roleGroups | ForEach-Object { $_.Name }) -join '; ')
        EffectiveAccess  = ($inherited -join '; ')
        DirectNonRole    = (($otherDirect | ForEach-Object { $_.Name }) -join '; ')
        Description      = $u.Description
        Finding          = ($findings -join '; ')
    }
}

$file = Join-Path $config.ReportDirectory ("access-report-{0}-{1:yyyyMMdd-HHmm}.csv" -f $Label, (Get-Date))
$rows | Export-Csv -Path $file -NoTypeInformation
$rows | Format-Table EmployeeID, SamAccountName, Enabled, Department, RoleGroups, Finding -AutoSize
Write-Host "Report: $file  ($(@($rows).Count) accounts, $(@($rows | Where-Object Finding).Count) with findings)"
