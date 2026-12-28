<#
.SYNOPSIS
    Creates the fictional Entra test users from data\test-users.csv and puts them in groups.
.DESCRIPTION
    Staff accounts go in SG-Staff and admin accounts go in SG-Admins. No admin roles are assigned here.
    Accounts and groups that already exist are skipped, so the script is safe to run again.
    Passwords are random and are never shown or saved. Reset one later to sign in as that user.
.EXAMPLE
    .\New-LabUsers.ps1 -Domain MeridianHealthPartners.onmicrosoft.com -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [string] $Domain,
    [string] $CsvPath = (Join-Path $PSScriptRoot '..\data\test-users.csv')
)

$ErrorActionPreference = 'Stop'

function New-RandomPassword {
    # 24 random bytes from the cryptographic generator, plus one of each required character type.
    $bytes = New-Object byte[] 24
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($bytes)
    $rng.Dispose()
    'aA1!' + [Convert]::ToBase64String($bytes)
}

if (-not (Get-MgContext)) { throw 'Not connected. Run Connect-MgGraph first.' }

$users = Import-Csv -Path $CsvPath
$groupFor = @{ Staff = 'SG-Staff'; Admin = 'SG-Admins' }
$groupIds = @{}
$count = @{ Created = 0; Existing = 0 }

foreach ($name in $groupFor.Values) {
    $group = Get-MgGroup -Filter "displayName eq '$name'"
    if ($group) {
        Write-Host "exists   group $name"
    }
    elseif ($PSCmdlet.ShouldProcess($name, 'Create security group')) {
        $group = New-MgGroup -DisplayName $name -MailNickname $name -SecurityEnabled -MailEnabled:$false
        Write-Host "created  group $name"
    }
    if ($group) { $groupIds[$name] = $group.Id }
}

foreach ($row in $users) {
    $upn = "$($row.Username)@$Domain"
    $groupName = $groupFor[$row.AccountType]
    if (-not $groupName) { throw "Unknown AccountType '$($row.AccountType)' for $($row.Username)" }

    $user = Get-MgUser -Filter "userPrincipalName eq '$upn'"
    if ($user) {
        $count.Existing++
        Write-Host "exists   $upn"
    }
    elseif ($PSCmdlet.ShouldProcess($upn, 'Create user')) {
        $params = @{
            UserPrincipalName = $upn
            DisplayName       = $row.DisplayName
            MailNickname      = $row.Username
            Department        = $row.Department
            JobTitle          = $row.Title
            UsageLocation     = 'US'      # required before a license can be assigned
            AccountEnabled    = $true
            PasswordProfile   = @{ Password = (New-RandomPassword); ForceChangePasswordNextSignIn = $true }
        }
        $user = New-MgUser @params
        $count.Created++
        Write-Host "created  $upn"
    }

    # Add to the group only if not already a member.
    if ($user -and $groupIds[$groupName]) {
        $members = @(Get-MgGroupMember -GroupId $groupIds[$groupName] -All).Id
        if ($members -notcontains $user.Id -and $PSCmdlet.ShouldProcess($upn, "Add to $groupName")) {
            New-MgGroupMember -GroupId $groupIds[$groupName] -DirectoryObjectId $user.Id
            Write-Host "added    $upn to $groupName"
        }
    }
}

Write-Host "`nUsers created: $($count.Created)   Already existed: $($count.Existing)"
