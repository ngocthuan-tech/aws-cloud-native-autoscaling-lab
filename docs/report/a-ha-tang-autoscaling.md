# Phần A: Hạ tầng AWS và cơ chế autoscaling

> Bản nháp chương báo cáo do A phụ trách. Các ô **[điền sau thí nghiệm]** lấy từ `loadtest/results/aws-summary.md` sau khi chạy `scripts/experiment/run-experiment.ps1`. Không điền số khi chưa đo.

## 1. Mục tiêu

Phần này trả lời ba câu hỏi:

1. Hạ tầng nào đủ để chạy một hệ microservices cloud-native trên AWS mà nhóm 4 người dựng lại được bằng một lệnh, với chi phí nằm trong 200 USD credit?
2. Khi tải tăng, hệ thống tự mở rộng (scale out) nhanh đến mức nào, và tự thu hẹp (scale in) ra sao khi tải giảm?
3. Đo tải theo **CPU** hay theo **số request trên mỗi task** thì cho kết quả tốt hơn với một service Java như `ui`?

## 2. Kiến trúc hạ tầng

```text
Người dùng / k6
      │ HTTP :80
      ▼
Application Load Balancer (2 public subnet, 2 AZ)
      │ chỉ chuyển tiếp tới SG của task, cổng 8080
      ▼
ECS service "ui" trên Fargate  ── task 1 … task N (N = 1..4)
      │                                 ▲
      │ CPU, RequestCountPerTarget      │ thay đổi desired count
      ▼                                 │
CloudWatch metrics ──► CloudWatch alarm ──► Application Auto Scaling (target tracking)
```

| Thành phần | Lựa chọn | Lý do |
|---|---|---|
| Điều phối container | ECS trên Fargate | Không quản lý máy chủ; autoscaling ở mức task có sẵn; EKS tốn thêm ~0,10 USD/giờ cho control plane và cần thêm Cluster Autoscaler hoặc Karpenter để scale node |
| Mạng | VPC 10.0.0.0/16, 2 public + 2 private subnet trên 2 AZ, **không NAT Gateway** | NAT tốn ~45 USD/tháng; task chạy ở public subnet có IP công khai để kéo image, nhưng security group chỉ nhận lưu lượng từ ALB |
| Cân bằng tải | ALB, target type `ip`, health check `/actuator/health` | Bắt buộc với Fargate (awsvpc); health check của Spring Boot phản ánh đúng trạng thái ứng dụng |
| Hạ tầng dưới dạng code | Terraform, state trên S3 có lockfile, biến `enable_runtime` | Dựng lại toàn bộ bằng một lệnh; tắt phần tính tiền theo giờ sau mỗi buổi làm |
| Phân quyền | IAM group `group14-admins` / `group14-devs`, chính sách Guardrails, OIDC cho GitHub Actions | Quyền tối thiểu; không ai ngoài A có quyền tạo/xoá hạ tầng; CI không lưu access key cố định |
| Triển khai an toàn | Deployment circuit breaker + rollback, rolling 100 %/200 % | Bản lỗi tự quay về revision khoẻ gần nhất |

## 3. Cơ chế autoscaling

### 3.1. Target tracking

Application Auto Scaling với chính sách **target tracking** hoạt động như một bộ điều khiển phản hồi: chọn một chỉ số và một giá trị mục tiêu, AWS tự tạo hai CloudWatch alarm:

- **Alarm tăng:** chỉ số vượt mục tiêu trong 3 điểm dữ liệu 1 phút liên tiếp → tăng desired count theo tỉ lệ `giá trị hiện tại / mục tiêu`.
- **Alarm giảm:** chỉ số thấp hơn mục tiêu khoảng 10 % trong 15 điểm dữ liệu liên tiếp → giảm dần desired count.

Thiết kế bất đối xứng (tăng nhanh, giảm chậm) là có chủ đích: thiếu năng lực thì người dùng bị lỗi ngay, còn thừa năng lực vài phút chỉ tốn thêm một ít tiền.

### 3.2. Ba cấu hình được so sánh

| Chế độ | Chỉ số | Mục tiêu | min / max | Cooldown out / in |
|---|---|---|---|---|
| `none` (baseline) | – | – | 1 / 1 | – |
| `cpu` | `ECSServiceAverageCPUUtilization` | 50 % | 1 / 4 | 60 s / 120 s |
| `requests` | `ALBRequestCountPerTarget` | 1 500 request/task/phút | 1 / 4 | 60 s / 120 s |

