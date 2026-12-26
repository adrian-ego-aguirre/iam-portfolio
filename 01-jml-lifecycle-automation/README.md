# Project 1: Identity Lifecycle (Joiner-Mover-Leaver) Automation in Active Directory

> **Independent lab project.** Built in a personal lab with a fictional organization (Meridian Health Partners) and fictional identities. Not a production deployment. See [lab environment](../docs/lab-environment.md).

**Skills demonstrated:** Identity Lifecycle Management · Joiner-Mover-Leaver · User Provisioning and Deprovisioning · Role-Based Access Control · Least Privilege · Active Directory · PowerShell Automation · Access Auditing

## At a glance

| | |
| --- | --- |
| **Problem** | Manual, ticket-driven account management: slow onboarding, access that piles up when people change jobs, and accounts left active after people leave |
| **Solution** | An HR-driven PowerShell process that creates, changes and removes Active Directory access automatically, based on a documented role model |
| **Technologies** | Windows Server 2025, Active Directory Domain Services, PowerShell 5.1 (ActiveDirectory module), VirtualBox |
| **Outcome** | All 18 test cases passed in the lab. Two HR files created 31 accounts, processed 3 job or title changes and removed all group access for 2 leavers. Testing also exposed a password bug in pre-hire accounts, which was fixed and retested ([section 7](#7-challenges-and-resolutions)) |

---

## 1. Business scenario

**Meridian Health Partners** is a fictional 1,200-person outpatient clinic group with three locations in New York: a main office and two clinics. Staff include physicians, nurses, medical assistants, front desk, billing, HR and IT.

**Current state**

- The IT service desk creates accounts by hand from emailed HR requests. New hires often wait 2 to 3 days for access.
- Access is granted by copying a coworker's account ("make her like John"), so people receive access they don't need.
- When staff change roles, new access is added but old access is rarely removed.
- Terminations depend on someone remembering to open a ticket. Audits have found active accounts belonging to people who left months earlier.

**Why it matters in healthcare:** the HIPAA Security Rule requires access to patient information to be limited to what each workforce member's job needs, and access to be terminated when employment ends. Accounts left active after termination are also a common entry point for attackers.

**Business requirements**

1. HR is the source of truth. Account changes are driven by HR data, not ad hoc emails.
2. New hires have working, role-appropriate access on their first day, not before.
3. A job change removes the old role's access in the same step that grants the new role's access.
4. A leaver's access is removed on their end date, and there is evidence of what was removed.
5. Every action is logged for audit.
6. Accounts that exist in AD but not in HR are surfaced for review.

## 2. Objectives

- Design an OU structure and an RBAC model that maps each job role to the access it needs.
- Automate Joiner, Mover and Leaver processing from an HR feed with PowerShell.
- Validate HR data before it can change any account.
- Produce an audit log and an access report that an auditor could use as evidence.
- Test positive, negative and edge cases, and document the results.

## 3. Architecture and design

### 3.1 Lifecycle flow

```mermaid
flowchart LR
    HR[(HR system export<br/>hr-feed.csv)] --> V{Validate record}
    V -- invalid --> REJ[Reject and log<br/>no AD change]
    V -- valid --> C{Compare with AD<br/>by EmployeeID}
    C -- not in AD --> J[JOINER<br/>create account in dept OU<br/>add to ROLE group]
    C -- start date reached,<br/>pre-hire disabled --> A[ACTIVATE<br/>enable account]
    C -- job, dept, title or<br/>manager changed --> M[MOVER<br/>swap ROLE group<br/>move OU, update attributes]
    C -- terminated,<br/>end date reached --> L[LEAVER<br/>disable, reset password,<br/>remove groups, move OU]
    C -- active in HR but<br/>disabled in AD --> R[REHIRE<br/>manual review]
    AD[(Accounts in Staff OU<br/>not in HR feed)] --> O[ORPHAN<br/>manual review]
    J & A & M & L & R & O & REJ --> LOG[(Audit log CSV)]
```

### 3.2 Access model (RBAC with AGDLP)

Users are placed in exactly **one role group**. Role groups (Global scope) are nested into **resource groups** (Domain Local scope), and resource groups are what get permissions on applications and file shares. This is Microsoft's AGDLP pattern: **A**ccounts → **G**lobal groups → **D**omain **L**ocal groups → **P**ermissions.

```mermaid
flowchart LR
    U1[Registered Nurse<br/>user] --> R1[ROLE-CLN-RN<br/>Global]
    U2[Medical Assistant<br/>user] --> R2[ROLE-CLN-MA<br/>Global]
    R1 --> G1[APP-EHR-ClinicalChart<br/>Domain Local]
    R1 --> G2[FS-Clinical-Modify<br/>Domain Local]
    R2 --> G3[APP-EHR-ClinicalChart-Limited<br/>Domain Local]
    R2 --> G4[FS-Clinical-Read<br/>Domain Local]
    R1 & R2 --> G5[M365-Clinical-Staff<br/>Domain Local]
    G1 & G3 --> P1[EHR application roles]
    G2 & G4 --> P2[Clinical file share permissions]
```

Why this matters: a role change is **one** membership change, access for a role is defined in **one** place ([role-matrix.csv](data/role-matrix.csv)), and an auditor can answer "why does this person have this access?" by following the chain.

**Role matrix**

| Job code | Role | Department | Resource groups |
| --- | --- | --- | --- |
| CLN-PHY | Physician | Clinical | APP-EHR-ClinicalChart, APP-EHR-ePrescribe, FS-Clinical-Modify, M365-Clinical-Staff |
| CLN-RN | Registered Nurse | Clinical | APP-EHR-ClinicalChart, FS-Clinical-Modify, M365-Clinical-Staff |
| CLN-MA | Medical Assistant | Clinical | APP-EHR-ClinicalChart-Limited, FS-Clinical-Read, M365-Clinical-Staff |
| ADM-FD | Front Desk Coordinator | Administration | APP-EHR-Scheduling, FS-FrontDesk-Modify, M365-Admin-Staff |
| ADM-PM | Practice Manager | Administration | APP-EHR-Scheduling, APP-EHR-Reporting, FS-FrontDesk-Modify, FS-Management-Modify, M365-Admin-Staff |
| BIL-SPC | Billing Specialist | Billing | APP-Billing-User, FS-Billing-Modify, M365-Billing-Staff |
| BIL-MGR | Billing Manager | Billing | APP-Billing-User, APP-Billing-Approver, FS-Billing-Modify, FS-Management-Read, M365-Billing-Staff |
| HR-GEN | HR Generalist | HumanResources | APP-HRIS-User, FS-HR-Modify, M365-HR-Staff |
| IT-SUP | IT Support Technician | IT | APP-ITSM-Agent, FS-IT-Modify, M365-IT-Staff |
| IT-MGR | IT Manager | IT | APP-ITSM-Agent, APP-ITSM-Admin, FS-IT-Modify, FS-Management-Read, M365-IT-Staff |

Note the separation of duties in Billing: only the Billing Manager role can approve (APP-Billing-Approver).

### 3.3 OU structure

```text
meridianhealth.lab
└── Meridian
    ├── Staff
    │   ├── Clinical
    │   ├── Administration
    │   ├── Billing
    │   ├── HumanResources
    │   └── IT
    ├── Groups
    │   ├── Roles          ROLE-*  (Global)
    │   └── Resources      APP-*, FS-*, M365-*  (Domain Local)
    ├── Disabled Users     leavers, no group memberships
    ├── Admin Accounts     separate privileged accounts (adm-*)
    ├── Service Accounts
    └── Workstations
```

Department OUs allow department-specific Group Policy and delegated administration later. Leavers are moved out of `Staff` so staff-targeted policies and reports no longer include them.

### 3.4 Design decisions

| Decision | Reason |
| --- | --- |
| Match HR and AD on **EmployeeID**, never on name | Names change and collide (this dataset has two people named Daniel Kim) |
| Username = first initial + last name, with a number on collision | Predictable, and collisions are handled automatically (`dkim`, `dkim2`) |
| Future start dates create a **disabled** pre-hire account | Account is ready on day one but can't be used before employment starts |
| Mover removes **all** old role groups | Prevents privilege creep from job changes |
| Mover **reports** direct non-role memberships instead of removing them | Exceptions might be legitimate; a person decides (feeds an access review) |
| Leaver **disables**, doesn't delete | Keeps the account for investigations, legal holds and rehires; deletion is a separate approved step after a retention period |
| Orphans are **reported**, never auto-disabled | A truncated HR file must not be able to disable the whole company |
| Every change supports **-WhatIf** | Changes can be previewed and approved before they run |

## 4. Implementation

### 4.1 Files

| Path | Purpose |
| --- | --- |
| [scripts/00-Initialize-LabStructure.ps1](scripts/00-Initialize-LabStructure.ps1) | Creates the OUs, role groups, resource groups and nesting. Safe to re-run |
| [scripts/MeridianJML.psm1](scripts/MeridianJML.psm1) | Shared module: validation, logging, password generation, Joiner, Mover and Leaver functions |
| [scripts/Invoke-JMLSync.ps1](scripts/Invoke-JMLSync.ps1) | Main process: reads the HR feed, decides the action for each person, runs it |
| [scripts/Invoke-EmergencyLeaver.ps1](scripts/Invoke-EmergencyLeaver.ps1) | Immediate single-user termination, outside the HR feed cycle |
| [scripts/Export-UserAccessReport.ps1](scripts/Export-UserAccessReport.ps1) | Who has what access and why, with findings that break the model |
| [config/jml-config.psd1](config/jml-config.psd1) | Domain, OU paths and settings (no secrets) |
| [data/role-matrix.csv](data/role-matrix.csv) | Role-to-access mapping |
| [data/hr-feed-day1.csv](data/hr-feed-day1.csv) | Fictional HR export: 30 employees |
| [data/hr-feed-day2.csv](data/hr-feed-day2.csv) | The next day's export: 2 movers, 1 title change, 2 terminations, 1 new hire, 1 invalid record |

### 4.2 Prerequisites

- Domain controller built as in [lab environment](../docs/lab-environment.md)
- Windows PowerShell 5.1 with the ActiveDirectory module (installed with AD DS management tools)
- An account allowed to create and modify users and groups in `OU=Meridian`

### 4.3 Step 1: build the OU and group structure

```powershell
cd C:\Lab\iam-portfolio\01-jml-lifecycle-automation\scripts
.\00-Initialize-LabStructure.ps1 -WhatIf   # preview
.\00-Initialize-LabStructure.ps1           # create
```

What it does: creates the OU tree, then one Domain Local group per resource, one Global group per role, and nests each role group into the resource groups listed in the role matrix. Objects that already exist are skipped, so it is safe to run again.

![Active Directory Users and Computers showing the Meridian OU tree and the ten role groups](screenshots/01-ou-structure.png)

The Meridian OU tree and the ten role groups the script created.

![Member Of tab of ROLE-CLN-RN showing three resource groups](screenshots/02-role-nesting.png)

The **Member Of** tab of `ROLE-CLN-RN`: the three resource groups a Registered Nurse gets, and nothing else.

Running the script a second time found all 84 objects and nestings already in place and created nothing (test T00).

![Second run of the setup script: 84 already existed, 0 created or added](screenshots/t00-rerun-safe.png)

The first run used the built-in Administrator, because the `Admin Accounts` OU did not exist yet. I then created a named admin account in that OU and used it for every later run, so the audit log shows who made each change. The Windows 11 client also moved into its own OU:

```powershell
$pw = Read-Host -AsSecureString 'Password for adm-adrian'
New-ADUser -Name 'adm-adrian' -SamAccountName 'adm-adrian' -UserPrincipalName 'adm-adrian@meridianhealth.lab' `
  -Path 'OU=Admin Accounts,OU=Meridian,DC=meridianhealth,DC=lab' -AccountPassword $pw -Enabled $true
Add-ADGroupMember -Identity 'Domain Admins' -Members 'adm-adrian'   # lab shortcut, see section 8
Get-ADComputer 'MHP-WS01' | Move-ADObject -TargetPath 'OU=Workstations,OU=Meridian,DC=meridianhealth,DC=lab'
```

### 4.4 Step 2: Day 1 HR feed (joiners)

```powershell
.\Invoke-JMLSync.ps1 -HrFeedPath ..\data\hr-feed-day1.csv -AsOfDate 2026-12-27 -WhatIf   # preview
.\Invoke-JMLSync.ps1 -HrFeedPath ..\data\hr-feed-day1.csv -AsOfDate 2026-12-27
```

`-AsOfDate` sets the date the process treats as "today", so start and end dates can be tested without waiting for the calendar. The script also has a lab-only `-ShowInitialPassword` switch that prints new passwords to the console. I left it off, so no password appears on screen or in the screenshots. Passwords are never written to the log.

Key logic, Joiner (from `MeridianJML.psm1`):

```powershell
$sam     = Get-JMLUniqueSamAccountName -FirstName $Record.FirstName -LastName $Record.LastName
$ou      = Get-JMLDepartmentOU -Department $Record.Department
$enabled = $startDate -le $AsOfDate          # future start date -> disabled pre-hire account
New-ADUser @params                            # HR attributes, random password, change at next logon
Add-ADGroupMember -Identity $role.RoleGroup -Members $sam   # the ONLY access grant
```

![Console output of the Day 1 run: 30 joiners, 0 rejected](screenshots/03-day1-sync.png)

Day 1 result: 30 accounts created with no errors. The last one, `sortiz`, shows `enabled=False` because the start date is in the future.

![Two Daniel Kim accounts, dkim and dkim2, in different departments](screenshots/04-name-collision.png)

Two people named Daniel Kim, kept apart by EmployeeID and given separate usernames.

![Account details for obennett, sobrien and sortiz](screenshots/t01-t03-t04-joiners.png)

A standard joiner, a name with an apostrophe, and a pre-hire. Each is in exactly one role group. This output also exposed a bug: `pwdLastSet` is `0` for the first two (password change required) but not for the pre-hire. See [section 7](#7-challenges-and-resolutions).

### 4.5 Step 3: Day 2 HR feed (movers, leavers, a new hire and bad data)

Before running Day 2, create two exceptions by hand, so the process has something real to catch:

```powershell
# An account that exists in AD but not in HR (e.g. a contractor someone created manually)
$pw = Read-Host -AsSecureString 'Password for tmp.contractor'
New-ADUser -Name 'Temp Contractor' -SamAccountName 'tmp.contractor' `
  -Path 'OU=IT,OU=Staff,OU=Meridian,DC=meridianhealth,DC=lab' -AccountPassword $pw -Enabled $true

# A direct access grant outside the role model (privilege creep)
Add-ADGroupMember -Identity 'FS-Billing-Modify' -Members 'gliu'
```

Then:

```powershell
.\Export-UserAccessReport.ps1 -Label before-day2
.\Invoke-JMLSync.ps1 -HrFeedPath ..\data\hr-feed-day2.csv -AsOfDate 2026-12-30 -Ticket HR-2026-118 -WhatIf
.\Invoke-JMLSync.ps1 -HrFeedPath ..\data\hr-feed-day2.csv -AsOfDate 2026-12-30 -Ticket HR-2026-118
.\Export-UserAccessReport.ps1 -Label after-day2
```

Key logic, Leaver:

```powershell
Write-JMLLog ... -Detail ("Pre-removal group snapshot: " + ($groups -join ', '))  # evidence first
Disable-ADAccount        -Identity $User.DistinguishedName
Set-ADAccountPassword    -Identity $User.DistinguishedName -Reset -NewPassword $random
Remove-ADGroupMember     ...   # every group except the primary group (Domain Users)
Set-ADUser               -Description "Disabled <date> | <reason> | Ticket <n>" -Clear Manager
Move-ADObject            -TargetPath $config.DisabledOU
```

![Console output of the Day 2 run with movers, leavers, a joiner, a rejected record and an orphan](screenshots/05-day2-sync.png)

Day 2 result:

| Action | Count | Who |
| --- | --- | --- |
| Joiner | 1 | `igrant` |
| Mover | 3 | `ecarter` (promotion), `gliu` (department transfer), `rpatel` (title change) |
| Leaver | 2 | `jwashington`, `ohaddad` |
| No change | 25 | |
| Rejected | 1 | `E10032`, because job code `IT-ADM` is not in the role matrix |
| Review | 1 | `tmp.contractor`, an account HR has no record of |

The script also flagged the direct `FS-Billing-Modify` membership on `gliu` for review and left it in place.

![Access report for ecarter and gliu before and after Day 2](screenshots/t05-t06-movers.png)

Access before and after for the two people who changed jobs. The old role's access is gone, not added to.

![jwashington and ohaddad disabled, with no groups, in the Disabled Users OU](screenshots/06-leaver-disabled.png)

Both leavers are disabled, have no group memberships left (`{}`), and carry a stamp with the date, reason and ticket. The stamp uses the real date the change was made (2026-12-25), not the simulated `-AsOfDate`.

![Access report findings: tmp.contractor and gliu](screenshots/t16-access-findings.png)

The access report found the two exceptions planted before the run, and nothing else.

Running the same file again changed nothing: 0 joiners, 0 movers, 0 leavers, 31 unchanged. The rejected record and the orphan are reported again because nobody has resolved them yet.

![Second Day 2 run: 0 joiners, movers and leavers, 31 unchanged](screenshots/t12-rerun-no-changes.png)

### 4.6 Step 4: blocked sign-in, pre-hire activation and emergency termination

**A leaver tries to sign in.** The leaver process sets a random password nobody knows, so a sign-in attempt would only prove that the password was wrong. To test the disabled state itself, I first gave the disabled account a known password:

```powershell
$pw = Read-Host -AsSecureString 'Test password for jwashington'
Set-ADAccountPassword -Identity jwashington -Reset -NewPassword $pw
```

![Windows 11 sign-in screen: Your account has been disabled](screenshots/t13-leaver-blocked.png)

Signing in to MHP-WS01 as `MERIDIAN\jwashington` with the correct password. Windows does not show the username on this screen.

**A pre-hire starts, and an emergency termination.**

```powershell
# Simulate the pre-hire's start date arriving
.\Invoke-JMLSync.ps1 -HrFeedPath ..\data\hr-feed-day2.csv -AsOfDate 2027-02-01

# Immediate termination outside the HR cycle
.\Invoke-EmergencyLeaver.ps1 -EmployeeId E10016 -Ticket SEC-1042 -Reason 'Involuntary termination'
```

![Sync as of 2027-02-01 activates sortiz, with pwdLastSet 0](screenshots/t14-prehire-activated.png)

The pre-hire account is enabled on its start date. `pwdLastSet : 0` confirms that a password change is now required at first sign-in.

![Emergency leaver run for tbrooks with ticket SEC-1042](screenshots/t08b-emergency-leaver.png)

The emergency script applies the same leaver steps to one person immediately, with its own ticket number.

Every change can be previewed first. Here, `-WhatIf` shows what the emergency script would do to `dkim`, and the account is still enabled, in its role group and in the Clinical OU afterwards:

```powershell
.\Invoke-EmergencyLeaver.ps1 -EmployeeId E10006 -Ticket SEC-TEST -WhatIf
```

![Preview of an emergency termination for dkim, with the account unchanged afterwards](screenshots/t15-whatif-no-change.png)

## 5. Testing and validation

The full test plan, with expected and actual results, is in [docs/test-plan.md](docs/test-plan.md).

**All 18 test cases passed.** Tests ran on December 25 and 26, 2026.

| ID | Scenario | Result |
| --- | --- | --- |
| T00 | Setup script is safe to re-run | Pass: 84 already existed, 0 created |
| T01 to T04, T09, T14 | Joiners: standard, name collision, apostrophe in name, pre-hire, Day 2 hire, start-date activation | Pass. A password bug found while checking T04 was fixed and confirmed in T14 |
| T05 to T07 | Movers: promotion, department transfer with OU move, privilege creep detected | Pass: old role access removed, direct membership flagged |
| T08, T08b, T13 | Leavers: HR feed, emergency, leaver can no longer sign in | Pass: disabled, no groups left, sign-in refused |
| T10 to T12 | Negative: invalid job code, orphan account, re-run changes nothing | Pass: record rejected, orphan reported, 0 changes on re-run |
| T15 | Negative: -WhatIf changes nothing | Pass: preview logged, account unchanged |
| T16 | Access report flags model violations | Pass: found both planted exceptions and nothing else |

Every result is backed by a picture in [screenshots/](screenshots/).

## 6. Security considerations

See [docs/security-considerations.md](docs/security-considerations.md). In short: least privilege through role-based groups, separation of duties in the role design, a named admin account instead of the built-in Administrator once the OU structure exists, cryptographically random passwords that are never logged, disable-before-delete with an audit trail, and data validation so bad HR data can't change accounts.

## 7. Challenges and resolutions

| Challenge | How it was resolved |
| --- | --- |
| **Pre-hires were not being forced to change their password.** The script asks for a password change at first sign-in on every new account. For `sortiz`, created disabled, `pwdLastSet` held a timestamp instead of `0`, so the requirement had not taken effect. The pre-hire would have kept the initial password. | The activation step now sets the requirement again when the account is enabled (`-ChangePasswordAtLogon $true` in `Invoke-JMLActivation`). T14 confirmed it: `pwdLastSet` was `0` after activation. |
| **The blocked sign-in test could have passed for the wrong reason.** The leaver process also resets the password, so any attempt would fail as a wrong password and say nothing about the account being disabled. | Set a known password on the disabled account, then signed in with it. Windows answered "Your account has been disabled", which isolates the control being tested. |
| **The domain controller could not reach the VirtualBox shared folder** holding the scripts (`System error 53`). | Changed the share from temporary to permanent with auto-mount, kept it read-only, and restarted the VM. |

More problems and fixes are in [docs/troubleshooting.md](docs/troubleshooting.md).

## 8. What I would do differently in production

- **Use an identity governance platform or HR connector** (e.g. Microsoft Entra ID inbound provisioning from Workday or SuccessFactors, or SailPoint) instead of a CSV export, and run the sync on a schedule with a service account or gMSA.
- **Delegate** only the rights the process needs on the Meridian OUs instead of using a Domain Admins account.
- **Deliver initial credentials securely** with a Temporary Access Pass or helpdesk identity verification instead of a console.
- **Add approval** for movers into sensitive roles (e.g. Billing Manager) and a threshold that stops the run if an unusual number of leavers appears in one feed.
- **Extend to the cloud**: sync to Microsoft Entra ID and revoke cloud sessions on termination (Project 2).
- **Schedule access reviews** of the direct-membership exceptions this process reports (Project 3).

## 9. Lessons learned

The most useful lesson came from the pre-hire password bug ([section 7](#7-challenges-and-resolutions)), which was hiding behind a test that passed. The pre-hire account looked right: disabled, correct description, correct role group. Only an extra attribute in the output, `pwdLastSet`, showed that the new hire would never have been forced to change the initial password. The fix was one setting at activation, and a retest confirmed it. I now check the setting itself, not just that the script reported success.

I also learned to ask what a test really proves. A failed sign-in is not evidence that an account is disabled if the password was changed too.

If I did this again, I would include the password check in the test plan from the start, and save the audit log and access reports as evidence files along with the screenshots.
