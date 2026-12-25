# Lab environment

> **Independent lab notice.** Everything in this portfolio was built in a personal lab. Meridian Health Partners is a fictional organization, and every person, account and record in it is fictional. Nothing here comes from, or describes, any employer's systems.

## Host

| Item | Value |
| --- | --- |
| CPU | AMD Ryzen 9 7940HS (8 cores / 16 threads) |
| RAM | 32 GB DDR5 |
| Storage | 1 TB SSD (VMs live here) |
| Hypervisor | Oracle VirtualBox 7.2 |

## Virtual machines

| VM | OS | vCPU | RAM | Disk | Network | IP |
| --- | --- | --- | --- | --- | --- | --- |
| MHP-DC01 | Windows Server 2025 Standard (Desktop Experience), 180-day evaluation | 2 | 4 GB | 60 GB | NAT Network `MeridianNet` | 10.10.10.10 (static) |
| MHP-WS01 | Windows 11 Enterprise, 90-day evaluation | 2 | 6 GB | 64 GB | NAT Network `MeridianNet` | DHCP, DNS = 10.10.10.10 |

Domain: `meridianhealth.lab` (NetBIOS `MERIDIAN`)

## Build steps

### 1. VirtualBox network

1. In VirtualBox's network manager, create a new NAT Network.
2. Name it `MeridianNet`, IPv4 prefix `10.10.10.0/24`, DHCP **on**.
3. Attach each lab VM to **NAT Network > MeridianNet**. Lab VMs can see each other and reach the internet, but they are isolated from inbound connections from the home network.

The NAT network's gateway is `10.10.10.1`.

### 2. Domain controller (MHP-DC01)

Create the VM from the Windows Server 2025 evaluation ISO, choose **Standard (Desktop Experience)**, and set a strong local Administrator password. Then, in an elevated PowerShell window:

```powershell
# Static IP. The DC points DNS at itself because it will host the domain's DNS zone.
New-NetIPAddress -InterfaceAlias 'Ethernet' -IPAddress 10.10.10.10 -PrefixLength 24 -DefaultGateway 10.10.10.1
Set-DnsClientServerAddress -InterfaceAlias 'Ethernet' -ServerAddresses 127.0.0.1

# Give the server its permanent name before promoting it (renaming a DC later is painful).
Rename-Computer -NewName 'MHP-DC01' -Restart
```

After the restart:

```powershell
# Install the AD DS role plus the management tools (ADUC, the ActiveDirectory PowerShell module).
Install-WindowsFeature AD-Domain-Services -IncludeManagementTools

# Create a new forest. -InstallDns makes this DC the DNS server for meridianhealth.lab.
# This prompts for the DSRM (Directory Services Restore Mode) password. Store it safely.
Install-ADDSForest -DomainName 'meridianhealth.lab' -DomainNetbiosName 'MERIDIAN' -InstallDns
```

The server restarts as a domain controller. Sign in as `MERIDIAN\Administrator` and check:

```powershell
Get-ADDomain | Select-Object DNSRoot, NetBIOSName, DomainMode
Add-DnsServerForwarder -IPAddress 1.1.1.1   # lets the DC resolve internet names for the lab
Resolve-DnsName microsoft.com
```

Result: the new domain is up, running at the Windows Server 2025 functional level.

![Domain controller promoted](screenshots/lab-01-dc-promoted.png)

### 3. Windows 11 client (MHP-WS01)

Create the VM from the Windows 11 Enterprise evaluation ISO and set up a local account. Then, in an elevated PowerShell window:

```powershell
# The client finds the domain through DNS, so it must use the DC as its DNS server.
Set-DnsClientServerAddress -InterfaceAlias 'Ethernet' -ServerAddresses 10.10.10.10
Resolve-DnsName meridianhealth.lab

# Rename the PC and join the domain in one restart.
Add-Computer -DomainName 'meridianhealth.lab' -NewName 'MHP-WS01' -Credential 'MERIDIAN\Administrator' -Restart
```

After the restart, confirm the join:

```powershell
Get-CimInstance Win32_ComputerSystem | Select-Object Name, Domain, PartOfDomain
```

Result: `MHP-WS01` is a member of `meridianhealth.lab`.

![MHP-WS01 joined to meridianhealth.lab](screenshots/lab-02-client-joined.png)