- **Mục tiêu CPU 50 %:** chừa khoảng trống cho đỉnh tải trong lúc chờ task mới khởi động (~60 giây với JVM, xem mục 5).
- **max = 4:** chặn chi phí. Nếu tải vượt năng lực 4 task, hệ thống trả lỗi thay vì mở rộng vô hạn; đây là giới hạn có chủ đích.
- **Cooldown scale-in 120 s:** rút ngắn để kịp quan sát trong buổi thí nghiệm. Môi trường thật thường đặt 300 s trở lên để tránh dao động.
- `desired_count` của ECS service được Terraform bỏ qua (`ignore_changes`) để autoscaling sở hữu số task, tránh việc mỗi lần `terraform apply` kéo số task về 1.

Mã nguồn: `infra/terraform/autoscaling.tf`.

## 4. Phương pháp thí nghiệm

| Hạng mục | Thiết lập |
|---|---|
| Tải | k6, kịch bản `loadtest/scenarios/aws_step.js`: 1 phút 5 VU → 2 phút tăng lên **[điền: số VU]** VU → giữ **[điền: 6]** phút → 1 phút giảm; mỗi vòng xem danh mục rồi xem 1 sản phẩm, nghỉ 0,5 s |
| Máy tạo tải | 1 máy Windows, mạng gia đình, tạo tải từ Việt Nam tới `ap-southeast-1` |
| Trạng thái ban đầu | Mỗi lượt bắt đầu từ 1 task healthy, trang web trả HTTP 200 ổn định |
| Thu thập | k6 summary; trạng thái task lấy mẫu 10–15 s; sự kiện ECS; CloudWatch chu kỳ 1 phút |
| Mốc thời gian | T0 tăng tải, T1 ECS tăng desired, T2 task mới healthy, T3 giảm tải, T4 về 1 task (định nghĩa trong `docs/metrics-plan.md`) |

Toàn bộ quy trình tự động bằng `scripts/experiment/run-experiment.ps1` để ba lượt chạy cùng điều kiện, và để người khác chạy lại được.

## 5. Kết quả

### 5.1. Tự phục hồi (13/11/2026)

Dừng task duy nhất của `ui`: ECS tự tạo task thay thế; người dùng gián đoạn **~59 giây** (27 s lỗi 503 do không còn target, 28 s lỗi 502 do JVM chưa sẵn sàng). Chi tiết: `docs/evidence/2026-11-13-ui-self-healing.md`.

### 5.2. So sánh ba chế độ autoscaling

**[điền sau thí nghiệm: dán 3 bảng từ `loadtest/results/aws-summary.md`]**

**[điền: Hình – số task theo thời gian; Hình – CPU theo thời gian; Hình – p95 và tỉ lệ lỗi, chụp từ `loadtest/report/index.html`]**

## 6. Phân tích

> Viết sau khi có số. Các câu hỏi cần trả lời bằng số liệu, không bằng suy đoán:

1. Baseline 1 task chịu được bao nhiêu request/s trước khi p95 và tỉ lệ lỗi tăng vọt? Đó là năng lực của một task.
2. Chế độ `cpu`: T1−T0 và T2−T0 là bao nhiêu? Trong khoảng T0→T2, p95 có tăng không? Khoảng này gồm ~3 phút chờ alarm + thời gian kéo image và khởi động JVM.
3. Chế độ `requests`: phản ứng sớm hơn hay muộn hơn `cpu`? Request đến ALB ngay khi tải tăng, còn CPU phải chờ ứng dụng xử lý và CloudWatch tổng hợp. Nhưng request/task chỉ đúng khi mọi request tốn tài nguyên như nhau.
4. Scale-in (T4−T3) mất bao lâu, có gây lỗi không (task bị gỡ phải được ALB drain trong 30 s `deregistration_delay`)?
5. Chi phí: số task-phút của mỗi chế độ so với việc luôn chạy 4 task.

## 7. Hạn chế và hướng phát triển

- Chỉ `ui` chạy trên ECS, dùng dữ liệu giả lập; chưa đưa catalog, cart, checkout, orders và kho dữ liệu riêng của từng service lên AWS.
- Mỗi chế độ chạy 1 lượt, 1 máy tạo tải; cần lặp lại nhiều lượt và tạo tải từ trong AWS để loại nhiễu mạng.
- Hướng phát triển: tối thiểu 2 task trên 2 AZ; scheduled scaling cho giờ cao điểm biết trước; step scaling hoặc predictive scaling; VPC endpoint cho ECR/CloudWatch để bỏ IP công khai của task; Container Insights để theo dõi chi tiết theo task.
