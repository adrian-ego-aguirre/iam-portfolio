# Design: MFA and Conditional Access baseline

Status: policies built in report-only mode on December 30, 2026, not enforced yet. Changes made during the build are recorded here with the reason.

## Conditional Access policies

Every policy excludes the group `CA-Exclude-EmergencyAccess`, starts in **report-only** mode, and is enforced only after its results have been reviewed.

| Name | Users | Target | Condition | Control |
| --- | --- | --- | --- | --- |
| `CA001-AllUsers-AllApps-Block-LegacyAuth` | All users | All resources | Client apps: Exchange ActiveSync, other clients | Block |
| `CA002-AllUsers-AllApps-Require-MFA` | All users | All resources | None | Authentication strength: Multifactor authentication |
| `CA003-Admins-AllApps-Require-PhishingResistantMFA` | Admin directory roles | All resources | None | Authentication strength: Phishing-resistant MFA |
| `CA004-AllUsers-AllApps-Block-DeviceCodeFlow` | All users | All resources | Authentication flows: device code flow | Block |
| `CA005-AllUsers-SecurityInfo-Require-MFA` | All users | User action: register security information | None | Authentication strength: Multifactor authentication |
| `CA006-AllUsers-AllApps-Require-MFA-RiskySignIn` | All users | All resources | Sign-in risk: medium, high | Authentication strength: Multifactor authentication. Sign-in frequency: every time |

**Rollout order.** Security defaults stay on while the policies are in report-only mode, so the tenant always has MFA protection. They are switched off only when the policies are enforced. The admin center allowed report-only policies to be created with security defaults still on.

**CA005 is a special case.** [Report-only mode cannot evaluate policies that target user actions](https://learn.microsoft.com/en-us/entra/identity/conditional-access/concept-conditional-access-report-only), so CA005 is checked with the What If tool before it is enforced. On December 31, 2026, What If showed CA005 applying to `srossi`, who has no sign-in method registered.

## Admin roles

| Person | Everyday account | Before (planted for the lab) | After: separate admin account | Role |
| --- | --- | --- | --- | --- |
| Lab owner | none | Global Administrator | `adm-adrian` | Global Administrator |
| Gregory Walsh, IT Manager | `gwalsh` | Global Administrator | `adm-gwalsh` | Conditional Access Administrator |
| Ryan Patel, Senior IT Support | `rpatel` | Global Administrator | `adm-rpatel` | Authentication Administrator |
| Chloe Martin, IT Support | `cmartin` | Global Administrator | `adm-cmartin` | Helpdesk Administrator |
| Emergency access | none | none | `emergency01`, `emergency02` | Global Administrator, permanent |

Target: three Global Administrators, two of them emergency accounts. Project 3 replaces standing admin roles with just-in-time access.

## Groups

| Group | Members | Purpose |
| --- | --- | --- |
| `SG-Staff` | 9 everyday accounts | Licensing and staff sign-in methods |
| `SG-Admins` | `adm-adrian` and 3 separate admin accounts | Licensing and admin sign-in methods. Gives no admin rights |
| `CA-Exclude-EmergencyAccess` | `emergency01`, `emergency02` | Excluded from every Conditional Access policy |

[scripts/New-LabUsers.ps1](../scripts/New-LabUsers.ps1) creates the test users and the first two groups. Roles are assigned by hand, so account creation can never grant admin rights.

## Authentication methods

| Method | Used by | Reason |
| --- | --- | --- |
| Passkey in Microsoft Authenticator | Admins | Bound to the real sign-in site, so a fake page cannot reuse it |
| Microsoft Authenticator push with number matching | Staff | Stronger than a password alone, simple to roll out |
| Temporary Access Pass | New or recovering users | Time-limited code that lets someone register a first method safely |
| Passkey on the lab PC (Windows Hello) | Emergency accounts | Keeps them independent of the phone used by the normal admin |
| SMS and voice | Nobody | Phishable, and being retired by Microsoft |

**As built (December 28, 2026):** SMS and voice call are off for the whole tenant. Passkeys, Microsoft Authenticator and Temporary Access Pass are on. Software OATH codes and email one-time passcodes were left at Microsoft's defaults. The four admin accounts each have a passkey. `sobrien` has Authenticator push only and `srossi` has no method, because the tests need one user of each kind.

## Design decisions

| Decision | Reason |
| --- | --- |
| Conditional Access replaces security defaults | Security defaults are free but only on or off: no exclusions, conditions or report-only mode |
| Emergency accounts are excluded from every policy | A mistake in one policy must not lock out the whole organization |
| Emergency accounts still have passkeys | Microsoft requires MFA for its admin portals regardless of Conditional Access exclusions |
| The exclusion group is role-assignable | Anyone who can edit that group can bypass every policy, so only top-level admins may change it |
| Cloud-only test users | The lab's Active Directory is not synced. Usernames match Project 1 so the two can be compared |
| No user risk policy | Leaked-credential risk cannot be tested realistically in a lab, so it is not claimed |

## Starting point of the lab tenant

Recorded on December 27, 2026, before any changes: one user (`adm-adrian`, Global Administrator), no groups, a Microsoft Entra ID P2 trial, and security defaults **on**. The "before" role assignments in the table above are planted later to simulate the scenario.

## Lab limits

- A real organization would store two hardware security keys in separate secure places. Here both emergency passkeys are on one PC.
- The tenant has a handful of test users, not 1,200 staff.
- Without real mailboxes, the legacy authentication block is checked with the What If tool, not a live mail client.
- When the trial ends, Conditional Access policies stay but can no longer be edited.
