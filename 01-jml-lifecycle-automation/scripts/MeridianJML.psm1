#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Shared functions for the Meridian Health Partners Joiner-Mover-Leaver (JML) lab.

.DESCRIPTION
    This module holds the building blocks that the JML scripts call:
      - configuration loading and audit logging
      - secure password generation
      - username (sAMAccountName) generation with collision handling
      - Joiner, Mover and Leaver actions against Active Directory

    Every function that changes Active Directory supports -WhatIf, so a run can be
    previewed before anything is written.

    Target: Windows PowerShell 5.1 with the ActiveDirectory module (RSAT), run on the
    lab domain controller or a domain-joined admin workstation.

    LAB NOTICE: Meridian Health Partners is a fictional organization. All identities are fictional.
#>

Set-StrictMode -Version Latest

$script:Config  = $null
$script:RoleMap = $null

#region Configuration and logging -------------------------------------------------------

function Resolve-JMLPath {
    # Resolves a path from the config file relative to the config file's folder.
    param([string]$Path, [string]$BaseDirectory)
    if ([System.IO.Path]::IsPathRooted($Path)) { return $Path }
    return [System.IO.Path]::GetFullPath((Join-Path $BaseDirectory $Path))
}

function Import-JMLConfig {
    <#
    .SYNOPSIS
        Loads jml-config.psd1 and the role matrix. Call once at the start of every script.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$ConfigPath
    )

    $configFile = (Resolve-Path $ConfigPath).Path
    $baseDir    = Split-Path $configFile -Parent
    $cfg        = Import-PowerShellDataFile -Path $configFile

    foreach ($key in 'RoleMatrixPath', 'LogDirectory', 'ReportDirectory') {
        $cfg[$key] = Resolve-JMLPath -Path $cfg[$key] -BaseDirectory $baseDir
    }
    foreach ($dir in $cfg.LogDirectory, $cfg.ReportDirectory) {
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -WhatIf:$false | Out-Null }
    }

    # Role matrix: JobCode -> role definition (role group + resource groups)
    $map = @{}
    foreach ($row in Import-Csv -Path $cfg.RoleMatrixPath) {
        $map[$row.JobCode] = [pscustomobject]@{
            JobCode        = $row.JobCode
            RoleName       = $row.RoleName
            Department     = $row.Department
            RoleGroup      = "$($cfg.RoleGroupPrefix)$($row.JobCode)"
            ResourceGroups = @($row.ResourceGroups -split ';' | Where-Object { $_ })
        }
    }

    $script:Config  = $cfg
    $script:RoleMap = $map
    return $cfg
}

function Get-JMLRoleMap {
    if (-not $script:RoleMap) { throw 'Call Import-JMLConfig first.' }
    return $script:RoleMap
}

function Write-JMLLog {
    <#
    .SYNOPSIS
        Appends one line to today's audit log (CSV). Never logs passwords.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$Action,      # Joiner, Mover, Leaver, Activate, Validation, Orphan, ...
        [string]$EmployeeId = '',
        [string]$SamAccountName = '',
        [Parameter(Mandatory)] [ValidateSet('Success', 'WhatIf', 'Skipped', 'Warning', 'Error', 'ReviewRequired')]
        [string]$Result,
        [string]$Detail = ''
    )

    $logFile = Join-Path $script:Config.LogDirectory ("jml-audit-{0:yyyyMMdd}.csv" -f (Get-Date))
    $entry = [pscustomobject]@{
        Timestamp      = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        Operator       = "$env:USERDOMAIN\$env:USERNAME"
        Action         = $Action
        EmployeeID     = $EmployeeId
        SamAccountName = $SamAccountName
        Result         = $Result
        Detail         = $Detail
    }
    # -WhatIf:$false so the audit trail is still written during a -WhatIf preview.
    $entry | Export-Csv -Path $logFile -Append -NoTypeInformation -WhatIf:$false

    $color = switch ($Result) { 'Success' { 'Green' } 'WhatIf' { 'Cyan' } 'Warning' { 'Yellow' } 'ReviewRequired' { 'Yellow' } 'Error' { 'Red' } default { 'Gray' } }
    Write-Host ("[{0}] {1,-10} {2,-7} {3,-12} {4}" -f $Result, $Action, $EmployeeId, $SamAccountName, $Detail) -ForegroundColor $color
}

