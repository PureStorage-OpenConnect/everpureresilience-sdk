# ERS.PowerCLI — Setup

PowerShell SDK for the Everpure Resilience Service (ERS), for Windows
users. Same capabilities as the Linux/macOS Python SDK, built the
PowerShell-native way: verb-noun cmdlets instead of method chaining, and
[VCF.PowerCLI](https://developer.broadcom.com/powercli) (the renamed
continuation of VMware.PowerCLI).

## License

Apache License, Version 2.0 — see `LICENSE`. Source files carry the
standard Apache header; `NOTICE` carries the project attribution.

## Prerequisites

- **PowerShell 7+** (not Windows PowerShell 5.1 — some `VCF.PowerCLI`
  distributions require 7.2+; check the compatibility matrix for the
  version you install)
- **VCF.PowerCLI**:
  ```powershell
  Install-Module -Name VCF.PowerCLI -Scope CurrentUser
  ```
- **Pester 5+** (only needed for `Invoke-ErsSystemTest`):
  ```powershell
  Install-Module -Name Pester -MinimumVersion 5.0 -Scope CurrentUser -Force
  ```

## Install

```powershell
# From a git repo (tag, branch, or commit) — clone, then:
Import-Module .\ERS.PowerCLI\ERS.PowerCLI.psd1

# Or, once published to the PowerShell Gallery / a private repository:
Install-Module -Name ERS.PowerCLI -RequiredVersion 2.8.7 -Scope CurrentUser
Import-Module ERS.PowerCLI
```

To check what version you have installed:

```powershell
(Get-Module ERS.PowerCLI).Version
```

## 1. `~/.ers/config` — non-secret settings, profiles like `~/.aws/config`

`~` resolves to `$HOME` on Windows.

```ini
[default]
base_url      = https://api.pure1.purestorage.com
deployment_id = your-deployment-id
output        = txt
```

> Note: Get your deployment-id from Pure1 > Resilience > Your Deployment (ID).
> It will look something like eg. c951a9875de48435ea37876a5acf9af83

## 2. `~/.ers/credentials` — secrets

```ini
[ers]
app_id           = pure1:apikey:YOUR_APP_ID
private_key_path = ~/.ers/ers-private.pem

[site vsphere prod-dc]
host = vcenter-source.example.com
user = administrator@vsphere.local
pass = yourpassword
insecure = true

[site vsphere dr-dc]
host = vcenter-target.example.com
user = administrator@vsphere.local
pass = yourpassword
insecure = true
```

```powershell
# Generate an RSA key pair for the Pure1 API key (OpenSSL, or use
# New-Object System.Security.Cryptography.RSACng if you'd rather stay
# pure-PowerShell — either produces a compatible PEM)
openssl genrsa -out ers-private.pem 2048
openssl rsa -in ers-private.pem -pubout -out ers-public.pem
```

> Register `ers-public.pem` in Pure1:
> 1. Log in to `https://pure1.purestorage.com`
> 2. Go to **Administration → API Registration**
> 3. Create or update your API key and paste the contents of `ers-public.pem`
> 4. Use the Resource Operator Role for Permissions
> 5. Note your **Application ID** (format: `pure1:apikey:xxxxxxxxxx`)

> Register a site with the same name Pure1 uses for it (Pure1 → Resilience
> → Deployment → Sites). `prod-dc`/`dr-dc` above are examples — whatever
> you name them here MUST match what's registered in Pure1.

`Import-Module` prints a warning instead if `~/.ers/credentials` is readable by
identities other than your own account, using file ACLs.

## 3. The vm-list file

JSON format - expected to be machine-generated from a CSV export or an RVTools
report rather than hand-authored:

```json
{
  "schema_version": 2,
  "generated_from": "rvtools_export_2026-07-15.xlsx",
  "generated_at": "2026-07-15T14:30:00Z",
  "vms": [
    {
      "name": "vm-1",
      "networks": {
        "prod-dc": ["prod-vm-network", "prod-dmz"],
        "dr-dc":   ["dr-vm-network", "dr-dmz"]
      }
    },
    {"name": "vm-2", "networks": {"prod-dc": ["prod-vm-network"]}},
    {"name": "vm-3"}
  ]
}
```

