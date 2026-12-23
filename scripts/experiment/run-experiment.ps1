<#
.SYNOPSIS
  Chay mot luot thi nghiem autoscaling cho service ui tren AWS va luu toan bo so lieu.

.DESCRIPTION
  1. terraform apply voi che do autoscaling da chon (terraform hoi 'yes' truoc khi tao tai nguyen tinh phi)
  2. Dua ui ve 1 task, cho on dinh va tra HTTP 200
  3. Ghi trang thai task moi ~10 giay (desired/running/pending/healthy) trong nen
  4. Chay k6 (kich ban loadtest/scenarios/aws_step.js)
  5. Cho quan sat scale-in, roi lay su kien ECS va so lieu CloudWatch
  6. Luu ket qua vao loadtest/results/aws/<RunId>/ va tao lai bang tong hop

  Script KHONG tat ha tang. Chay xong cac luot thi chay stop-runtime.ps1.

.EXAMPLE
  .\scripts\experiment\run-experiment.ps1 -Mode none
  .\scripts\experiment\run-experiment.ps1 -Mode cpu
  .\scripts\experiment\run-experiment.ps1 -Mode requests -PeakVus 60
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][ValidateSet('none', 'cpu', 'requests')][string]$Mode,
    [int]$PeakVus = 40,
    [string]$Hold = '6m',
    [int]$ScaleInWaitMinutes = -1,
    [string]$RunId,
    [string]$AwsProfile,
    [switch]$AutoApprove,
    [switch]$SkipApply,
    [switch]$FromAws,
    [int]$SlowStart = 0
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\common.ps1"

Initialize-Aws $AwsProfile
Assert-Tools

$runPrefix = $Mode
if ($SlowStart -gt 0) { $runPrefix = $Mode + '-slowstart' }
if (-not $RunId) { $RunId = $runPrefix + '-' + (Get-Date -Format 'yyyyMMdd-HHmm') }
if ($ScaleInWaitMinutes -lt 0) {
    if ($Mode -eq 'none') { $ScaleInWaitMinutes = 0 } else { $ScaleInWaitMinutes = 18 }
}
$holdSeconds = ConvertTo-Seconds $Hold
$outDir = Join-Path $Script:ResultsRoot $RunId
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

Write-Host "Luot thi nghiem: $RunId | che do: $Mode | dinh: $PeakVus VU | giu dinh: $Hold" -ForegroundColor Yellow
Write-Host "Ket qua se luu tai: $outDir" -ForegroundColor Yellow

# ---------- 1. Bat ha tang ----------
if (-not $SkipApply) {
    Write-Step "1/6 Bat ha tang voi ui_scaling_mode=$Mode (go 'yes' khi terraform hoi)"
    Invoke-TfApply -Vars @('enable_runtime=true', "ui_scaling_mode=$Mode", "ui_slow_start=$SlowStart") -AutoApprove:$AutoApprove
} else {
    Write-Step '1/6 Bo qua terraform apply (-SkipApply)'
}

$tf = Get-TfOutputs
$albUrl  = Get-TfValue $tf 'alb_url'
$cluster = Get-TfValue $tf 'ecs_cluster_name'
$service = Get-TfValue $tf 'ui_service_name'
$scaling = Get-TfValue $tf 'ui_scaling_config'
if (-not $albUrl -or -not $service) { throw 'Chua co ALB hoac service ui. Kiem tra enable_runtime=true va ket qua terraform apply.' }
if ($scaling -and $scaling.mode -ne $Mode) { throw "Terraform dang o che do '$($scaling.mode)', khong phai '$Mode'. Chay lai khong kem -SkipApply." }
$ids = Get-AlbIds

# ---------- 2. Dua ve trang thai ban dau ----------
Write-Step '2/6 Dua ui ve 1 task va cho san sang'
Reset-UiService -Cluster $cluster -Service $service -AlbUrl $albUrl -TgArn $ids.TgArn

# Thong tin moi truong de ghi vao bao cao
$svc = Get-ServiceState $cluster $service
$taskDef = Invoke-AwsJson @('ecs', 'describe-task-definition', '--task-definition', $svc.taskDefinition)
$image = $taskDef.taskDefinition.containerDefinitions[0].image
$commit = (& git -C $Script:RepoRoot rev-parse HEAD | Out-String).Trim()
$k6Version = (& k6 version | Out-String).Trim()
$loadGenerator = "$env:COMPUTERNAME (Windows, mang ca nhan)"
if ($FromAws) { $loadGenerator = "Fargate task k6 trong AWS ($($Script:Region), 2 vCPU)" }