#endregion

#region Helpers ---------------------------------------------------------------------

function New-JMLPassword {
    <#
    .SYNOPSIS
        Generates a random password with upper, lower, digit and special characters,
        using a cryptographic random number generator (not Get-Random).
    #>
    [CmdletBinding()]
    param([int]$Length = 16)

    $sets = @(
        'ABCDEFGHJKLMNPQRSTUVWXYZ',   # ambiguous characters (I, O, l, 0, 1) left out
        'abcdefghijkmnopqrstuvwxyz',
        '23456789',
        '!@#$%*-_=+?'
    )
    $all = -join $sets
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $buffer = New-Object byte[] 4

    $chars = New-Object System.Collections.Generic.List[char]
    foreach ($set in $sets) {                       # guarantee one of each class
        $rng.GetBytes($buffer)
        $chars.Add($set[[BitConverter]::ToUInt32($buffer, 0) % $set.Length])
    }
    while ($chars.Count -lt $Length) {
        $rng.GetBytes($buffer)
        $chars.Add($all[[BitConverter]::ToUInt32($buffer, 0) % $all.Length])
    }
    for ($i = $chars.Count - 1; $i -gt 0; $i--) {   # Fisher-Yates shuffle
        $rng.GetBytes($buffer)
        $j = [BitConverter]::ToUInt32($buffer, 0) % ($i + 1)
        $tmp = $chars[$i]; $chars[$i] = $chars[$j]; $chars[$j] = $tmp
    }
    $rng.Dispose()
    return -join $chars
}

function ConvertTo-LdapFilterValue {
    # Escapes characters that have special meaning in LDAP filters (RFC 4515).
    param([string]$Value)
    $Value -replace '\\', '\5c' -replace '\*', '\2a' -replace '\(', '\28' -replace '\)', '\29' -replace "`0", '\00'
}

