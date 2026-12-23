<#
.SYNOPSIS
  Tổng hợp mọi lượt thí nghiệm trong loadtest/results/aws/ thành:
    - loadtest/results/aws-summary.md   (bảng số liệu để dán vào báo cáo)
    - loadtest/report/data.js           (dữ liệu cho biểu đồ loadtest/report/index.html)
  Không gọi AWS, chạy lại bao nhiêu lần cũng được.

.EXAMPLE
  .\scripts\experiment\build-report.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\common.ps1"

function Get-Metric($Summary, [string]$Name, [string]$Field) {
    if ($null -eq $Summary) { return $null }
    $m = $Summary.metrics.PSObject.Properties[$Name]
    if ($null -eq $m) { return $null }
    $f = $m.Value.PSObject.Properties[$Field]
    if ($null -eq $f) { return $null }
    return [double]$f.Value
}

function Get-CwSeries($Cw, [string]$Id) {
    $r = @($Cw | Where-Object { $_.Id -eq $Id }) | Select-Object -First 1
    $points = @()
    if ($null -eq $r) { return $points }
    for ($i = 0; $i -lt @($r.Timestamps).Count; $i++) {
        $points += [pscustomobject]@{ t = (ConvertTo-Dto @($r.Timestamps)[$i]); v = [double]@($r.Values)[$i] }
    }
    return @($points | Sort-Object { $_.t })
}

function Fmt($Value, [int]$Digits = 1, [string]$Suffix = '') {
    if ($null -eq $Value) { return 'n/a' }
    return ([math]::Round([double]$Value, $Digits)).ToString([Globalization.CultureInfo]::InvariantCulture) + $Suffix
}

$modeLabel = @{ none = 'Không autoscaling (baseline)'; cpu = 'Target tracking theo CPU'; requests = 'Target tracking theo request/task (ALB)' }
$modeOrder = @{ none = 0; cpu = 1; requests = 2 }

