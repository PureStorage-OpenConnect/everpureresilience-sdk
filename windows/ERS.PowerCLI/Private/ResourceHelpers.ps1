# Copyright 2026 Everpure
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Private: shared name-resolution helpers used by the group/plan cmdlets —
# mirrors the _resolve()/_resolve_site_id()/_latest_snapshot_ids() helpers
# in ers/resources/group.py and plan.py.

function Resolve-ErsGroups {
    param([Parameter(Mandatory)][ErsInstance]$ErsInstance, [Parameter(Mandatory)][string[]]$Names)
    $data = Invoke-ErsApiRequest -ErsInstance $ErsInstance -Method GET `
        -Path '/pure-protect/api/1.latest/application-groups' `
        -QueryParams @{ offset = 0; limit = 100; deployment_id = $ErsInstance.DeploymentId }
    $all = @($data.items)
    $lower = $Names | ForEach-Object { $_.ToLower() }
    $matched  = $all | Where-Object { $_.name.ToLower() -in $lower }
    $foundLower = $matched | ForEach-Object { $_.name.ToLower() }
    $notFound = $Names | Where-Object { $_.ToLower() -notin $foundLower }
    return @{ Matched = @($matched); NotFound = @($notFound) }
}

function Resolve-ErsPlans {
    param([Parameter(Mandatory)][ErsInstance]$ErsInstance, [Parameter(Mandatory)][string[]]$Names)
    $data = Invoke-ErsApiRequest -ErsInstance $ErsInstance -Method GET `
        -Path '/pure-protect/api/1.latest/recovery-plans' `
        -QueryParams @{ offset = 0; limit = 100; deployment_id = $ErsInstance.DeploymentId }
    $all = @($data.items)
    $lower = $Names | ForEach-Object { $_.ToLower() }
    $matched  = $all | Where-Object { $_.name.ToLower() -in $lower }
    $foundLower = $matched | ForEach-Object { $_.name.ToLower() }
    $notFound = $Names | Where-Object { $_.ToLower() -notin $foundLower }
    return @{ Matched = @($matched); NotFound = @($notFound) }
}

function Resolve-ErsSiteId {
    param([Parameter(Mandatory)][ErsInstance]$ErsInstance, [Parameter(Mandatory)][string]$SiteName)
    $data = Invoke-ErsApiRequest -ErsInstance $ErsInstance -Method GET `
        -Path '/pure-protect/api/1.latest/sites' `
        -QueryParams @{ offset = 0; limit = 100; deployment_id = $ErsInstance.DeploymentId }
    $match = @($data.items) | Where-Object { $_.name.ToLower() -eq $SiteName.ToLower() } | Select-Object -First 1
    if ($match) { return $match.id }
    return $null
}

function Get-ErsLatestSnapshotIds {
    <#
    .SYNOPSIS
        Returns the latest snapshot set ID per application group for a plan.
        Returns a hashtable: group_id -> @{ SnapId; CreatedAt; GroupName }
    #>
    param([Parameter(Mandatory)][ErsInstance]$ErsInstance, [Parameter(Mandatory)][string]$PlanId)
    $data = Invoke-ErsApiRequest -ErsInstance $ErsInstance -Method GET `
        -Path '/pure-protect/api/1.latest/recovery-plans/snapshot-sets' `
        -QueryParams @{ deployment_id = $ErsInstance.DeploymentId; recovery_plan_id = $PlanId }

    $latest = @{}
    foreach ($snap in @($data.items)) {
        $groupId = $snap.application_group.id
        $createdAt = $snap.created_at
        if (-not $latest.ContainsKey($groupId) -or $createdAt -gt $latest[$groupId].CreatedAt) {
            $latest[$groupId] = @{
                SnapId    = $snap.id
                CreatedAt = $createdAt
                GroupName = $snap.application_group.name
            }
        }
    }
    return $latest
}

function ConvertTo-ErsUnixMillisDateString {
    param([long]$MillisSinceEpoch)
    if (-not $MillisSinceEpoch) { return '-' }
    return [DateTimeOffset]::FromUnixTimeMilliseconds($MillisSinceEpoch).UtcDateTime.ToString('yyyy-MM-dd HH:mm:ss "UTC"')
}