function Get-JMLUserByEmployeeId {
    <#
    .SYNOPSIS
        Finds the AD account linked to an HR EmployeeID. EmployeeID is the join key
        between HR and AD; names are never used to match people.
    #>
    param([Parameter(Mandatory)] [string]$EmployeeId)

    $id = ConvertTo-LdapFilterValue $EmployeeId
    $found = @(Get-ADUser -LDAPFilter "(employeeID=$id)" -SearchBase $script:Config.RootOU `
                -Properties EmployeeID, Department, Title, Manager, MemberOf, Description, Enabled, Office, DisplayName)
    if ($found.Count -gt 1) {
        throw "More than one AD account has EmployeeID $EmployeeId. Resolve the duplicate manually."
    }
    if ($found.Count -eq 1) { return $found[0] }
    return $null
}

function Get-JMLUniqueSamAccountName {
    <#
    .SYNOPSIS
        Builds a username as first initial + last name (letters only, lowercase, max 20 chars).
        If it is taken, appends 2, 3, ... e.g. dkim, dkim2.
    #>
    param(
        [Parameter(Mandatory)] [string]$FirstName,
        [Parameter(Mandatory)] [string]$LastName
    )

    $clean = { param($s) ($s.ToLowerInvariant() -replace '[^a-z]', '') }
    $base  = (& $clean $FirstName).Substring(0, 1) + (& $clean $LastName)
    if ($base.Length -gt 18) { $base = $base.Substring(0, 18) }   # leave room for a suffix

    $candidate = $base
    $n = 2
    while (Get-ADUser -LDAPFilter "(sAMAccountName=$candidate)") {
        $candidate = "$base$n"
        $n++
    }
    return $candidate
}

function Get-JMLDepartmentOU {
    param([Parameter(Mandatory)] [string]$Department)
    if ($script:Config.Departments -notcontains $Department) {
        throw "Unknown department '$Department'."
    }
    return "OU=$Department,$($script:Config.StaffOU)"
}

function Get-JMLManagerDN {
    param([string]$ManagerEmployeeId)
    if ([string]::IsNullOrWhiteSpace($ManagerEmployeeId)) { return $null }
    $mgr = Get-JMLUserByEmployeeId -EmployeeId $ManagerEmployeeId
    if ($mgr) { return $mgr.DistinguishedName }
    return $null
}

function Get-JMLCurrentRoleGroups {
    # Returns the names of the ROLE-* groups the user is a direct member of.
    param([Parameter(Mandatory)] $User)
    $prefix = $script:Config.RoleGroupPrefix
    @(@($User.MemberOf) | Where-Object { $_ } | ForEach-Object { (Get-ADGroup -Identity $_).Name } | Where-Object { $_ -like "$prefix*" })
}

function Test-JMLHrRecord {
    <#
    .SYNOPSIS
        Validates one HR feed row. Returns a list of problems (empty = valid).
        Bad data is rejected before it can create or change an account.
    #>
    param([Parameter(Mandatory)] $Record)

    $problems = New-Object System.Collections.Generic.List[string]
    foreach ($field in 'EmployeeID', 'FirstName', 'LastName', 'Department', 'JobCode', 'Status', 'StartDate') {
        if ([string]::IsNullOrWhiteSpace($Record.$field)) { $problems.Add("Missing $field") }
    }
    if ($Record.EmployeeID -and $Record.EmployeeID -notmatch '^E\d{5}$') { $problems.Add("EmployeeID '$($Record.EmployeeID)' is not in the format E#####") }
    if ($Record.Status -and $Record.Status -notin 'Active', 'Terminated') { $problems.Add("Status '$($Record.Status)' must be Active or Terminated") }

    $role = $script:RoleMap[$Record.JobCode]
    if ($Record.JobCode -and -not $role) { $problems.Add("JobCode '$($Record.JobCode)' is not in the role matrix") }
    if ($role -and $role.Department -ne $Record.Department) {
        $problems.Add("JobCode $($Record.JobCode) belongs to $($role.Department), not $($Record.Department)")
    }

    foreach ($dateField in 'StartDate', 'EndDate') {
        $value = $Record.$dateField
        if (-not [string]::IsNullOrWhiteSpace($value)) {
            $parsed = [datetime]::MinValue
            if (-not [datetime]::TryParseExact($value, 'yyyy-MM-dd', $null, 'None', [ref]$parsed)) {
                $problems.Add("$dateField '$value' is not yyyy-MM-dd")
            }
        }
    }
    return , $problems
}

#endregion

#region Joiner / Mover / Leaver ----------------------------------------------------------

function Invoke-JMLJoiner {
    <#
    .SYNOPSIS
        JOINER: creates the AD account for a new hire and grants access through their role group.

    .DESCRIPTION
        - Account is created in the department OU with HR attributes (EmployeeID, title, manager).
        - Access is granted ONLY by adding the user to one ROLE-<JobCode> group. The role group is
          nested into the resource groups, so the user inherits exactly the access their role needs.
        - If the start date is in the future the account is created DISABLED (pre-hire) and is
          enabled automatically by Invoke-JMLSync.ps1 on the start date.
        - A random initial password is set and the user must change it at first logon.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)] $Record,
        [datetime]$AsOfDate = (Get-Date).Date,
        [switch]$ShowInitialPassword          # LAB ONLY: prints the password to the console (never to the log)
    )

    $role      = $script:RoleMap[$Record.JobCode]
    $sam       = Get-JMLUniqueSamAccountName -FirstName $Record.FirstName -LastName $Record.LastName
    $ou        = Get-JMLDepartmentOU -Department $Record.Department
    $startDate = [datetime]::ParseExact($Record.StartDate, 'yyyy-MM-dd', $null)
    $enabled   = $startDate -le $AsOfDate
    $display   = "$($Record.FirstName) $($Record.LastName)"

    # CN must be unique inside the OU. Two people with the same name get the EmployeeID appended.
    $cn = $display
    if (Get-ADObject -LDAPFilter "(name=$(ConvertTo-LdapFilterValue $cn))" -SearchBase $ou -SearchScope OneLevel) {
        $cn = "$display ($($Record.EmployeeID))"
    }

    $description = if ($enabled) { "Joiner $($AsOfDate.ToString('yyyy-MM-dd'))" } else { "Pre-hire: starts $($Record.StartDate)" }

    if (-not $PSCmdlet.ShouldProcess("$display ($sam) in $ou", 'Create account and add to ' + $role.RoleGroup)) {
        Write-JMLLog -Action Joiner -EmployeeId $Record.EmployeeID -SamAccountName $sam -Result WhatIf `
            -Detail "Would create in $($Record.Department), role $($role.RoleGroup), enabled=$enabled"
        return
    }

    try {
        $password = New-JMLPassword -Length $script:Config.PasswordLength
        $params = @{
            Name                  = $cn
            DisplayName           = $display
            GivenName             = $Record.FirstName
            Surname               = $Record.LastName
            SamAccountName        = $sam
            UserPrincipalName     = "$sam@$($script:Config.UpnSuffix)"
            EmployeeID            = $Record.EmployeeID
            Department            = $Record.Department
            Title                 = $Record.Title
            Company               = $script:Config.Company
            Office                = $Record.Location
            Description           = $description
            Path                  = $ou
            AccountPassword       = (ConvertTo-SecureString $password -AsPlainText -Force)
            ChangePasswordAtLogon = $true
            Enabled               = $enabled
        }
        $managerDN = Get-JMLManagerDN -ManagerEmployeeId $Record.ManagerEmployeeID
        if ($managerDN) { $params.Manager = $managerDN }

        New-ADUser @params -ErrorAction Stop
        Add-ADGroupMember -Identity $role.RoleGroup -Members $sam -ErrorAction Stop

        $detail = "Created in $($Record.Department), role $($role.RoleGroup), enabled=$enabled"
        if ($Record.ManagerEmployeeID -and -not $managerDN) {
            $detail += "; manager $($Record.ManagerEmployeeID) not found yet (will be set on next sync)"
        }
        Write-JMLLog -Action Joiner -EmployeeId $Record.EmployeeID -SamAccountName $sam -Result Success -Detail $detail

        if ($ShowInitialPassword) {
            Write-Host "    LAB ONLY - initial password for ${sam}: $password" -ForegroundColor DarkYellow
        }
    }
    catch {
        Write-JMLLog -Action Joiner -EmployeeId $Record.EmployeeID -SamAccountName $sam -Result Error -Detail $_.Exception.Message
    }
    finally {
        $password = $null
    }
}

