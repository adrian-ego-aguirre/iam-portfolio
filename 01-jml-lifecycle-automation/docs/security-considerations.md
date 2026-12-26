# Security considerations: JML lifecycle automation

| Principle | How this project applies it | Production gap / next step |
| --- | --- | --- |
| **Least privilege** | Users get access only through the role group for their job. No copying of other users' access. Medical Assistants get a limited EHR role and read-only clinical share access | Review the role matrix with department managers at least yearly |
| **Role-Based Access Control** | One role group per job code, nested into resource groups (AGDLP). Access for a role is defined in one file | Role mining to confirm roles match what people actually use |
| **Separation of duties** | Billing approval (`APP-Billing-Approver`) only in the Billing Manager role. Specialists can enter but not approve | Add a check that blocks one person holding conflicting roles |
| **Timely deprovisioning** | Leavers are processed on their end date; emergency script for immediate removal | Run the sync on a schedule; revoke cloud sessions and tokens too |
| **Privilege creep prevention** | Mover removes all old role groups. Direct non-role memberships are reported for review | Periodic access reviews with manager sign-off (Project 3) |
| **Secure credentials** | Initial and reset passwords are random (cryptographic RNG), 16 characters, all character classes, never logged. Must change at first logon. For pre-hires this is set when the account is enabled, after testing showed it did not take effect on an account created disabled | Temporary Access Pass or verified helpdesk handoff instead of console output |
| **Privileged account separation** | Scripts run from a named admin account (`adm-*`) in its own OU, not the built-in Administrator or a daily account. The one exception is the first setup run, which creates that OU | Delegate only the needed OU rights instead of Domain Admins; protect admin accounts with PAW/tiering |
| **Auditability** | Every action, including previews and rejected records, is logged with time, operator, employee, result and detail. Leavers' group memberships are captured before removal | Forward logs to a SIEM; protect logs from modification |
| **Data validation (integrity)** | HR records are validated (format, required fields, known job code, job code matches department) before any change | Reconcile row counts against HR before running |
| **Fail-safe defaults** | Orphans and rehires go to a person; missing rows never auto-disable accounts; pre-hires are disabled until their start date | Threshold that halts the run if leavers exceed a set percentage |
| **Change control** | `-WhatIf` preview on every change | Require a reviewed preview before production runs |
| **Retention** | Leavers are disabled, not deleted, so accounts remain for investigations and legal holds | Documented deletion after a retention period, with approval |

## Healthcare context

The HIPAA Security Rule's workforce security and information access management standards call for access to electronic protected health information that fits each person's job, and for procedures that terminate access when employment ends. This project models both. It is a lab exercise, not a compliance assessment.

## What this lab does not cover

- Sign-in protection (MFA, Conditional Access): Project 2
- Privileged access on demand and access certification: Project 3
- Real application or file share permissions: resource groups stand in for them