# ---------------------------------------------------------------------------
# Name-enrichment helpers for -Details (mirrors Python's _enrich_names)
# ---------------------------------------------------------------------------

function Get-ErsSiteNameMap {
    <#
    .SYNOPSIS
        Returns @{ site_id = site_name } for all sites in the deployment.
        Called once per -Details invocation, shared across items.
    #>
    param([Parameter(Mandatory)][ErsInstance]$ErsInstance)
    $data = Invoke-ErsApiRequest -ErsInstance $ErsInstance -Method GET `
        -Path '/pure-protect/api/1.latest/sites' `
        -QueryParams @{ offset = 0; limit = 300; deployment_id = $ErsInstance.DeploymentId }
    $map = @{}
    foreach ($s in @($data.items)) {
        if ($s.id) { $map[$s.id] = $s.name }
    }
    return $map
}

function Get-ErsGroupNameMap {
    <#
    .SYNOPSIS
        Returns @{ group_id = group_name } for all groups in the deployment.
    #>
    param([Parameter(Mandatory)][ErsInstance]$ErsInstance)
    $data = Invoke-ErsApiRequest -ErsInstance $ErsInstance -Method GET `
        -Path '/pure-protect/api/1.latest/application-groups' `
        -QueryParams @{ offset = 0; limit = 300; deployment_id = $ErsInstance.DeploymentId }
    $map = @{}
    foreach ($g in @($data.items)) {
        if ($g.id) { $map[$g.id] = $g.name }
    }
    return $map
}

function Get-ErsEnrolledVmNameMap {
    <#
    .SYNOPSIS
        Returns @{ enrolled_vm_id = vm_name } for all enrolled VMs in a
        specific group. The real name is under primary_virtual_machine.name,
        with virtual_machines[0].name as fallback.
    #>
    param(
        [Parameter(Mandatory)][ErsInstance]$ErsInstance,
        [Parameter(Mandatory)][string]$GroupId
    )
    $data = Invoke-ErsApiRequest -ErsInstance $ErsInstance -Method GET `
        -Path '/pure-protect/api/1.latest/enrolled-virtual-machines' `
        -QueryParams @{
            offset = 0; limit = 300
            deployment_id = $ErsInstance.DeploymentId
            application_group_ids = $GroupId
            search = ''
        }
    $map = @{}
    foreach ($item in @($data.items)) {
        $itemId = $item.id
        $name = $null
        if ($item.primary_virtual_machine -and $item.primary_virtual_machine.name) {
            $name = $item.primary_virtual_machine.name
        } elseif ($item.virtual_machines -and @($item.virtual_machines).Count -gt 0) {
            $name = @($item.virtual_machines)[0].name
        }
        if ($itemId -and $name) { $map[$itemId] = $name }
    }
    return $map
}

function ConvertFrom-ErsMillisToHuman {
    <#
    .SYNOPSIS  Converts milliseconds to a human-readable duration string.
    #>
    param([object]$Millis)
    if ($null -eq $Millis -or $Millis -eq 0) { return '-' }
    $hours = [math]::Floor($Millis / 3600000)
    if ($hours -ge 24) { return "$([math]::Floor($hours / 24))d" }
    if ($hours -ge 1)  { return "${hours}h" }
    $mins = [math]::Floor($Millis / 60000)
    if ($mins -ge 1)   { return "${mins}m" }
    return "$([math]::Floor($Millis / 1000))s"
}

# ---------------------------------------------------------------------------
# Pretty-print helpers for -Details (mirrors Python ers/formatting.py)
# ---------------------------------------------------------------------------