function Invoke-JMLActivation {
    <#
    .SYNOPSIS
        Enables a pre-hire account once its start date arrives.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)] $User, [Parameter(Mandatory)] $Record)

    if (-not $PSCmdlet.ShouldProcess($User.SamAccountName, 'Enable pre-hire account')) {
        Write-JMLLog -Action Activate -EmployeeId $Record.EmployeeID -SamAccountName $User.SamAccountName -Result WhatIf -Detail "Would enable (start date $($Record.StartDate))"
        return
    }
    try {
        Enable-ADAccount -Identity $User.DistinguishedName -ErrorAction Stop
        Set-ADUser -Identity $User.DistinguishedName -Description "Joiner $($Record.StartDate)" -ChangePasswordAtLogon $true -ErrorAction Stop
        Write-JMLLog -Action Activate -EmployeeId $Record.EmployeeID -SamAccountName $User.SamAccountName -Result Success -Detail "Enabled on start date $($Record.StartDate)"
    }
    catch {
        Write-JMLLog -Action Activate -EmployeeId $Record.EmployeeID -SamAccountName $User.SamAccountName -Result Error -Detail $_.Exception.Message
    }
}

function Get-JMLMoverChanges {
    <#
    .SYNOPSIS
        Compares the HR record with the AD account and returns what has changed.
        Used by the sync to decide whether a user is a Mover.
    #>
    param([Parameter(Mandatory)] $User, [Parameter(Mandatory)] $Record)

    $role        = $script:RoleMap[$Record.JobCode]
    $currentRole = @(Get-JMLCurrentRoleGroups -User $User)
    $managerDN   = Get-JMLManagerDN -ManagerEmployeeId $Record.ManagerEmployeeID
    $targetOU    = Get-JMLDepartmentOU -Department $Record.Department
    $currentOU   = ($User.DistinguishedName -split '(?<!\\),', 2)[1]

    $changes = [ordered]@{}
    if ($currentRole.Count -ne 1 -or $currentRole[0] -ne $role.RoleGroup) { $changes.Role = "$($currentRole -join '+') -> $($role.RoleGroup)" }
    if ($User.Department -ne $Record.Department) { $changes.Department = "$($User.Department) -> $($Record.Department)" }
    if ($currentOU -ne $targetOU)               { $changes.OU = "$currentOU -> $targetOU" }
    if ($User.Title -ne $Record.Title)          { $changes.Title = "$($User.Title) -> $($Record.Title)" }
    if ($User.Office -ne $Record.Location)      { $changes.Office = "$($User.Office) -> $($Record.Location)" }
    if ($managerDN -and $User.Manager -ne $managerDN) { $changes.Manager = 'updated' }
    return $changes
}