$runs = @()
if (Test-Path $Script:ResultsRoot) {
    foreach ($dir in Get-ChildItem -Path $Script:ResultsRoot -Directory) {
        $metaPath = Join-Path $dir.FullName 'meta.json'
        if (-not (Test-Path $metaPath)) { continue }
        $meta = Get-Content -Raw -Encoding UTF8 $metaPath | ConvertFrom-Json
        $sumPath = Join-Path $dir.FullName 'k6-summary.json'
        $summary = $null
        if (Test-Path $sumPath) { $summary = Get-Content -Raw -Encoding UTF8 $sumPath | ConvertFrom-Json }
        $cwPath = Join-Path $dir.FullName 'cloudwatch.json'
        $cw = @()
        if (Test-Path $cwPath) { $cw = @(Get-Content -Raw -Encoding UTF8 $cwPath | ConvertFrom-Json | ForEach-Object { $_ }) }
        $taskRows = @()
        $csvPath = Join-Path $dir.FullName 'tasks.csv'
        if (Test-Path $csvPath) {
            $taskRows = @(Import-Csv $csvPath | ForEach-Object {
                [pscustomobject]@{ t = (ConvertTo-Dto $_.timestamp); desired = [int]$_.desired; running = [int]$_.running; healthy = [int]$_.healthy }
            })
        }

        $t0 = ConvertTo-Dto $meta.t0
        $t3 = ConvertTo-Dto $meta.t3

        # Mốc autoscaling từ bảng lấy mẫu task
        $t1 = $null; $t2 = $null; $t4 = $null
        $afterT0 = @($taskRows | Where-Object { $_.t -ge $t0 })
        $r1 = $afterT0 | Where-Object { $_.desired -gt 1 } | Select-Object -First 1
        if ($r1) { $t1 = ($r1.t - $t0).TotalSeconds }
        $r2 = $afterT0 | Where-Object { $_.healthy -ge 2 } | Select-Object -First 1
        if ($r2) { $t2 = ($r2.t - $t0).TotalSeconds }
        $peakSeen = $false
        foreach ($row in $taskRows) {
            if ($row.desired -gt 1) { $peakSeen = $true }
            if ($peakSeen -and $row.t -ge $t3 -and $row.desired -le 1) { $t4 = ($row.t - $t3).TotalSeconds; break }
        }
        $maxDesired = ($taskRows | Measure-Object -Property desired -Maximum).Maximum
        $maxRunning = ($taskRows | Measure-Object -Property running -Maximum).Maximum

        $cpu = Get-CwSeries $cw 'cpu'
        $cpuMax = Get-CwSeries $cw 'cpumax'
        $req = Get-CwSeries $cw 'req'
        $holdStart = $t0.AddSeconds(120)
        $cpuHold = @($cpu | Where-Object { $_.t -ge $holdStart -and $_.t -lt $t3 })
        $avgCpuHold = $null
        if ($cpuHold.Count -gt 0) { $avgCpuHold = ($cpuHold | Measure-Object -Property v -Average).Average }
        $peakCpu = $null
        if ($cpuMax.Count -gt 0) { $peakCpu = ($cpuMax | Measure-Object -Property v -Maximum).Maximum }
        $peakReqMin = $null
        if ($req.Count -gt 0) { $peakReqMin = ($req | Measure-Object -Property v -Maximum).Maximum }
        $elb5xx = (Get-CwSeries $cw 'elb5xx' | Measure-Object -Property v -Sum).Sum
        $tg5xx = (Get-CwSeries $cw 'tg5xx' | Measure-Object -Property v -Sum).Sum

        $albP95Hold = @(Get-CwSeries $cw 'rtp95' | Where-Object { $_.t -ge $holdStart -and $_.t -lt $t3 })
        $albP95Avg = $null; $albP95Max = $null
        if ($albP95Hold.Count -gt 0) {
            $albStat = $albP95Hold | Measure-Object -Property v -Average -Maximum
            $albP95Avg = $albStat.Average * 1000; $albP95Max = $albStat.Maximum * 1000
        }

        $failRate = Get-Metric $summary 'http_req_failed' 'value'
        $reqRate = Get-Metric $summary 'http_reqs' 'rate'
        $okRate = $null
        if ($null -ne $reqRate -and $null -ne $failRate) { $okRate = $reqRate * (1 - $failRate) }

        $slowStart = 0
        if ($meta.PSObject.Properties['slowStart']) { $slowStart = [int]$meta.slowStart }
        $label = $modeLabel[[string]$meta.mode]
        if ($slowStart -gt 0) { $label += " + slow start $slowStart s" }

        # Diễn biến theo từng phút: ghép CPU, request, p95 (CloudWatch) với số task (tasks.csv)
        $rtSeries = Get-CwSeries $cw 'rtp95'
        $perMinute = @()
        foreach ($c in $cpu) {
            if ($c.t -lt $t0.AddMinutes(-1) -or $c.t -gt $t3.AddMinutes(2)) { continue }
            $q = $req | Where-Object { $_.t -eq $c.t } | Select-Object -First 1
            $l = $rtSeries | Where-Object { $_.t -eq $c.t } | Select-Object -First 1
            $inMin = @($taskRows | Where-Object { $_.t -ge $c.t -and $_.t -lt $c.t.AddMinutes(1) })
            $healthyNow = $null; $desiredNow = $null
            if ($inMin.Count -gt 0) { $healthyNow = $inMin[-1].healthy; $desiredNow = $inMin[-1].desired }
            $perMinute += [pscustomobject]@{
                clock = $c.t.ToLocalTime().ToString('HH:mm'); desired = $desiredNow; healthy = $healthyNow; cpu = $c.v
                req = $(if ($q) { $q.v } else { $null }); p95 = $(if ($l) { $l.v * 1000 } else { $null })
            }
        }

        $runs += [pscustomobject]@{
            label = $label; slowStart = $slowStart; perMinute = $perMinute
            runId = $meta.runId; mode = $meta.mode; peakVus = $meta.peakVus; hold = $meta.hold
            startedAt = $meta.startedAt; image = $meta.image; commit = $meta.commit; k6Version = $meta.k6Version
            scaling = $meta.scalingConfig
            requests = Get-Metric $summary 'http_reqs' 'count'; reqRate = $reqRate; okRate = $okRate; failRate = $failRate
            p50 = Get-Metric $summary 'http_req_duration' 'med'; p95 = Get-Metric $summary 'http_req_duration' 'p(95)'; p99 = Get-Metric $summary 'http_req_duration' 'p(99)'
            albP95Avg = $albP95Avg; albP95Max = $albP95Max; loadGenerator = $meta.loadGenerator
            avgCpuHold = $avgCpuHold; peakCpu = $peakCpu; peakReqMin = $peakReqMin; elb5xx = $elb5xx; tg5xx = $tg5xx
            maxDesired = $maxDesired; maxRunning = $maxRunning; t1 = $t1; t2 = $t2; t4 = $t4
            seriesTasks = @($taskRows | ForEach-Object { [pscustomobject]@{ x = [math]::Round(($_.t - $t0).TotalMinutes, 2); desired = $_.desired; running = $_.running } })
            seriesCpu = @($cpu | ForEach-Object { [pscustomobject]@{ x = [math]::Round(($_.t - $t0).TotalMinutes, 2); y = [math]::Round($_.v, 1) } })
            holdMinutes = [math]::Round((ConvertTo-Seconds $meta.hold) / 60, 1)
        }
    }
}