function Write-ErsPolicyDetailed {
    param([Parameter(Mandatory)][array]$Items)
    for ($i = 0; $i -lt $Items.Count; $i++) {
        $p = $Items[$i]
        Write-Host ("`n" + ('=' * 60))
        Write-Host "  Policy $($i + 1): $(if ($p.name) { $p.name } else { '-' })"
        Write-Host ('=' * 60)
        Write-Host "  $('ID'.PadRight(22)): $(if ($p.id) { $p.id } else { '-' })"
        Write-Host "  $('Description'.PadRight(22)): $(if ($p.description) { $p.description } else { '-' })"
        Write-Host "  $('Groups Using Policy'.PadRight(22)): $(if ($null -ne $p.group_count) { $p.group_count } else { 0 })"
        Write-Host "  $('RPO'.PadRight(22)): $(ConvertFrom-ErsMillisToHuman $p.rpo)"
        $strategy = $p.replication_strategy
        if ($strategy) {
            Write-Host "`n  Replication Strategy:"
            Write-Host "    $('Source Site Type'.PadRight(22)): $(if ($strategy.site_type) { $strategy.site_type } else { '-' })"
            Write-Host "    $('Retention'.PadRight(22)): $(ConvertFrom-ErsMillisToHuman $strategy.retention)"
            foreach ($t in @($strategy.replication_targets)) {
                Write-Host "      - Site Type     : $(if ($t.site_type) { $t.site_type } else { '-' })"
                Write-Host "        Retention     : $(ConvertFrom-ErsMillisToHuman $t.retention)"
                Write-Host "        Estimated RTO : $(ConvertFrom-ErsMillisToHuman $t.estimated_rto)"
            }
        }
    }
}

function Write-ErsGroupDetailed {
    param(
        [Parameter(Mandatory)][array]$Items,
        [Parameter(Mandatory)][ErsInstance]$ErsInstance
    )
    # Enrich: resolve site names (once) and VM names (per group)
    $siteNames = Get-ErsSiteNameMap -ErsInstance $ErsInstance
    foreach ($group in $Items) {
        if ($group.source_site -and $group.source_site.id -and $siteNames.ContainsKey($group.source_site.id)) {
            $group.source_site.name = $siteNames[$group.source_site.id]
        }
        foreach ($t in @($group.target_sites)) {
            if ($t.id -and $siteNames.ContainsKey($t.id)) { $t.name = $siteNames[$t.id] }
        }
        $vms = @($group.enrolled_virtual_machines)
        if ($vms.Count -gt 0 -and $group.id) {
            $vmNames = Get-ErsEnrolledVmNameMap -ErsInstance $ErsInstance -GroupId $group.id
            foreach ($vm in $vms) {
                if ($vm.id -and $vmNames.ContainsKey($vm.id)) { $vm.name = $vmNames[$vm.id] }
            }
        }
    }

    for ($i = 0; $i -lt $Items.Count; $i++) {
        $g = $Items[$i]
        $state = if ($g.protection_state) { $g.protection_state } else { '-' }
        $icon  = if ($state -eq 'ENABLED') { [char]0x2713 } else { [char]0x2717 }
        Write-Host ("`n" + ('=' * 60))
        Write-Host "  Group $($i + 1): $(if ($g.name) { $g.name } else { '-' })  [$icon $state]"
        Write-Host ('=' * 60)
        Write-Host "  $('ID'.PadRight(26)): $(if ($g.id) { $g.id } else { '-' })"
        Write-Host "  $('Description'.PadRight(26)): $(if ($g.description) { $g.description } else { '-' })"
        Write-Host "  $('Protection State'.PadRight(26)): $state"
        $backupMs = $g.backup_start_time
        if ($null -ne $backupMs) {
            $totalSec = [math]::Floor($backupMs / 1000)
            $h = [math]::Floor($totalSec / 3600); $m = [math]::Floor(($totalSec % 3600) / 60)
            Write-Host "  $('Backup Start Time'.PadRight(26)): $("{0:D2}:{1:D2} UTC" -f $h, $m)"
        }
        Write-Host "  $('Parallel Boot'.PadRight(26)): $($g.has_parallel_boot -eq $true)"
        Write-Host "  $('Cloud Pre-Conversion'.PadRight(26)): $($g.has_cloud_pre_conversion -eq $true)"
        Write-Host "  $('Infrastructure Group'.PadRight(26)): $($g.is_infrastructure_group -eq $true)"
        Write-Host "  $('Consistency Group'.PadRight(26)): $($g.is_consistency_group -eq $true)"
        Write-Host "  $('In Failover'.PadRight(26)): $($g.is_in_failover -eq $true)"
        Write-Host "  $('Protection Triggerable'.PadRight(26)): $($g.is_protection_triggerable -eq $true)"
        $policy = $g.service_level_policy
        if ($policy) {
            Write-Host "  $('Service Level Policy'.PadRight(26)): $(if ($policy.id) { $policy.id } else { '-' })  (name: $(if ($policy.name) { $policy.name } else { '-' }))"
        }
        $source = $g.source_site
        if ($source) {
            Write-Host "  $('Source Site'.PadRight(26)): $(if ($source.id) { $source.id } else { '-' })  (name: $(if ($source.name) { $source.name } else { '-' }))"
        }
        $targets = @($g.target_sites)
        if ($targets.Count -gt 0) {
            Write-Host "  $('Target Sites'.PadRight(26)):"
            foreach ($t in $targets) {
                Write-Host "    - $(if ($t.id) { $t.id } else { '-' })  (name: $(if ($t.name) { $t.name } else { '-' }))"
            }
        }
        $vms = @($g.enrolled_virtual_machines)
        if ($vms.Count -gt 0) {
            Write-Host "  $('Enrolled VMs'.PadRight(26)): $($vms.Count) enrolled"
            foreach ($vm in $vms) {
                Write-Host "    - $(if ($vm.id) { $vm.id } else { '-' })  (name: $(if ($vm.name) { $vm.name } else { '-' }))"
            }
        }
    }
}

