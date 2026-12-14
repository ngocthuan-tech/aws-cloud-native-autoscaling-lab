# Runbook: thí nghiệm autoscaling và demo (vai A)

Tài liệu này hướng dẫn chạy toàn bộ thí nghiệm so sánh autoscaling của service `ui` trên ECS Fargate và cách demo trước hội đồng. Mọi lệnh chạy trong **PowerShell trên Windows**, đứng ở **thư mục gốc của repo**.

## 1. Thành phần

| Tệp | Vai trò |
|---|---|
| `infra/terraform/autoscaling.tf` | Application Auto Scaling cho `ui`: biến `ui_scaling_mode` = `none` / `cpu` / `requests`, min 1, max 4 |
| `loadtest/scenarios/aws_step.js` | Kịch bản k6 bậc thang: 1 phút nền 5 VU → 2 phút tăng lên đỉnh → giữ đỉnh → 1 phút giảm |
| `scripts/experiment/run-experiment.ps1` | Chạy trọn một lượt: apply → về 1 task → ghi trạng thái task → k6 → chờ scale-in → lấy sự kiện ECS + CloudWatch |
| `scripts/experiment/build-report.ps1` | Gộp mọi lượt thành `loadtest/results/aws-summary.md` và dữ liệu biểu đồ |
| `loadtest/report/index.html` | Trang biểu đồ (mở bằng trình duyệt) |
| `scripts/experiment/watch-scaling.ps1` | Màn hình theo dõi số task, CPU, sự kiện ECS theo thời gian thực |
| `scripts/experiment/demo.ps1` | Kịch bản demo trước hội đồng |
| `scripts/experiment/stop-runtime.ps1` | Tắt phần tính tiền theo giờ (`enable_runtime=false`) |

## 2. Chuẩn bị (một lần)

```powershell
terraform version      # cần >= 1.10
aws --version          # AWS CLI v2
k6 version             # nếu thiếu: winget install k6 --source winget
aws sts get-caller-identity   # phải ra tài khoản nhóm, user a-admin
Set-ExecutionPolicy -Scope Process Bypass   # cho phép chạy script trong cửa sổ hiện tại
cd infra/terraform; terraform init; cd ../..
```

Nếu dùng AWS CLI profile riêng, thêm `-AwsProfile <tên>` vào mọi script.

## 3. Chạy thí nghiệm (khoảng 1,5 giờ, chi phí ước tính dưới 1 USD)

Chạy lần lượt, **không đổi thứ tự**. Mỗi lệnh `terraform apply` sẽ dừng hỏi, gõ `yes` để đồng ý tạo tài nguyên tính phí.

```powershell
.\scripts\experiment\run-experiment.ps1 -Mode none       # ~15 phút: baseline 1 task cố định
.\scripts\experiment\run-experiment.ps1 -Mode cpu        # ~30 phút: gồm chờ scale-in
.\scripts\experiment\run-experiment.ps1 -Mode requests   # ~30 phút
.\scripts\experiment\stop-runtime.ps1                    # BẮT BUỘC: tắt ALB + ECS service
```

Sau mỗi lượt, số liệu nằm ở `loadtest/results/aws/<mode>-<ngày-giờ>/`:

| Tệp | Nội dung |
|---|---|
| `meta.json` | Điều kiện chạy: thời điểm T0/T3, image, commit, cấu hình scaling, phiên bản k6 |
| `k6-summary.json` | Kết quả k6: số request, p50/p95/p99, tỉ lệ lỗi |
| `tasks.csv` | Desired/running/pending task và số target healthy, lấy mẫu ~10–15 giây |
| `ecs-events.json` | Sự kiện ECS (scale out/in, task mới) trong thời gian chạy |
| `cloudwatch.json` | CPU, memory của service; RequestCount, RequestCountPerTarget, p95 TargetResponseTime, 5xx của ALB (chu kỳ 1 phút) |

**Nếu lượt `cpu` không scale out** (CPU giữ đỉnh dưới 50 %): máy tạo tải chưa đủ mạnh. Chạy lại với tải cao hơn, ví dụ `-Mode cpu -PeakVus 80`, và dùng **cùng** `-PeakVus` cho cả ba lượt để so sánh công bằng.

**Nếu đứt mạng giữa chừng:** chạy `stop-runtime.ps1` trước, xoá thư mục kết quả của lượt hỏng, rồi chạy lại lượt đó.

## 4. Xem kết quả

```powershell
.\scripts\experiment\build-report.ps1        # (script chạy tự động sau mỗi lượt)
start loadtest\results\aws-summary.md
start loadtest\report\index.html
```

📸 Chụp cho báo cáo: 3 biểu đồ trong `index.html`, cửa sổ `watch-scaling` lúc đang có 3–4 task, tab **Events** của service trên ECS console, alarm của target tracking trong **CloudWatch → Alarms**.

## 5. Đưa kết quả lên Git

```powershell
git checkout -b exp/aws-results
git add loadtest/results/aws loadtest/results/aws-summary.md loadtest/report/data.js
git commit -m "test: add AWS autoscaling experiment results"
git push -u origin exp/aws-results
```

Tạo PR rồi merge. Thư mục kết quả không chứa bí mật: ALB đã bị xoá sau buổi chạy, không có access key.

## 6. Demo trước hội đồng

Xem kịch bản chi tiết ở `docs/report/demo-va-phan-bien.md`. Lệnh chính:

```powershell
.\scripts\experiment\demo.ps1               # bật chế độ cpu nếu chưa bật, mở cửa sổ theo dõi + trang web, Enter để tạo tải
.\scripts\experiment\stop-runtime.ps1       # sau buổi bảo vệ
```

Bật hạ tầng **trước giờ bảo vệ ít nhất 15 phút** (tạo ALB mất 3–5 phút, Java khởi động khoảng 1 phút).

## 7. Lưu ý an toàn chi phí

- Không bao giờ để runtime bật qua đêm. Kiểm tra: `terraform output alb_url` phải là `null`.
- `stop-runtime.ps1` chỉ xoá ALB, ECS service và autoscaling. VPC, ECR, ECS cluster, IAM được giữ lại vì không tính phí theo giờ (không có NAT Gateway).
- Mỗi giờ runtime với tối đa 4 task: khoảng 0,02 USD ALB + 0,03 USD/task Fargate (0,5 vCPU, 1 GB) + LCU theo lưu lượng.
