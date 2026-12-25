#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    HR-driven Joiner-Mover-Leaver sync for Meridian Health Partners (fictional lab).

.DESCRIPTION
    Reads the HR feed (the authoritative source of who works here and in what role),
    compares each record with Active Directory, and decides what to do:

      HR record                                   AD account                         Action
      -----------------------------------------   --------------------------------   ----------------
      Active, not in AD                           none                               JOINER
      Active, start date reached                  disabled pre-hire account          ACTIVATE
      Active, job/department/title/manager diff   enabled account                    MOVER
      Terminated, end date reached                account not yet disabled           LEAVER
      Terminated, end date in the future          any                                (scheduled, no action)
      Active                                      account in Disabled Users          REHIRE -> manual review
      Not in HR feed                              account in Staff OU                ORPHAN -> manual review

    Invalid HR rows are rejected and logged, never processed.
    Run with -WhatIf first to preview every change.

.PARAMETER HrFeedPath
    CSV export from the HR system.

.PARAMETER AsOfDate
    The date the sync treats as "today". Defaults to today. Lets you test start dates and
    end dates without waiting for the calendar (effective-date processing).

.PARAMETER ShowInitialPassword
    LAB ONLY. Prints new users' initial passwords to the console so you can test sign-in.
    In production, initial credentials go through a secure channel (e.g. a Temporary Access Pass
    or helpdesk identity verification), never a console or a log.

.EXAMPLE
    .\Invoke-JMLSync.ps1 -HrFeedPath ..\data\hr-feed-day1.csv -AsOfDate 2026-12-27 -WhatIf

.EXAMPLE
    .\Invoke-JMLSync.ps1 -HrFeedPath ..\data\hr-feed-day2.csv -AsOfDate 2026-12-30
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [string]$HrFeedPath,
    [datetime]$AsOfDate = (Get-Date).Date,
    [string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\jml-config.psd1'),
    [string]$Ticket = 'HR-FEED',
    [switch]$ShowInitialPassword
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module ActiveDirectory
Import-Module (Join-Path $PSScriptRoot 'MeridianJML.psm1') -Force
$config  = Import-JMLConfig -ConfigPath $ConfigPath
$AsOfDate = $AsOfDate.Date

$records = @(Import-Csv -Path $HrFeedPath)
Write-Host "JML sync | feed: $HrFeedPath | records: $($records.Count) | as of: $($AsOfDate.ToString('yyyy-MM-dd')) | WhatIf: $WhatIfPreference" -ForegroundColor White

$summary = [ordered]@{ Joiner = 0; Activate = 0; Mover = 0; Leaver = 0; Scheduled = 0; NoChange = 0; Rejected = 0; Review = 0 }
$validIds = New-Object System.Collections.Generic.HashSet[string]

foreach ($record in $records) {

    # 1. Validate the HR record before touching AD
    $problems = Test-JMLHrRecord -Record $record
    if ($problems.Count -gt 0) {
        Write-JMLLog -Action Validation -EmployeeId $record.EmployeeID -Result Error -Detail ("Rejected: " + ($problems -join '; '))
        $summary.Rejected++
        continue
    }
    [void]$validIds.Add($record.EmployeeID)

    $user    = Get-JMLUserByEmployeeId -EmployeeId $record.EmployeeID
    $endDate = if ($record.EndDate) { [datetime]::ParseExact($record.EndDate, 'yyyy-MM-dd', $null) } else { $null }

    # 2. Leavers
    if ($record.Status -eq 'Terminated') {
        if ($endDate -and $endDate -gt $AsOfDate) {
            Write-JMLLog -Action Leaver -EmployeeId $record.EmployeeID -Result Skipped -Detail "Scheduled: end date $($record.EndDate)"
            $summary.Scheduled++
        }
        elseif (-not $user) {
            Write-JMLLog -Action Leaver -EmployeeId $record.EmployeeID -Result Warning -Detail 'Terminated in HR but no AD account found'
            $summary.Review++
        }
        elseif ($user.DistinguishedName -like "*,$($config.DisabledOU)") {
            $summary.NoChange++     # already processed on an earlier run
        }
        else {
            Invoke-JMLLeaver -User $user -EmployeeId $record.EmployeeID -Reason 'Termination (HR feed)' -Ticket $Ticket -WhatIf:$WhatIfPreference
            $summary.Leaver++
        }
        continue
    }

    # 3. Joiners
    if (-not $user) {
        Invoke-JMLJoiner -Record $record -AsOfDate $AsOfDate -ShowInitialPassword:$ShowInitialPassword -WhatIf:$WhatIfPreference
        $summary.Joiner++
        continue
    }

    # 4. Rehires: active in HR but the account was disabled as a leaver -> a person decides
    if ($user.DistinguishedName -like "*,$($config.DisabledOU)") {
        Write-JMLLog -Action Rehire -EmployeeId $record.EmployeeID -SamAccountName $user.SamAccountName -Result ReviewRequired `
            -Detail 'Active in HR but account is in Disabled Users. Re-enable manually after approval.'
        $summary.Review++
        continue
    }

    # 5. Pre-hire activation
    $startDate = [datetime]::ParseExact($record.StartDate, 'yyyy-MM-dd', $null)
    if (-not $user.Enabled -and "$($user.Description)" -like 'Pre-hire*') {
        if ($startDate -le $AsOfDate) {
            Invoke-JMLActivation -User $user -Record $record -WhatIf:$WhatIfPreference
            $summary.Activate++
        }
        else {
            $summary.NoChange++
        }
    }

    # 6. Movers
    $changes = Get-JMLMoverChanges -User $user -Record $record
    if ($changes.Count -gt 0) {
        Invoke-JMLMover -User $user -Record $record -WhatIf:$WhatIfPreference
        $summary.Mover++
    }
    elseif ($user.Enabled) {
        $summary.NoChange++
    }
}

# 7. Orphans: accounts in the Staff OU with no matching HR record. Report only; never auto-disable
#    on a missing row, because a truncated HR file would otherwise disable the whole company.
$staff = @(Get-ADUser -Filter * -SearchBase $config.StaffOU -Properties EmployeeID)
foreach ($acct in $staff) {
    if (-not $acct.EmployeeID -or -not $validIds.Contains($acct.EmployeeID)) {
        Write-JMLLog -Action Orphan -EmployeeId "$($acct.EmployeeID)" -SamAccountName $acct.SamAccountName -Result ReviewRequired `
            -Detail 'Account in Staff OU has no matching record in the HR feed'
        $summary.Review++
    }
}

Write-Host ''
Write-Host 'Summary' -ForegroundColor White
$summary.GetEnumerator() | ForEach-Object { Write-Host ("  {0,-10} {1}" -f $_.Key, $_.Value) }
Write-Host "Audit log: $(Join-Path $config.LogDirectory ('jml-audit-{0:yyyyMMdd}.csv' -f (Get-Date)))"
