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
    $text = ($raw | Out-String).Trim()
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
    $tfArgs = @('apply', '-input=false')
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
