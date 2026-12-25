#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Builds the OU structure and the RBAC group model for the Meridian Health Partners lab.

.DESCRIPTION
    Safe to run more than once: anything that already exists is skipped.

    OU design
        Meridian
        |-- Staff
        |   |-- Clinical, Administration, Billing, HumanResources, IT   (one OU per department)
        |-- Groups
        |   |-- Roles        ROLE-<JobCode>   Global security groups, one per job role
        |   |-- Resources    APP-*, FS-*, M365-*   Domain Local security groups that grant access
        |-- Disabled Users   leavers are moved here (no group memberships, no GPO targeting of staff)
        |-- Admin Accounts   separate privileged accounts (adm-*) live here, apart from daily accounts
        |-- Service Accounts
        |-- Workstations

    RBAC model (AGDLP: Accounts -> Global groups -> Domain Local groups -> Permissions)
        user  -->  ROLE-CLN-RN (Global)  -->  APP-EHR-ClinicalChart (Domain Local)  -->  app / share permission
    Users are only ever placed in ONE role group. Role groups are nested in the resource groups
    listed in data\role-matrix.csv, so changing a person's access means changing one membership.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\jml-config.psd1')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module ActiveDirectory
Import-Module (Join-Path $PSScriptRoot 'MeridianJML.psm1') -Force
$config  = Import-JMLConfig -ConfigPath $ConfigPath
$roleMap = Get-JMLRoleMap

function Test-ADObjectExists {
    param([string]$Identity)
    try { [void](Get-ADObject -Identity $Identity); return $true } catch { return $false }
}

function New-LabOU {
    param([string]$Name, [string]$ParentDN)
    $dn = "OU=$Name,$ParentDN"
    if (Test-ADObjectExists -Identity $dn) {
        Write-Host "  exists  $dn" -ForegroundColor DarkGray
    }
    elseif ($PSCmdlet.ShouldProcess($dn, 'Create OU')) {
        New-ADOrganizationalUnit -Name $Name -Path $ParentDN -ProtectedFromAccidentalDeletion $true
        Write-Host "  created $dn" -ForegroundColor Green
    }
    return $dn
}

function New-LabGroup {
    param([string]$Name, [string]$Path, [ValidateSet('Global', 'DomainLocal')] [string]$Scope, [string]$Description)
    if (Get-ADGroup -LDAPFilter "(sAMAccountName=$Name)") {
        Write-Host "  exists  $Name" -ForegroundColor DarkGray
    }
    elseif ($PSCmdlet.ShouldProcess($Name, "Create $Scope security group")) {
        New-ADGroup -Name $Name -SamAccountName $Name -GroupScope $Scope -GroupCategory Security -Path $Path -Description $Description
        Write-Host "  created $Name ($Scope)" -ForegroundColor Green
    }
}

Write-Host 'Organizational units' -ForegroundColor White
$root   = New-LabOU -Name 'Meridian' -ParentDN $config.DomainDN
$staff  = New-LabOU -Name 'Staff' -ParentDN $root
foreach ($dept in $config.Departments) { [void](New-LabOU -Name $dept -ParentDN $staff) }
$groups = New-LabOU -Name 'Groups' -ParentDN $root
[void](New-LabOU -Name 'Roles' -ParentDN $groups)
[void](New-LabOU -Name 'Resources' -ParentDN $groups)
foreach ($ou in 'Disabled Users', 'Admin Accounts', 'Service Accounts', 'Workstations') { [void](New-LabOU -Name $ou -ParentDN $root) }

Write-Host 'Resource groups (Domain Local)' -ForegroundColor White
$resourceGroups = $roleMap.Values | ForEach-Object { $_.ResourceGroups } | Sort-Object -Unique
foreach ($rg in $resourceGroups) {
    New-LabGroup -Name $rg -Path $config.ResourceGroupsOU -Scope DomainLocal -Description 'Resource access group. Members should be ROLE-* groups, not users.'
}

Write-Host 'Role groups (Global)' -ForegroundColor White
foreach ($role in $roleMap.Values | Sort-Object JobCode) {
    New-LabGroup -Name $role.RoleGroup -Path $config.RoleGroupsOU -Scope Global -Description "Role: $($role.RoleName) ($($role.Department))"
}

Write-Host 'Nesting role groups into resource groups' -ForegroundColor White
foreach ($role in $roleMap.Values | Sort-Object JobCode) {
    foreach ($rg in $role.ResourceGroups) {
        $already = $false
        if (Get-ADGroup -LDAPFilter "(sAMAccountName=$rg)") {
            $already = [bool](Get-ADGroupMember -Identity $rg | Where-Object { $_.SamAccountName -eq $role.RoleGroup })
        }
        if ($already) {
            Write-Host "  exists  $($role.RoleGroup) -> $rg" -ForegroundColor DarkGray
        }
        elseif ($PSCmdlet.ShouldProcess("$($role.RoleGroup) -> $rg", 'Add role group to resource group')) {
            Add-ADGroupMember -Identity $rg -Members $role.RoleGroup
            Write-Host "  added   $($role.RoleGroup) -> $rg" -ForegroundColor Green
        }
    }
}

Write-Host 'Done.' -ForegroundColor White
