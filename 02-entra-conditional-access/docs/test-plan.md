# Test plan: MFA and Conditional Access baseline

Actual results are filled in only from what is observed in the lab.

| ID | Scenario | Steps | Expected result | Actual result | Pass/Fail | Evidence |
| --- | --- | --- | --- | --- | --- | --- |
| C01 | Emergency access works | Sign in as `emergency01` and `emergency02` with all policies enforced | Both reach the Entra admin center using their passkeys | | Not run | |
| C02 | Staff MFA | Sign in as `sobrien` in a private window | MFA required, then access | | Not run | |
| C03 | **Negative:** password only | Sign in as `sobrien`, do not complete MFA | No access; log shows CA002 not satisfied | | Not run | |
| C04 | Admin with passkey | Sign in as `adm-rpatel` with a passkey | Access granted; CA003 satisfied | | Not run | |
| C05 | **Negative:** admin with push only | Sign in as `adm-rpatel` using push approval | Access refused until a passkey is used | | Not run | |
| C06 | **Negative:** legacy authentication | What If tool, client app "Other clients" | CA001 applies with Block | | Not run | |
| C07 | **Negative:** device code flow | Start a device code sign-in as `sobrien` | Blocked by CA004 | | Not run | |
| C08 | **Negative:** attacker with a stolen password | As a user with no MFA method, try to register one using only the password | Registration refused by CA005 | | Not run | |
| C09 | New user onboarding | Give the same user a Temporary Access Pass and retry | Registration succeeds | | Not run | |
| C10 | Risky sign-in | Sign in as a test user from Tor Browser | Risk detected and CA006 requires fresh MFA | | Not run | |
| C11 | Least privilege, allowed task | As `adm-cmartin`, reset a staff password | Succeeds | | Not run | |
| C12 | **Negative:** least privilege | As `adm-cmartin`, try to change a Conditional Access policy | Refused | | Not run | |
| C13 | Global Administrator cleanup | List role members before and after | Everyday accounts gone; three members remain | Six active assignments before, including `gwalsh`, `rpatel` and `cmartin`. Three after: `adm-adrian`, `emergency01`, `emergency02`. Checked December 28, 2026 | Pass | [07-global-admins-before.png](../screenshots/07-global-admins-before.png), [08-global-admins-after.png](../screenshots/08-global-admins-after.png) |
| C14 | Report-only has no effect | Sign in as `adm-adrian` with password and push while CA003 is report-only | Access granted; log shows what CA003 would have done | | Not run | |

## Defects found

None recorded yet.
