<#
.SYNOPSIS
  Man hinh theo doi autoscaling theo thoi gian thuc (dung khi demo).
  Hien so task desired/running/pending, target healthy, CPU moi nhat va 5 su kien ECS gan nhat.

.EXAMPLE
  .\scripts\experiment\watch-scaling.ps1
#>
[CmdletBinding()]
param(
    [string]$AwsProfile,
    [int]$IntervalSeconds = 5
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\common.ps1"
Initialize-Aws $AwsProfile

$tf = Get-TfOutputs
$cluster = Get-TfValue $tf 'ecs_cluster_name'
$service = Get-TfValue $tf 'ui_service_name'
$scaling = Get-TfValue $tf 'ui_scaling_config'
if (-not $service) { throw 'Chua bat runtime (enable_runtime=false).' }
$ids = Get-AlbIds
$history = New-Object System.Collections.Generic.List[string]
$lastCpuCheck = [datetime]::MinValue
$cpuText = '...'

while ($true) {
    try {
        $s = Get-ServiceState $cluster $service
        $healthy = Get-HealthyCount $ids.TgArn

        if (((Get-Date) - $lastCpuCheck).TotalSeconds -ge 30) {
            $now = Get-Now
            $cpu = Invoke-AwsJson @('cloudwatch', 'get-metric-statistics', '--namespace', 'AWS/ECS', '--metric-name', 'CPUUtilization',
                '--dimensions', "Name=ClusterName,Value=$cluster", "Name=ServiceName,Value=$service",
                '--start-time', (Format-Utc $now.AddMinutes(-6)), '--end-time', (Format-Utc $now), '--period', '60', '--statistics', 'Average')
            $last = @($cpu.Datapoints | Sort-Object { ConvertTo-Dto $_.Timestamp }) | Select-Object -Last 1
            if ($last) { $cpuText = ('{0:N1} % (phut {1})' -f $last.Average, (ConvertTo-Dto $last.Timestamp).ToLocalTime().ToString('HH:mm')) }
            $lastCpuCheck = Get-Date
        }

        $bar = ('#' * [int]$s.runningCount) + ('.' * [math]::Max(0, [int]$s.desiredCount - [int]$s.runningCount))
        $history.Add(('{0}  desired={1} running={2}' -f (Get-Date -Format 'HH:mm:ss'), $s.desiredCount, $s.runningCount))
        while ($history.Count -gt 8) { $history.RemoveAt(0) }

        Clear-Host
        Write-Host "AUTOSCALING ui  |  $(Get-Date -Format 'HH:mm:ss')  |  che do: $($scaling.mode)  min=$($scaling.min_tasks) max=$($scaling.max_tasks)" -ForegroundColor Cyan
        Write-Host ''
        Write-Host ("  Desired : {0}" -f $s.desiredCount) -ForegroundColor Yellow
        Write-Host ("  Running : {0}   {1}" -f $s.runningCount, $bar) -ForegroundColor Green
        Write-Host ("  Pending : {0}" -f $s.pendingCount)
        Write-Host ("  Healthy targets (ALB): {0}" -f $healthy)
        Write-Host ("  CPU trung binh service: {0}   (muc tieu {1} %)" -f $cpuText, $scaling.cpu_target)
        Write-Host ''
        Write-Host '  Lich su:' -ForegroundColor DarkGray
        foreach ($h in $history) { Write-Host "    $h" -ForegroundColor DarkGray }
        Write-Host ''
        Write-Host '  Su kien ECS gan nhat:' -ForegroundColor Cyan
        foreach ($e in @($s.events | Select-Object -First 5)) {
            $t = (ConvertTo-Dto $e.createdAt).ToLocalTime().ToString('HH:mm:ss')
            Write-Host "    [$t] $($e.message)"
        }
        Write-Host ''
        Write-Host '  Ctrl+C de thoat' -ForegroundColor DarkGray
    } catch {
        Write-Host ("Loi tam thoi: " + $_.Exception.Message) -ForegroundColor Red
    }
    Start-Sleep -Seconds $IntervalSeconds
}