# ---------- 3. Bo ghi trang thai task chay nen ----------
Write-Step '3/6 Bat bo ghi trang thai task (moi ~10 giay)'
$tasksCsv = Join-Path $outDir 'tasks.csv'
$sampler = Start-Job -ArgumentList $cluster, $service, $ids.TgArn, $tasksCsv, $env:AWS_PROFILE, $Script:Region -ScriptBlock {
    param($c, $svcName, $tg, $csv, $prof, $region)
    if ($prof) { $env:AWS_PROFILE = $prof }
    $env:AWS_DEFAULT_REGION = $region
    $env:AWS_PAGER = ''
    'timestamp,desired,running,pending,healthy' | Set-Content -Path $csv -Encoding ascii
    while ($true) {
        try {
            $s = ((& aws ecs describe-services --cluster $c --services $svcName --output json) | Out-String | ConvertFrom-Json).services[0]
            $th = ((& aws elbv2 describe-target-health --target-group-arn $tg --output json) | Out-String | ConvertFrom-Json).TargetHealthDescriptions
            $h = @($th | Where-Object { $_.TargetHealth.State -eq 'healthy' }).Count
            $line = '{0},{1},{2},{3},{4}' -f ([DateTimeOffset]::Now.ToString('o')), $s.desiredCount, $s.runningCount, $s.pendingCount, $h
            Add-Content -Path $csv -Value $line -Encoding ascii
        } catch { }
        Start-Sleep -Seconds 10
    }
}
Start-Sleep -Seconds 15

# ---------- 4. Chay k6 ----------
$summaryPath = Join-Path $outDir 'k6-summary.json'
$loadSeconds = 240 + $holdSeconds
Write-Step "4/6 Chay k6 (~$([math]::Round($loadSeconds / 60, 1)) phut). Giu cua so nay mo."
if ($FromAws) {
    $k6Result = Invoke-K6FromAws -TfOutputs $tf -AlbUrl $albUrl -Cluster $cluster -Service $service -RunId $RunId -PeakVus $PeakVus -Hold $Hold
    Write-Utf8 $summaryPath $k6Result.Json
    $k6Version = $k6Result.Version
    $startedAt = $k6Result.StartedAt
    $k6Exit = $null
    $k6EndedAt = Get-Now
} else {
    $startedAt = Get-Now
    $scenario = Join-Path $Script:RepoRoot 'loadtest\scenarios\aws_step.js'
    & k6 run -e "BASE_URL=$albUrl" -e "RUN_ID=$RunId" -e "PEAK_VUS=$PeakVus" -e "HOLD=$Hold" --summary-export $summaryPath $scenario
    $k6Exit = $LASTEXITCODE
    $k6EndedAt = Get-Now
    if ($k6Exit -ne 0) { Write-Note "k6 ket thuc voi ma $k6Exit (thuong la do vuot nguong p95/loi; van giu so lieu)." }
}

$t0 = $startedAt.AddSeconds(60)                       # bat dau bac tang tai
$t3 = $t0.AddSeconds(120 + $holdSeconds)              # bat dau giam tai

# ---------- 5. Quan sat scale-in ----------
$t4 = $null
if ($ScaleInWaitMinutes -gt 0) {
    Write-Step "5/6 Quan sat scale-in toi da $ScaleInWaitMinutes phut (AWS can ~15 phut tai thap moi giam task)"
    $deadline = (Get-Date).AddMinutes($ScaleInWaitMinutes)
    $wasScaled = $false
    while ((Get-Date) -lt $deadline) {
        try { $st = Get-ServiceState $cluster $service } catch { Write-Note 'Loi mang tam thoi, thu lai...'; Start-Sleep -Seconds 15; continue }
        if ($st.desiredCount -gt 1) { $wasScaled = $true }
        Write-Note ("{0}  desired={1} running={2}" -f (Get-Date -Format 'HH:mm:ss'), $st.desiredCount, $st.runningCount)
        if ($wasScaled -and $st.desiredCount -le 1) { $t4 = Get-Now; Write-Note 'Da giam ve 1 task.'; break }
        if (-not $wasScaled) {
            $rows = @(Import-Csv $tasksCsv | Where-Object { [int]$_.desired -gt 1 })
            if ($rows.Count -gt 0) { $wasScaled = $true }
        }
        Start-Sleep -Seconds 60
    }
    if (-not $wasScaled) { Write-Note 'Luot nay khong scale out. Neu CPU thap, chay lai voi -PeakVus lon hon (vd 80).' }
} else {
    Write-Step '5/6 Bo qua quan sat scale-in'
}
Write-Note 'Cho 2 phut de CloudWatch cap nhat so lieu cuoi...'
Start-Sleep -Seconds 120