function Invoke-JMLMover {
    <#
    .SYNOPSIS
        MOVER: applies a job, department or manager change.

    .DESCRIPTION
        - Removes every old ROLE-* group and adds the new one, so access from the old job is
          removed in the same step that grants the new job's access (prevents privilege creep).
        - Moves the account to the new department OU and updates HR attributes.
        - Any direct membership in a non-role group is NOT removed automatically; it is logged as
          ReviewRequired so a person decides whether that exception is still justified.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)] $User, [Parameter(Mandatory)] $Record)

    $role    = $script:RoleMap[$Record.JobCode]
    $changes = Get-JMLMoverChanges -User $User -Record $Record
    if ($changes.Count -eq 0) { return }
    $summary = ($changes.GetEnumerator() | ForEach-Object { "$($_.Key): $($_.Value)" }) -join '; '

    if (-not $PSCmdlet.ShouldProcess($User.SamAccountName, "Mover update ($summary)")) {
        Write-JMLLog -Action Mover -EmployeeId $Record.EmployeeID -SamAccountName $User.SamAccountName -Result WhatIf -Detail $summary
        return
    }

    try {
        # 1. Role change: remove old role groups, add the new one
        if ($changes.Contains('Role')) {
            foreach ($old in (Get-JMLCurrentRoleGroups -User $User)) {
                if ($old -ne $role.RoleGroup) {
                    Remove-ADGroupMember -Identity $old -Members $User.DistinguishedName -Confirm:$false -ErrorAction Stop
                }
            }
            Add-ADGroupMember -Identity $role.RoleGroup -Members $User.DistinguishedName -ErrorAction Stop
        }

        # 2. Attribute updates
        $set = @{ Department = $Record.Department; Title = $Record.Title; Office = $Record.Location }
        $managerDN = Get-JMLManagerDN -ManagerEmployeeId $Record.ManagerEmployeeID
        if ($managerDN) { $set.Manager = $managerDN }
        Set-ADUser -Identity $User.DistinguishedName @set -ErrorAction Stop

        # 3. OU move (done last because it changes the DistinguishedName)
        if ($changes.Contains('OU')) {
            Move-ADObject -Identity $User.DistinguishedName -TargetPath (Get-JMLDepartmentOU -Department $Record.Department) -ErrorAction Stop
        }

        Write-JMLLog -Action Mover -EmployeeId $Record.EmployeeID -SamAccountName $User.SamAccountName -Result Success -Detail $summary

        # 4. Flag direct, non-role group memberships for human review
        $fresh  = Get-ADUser -Identity $User.SamAccountName -Properties MemberOf
        $prefix = $script:Config.RoleGroupPrefix
        $direct = @(@($fresh.MemberOf) | Where-Object { $_ } | ForEach-Object { (Get-ADGroup -Identity $_).Name } | Where-Object { $_ -notlike "$prefix*" })
        if ($direct.Count -gt 0) {
            Write-JMLLog -Action Mover -EmployeeId $Record.EmployeeID -SamAccountName $User.SamAccountName -Result ReviewRequired `
                -Detail ("Direct group memberships outside the role model: " + ($direct -join ', '))
        }
    }
    catch {
        Write-JMLLog -Action Mover -EmployeeId $Record.EmployeeID -SamAccountName $User.SamAccountName -Result Error -Detail $_.Exception.Message
    }
}

function Invoke-JMLLeaver {
    <#
    .SYNOPSIS
        LEAVER: removes all access for a departing employee and preserves an audit trail.

    .DESCRIPTION
        In order:
          1. Records every group the user belonged to in the audit log (evidence + rehire reference)
          2. Disables the account
          3. Resets the password to a random value nobody knows
          4. Removes all group memberships (Domain Users, the primary group, stays)
          5. Clears the manager and stamps the description with date, reason and ticket
          6. Moves the account to the Disabled Users OU
        The account is NOT deleted. Deletion after a retention period is a separate, approved step.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)] $User,
        [Parameter(Mandatory)] [string]$EmployeeId,
        [string]$Reason = 'Termination',
        [string]$Ticket = 'N/A'
    )

    $groups = @(@($User.MemberOf) | Where-Object { $_ } | ForEach-Object { (Get-ADGroup -Identity $_).Name })

    if (-not $PSCmdlet.ShouldProcess($User.SamAccountName, "Disable, remove $($groups.Count) group(s), move to Disabled Users")) {
        Write-JMLLog -Action Leaver -EmployeeId $EmployeeId -SamAccountName $User.SamAccountName -Result WhatIf `
            -Detail ("Would disable and remove: " + ($groups -join ', '))
        return
    }

    try {
        Write-JMLLog -Action Leaver -EmployeeId $EmployeeId -SamAccountName $User.SamAccountName -Result Success `
            -Detail ("Pre-removal group snapshot: " + ($groups -join ', '))

        Disable-ADAccount -Identity $User.DistinguishedName -ErrorAction Stop

        $newPassword = ConvertTo-SecureString (New-JMLPassword -Length $script:Config.PasswordLength) -AsPlainText -Force
        Set-ADAccountPassword -Identity $User.DistinguishedName -Reset -NewPassword $newPassword -ErrorAction Stop

        foreach ($groupDN in $User.MemberOf) {
            Remove-ADGroupMember -Identity $groupDN -Members $User.DistinguishedName -Confirm:$false -ErrorAction Stop
        }

        $stamp = "Disabled $((Get-Date).ToString('yyyy-MM-dd')) | $Reason | Ticket $Ticket"
        Set-ADUser -Identity $User.DistinguishedName -Description $stamp -Clear Manager -ErrorAction Stop

        Move-ADObject -Identity $User.DistinguishedName -TargetPath $script:Config.DisabledOU -ErrorAction Stop

        Write-JMLLog -Action Leaver -EmployeeId $EmployeeId -SamAccountName $User.SamAccountName -Result Success `
            -Detail "Disabled, password reset, $($groups.Count) group(s) removed, moved to Disabled Users ($Reason, ticket $Ticket)"
    }
    catch {
        Write-JMLLog -Action Leaver -EmployeeId $EmployeeId -SamAccountName $User.SamAccountName -Result Error -Detail $_.Exception.Message
    }
}

#endregion

Export-ModuleMember -Function Import-JMLConfig, Get-JMLRoleMap, Write-JMLLog, New-JMLPassword, Test-JMLHrRecord, `
    Get-JMLUserByEmployeeId, Get-JMLDepartmentOU, Get-JMLCurrentRoleGroups, Get-JMLMoverChanges, `
    Invoke-JMLJoiner, Invoke-JMLActivation, Invoke-JMLMover, Invoke-JMLLeaver