$runs = @($runs | Sort-Object @{ Expression = { $modeOrder[$_.mode] } }, startedAt)

# ---------- Markdown ----------
$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('# Kết quả thí nghiệm autoscaling trên AWS (service ui)')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('> Tệp này do `scripts/experiment/build-report.ps1` tự tạo từ `loadtest/results/aws/`. Không sửa tay; chạy lại script sau mỗi lượt.')
[void]$sb.AppendLine('')
if ($runs.Count -eq 0) {
    [void]$sb.AppendLine('Chưa có lượt thí nghiệm nào. Chạy `scripts/experiment/run-experiment.ps1 -Mode none` để bắt đầu.')
} else {
    [void]$sb.AppendLine('## Điều kiện chạy')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Lượt | Chế độ | Bắt đầu | Tải đỉnh / giữ | min / max task | Mục tiêu | Image | Commit |')
    [void]$sb.AppendLine('|---|---|---|---|---|---|---|---|')
    foreach ($r in $runs) {
        $target = '-'
        if ($r.mode -eq 'cpu') { $target = "CPU $($r.scaling.cpu_target) %" }
        if ($r.mode -eq 'requests') { $target = "$($r.scaling.requests_per_target) request/task/phút" }
        $mm = '1 / 1 (cố định)'
        if ($r.mode -ne 'none') { $mm = "$($r.scaling.min_tasks) / $($r.scaling.max_tasks)" }
        $shortCommit = ''
        if ($r.commit) { $shortCommit = $r.commit.Substring(0, [math]::Min(7, $r.commit.Length)) }
        [void]$sb.AppendLine("| $($r.runId) | $($r.label) | $($r.startedAt) | $($r.peakVus) VU / $($r.hold) | $mm | $target | ``$($r.image)`` | ``$shortCommit`` |")
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Phía người dùng (k6)')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Lượt | Tổng request | Request/s | Request thành công/s | Tỉ lệ lỗi | p50 (ms) | p95 (ms) | p99 (ms) |')
    [void]$sb.AppendLine('|---|---|---|---|---|---|---|---|')
    foreach ($r in $runs) {
        [void]$sb.AppendLine("| $($r.runId) | $(Fmt $r.requests 0) | $(Fmt $r.reqRate 1) | $(Fmt $r.okRate 1) | $(Fmt $(if ($null -ne $r.failRate) { $r.failRate * 100 } else { $null }) 2 ' %') | $(Fmt $r.p50 0) | $(Fmt $r.p95 0) | $(Fmt $r.p99 0) |")
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Phía hệ thống và autoscaling')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Lượt | CPU TB lúc giữ đỉnh | CPU đỉnh (1 phút) | p95 tại ALB: TB / cao nhất (ms) | Request/phút đỉnh (ALB) | 5xx ALB / target | Task tối đa | T1−T0 (s) | T2−T0 (s) | T4−T3 (s) |')
    [void]$sb.AppendLine('|---|---|---|---|---|---|---|---|---|---|')
    foreach ($r in $runs) {
        $t4Text = Fmt $r.t4 0
        if ($r.mode -ne 'none' -and $null -eq $r.t4 -and $r.maxDesired -gt 1) { $t4Text = 'chưa quan sát' }
        [void]$sb.AppendLine("| $($r.runId) | $(Fmt $r.avgCpuHold 1 ' %') | $(Fmt $r.peakCpu 1 ' %') | $(Fmt $r.albP95Avg 0) / $(Fmt $r.albP95Max 0) | $(Fmt $r.peakReqMin 0) | $(Fmt $r.elb5xx 0) / $(Fmt $r.tg5xx 0) | $($r.maxDesired) | $(Fmt $r.t1 0) | $(Fmt $r.t2 0) | $t4Text |")
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('**Định nghĩa mốc** (theo `docs/metrics-plan.md`): T0 = bắt đầu tăng tải, T1 = ECS tăng desired count, T2 = task mới healthy trên ALB, T3 = bắt đầu giảm tải, T4 = desired count về 1.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine("**Giới hạn:** trạng thái task lấy mẫu khoảng 10–15 giây một lần nên T1/T2/T4 sai số cỡ đó; số liệu CloudWatch theo chu kỳ 1 phút; máy tạo tải: $((@($runs | ForEach-Object { $_.loadGenerator }) | Select-Object -Unique) -join ', '); mỗi chế độ chạy 1 lượt.")
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Diễn biến theo phút')
    [void]$sb.AppendLine('')
    foreach ($r in $runs) {
        [void]$sb.AppendLine("### $($r.runId)")
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine('| Giờ | Desired | Healthy | CPU | Request/phút | p95 tại ALB (ms) |')
        [void]$sb.AppendLine('|---|---|---|---|---|---|')
        foreach ($m in $r.perMinute) {
            [void]$sb.AppendLine("| $($m.clock) | $(Fmt $m.desired 0) | $(Fmt $m.healthy 0) | $(Fmt $m.cpu 1 ' %') | $(Fmt $m.req 0) | $(Fmt $m.p95 0) |")
        }
        [void]$sb.AppendLine('')
    }
    [void]$sb.AppendLine('Biểu đồ: mở `loadtest/report/index.html` bằng trình duyệt.')
}
Write-Utf8 (Join-Path $Script:RepoRoot 'loadtest\results\aws-summary.md') $sb.ToString()

# ---------- Dữ liệu biểu đồ ----------
$chartRuns = @($runs | ForEach-Object {
    [pscustomobject]@{
        runId = $_.runId; mode = $_.mode; label = $_.label; slowStart = $_.slowStart; holdMinutes = $_.holdMinutes
        p95 = $_.p95; p99 = $_.p99; albP95 = $_.albP95Avg; failRate = $_.failRate; maxDesired = $_.maxDesired
        tasks = $_.seriesTasks; cpu = $_.seriesCpu
    }
})
$json = ConvertTo-Json -InputObject @($chartRuns) -Depth 6
Write-Utf8 (Join-Path $Script:RepoRoot 'loadtest\report\data.js') ("window.EXPERIMENT_DATA = " + $json + ";`n")

Write-Host "Đã cập nhật loadtest/results/aws-summary.md và loadtest/report/data.js ($($runs.Count) lượt)." -ForegroundColor Green
