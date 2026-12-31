# Project 2: Microsoft Entra ID Access Security Baseline (MFA and Conditional Access)

> **Independent lab project, in progress.** Built in a personal Microsoft Entra test tenant with a fictional organization (Meridian Health Partners) and fictional identities. Not a production deployment. The six policies exist in **report-only** mode and are not enforced yet. Results are added only after each test has been run.

**Skills covered:** Conditional Access · Multifactor Authentication · Phishing-Resistant Authentication (Passkeys) · Least Privilege Admin Roles · Emergency Access Accounts · Sign-in Log Analysis

## 1. Business scenario

**Meridian Health Partners** is a fictional 1,200-person outpatient clinic group in New York. [Project 1](../01-jml-lifecycle-automation/) automated who gets an account and what access it has. This project protects how those people sign in to the cloud.

**Current state (simulated in the lab)**

- Staff rely on passwords for Microsoft 365 and cloud apps. MFA use is inconsistent, and some people use text messages.
- The whole IT team holds Global Administrator on their everyday accounts.
- There is no tested way back in if a policy mistake locks out every admin.
- Nobody reviews sign-in logs unless something breaks.

**Scenario and lab are not the same thing.** The points above are the fictional company's problem. The real lab tenant is new, so it started with Microsoft's **security defaults** switched on, which already require MFA. The work here is to replace that fixed, on-or-off protection with Conditional Access policies that can be targeted, tested and monitored.

**Why now:** one phished password could expose patient information, and one phished IT account could expose the whole tenant. Microsoft is also [retiring its own SMS and voice MFA](https://learn.microsoft.com/en-us/entra/identity/authentication/concept-sms-voice-retirement) for most users on February 1, 2027, so staff on text messages need a replacement.

**Business requirements**

1. Everyone uses MFA for every cloud app.
2. Administrators use phishing-resistant MFA (passkeys).
3. Sign-in methods that can bypass or weaken MFA are blocked.
4. Each admin gets only the role their job needs, on a separate admin account.
5. Two emergency accounts always work, and any use of them is noticed.
6. Every policy is tested for impact before it is enforced.

## 2. Design summary

```mermaid
flowchart LR
    U[User enters<br/>first factor] --> S[Signals<br/>user, role, app,<br/>client, risk]
    S --> D{Conditional Access<br/>policies}
    D -- legacy auth or<br/>device code --> B[Block]
    D -- admin role --> P[Require passkey]
    D -- everyone else --> M[Require MFA]
    D -- risky sign-in --> R[Require fresh MFA]
    P & M & R --> A[Access granted]
    A & B --> L[(Sign-in logs)]
```

All matching policies apply together: a user must satisfy every one, and a block always wins.

| ID | Policy | License |
| --- | --- | --- |
| CA001 | Block legacy authentication | P1 |
| CA002 | Require MFA for all users and all resources | P1 |
| CA003 | Require phishing-resistant MFA for admin roles | P1 |
| CA004 | Block device code flow | P1 |
| CA005 | Protect registration of new MFA methods | P1 |
| CA006 | Require fresh MFA for medium or high sign-in risk | P2 |

Full settings, admin roles and reasoning: [docs/design.md](docs/design.md). Tests: [docs/test-plan.md](docs/test-plan.md).

## 3. Build phases

| Phase | Work | Needs P2 trial | Status |
| --- | --- | --- | --- |
| 1 | Scenario, design, test plan | No | Done |
| 2 | Tenant, named admin, two emergency accounts, baseline evidence | Trial starts here | Done |
| 3 | Test users, groups, admin role cleanup | No | Done |
| 4 | Authentication methods: passkeys, Authenticator, Temporary Access Pass | No | Done |
| 5 | Conditional Access policies in report-only mode | Yes | Done |
| 6 | Enforce in stages, run every test | Yes | Planned |
| 7 | Suspicious sign-in triage, final write-up | Yes | Planned |

## 4. Results so far

| Result | Evidence |
| --- | --- |
| Global Administrators cut from six to three, two of them emergency accounts | [before](screenshots/07-global-admins-before.png), [after](screenshots/08-global-admins-after.png) |
| All four admin accounts have a passkey. SMS and voice codes are off | [registration report](screenshots/13-registration-report.png), [methods](screenshots/12-sms-voice-off.png) |
| Six Conditional Access policies built in report-only mode | [policy list](screenshots/14-ca-policies-report-only.png) |
| Report-only: an administrator signed in normally, and the log shows CA003 would have asked for a passkey | [result](screenshots/16-report-only-result.png), [CA003](screenshots/16a-ca003-result.png) |
| What If: a sign-in from a legacy mail app would be blocked | [result](screenshots/17-what-if-legacy.png) |
| What If: adding a sign-in method would require MFA | [result](screenshots/17b-what-if-security-info.png) |
| What If: no policy would apply to an emergency account | [result](screenshots/18-what-if-emergency.png) |

What If results are predictions. The sign-in tests run after the policies are enforced in Phase 6.
