# Copyright 2026 Everpure™
# Licensed under the Apache License, Version 2.0

function Sync-ErsPlan {
    <#
    .SYNOPSIS
        Queries Pure1 for the latest failover operation (test or prod) on
        each plan and updates the local state files.
    .EXAMPLE
        Sync-ErsPlan -ErsInstance $Ers -Kind Test
    .EXAMPLE
        Sync-ErsPlan -ErsInstance $Ers -Kind Prod -Name plan1, plan2
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ErsInstance]$ErsInstance,
        [Parameter(Mandatory)][ValidateSet('Test','Prod')][string]$Kind,
        [string[]]$Name
    )

    if ($Name -and $Name.Count -gt 0) {
        $resolved = Resolve-ErsPlans -ErsInstance $ErsInstance -Names $Name
        if ($resolved.NotFound.Count -gt 0) {
            Write-Warning "Plans not found: $($resolved.NotFound -join ', ')"
        }
        $matched = $resolved.Matched
    } else {
        # No names given — use ALL plans directly from one GET call
        $matched = @(Invoke-ErsApiGetAll -ErsInstance $ErsInstance `
            -Path (Get-ErsPlansPath) `
            -BaseParams @{ deployment_id = $ErsInstance.DeploymentId })
    }

    if ($matched.Count -eq 0) {
        Write-Host 'No plans found to sync.'
        return
    }

    $failoverTypeMap = @{ Test = 'TEST'; Prod = 'PROD' }
    $actionNameMap   = @{ Test = 'test_failover'; Prod = 'prod_failover' }
    $failoverType = $failoverTypeMap[$Kind]
    $actionName   = $actionNameMap[$Kind]

    $ops   = @{}
    $state = @{}

    Write-Host "`nSyncing $($Kind.ToLower()) failover state for $($matched.Count) plan(s)...`n"
    Write-Host ("  {0,-30} {1,-20} {2,-16} {3}" -f 'Plan', 'Action', 'Status', 'Op ID')
    Write-Host ("  " + ('-' * 100))

    # Fetch failover operations — no server-side plan filter available
    # (ids= is for operation IDs, not plan IDs), so fetch all and
    # filter client-side by plan ID.
    $allOps = @()
    try {
        $params = @{
            offset        = 0
            limit         = 300
            deployment_id = $ErsInstance.DeploymentId
            failover_type = $failoverType
        }
        $result = Invoke-ErsApiRequest -ErsInstance $ErsInstance `
            -Method GET -Path (Get-ErsFailoverPath) -QueryParams $params
        $allOps = @($result.items)
    } catch {}

    foreach ($plan in $matched) {
        $planId   = $plan.id
        $planName = $plan.name
        $key      = $planName.ToLower()

        # Filter to operations for this plan (client-side)
        $planOps = @($allOps | Where-Object {
            ($_.recovery_plan.id -eq $planId) -or ($_.recovery_plan_id -eq $planId)
        })
        $bestOp = $null
        if ($planOps.Count -gt 0) {
            $bestOp = $planOps | Sort-Object { $_.created_at } -Descending | Select-Object -First 1
        }

        if ($bestOp) {
            $opId   = if ($bestOp.id) { $bestOp.id } else { '-' }
            $status = if ($bestOp.status) { $bestOp.status } else { 'UNKNOWN' }

            $ops[$key] = @{
                op_id       = $opId
                last_action = $actionName
                plan_id     = $planId
                plan_name   = $planName
            }
            $state[$key] = @{
                last_action = $actionName
                last_status = $status
                op_id       = $opId
            }
            Write-Host ("  {0,-30} {1,-20} {2,-16} {3}" -f $planName, $actionName, $status, $opId)
        } else {
            Write-Host ("  {0,-30} {1,-20}" -f $planName, '(no operations)')
        }
    }

    if ($ops.Count -gt 0) {
        Set-ErsPlanOps -Ops $ops
    }
    if ($state.Count -gt 0) {
        $existingState = Get-ErsPlanState
        foreach ($k in $state.Keys) { $existingState[$k] = $state[$k] }
        Set-ErsPlanState -State $existingState
    }

    Write-Host "`n  State files updated ($($ops.Count) plan(s) synced)."
    Write-Host "  You can now run: Wait-ErsPlan -ErsInstance `$Ers -Name ..."
}
