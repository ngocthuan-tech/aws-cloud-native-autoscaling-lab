# Observability — CloudWatch Dashboard (Vai D)

Thư mục này chứa định nghĩa CloudWatch dashboard bám theo `docs/metrics-plan.md` và tên tài nguyên trong `infra/terraform/`.

## 1. Tệp cấu hình

- `cloudwatch-dashboard.json`: dashboard body cho service `group14-capstone-ui` trên cluster `group14-capstone-cluster` (region `ap-southeast-1`).

### Các nhóm widget

| Widget | Namespace / Metric | Ghi chú |
|---|---|---|
| CPU & Memory Utilization | `AWS/ECS` (`CPUUtilization`, `MemoryUtilization`) | Có sẵn; đường mục tiêu CPU 50% |
| Task Count | `ECS/ContainerInsights` (`DesiredTaskCount`, `RunningTaskCount`, `PendingTaskCount`) | **Cần bật Container Insights** trong `infra/terraform/ecs.tf` |
| Request Count Per Target | `AWS/ApplicationELB` (`RequestCountPerTarget`) | Đường mục tiêu 9000 req/task/phút |
| Total Request Count | `AWS/ApplicationELB` (`RequestCount`) | Chu kỳ 60 giây |
| Target Response Time | `AWS/ApplicationELB` (`TargetResponseTime`) | Hiển thị `avg`, `p95`, `p99` |
| HTTP 5xx Errors | `AWS/ApplicationELB` (`HTTPCode_Target_5XX_Count`, `HTTPCode_ELB_5XX_Count`) | Theo dõi lỗi trong lúc scale/tắt task |
| Healthy / Unhealthy Targets | `AWS/ApplicationELB` (`HealthyHostCount`, `UnHealthyHostCount`) | Hỗ trợ đối chiếu mốc `T2` |

> **Lưu ý:** Trong `infra/terraform/ecs.tf`, `containerInsights` đang đặt `"disabled"` để tiết kiệm chi phí. Khi chạy thí nghiệm, nếu không bật Container Insights thì widget **Task Count** trên CloudWatch sẽ không có dữ liệu — lúc đó đối chiếu số task bằng `tasks.csv` do `scripts/experiment/run-experiment.ps1` thu thập.

## 2. Cách tạo dashboard khi A bật runtime

1. Lấy suffix của ALB và Target Group (phần sau `app/group14-capstone-alb/` và `targetgroup/group14-capstone-ui-tg/`):

```powershell
aws elbv2 describe-load-balancers --region ap-southeast-1 --names group14-capstone-alb --query "LoadBalancers[0].LoadBalancerArn" --output text
aws elbv2 describe-target-groups --region ap-southeast-1 --names group14-capstone-ui-tg --query "TargetGroups[0].TargetGroupArn" --output text
```

2. Thay `<ALB_SUFFIX>` và `<TG_SUFFIX>` trong bản sao tạm rồi đẩy lên CloudWatch (giữ nguyên placeholder trong Git vì ALB sẽ đổi ARN mỗi lần bật/tắt `enable_runtime`):

```powershell
$body = Get-Content observability/cloudwatch-dashboard.json -Raw
$body = $body -replace '<ALB_SUFFIX>', '<THAY_ALB_SUFFIX>' -replace '<TG_SUFFIX>', '<THAY_TG_SUFFIX>'
aws cloudwatch put-dashboard `
  --region ap-southeast-1 `
  --dashboard-name group14-capstone-ui-autoscaling `
  --dashboard-body $body
```

## 3. Bằng chứng cần chụp khi chạy AWS

- Toàn cảnh dashboard cho từng chế độ (`none`, `cpu`, `requests`) với mốc thời gian rõ ràng (`T0–T4`).
- CloudWatch → Alarms (các alarm `TargetTracking-...`).
- ECS → Service `group14-capstone-ui` → tab **Events**.