# ---------- 6. Thu thap so lieu ----------
Write-Step '6/6 Thu thap su kien ECS va so lieu CloudWatch'
Stop-Job $sampler | Out-Null
Remove-Job $sampler -Force | Out-Null
$endedAt = Get-Now

$svcFinal = Get-ServiceState $cluster $service
$events = @($svcFinal.events | Where-Object { (ConvertTo-Dto $_.createdAt) -ge $startedAt.AddMinutes(-5) } |
    ForEach-Object { [pscustomobject]@{ createdAt = (Format-Local (ConvertTo-Dto $_.createdAt)); message = $_.message } })
Write-Json (Join-Path $outDir 'ecs-events.json') $events

$ecsDims = @(@{ Name = 'ClusterName'; Value = $cluster }, @{ Name = 'ServiceName'; Value = $service })
$lbDims  = @(@{ Name = 'LoadBalancer'; Value = $ids.LbSuffix })
$tgDims  = @(@{ Name = 'TargetGroup'; Value = $ids.TgSuffix }, @{ Name = 'LoadBalancer'; Value = $ids.LbSuffix })
function New-Query($Id, $Ns, $Metric, $Dims, $Stat) {
    return @{ Id = $Id; ReturnData = $true; MetricStat = @{ Metric = @{ Namespace = $Ns; MetricName = $Metric; Dimensions = $Dims }; Period = 60; Stat = $Stat } }
}
$queries = @(
    (New-Query 'cpu'    'AWS/ECS' 'CPUUtilization' $ecsDims 'Average'),
    (New-Query 'cpumax' 'AWS/ECS' 'CPUUtilization' $ecsDims 'Maximum'),
    (New-Query 'mem'    'AWS/ECS' 'MemoryUtilization' $ecsDims 'Average'),
    (New-Query 'req'    'AWS/ApplicationELB' 'RequestCount' $lbDims 'Sum'),
    (New-Query 'reqpt'  'AWS/ApplicationELB' 'RequestCountPerTarget' $tgDims 'Sum'),
    (New-Query 'rtp95'  'AWS/ApplicationELB' 'TargetResponseTime' $lbDims 'p95'),
    (New-Query 'elb5xx' 'AWS/ApplicationELB' 'HTTPCode_ELB_5XX_Count' $lbDims 'Sum'),
    (New-Query 'tg5xx'  'AWS/ApplicationELB' 'HTTPCode_Target_5XX_Count' $lbDims 'Sum')
)
$qFile = Join-Path $env:TEMP ("cw-queries-" + $RunId + ".json")
Write-Utf8 $qFile ($queries | ConvertTo-Json -Depth 8)
$cw = Invoke-AwsJson @('cloudwatch', 'get-metric-data', '--metric-data-queries', "file://$qFile",
    '--start-time', (Format-Utc $startedAt.AddMinutes(-3)), '--end-time', (Format-Utc $endedAt), '--scan-by', 'TimestampAscending')
Write-Json (Join-Path $outDir 'cloudwatch.json') @($cw.MetricDataResults)
Remove-Item $qFile -ErrorAction SilentlyContinue

$meta = [ordered]@{
    runId          = $RunId
    mode           = $Mode
    peakVus        = $PeakVus
    hold           = $Hold
    scalingConfig  = $scaling
    slowStart      = $SlowStart
    startedAt      = Format-Local $startedAt
    t0             = Format-Local $t0
    t3             = Format-Local $t3
    k6EndedAt      = Format-Local $k6EndedAt
    t4Observed     = $(if ($t4) { Format-Local $t4 } else { $null })
    endedAt        = Format-Local $endedAt
    k6ExitCode     = $k6Exit
    k6Version      = $k6Version
    image          = $image
    commit         = $commit
    cluster        = $cluster
    service        = $service
    region         = $Script:Region
    loadGenerator  = $loadGenerator
    note           = 'tasks.csv lay mau ~10-15 giay mot lan, nen T1/T2/T4 co sai so cung khoang do.'
}
Write-Json (Join-Path $outDir 'meta.json') $meta

& "$PSScriptRoot\build-report.ps1"

Write-Host ''
Write-Host "XONG luot $RunId. So lieu: $outDir" -ForegroundColor Green
Write-Host 'Ha tang VAN DANG BAT (tinh tien theo gio). Chay luot tiep theo, hoac tat bang:' -ForegroundColor Yellow
Write-Host '    .\scripts\experiment\stop-runtime.ps1' -ForegroundColor Yellow

