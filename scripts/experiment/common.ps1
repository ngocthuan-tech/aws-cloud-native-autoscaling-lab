# Ham dung chung cho cac script thi nghiem autoscaling (Windows PowerShell 5.1 va PowerShell 7).
# Khong chay truc tiep file nay; cac script khac nap no bang: . "$PSScriptRoot\common.ps1"

$Script:Region  = 'ap-southeast-1'
$Script:Project = 'group14-capstone'
$Script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$Script:TfDir   = Join-Path $Script:RepoRoot 'infra\terraform'
$Script:ResultsRoot = Join-Path $Script:RepoRoot 'loadtest\results\aws'

function Write-Step([string]$Text) {
    Write-Host ''
    Write-Host ("==> " + $Text) -ForegroundColor Cyan
}

function Write-Note([string]$Text) {
    Write-Host ("    " + $Text) -ForegroundColor DarkGray
}

function Initialize-Aws([string]$AwsProfile) {
    if ($AwsProfile) { $env:AWS_PROFILE = $AwsProfile }
    $env:AWS_DEFAULT_REGION = $Script:Region
    $env:AWS_PAGER = ''
}

function Assert-Tool([string]$Name, [string]$Hint) {
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Thieu cong cu '$Name'. $Hint"
    }
}

function Assert-Tools {
    Assert-Tool 'terraform' 'Cai bang: winget install Hashicorp.Terraform'
    Assert-Tool 'aws' 'Cai bang: winget install Amazon.AWSCLI'
    Assert-Tool 'k6' 'Cai bang: winget install k6 --source winget'
    Assert-Tool 'git' 'Cai bang: winget install Git.Git'
}

# Goi AWS CLI, tra ve object da parse tu JSON. Nem loi neu lenh that bai.
function Invoke-AwsJson {
    param([Parameter(Mandatory = $true)][string[]]$AwsArgs)
    $raw = & aws @AwsArgs --output json
    if ($LASTEXITCODE -ne 0) { throw ("Lenh aws that bai: aws " + ($AwsArgs -join ' ')) }
    $text = (@($raw) -join "`n").Trim()
    if (-not $text) { return $null }
    return ($text | ConvertFrom-Json)
}

function Get-TfOutputs {
    Push-Location $Script:TfDir
    try {
        $raw = & terraform output -json
        if ($LASTEXITCODE -ne 0) { throw 'Khong doc duoc terraform output. Da chay terraform init chua?' }
        return (($raw | Out-String) | ConvertFrom-Json)
    } finally {
        Pop-Location
    }
}

function Get-TfValue($Outputs, [string]$Name) {
    $prop = $Outputs.PSObject.Properties[$Name]
    if ($null -eq $prop) { return $null }
    return $prop.Value.value
}

# terraform apply co hoi xac nhan (go 'yes'), tru khi dung -AutoApprove.
function Invoke-TfApply {
    param([string[]]$Vars, [switch]$AutoApprove)
    $tfArgs = @('apply')
    foreach ($v in $Vars) { $tfArgs += @('-var', $v) }
    if ($AutoApprove) { $tfArgs += '-auto-approve' }
    Push-Location $Script:TfDir
    try {
        & terraform @tfArgs
        if ($LASTEXITCODE -ne 0) { throw 'terraform apply that bai hoac da bi huy (khong go yes).' }
    } finally {
        Pop-Location
    }
}

