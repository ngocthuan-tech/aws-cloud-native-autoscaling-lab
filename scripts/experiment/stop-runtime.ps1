<#
.SYNOPSIS
  Tat phan tinh tien theo gio (ALB, ECS service, autoscaling) bang enable_runtime=false.
  VPC, ECR, ECS cluster, IAM van giu lai (khong tinh phi hoac phi rat nho) de lan sau bat nhanh.

.EXAMPLE
  .\scripts\experiment\stop-runtime.ps1
#>
[CmdletBinding()]
param(
    [string]$AwsProfile,
    [switch]$AutoApprove
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\common.ps1"
Initialize-Aws $AwsProfile

Write-Step "Tat runtime (go 'yes' khi terraform hoi)"
Invoke-TfApply -Vars @('enable_runtime=false') -AutoApprove:$AutoApprove

Write-Step 'Kiem tra lai ALB da bi xoa'
$ErrorActionPreference = 'Continue'   # lenh duoi day du kien bao loi "khong tim thay"
& aws elbv2 describe-load-balancers --names "$($Script:Project)-alb" --output json 2>$null | Out-Null
$stillThere = ($LASTEXITCODE -eq 0)
$ErrorActionPreference = 'Stop'
if ($stillThere) {
    Write-Host 'CANH BAO: ALB van con. Mo console EC2 > Load Balancers de kiem tra.' -ForegroundColor Red
} else {
    Write-Host 'Da tat: khong con ALB / ECS service tinh tien theo gio.' -ForegroundColor Green
}
