# Troubleshooting

## Issues I hit in the lab

| Symptom | Cause | Fix |
| --- | --- | --- |
| Pre-hire account `sortiz` had a timestamp in `pwdLastSet` instead of `0`, so no password change was required at first sign-in | The account is created disabled, and the change-at-logon setting did not take effect on it | Set `-ChangePasswordAtLogon $true` again when the account is enabled on its start date (`Invoke-JMLActivation`). Confirmed in T14 |
| `robocopy` from `\\vboxsvr\iam-portfolio` failed with `ERROR 3`, and `net view` returned `System error 53` | The VirtualBox shared folder was only a temporary (transient) share, and the VM could not reach it | Made the share permanent with auto-mount, kept it read-only, then restarted the VM |
| `Import-Csv : Illegal characters in path` when reading `..\reports\*.csv` | A new Terminal window opens in the user's home folder, so the relative path pointed to a folder that doesn't exist | `cd` to the `scripts` folder first. A new window also needs `Set-ExecutionPolicy -Scope Process` again |
| `The password does not meet the length, complexity, or history requirement of the domain` when setting a test password by hand (T13) | The typed password did not meet the domain password policy | Used one with upper case, lower case, digits and symbols |

## Reference: common issues with this setup

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| `Import-Module : The specified module 'ActiveDirectory' was not loaded` | AD management tools not installed on this machine | Run on the DC, or install RSAT: `Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0` |
| `...cannot be loaded because running scripts is disabled on this system` | Execution policy | `Set-ExecutionPolicy -Scope Process RemoteSigned` and `Unblock-File` on downloaded scripts |
| `Directory object not found` when creating users | OU structure not built, or DomainDN in config doesn't match your domain | Run `00-Initialize-LabStructure.ps1`; check `config\jml-config.psd1` |
| `The password does not meet the length, complexity, or history requirement` | Domain password policy stricter than `PasswordLength` | Raise `PasswordLength` in the config |
| `Access is denied` | Running as an account without rights on `OU=Meridian` | Run as the lab admin account from an elevated window |
| Client can't join the domain: `An Active Directory Domain Controller for the domain could not be contacted` | Client DNS isn't pointing at the DC | Set the client's DNS server to `10.10.10.10` |
| A `-WhatIf` preview of Day 1 shows both Daniel Kims as `dkim` | Expected: nothing is created in a preview, so the first username is never taken | None needed. The real run creates `dkim` and `dkim2` |