`networks`, if present, is keyed by registered site name — each
`Connect-ErsVMNetwork` call picks its own entry by its own site's name.
If a VM has fewer existing NICs than networks configured for it, a new
`vmxnet3` adapter is created for each missing position (via
`VCF.PowerCLI`'s `New-NetworkAdapter`).

## 4. Connect & authenticate

```powershell
Import-Module ERS.PowerCLI

# Default — reads ~/.ers/config + credentials, auths automatically
$Ers = New-ErsInstance

# Use a named profile (like --profile in ers-cli)
$Ers = New-ErsInstance -ProfileName staging

# Override individual settings
$Ers = New-ErsInstance -BaseUrl https://api.pure1.purestorage.com `
    -DeploymentId 'c951a9875de48435ea37876a5acf9af83'

# Register vCenter sites (required before site actions)
Register-ErsSite -ErsInstance $Ers -Name prod-dc      # uses credentials file
Register-ErsSite -ErsInstance $Ers -Name dr-dc

# Or wrap a connection you made yourself
$conn = Connect-VIServer vcenter-dr.example.com
Register-ErsSite -ErsInstance $Ers -Name dr-dc -VIServer $conn
```

## 5. Command reference & examples

Every `ers-cli` command has a PowerCLI equivalent. The table below
maps them 1:1. All examples assume `$Ers` was created with
`New-ErsInstance` and sites were registered with `Register-ErsSite`.

### List resources

```powershell
# ers-cli --list policies
Get-ErsPolicy -ErsInstance $Ers

# ers-cli --list policies --details
Get-ErsPolicy -ErsInstance $Ers -Details

# ers-cli --list groups
Get-ErsGroup -ErsInstance $Ers

# ers-cli --list groups --names G1,G2 --details --limit 50
Get-ErsGroup -ErsInstance $Ers -Name G1, G2 -Details -Limit 50

# ers-cli --list plans
Get-ErsPlan -ErsInstance $Ers

# ers-cli --list plans --names P1,P2 --details
Get-ErsPlan -ErsInstance $Ers -Name P1, P2 -Details

# ers-cli --list sites
Get-ErsSite -ErsInstance $Ers

# ers-cli --list sites --details
Get-ErsSite -ErsInstance $Ers -Details

# ers-cli --list snapshots --names plan1
Get-ErsPlanSnapshot -ErsInstance $Ers -Name plan1
```

### Application groups

```powershell
# ers-cli --group enable --names group1,group2
Enable-ErsGroup -ErsInstance $Ers -Name group1, group2

# ers-cli --group disable --names group1,group2
Disable-ErsGroup -ErsInstance $Ers -Name group1, group2

# ers-cli --group run --names group1,group2    (kick off, return op IDs)
Invoke-ErsGroupRun -ErsInstance $Ers -Name group1, group2

# ers-cli --group run --names group1,group2 --with-monitor
Invoke-ErsGroupRun -ErsInstance $Ers -Name group1, group2
Wait-ErsGroup -ErsInstance $Ers -Name group1, group2

# ers-cli --monitor group --names group1 --interval 10 --max-polls 60
Wait-ErsGroup -ErsInstance $Ers -Name group1 -IntervalSeconds 10 -MaxPolls 60
```

### Recovery plans

```powershell
# ers-cli --plan failover --type test --names plan1,plan2
Invoke-ErsPlanFailover -ErsInstance $Ers -Kind Test -Name plan1, plan2

# ers-cli --plan failover --type test --names plan1 --with-monitor
Invoke-ErsPlanFailover -ErsInstance $Ers -Kind Test -Name plan1 `
    -IntervalSeconds 10 -MaxPolls 30

# ers-cli --plan failover --type prod --names plan1
Invoke-ErsPlanFailover -ErsInstance $Ers -Kind Prod -Name plan1

# ers-cli --plan cleanup --names plan1
Invoke-ErsPlanCleanup -ErsInstance $Ers -Name plan1

# ers-cli --plan cleanup --names plan1 --with-monitor
Invoke-ErsPlanCleanup -ErsInstance $Ers -Name plan1 `
    -IntervalSeconds 10 -MaxPolls 30

# ers-cli --plan failback --names plan1 --site prod-dc
Invoke-ErsPlanFailback -ErsInstance $Ers -Name plan1 -Site prod-dc

# ers-cli --plan failback --names plan1 --site prod-dc --with-monitor
Invoke-ErsPlanFailback -ErsInstance $Ers -Name plan1 -Site prod-dc `
    -IntervalSeconds 10 -MaxPolls 60

# ers-cli --monitor plan --names plan1 --interval 10 --max-polls 60
Wait-ErsPlan -ErsInstance $Ers -Name plan1 -IntervalSeconds 10 -MaxPolls 60

# ers-cli --list snapshots --names plan1
Get-ErsPlanSnapshot -ErsInstance $Ers -Name plan1
```

### Direct site actions — VM power

```powershell
# ers-cli --site prod-dc --power off --vms-file vm-list.json
Stop-ErsVM -ErsSite $Ers.Sites['prod-dc'] -VmsFile vm-list.json

# ers-cli --site prod-dc --power off --names vm1,vm2
Stop-ErsVM -ErsSite $Ers.Sites['prod-dc'] -Name vm1, vm2

# ers-cli --site prod-dc --power on --vms-file vm-list.json
Start-ErsVM -ErsSite $Ers.Sites['prod-dc'] -VmsFile vm-list.json

# ers-cli --site prod-dc --power on --names vm1,vm2
Start-ErsVM -ErsSite $Ers.Sites['prod-dc'] -Name vm1, vm2
```

### Direct site actions — network

```powershell
# ers-cli --site dr-dc --connect-networks --vms-file vm-list.json
Connect-ErsVMNetwork -ErsSite $Ers.Sites['dr-dc'] -VmsFile vm-list.json
```

### Direct site actions — tags

```powershell
# ers-cli --site prod-dc --export-tags --vms-file vm-list.json
Export-ErsTag -ErsSite $Ers.Sites['prod-dc'] -VmsFile vm-list.json

# ers-cli --site dr-dc --apply-tags --source prod-dc --vms-file vm-list.json --create-missing-tags
Import-ErsTag -ErsSite $Ers.Sites['dr-dc'] -VmsFile vm-list.json `
    -Source prod-dc -CreateMissing
```

### Managed workflows

```powershell
# ers-cli --managed failover --from prod-dc --to dr-dc \
#    --vms-file vm-list.json --group-names G1,G2 --plan-names P1,P2 \
#    --with-tags --create-missing-tags --dry-run
Invoke-ErsManagedFailover -ErsInstance $Ers -VmsFile vm-list.json `
    -GroupName G1, G2 -PlanName P1, P2 `
    -FromSite prod-dc -ToSite dr-dc `
    -WithTags -CreateMissingTags -DryRun

# ers-cli --managed failover --from prod-dc --to dr-dc \
#    --vms-file vm-list.json --group-names G1,G2 --plan-names P1,P2 \
#    --with-network --with-tags --create-missing-tags
Invoke-ErsManagedFailover -ErsInstance $Ers -VmsFile vm-list.json `
    -GroupName G1, G2 -PlanName P1, P2 `
    -FromSite prod-dc -ToSite dr-dc `
    -WithNetwork -WithTags -CreateMissingTags

# ers-cli --managed failback --from dr-dc --to prod-dc \
#    --vms-file vm-list.json --group-names G1,G2 --plan-names P1,P2
Invoke-ErsManagedFailback -ErsInstance $Ers -VmsFile vm-list.json `
    -GroupName G1, G2 -PlanName P1, P2 `
    -FromSite dr-dc -ToSite prod-dc `
    -WithNetwork -WithTags -CreateMissingTags
```

### CLI-to-PowerCLI quick reference

| ers-cli | ERS.PowerCLI |
|---------|--------------|
| `--list policies` | `Get-ErsPolicy` |
| `--list groups` | `Get-ErsGroup` |
| `--list plans` | `Get-ErsPlan` |
| `--list sites` | `Get-ErsSite` |
| `--list snapshots` | `Get-ErsPlanSnapshot` |
| `--details` | `-Details` |
| `--limit 50` | `-Limit 50` |
| `--names G1,G2` | `-Name G1, G2` |
| `--group enable` | `Enable-ErsGroup` |
| `--group disable` | `Disable-ErsGroup` |
| `--group run` | `Invoke-ErsGroupRun` |
| `--monitor group` | `Wait-ErsGroup` |
| `--plan failover --type test` | `Invoke-ErsPlanFailover -Kind Test` |
| `--plan failover --type prod` | `Invoke-ErsPlanFailover -Kind Prod` |
| `--plan cleanup` | `Invoke-ErsPlanCleanup` |
| `--plan failback` | `Invoke-ErsPlanFailback` |
| `--monitor plan` | `Wait-ErsPlan` |
| `--site X --power off` | `Stop-ErsVM -ErsSite $Ers.Sites['X']` |
| `--site X --power on` | `Start-ErsVM -ErsSite $Ers.Sites['X']` |
| `--site X --connect-networks` | `Connect-ErsVMNetwork -ErsSite $Ers.Sites['X']` |
| `--site X --export-tags` | `Export-ErsTag -ErsSite $Ers.Sites['X']` |
| `--site X --apply-tags` | `Import-ErsTag -ErsSite $Ers.Sites['X']` |
| `--managed failover` | `Invoke-ErsManagedFailover` |
| `--managed failback` | `Invoke-ErsManagedFailback` |
| `--profile staging` | `-ProfileName staging` (on `New-ErsInstance`) |
| `--with-monitor` | `Wait-ErsGroup` / `Wait-ErsPlan` (separate call) |
| `--interval 10` | `-IntervalSeconds 10` |
| `--max-polls 60` | `-MaxPolls 60` |
| `--vms-file vm-list.json` | `-VmsFile vm-list.json` |
| `--with-network` | `-WithNetwork` |
| `--with-tags` | `-WithTags` |
| `--create-missing-tags` | `-CreateMissingTags` |
| `--dry-run` | `-DryRun` |

## 6. System tests

`Invoke-ErsSystemTest` wraps Pester with three-level, safety-gated
model:

- **Level 1** — read-only. Safe any time, no confirmation.
- **Level 2** — real operations: group runs, test/cleanup/prod
  failover/failback, VM power/network/tags. Prompts for confirmation.
  Prod-failover/failback tests are tagged `Dangerous` and excluded unless
  you pass `-IncludeDangerous`.
- **Level 3** — full managed workflows. Runs `-DryRun` by default (safe,
  no confirmation) regardless of level selection — pass `-NoDryRun` (and
  `-IncludeDangerous`) to actually execute.

Edit `system-test-config.json`:

```json
{
  "schema_version": 1,
  "profile": "default",
  "source_site": "prod-dc",
  "target_site": "dr-dc",
  "failback_site": "prod-dc",
  "group_names": ["YOUR-GROUP-1"],
  "plan_names": ["YOUR-PLAN-1"],
  "vms_file": "vm-list.json",
  "with_network": true,
  "with_tags": true,
  "create_missing_tags": false,
  "interval": 10,
  "max_polls": 30
}
```

```powershell
# See what would run, without running anything
Invoke-ErsSystemTest -Level 1, 2, 3 -ListTests

# Level 1 — safe, read-only, no confirmation
Invoke-ErsSystemTest -Level 1

# Level 2 — prompts for confirmation; dangerous tests excluded by default
Invoke-ErsSystemTest -Level 2

# Level 2, including the real prod failover/failback tests
Invoke-ErsSystemTest -Level 2 -IncludeDangerous -Yes

# Level 3 workflows, dry-run only (default) — safe to run any time
Invoke-ErsSystemTest -Level 3

# Level 3, for real
Invoke-ErsSystemTest -Level 3 -NoDryRun -IncludeDangerous -Yes

# Just one test
Invoke-ErsSystemTest -Level 2 -Only 'powers off VMs'
```
