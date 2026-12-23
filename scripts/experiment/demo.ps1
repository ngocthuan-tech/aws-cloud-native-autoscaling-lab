<#
.SYNOPSIS
  Kich ban demo autoscaling truoc hoi dong (~8 phut tai).
  Bat runtime che do cpu neu chua bat, dua ve 1 task, mo cua so theo doi + trang web, roi chay k6.

.EXAMPLE
  .\scripts\experiment\demo.ps1
  .\scripts\experiment\demo.ps1 -Mode requests -PeakVus 60
#>
[CmdletBinding()]
param(
    [ValidateSet('cpu', 'requests')][string]$Mode = 'cpu',
    [int]$PeakVus = 40,
    [string]$Hold = '4m',
    [string]$AwsProfile,
    [switch]$AutoApprove,
    [switch]$FromAws,
    [int]$SlowStart = 120
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\common.ps1"
Initialize-Aws $AwsProfile
Assert-Tools

$tf = Get-TfOutputs
$scaling = Get-TfValue $tf 'ui_scaling_config'
if (-not (Get-TfValue $tf 'ui_service_name') -or -not $scaling -or $scaling.mode -ne $Mode) {
    Write-Step "Bat runtime che do $Mode (go 'yes' khi terraform hoi; ALB moi tao mat ~3-5 phut)"
    Invoke-TfApply -Vars @('enable_runtime=true', "ui_scaling_mode=$Mode", "ui_slow_start=$SlowStart") -AutoApprove:$AutoApprove
    $tf = Get-TfOutputs
}
$albUrl  = Get-TfValue $tf 'alb_url'
$cluster = Get-TfValue $tf 'ecs_cluster_name'
$service = Get-TfValue $tf 'ui_service_name'
$ids = Get-AlbIds

Write-Step 'Dua ui ve 1 task'
Reset-UiService -Cluster $cluster -Service $service -AlbUrl $albUrl -TgArn $ids.TgArn

Write-Step 'Mo cua so theo doi va trang web'
$watch = Join-Path $PSScriptRoot 'watch-scaling.ps1'
$shell = (Get-Process -Id $PID).Path
$watchArgs = @('-NoExit', '-ExecutionPolicy', 'Bypass', '-File', "`"$watch`"")
if ($AwsProfile) { $watchArgs += @('-AwsProfile', $AwsProfile) }
Start-Process -FilePath $shell -ArgumentList $watchArgs
Start-Process $albUrl

Write-Host ''
Write-Host "San sang demo. Trang web: $albUrl" -ForegroundColor Green
if ($FromAws) {
    Read-Host 'Bam Enter de bat dau tao tai (k6 chay trong AWS)' | Out-Null
    Invoke-K6FromAws -TfOutputs $tf -AlbUrl $albUrl -Cluster $cluster -Service $service -RunId 'demo' -PeakVus $PeakVus -Hold $Hold | Out-Null
} else {
    Read-Host 'Bam Enter de bat dau tao tai (k6)'
    Write-Step "Chay k6: tang len $PeakVus VU, giu $Hold. Quan sat cua so theo doi: desired se tang sau ~2-4 phut."
    & k6 run -e "BASE_URL=$albUrl" -e 'RUN_ID=demo' -e "PEAK_VUS=$PeakVus" -e "HOLD=$Hold" (Join-Path $Script:RepoRoot 'loadtest\scenarios\aws_step.js')
}

Write-Host ''
Write-Host 'Demo xong. Nho tat ha tang sau buoi bao ve:' -ForegroundColor Yellow
Write-Host '    .\scripts\experiment\stop-runtime.ps1' -ForegroundColor Yellow