function Write-ErsPlanDetailed {
    param(
        [Parameter(Mandatory)][array]$Items,
        [Parameter(Mandatory)][ErsInstance]$ErsInstance
    )
    # Enrich: resolve site and group names (once)
    $siteNames  = Get-ErsSiteNameMap  -ErsInstance $ErsInstance
    $groupNames = Get-ErsGroupNameMap -ErsInstance $ErsInstance
    foreach ($plan in $Items) {
        $target = $plan.target_site
        if ($target -and $target.id -and $siteNames.ContainsKey($target.id)) {
            $target.name = $siteNames[$target.id]
        }
        foreach ($g in @($plan.groups)) {
            if ($g.id -and $groupNames.ContainsKey($g.id)) { $g.name = $groupNames[$g.id] }
        }
    }

    for ($i = 0; $i -lt $Items.Count; $i++) {
        $p = $Items[$i]
        $recovery = if ($p.recovery_state) { $p.recovery_state } else { '-' }
        $icon = if ($recovery -eq 'HEALTHY') { [char]0x2713 } else { [char]0x2717 }
        Write-Host ("`n" + ('=' * 60))
        Write-Host "  Plan $($i + 1): $(if ($p.name) { $p.name } else { '-' })  [$icon $recovery]"
        Write-Host ('=' * 60)
        Write-Host "  $('ID'.PadRight(26)): $(if ($p.id) { $p.id } else { '-' })"
        Write-Host "  $('Description'.PadRight(26)): $(if ($p.description) { $p.description } else { '-' })"
        Write-Host "  $('Plan State'.PadRight(26)): $(if ($p.plan_state) { $p.plan_state } else { '-' })"
        Write-Host "  $('Recovery State'.PadRight(26)): $recovery"
        Write-Host "  $('Failback Triggerable'.PadRight(26)): $(if ($p.is_failback_triggerable) { 'Yes' } else { 'No' })"
        $target = $p.target_site
        if ($target) {
            Write-Host "  $('Target Site'.PadRight(26)): $(if ($target.id) { $target.id } else { '-' })  (name: $(if ($target.name) { $target.name } else { '-' }))"
        }
        $groups = @($p.groups)
        if ($groups.Count -gt 0) {
            Write-Host "  $('Groups'.PadRight(26)): $($groups.Count) assigned"
            foreach ($g in $groups) {
                Write-Host "    - $(if ($g.id) { $g.id } else { '-' })  (name: $(if ($g.name) { $g.name } else { '-' }))"
            }
        } else {
            Write-Host "  $('Groups'.PadRight(26)): none assigned"
        }
    }
}
