# Test plan: MFA and Conditional Access baseline

Actual results are filled in only from what is observed in the lab.

| ID | Scenario | Steps | Expected result | Actual result | Pass/Fail | Evidence |
| --- | --- | --- | --- | --- | --- | --- |
| C01 | Emergency access works | Sign in as `emergency01` and `emergency02` with all policies enforced | Both reach the Entra admin center using their passkeys | | Not run | |
| C02 | Staff MFA | Sign in as `sobrien` in a private window | MFA required, then access | | Not run | |
| C03 | **Negative:** password only | Sign in as `sobrien`, do not complete MFA | No access; log shows CA002 not satisfied | | Not run | |
| C04 | Admin with passkey | Sign in as `adm-rpatel` with a passkey | Access granted; CA003 satisfied | | Not run | |
| C05 | **Negative:** admin with push only | Sign in as `adm-rpatel` using push approval | Access refused until a passkey is used | | Not run | |
| C06 | **Negative:** legacy authentication | What If tool as `sobrien`: Microsoft Office 365 Portal, Windows, client app "Other clients" | CA001 applies with Block | CA001 (Block access) and CA002 (MFA) both apply. A block always wins, so the sign-in would be refused. Predicted by What If on December 31, 2026, with the policies in report-only mode | Pass | [17-what-if-legacy.png](../screenshots/17-what-if-legacy.png), [17a-what-if-legacy-settings.png](../screenshots/17a-what-if-legacy-settings.png) |
| C07 | **Negative:** device code flow | Start a device code sign-in as `sobrien` | Blocked by CA004 | | Not run | |
| C08 | **Negative:** attacker with a stolen password | As a user with no MFA method, try to register one using only the password | Registration refused by CA005 | | Not run | |
| C09 | New user onboarding | Give the same user a Temporary Access Pass and retry | Registration succeeds | | Not run | |
| C10 | Risky sign-in | Sign in as a test user from Tor Browser | Risk detected and CA006 requires fresh MFA | | Not run | |
| C11 | Least privilege, allowed task | As `adm-cmartin`, reset a staff password | Succeeds | | Not run | |
| C12 | **Negative:** least privilege | As `adm-cmartin`, try to change a Conditional Access policy | Refused | | Not run | |
| C13 | Global Administrator cleanup | List role members before and after | Everyday accounts gone; three members remain | Six active assignments before, including `gwalsh`, `rpatel` and `cmartin`. Three after: `adm-adrian`, `emergency01`, `emergency02`. Checked December 28, 2026 | Pass | [07-global-admins-before.png](../screenshots/07-global-admins-before.png), [08-global-admins-after.png](../screenshots/08-global-admins-after.png) |
| C14 | Report-only has no effect | Sign in as `adm-adrian` with password and push while CA003 is report-only | Access granted; log shows what CA003 would have done | Azure portal sign-in succeeded on December 31, 2026. The log shows CA002 "Report-only: Success" and CA003 "Report-only: User action required", with its grant control not satisfied: MFA was completed, but not with a phishing-resistant method. The other four policies did not apply | Pass | [16-report-only-result.png](../screenshots/16-report-only-result.png), [16a-ca003-result.png](../screenshots/16a-ca003-result.png) |

## Checks before enforcement

These What If checks predict what the policies will do. They do not replace the sign-in tests C01 and C08, which run after enforcement. Both used Windows and a browser, on December 31, 2026, with the policies in report-only mode.

| Check | Settings | Policies that would apply | Evidence |
| --- | --- | --- | --- |
| Someone adds a sign-in method to an account that has none | `srossi`, user action "Register security information" | CA002 and CA005, both requiring MFA | [17b-what-if-security-info.png](../screenshots/17b-what-if-security-info.png), [17c-what-if-security-info-settings.png](../screenshots/17c-what-if-security-info-settings.png) |
| Emergency account signs in | `emergency01`, Microsoft Office 365 Portal | None | [18-what-if-emergency.png](../screenshots/18-what-if-emergency.png), [18a-what-if-emergency-settings.png](../screenshots/18a-what-if-emergency-settings.png) |

## Defects found

None recorded yet.