function Write-Utf8([string]$Path, [string]$Text) {
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

function Write-Json([string]$Path, $Object) {
    Write-Utf8 $Path (ConvertTo-Json -InputObject $Object -Depth 12)
}

function Get-Now { return [DateTimeOffset]::Now }

# Doc thoi gian tu AWS CLI/JSON ma khong phu thuoc ngon ngu cua Windows (vi-VN dd/MM vs en-US MM/dd)
function ConvertTo-Dto($Value) {
    if ($null -eq $Value) { return $null }
    if ($Value -is [DateTimeOffset]) { return $Value }
    if ($Value -is [datetime]) { return [DateTimeOffset]$Value }
    return [DateTimeOffset]::Parse([string]$Value, [Globalization.CultureInfo]::InvariantCulture)
}

function Format-Local([DateTimeOffset]$Time) { return $Time.ToString('yyyy-MM-ddTHH:mm:sszzz') }

function Format-Utc([DateTimeOffset]$Time) { return $Time.UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ssZ') }

# "6m" -> 360, "90s" -> 90, "1m30s" -> 90
function ConvertTo-Seconds([string]$Duration) {
    $total = 0
    foreach ($m in [regex]::Matches($Duration, '(\d+)([hms])')) {
        $n = [int]$m.Groups[1].Value
        switch ($m.Groups[2].Value) { 'h' { $total += $n * 3600 } 'm' { $total += $n * 60 } 's' { $total += $n } }
    }
    if ($total -le 0) { throw "Thoi luong khong hop le: $Duration (vi du: 6m, 90s)" }
    return $total
}

function Get-AlbIds {
    $lb = Invoke-AwsJson @('elbv2', 'describe-load-balancers', '--names', "$($Script:Project)-alb")
    $tg = Invoke-AwsJson @('elbv2', 'describe-target-groups', '--names', "$($Script:Project)-ui-tg")
    $lbArn = $lb.LoadBalancers[0].LoadBalancerArn
    $tgArn = $tg.TargetGroups[0].TargetGroupArn
    return [pscustomobject]@{
        LbArn    = $lbArn
        TgArn    = $tgArn
        LbSuffix = ($lbArn -split ':loadbalancer/')[1]
        TgSuffix = ($tgArn -split ':')[-1]
    }
}

function Get-ServiceState([string]$Cluster, [string]$Service) {
    $r = Invoke-AwsJson @('ecs', 'describe-services', '--cluster', $Cluster, '--services', $Service)
    return $r.services[0]
}

function Get-HealthyCount([string]$TgArn) {
    $r = Invoke-AwsJson @('elbv2', 'describe-target-health', '--target-group-arn', $TgArn)
    return @($r.TargetHealthDescriptions | Where-Object { $_.TargetHealth.State -eq 'healthy' }).Count
}

# Dua service ve 1 task va cho on dinh, roi cho ALB tra HTTP 200 lien tiep.
function Reset-UiService([string]$Cluster, [string]$Service, [string]$AlbUrl, [string]$TgArn) {
    Write-Note 'Dat desired count = 1 de moi luot bat dau tu cung trang thai...'
    Invoke-AwsJson @('ecs', 'update-service', '--cluster', $Cluster, '--service', $Service, '--desired-count', '1') | Out-Null
    Write-Note 'Cho ECS on dinh (co the mat 2-5 phut)...'
    & aws ecs wait services-stable --cluster $Cluster --services $Service
    if ($LASTEXITCODE -ne 0) { throw 'ECS service khong on dinh sau 10 phut. Xem tab Events cua service tren console.' }

    Write-Note "Cho trang web tra HTTP 200: $AlbUrl"
    $ok = 0
    $deadline = (Get-Date).AddMinutes(8)
    while ($ok -lt 3) {
        if ((Get-Date) -gt $deadline) { throw 'ALB chua tra HTTP 200 sau 8 phut.' }
        try {
            $resp = Invoke-WebRequest -Uri "$AlbUrl/catalog" -UseBasicParsing -TimeoutSec 10
            if ($resp.StatusCode -eq 200) { $ok++ } else { $ok = 0 }
        } catch { $ok = 0 }
        Start-Sleep -Seconds 3
    }
    $healthy = Get-HealthyCount $TgArn
    Write-Note "San sang: HTTP 200 on dinh, healthy targets = $healthy"
}

# ---------- Tao tai tu trong AWS: chay k6 bang mot Fargate task rieng (khong phu thuoc mang nha) ----------
$Script:K6LogGroup = "/ecs/$($Script:Project)/ui"
$Script:K6ScenarioUrl = 'https://raw.githubusercontent.com/ngocthuan-tech/aws-cloud-native-autoscaling-lab/main/loadtest/scenarios/aws_step.js'

function Get-K6Line([string]$TaskId, [string]$Marker) {
    $r = Invoke-AwsJson @('logs', 'filter-log-events', '--log-group-name', $Script:K6LogGroup,
        '--log-stream-name-prefix', "k6/k6/$TaskId", '--filter-pattern', $Marker)
    $hit = @($r.events | Where-Object { $_ }) | Select-Object -First 1
    if ($hit) { return [string]$hit.message }
    return $null
}

function Invoke-AwsJsonFile([string[]]$AwsArgs, $Body) {
    $file = Join-Path $env:TEMP ('k6-' + [guid]::NewGuid().ToString('N') + '.json')
    Write-Json $file $Body
    try { return Invoke-AwsJson ($AwsArgs + @('--cli-input-json', "file://$file")) }
    finally { Remove-Item $file -ErrorAction SilentlyContinue }
}

function Invoke-K6FromAws {
    param($TfOutputs, [string]$AlbUrl, [string]$Cluster, [string]$Service, [string]$RunId, [int]$PeakVus, [string]$Hold)

    $vpcId = Get-TfValue $TfOutputs 'vpc_id'
    $sg = Invoke-AwsJson @('ec2', 'describe-security-groups', '--filters', "Name=vpc-id,Values=$vpcId", 'Name=group-name,Values=default')
    $sgId = $sg.SecurityGroups[0].GroupId
    $subnets = @((Get-ServiceState $Cluster $Service).networkConfiguration.awsvpcConfiguration.subnets)

    $cmd = 'cd /tmp; wget -q -O t.js ' + $Script:K6ScenarioUrl +
        '; echo "K6START $(date +%s) $(k6 version)"; k6 run --quiet -e BASE_URL=' + $AlbUrl + ' -e RUN_ID=' + $RunId +
        ' -e PEAK_VUS=' + $PeakVus + ' -e HOLD=' + $Hold +
        ' --summary-export s.json t.js; echo "K6SUM $(gzip -c s.json | base64 | tr -d ''\n'')"'
    $def = @{
        family                  = "$($Script:Project)-k6"
        requiresCompatibilities = @('FARGATE')
        networkMode             = 'awsvpc'
        cpu                     = '2048'
        memory                  = '4096'
        executionRoleArn        = (Get-TfValue $TfOutputs 'ecs_execution_role_arn')
        containerDefinitions    = @(@{
            name             = 'k6'
            image            = 'grafana/k6:latest'
            essential        = $true
            entryPoint       = @('sh', '-c')
            command          = @($cmd)
            logConfiguration = @{
                logDriver = 'awslogs'
                options   = @{ 'awslogs-group' = $Script:K6LogGroup; 'awslogs-region' = $Script:Region; 'awslogs-stream-prefix' = 'k6' }
            }
        })
    }
    $reg = Invoke-AwsJsonFile @('ecs', 'register-task-definition') $def
    $run = Invoke-AwsJsonFile @('ecs', 'run-task') @{
        cluster              = $Cluster
        taskDefinition       = $reg.taskDefinition.taskDefinitionArn
        launchType           = 'FARGATE'
        count                = 1
        networkConfiguration = @{ awsvpcConfiguration = @{ subnets = $subnets; securityGroups = @($sgId); assignPublicIp = 'ENABLED' } }
    }
    if (@($run.tasks).Count -eq 0) { throw ('Khong tao duoc task k6: ' + (ConvertTo-Json -InputObject $run.failures -Depth 5)) }
    $taskArn = $run.tasks[0].taskArn
    $taskId = ($taskArn -split '/')[-1]
    Write-Note "Task k6: $taskId. Cho khoi dong (~1 phut)..."

    # Cho dong K6START de lay dung thoi diem bat dau tai
    $startLine = $null
    $deadline = (Get-Now).AddMinutes(6)
    while (-not $startLine) {
        if ((Get-Now) -gt $deadline) { throw 'k6 khong khoi dong sau 6 phut.' }
        Start-Sleep -Seconds 8
        $task = $null
        try {
            $startLine = Get-K6Line $taskId 'K6START'
            $task = (Invoke-AwsJson @('ecs', 'describe-tasks', '--cluster', $Cluster, '--tasks', $taskArn)).tasks[0]
        } catch { Write-Note 'Loi mang tam thoi, thu lai...' }
        if ($task) { Write-Note ("trang thai task k6: {0}" -f $task.lastStatus) }
        if (-not $startLine -and $task -and $task.lastStatus -eq 'STOPPED') {
            throw ("Task k6 dung som: {0} | {1}" -f $task.stoppedReason, $task.containers[0].reason)
        }
    }
    $parts = $startLine.Trim() -split '\s+', 3
    $startedAt = [DateTimeOffset]::FromUnixTimeSeconds([long]$parts[1]).ToLocalTime()
    Write-Host ("    k6 bat dau tao tai luc {0}" -f $startedAt.ToString('HH:mm:ss')) -ForegroundColor Green

    $loadEnd = $startedAt.AddSeconds(245 + (ConvertTo-Seconds $Hold))
    while ((Get-Now) -lt $loadEnd) {
        $left = [int]($loadEnd - (Get-Now)).TotalSeconds
        try {
            $st = Get-ServiceState $Cluster $Service
            Write-Note ("{0}  desired={1} running={2}  con {3} giay" -f (Get-Date -Format 'HH:mm:ss'), $st.desiredCount, $st.runningCount, $left)
        } catch { Write-Note 'Loi mang tam thoi, thu lai...' }
        Start-Sleep -Seconds ([math]::Max(1, [math]::Min(20, $left)))
    }

    Write-Note 'Lay ket qua k6...'
    $sumLine = $null
    $deadline = (Get-Now).AddMinutes(5)
    while (-not $sumLine) {
        if ((Get-Now) -gt $deadline) { throw "Khong lay duoc ket qua k6. Xem log group $($Script:K6LogGroup), stream k6/k6/$taskId." }
        Start-Sleep -Seconds 6
        try { $sumLine = Get-K6Line $taskId 'K6SUM' } catch { Write-Note 'Loi mang tam thoi, thu lai...' }
    }
    $bytes = [Convert]::FromBase64String(($sumLine -replace '^\s*K6SUM\s*', '').Trim())
    $inStream = New-Object System.IO.MemoryStream(, $bytes)
    $gz = New-Object System.IO.Compression.GZipStream($inStream, [System.IO.Compression.CompressionMode]::Decompress)
    $reader = New-Object System.IO.StreamReader($gz, [System.Text.Encoding]::UTF8)
    $jsonText = $reader.ReadToEnd()
    $reader.Close()

    $m = ($jsonText | ConvertFrom-Json).metrics
    Write-Host ''
    Write-Host "  KET QUA K6 ($RunId, $PeakVus VU, tao tai tu AWS)" -ForegroundColor Cyan
    Write-Host ("    Tong request   : {0:N0}  ({1:N1} request/giay)" -f $m.http_reqs.count, $m.http_reqs.rate)
    Write-Host ("    Ti le loi      : {0:N2} %" -f ([double]$m.http_req_failed.value * 100))
    Write-Host ("    Do tre p50     : {0:N0} ms" -f $m.http_req_duration.med)
    Write-Host ("    Do tre p95     : {0:N0} ms" -f $m.http_req_duration.'p(95)')
    Write-Host ("    Do tre p99     : {0:N0} ms" -f $m.http_req_duration.'p(99)')
    return [pscustomobject]@{ StartedAt = $startedAt; Json = $jsonText; Version = $parts[2] }
}

