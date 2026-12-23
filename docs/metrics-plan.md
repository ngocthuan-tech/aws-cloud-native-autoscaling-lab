# Kế hoạch đo lường và giám sát autoscaling

## 1. Mục đích

Đo trải nghiệm người dùng, tải và trạng thái các service, thời gian phản ứng autoscaling. Kết quả local dùng để kiểm tra kịch bản; chỉ kết quả chạy vào ALB của nhóm mới dùng làm bằng chứng autoscaling trên AWS.

## 2. Chỉ số phía người dùng

| Chỉ số | Cách đo | Đơn vị | Ghi chú |
|---|---|---|---|
| Tổng request rate | k6 `http_reqs` theo thời lượng chạy | request/giây | Bao gồm mọi request đã gửi; không mặc định là request thành công |
| Successful request rate | Request trả status thuộc nhóm thành công chia cho thời lượng | request/giây | Báo riêng với tổng request rate |
| Latency p50 | k6 `http_req_duration`, median | ms | 50% request hoàn tất trong hoặc dưới giá trị này |
| Latency p95 | k6 `http_req_duration`, p(95) | ms | Đại diện độ trễ ở đuôi cao |
| Latency p99 | k6 `http_req_duration`, p(99) | ms | Cho biết nhóm request chậm nhất |
| Error rate | k6 `http_req_failed` và kiểm tra status | % | Ghi riêng timeout, HTTP 4xx và HTTP 5xx khi có thể |

Không dùng latency trung bình làm số liệu duy nhất. Ghi cả median, p95, p99 và điều kiện chạy.

## 3. Chỉ số phía hệ thống

| Chỉ số | Nguồn dự kiến | Đơn vị |
|---|---|---|
| CPU theo ECS service | CloudWatch / Container Insights | % |
| Memory theo ECS service | CloudWatch / Container Insights | % |
| Desired, running, pending task | ECS service và CloudWatch | task |
| Request count per target | ALB CloudWatch metrics | request |
| Target response time | ALB CloudWatch metrics | ms |
| Target 5xx | ALB CloudWatch metrics | response |
| Healthy / unhealthy target | ALB target group | target |

Tên metric, dimensions và chu kỳ lấy mẫu cần xác nhận với A theo hạ tầng thực tế.

## 4. Chỉ số autoscaling

Ghi thời điểm theo cùng múi giờ và đồng bộ đồng hồ:

- `T0`: bắt đầu tăng tải.
- `T1`: ECS bắt đầu thay đổi desired task count hoặc có sự kiện scale.
- `T2`: task mới qua health check và nhận được traffic.
- `T3`: bắt đầu giảm tải.
- `T4`: task count giảm về mức nền hoặc mức tối thiểu đã cấu hình.

Tính và báo cáo:

- Thời gian từ tăng tải đến yêu cầu scale: `T1 - T0`.
- Thời gian từ tăng tải đến task mới sẵn sàng: `T2 - T0`.
- Thời gian scale-in: `T4 - T3`.

Nếu không lấy được một mốc chính xác, ghi nguồn dữ liệu và cách ước lượng; không tự suy đoán.

## 5. Điều kiện phải ghi cho mỗi lần chạy

- Ngày giờ bắt đầu/kết thúc và múi giờ.
- Môi trường: local hay AWS; URL đích chỉ ghi ALB của nhóm khi được A cho phép.
- Phiên bản app/image, commit và kịch bản k6.
- Phiên bản k6 và máy chạy tải.
- Loại tải: smoke, step, spike hoặc soak.
- VU/stage/thời lượng/think time.
- Desired/min/max task, chính sách scaling và cooldown nếu đã được A xác nhận.
- Kết quả: request rate, error rate, p50/p95/p99, CPU, memory, task count, các mốc scale.
- Link tới summary JSON, ghi chú và ảnh dashboard.

## 6. Nguyên tắc chạy tải

- Local test chỉ dùng để kiểm tra kịch bản và lấy baseline local.
- Chỉ chạy load test AWS vào ALB của nhóm sau khi báo A và chốt khung giờ.
- A xác nhận cấu hình autoscaling, task limits, ngưỡng và quyền CloudWatch trước thí nghiệm.
- Ngưỡng lỗi dưới 1% là mục tiêu ban đầu trong kế hoạch; xác nhận với A trước khi dùng làm tiêu chí pass/fail chính thức.

## 7. Nhật ký thành viên D — Observability & Load test

### Ngày 29/10/2026 — Khởi tạo kế hoạch đo lường

- Tạo kế hoạch đo lường ban đầu và cấu trúc thư mục loadtest/, observability/.
- Xác định các nhóm chỉ số cần theo dõi: tải và latency phía người dùng, lỗi request, CPU/memory, số ECS task và thời gian scale.
- Bằng chứng trong Git: c4b3cfc (kế hoạch đo lường), c955164 (cấu trúc thư mục).

### Ngày 14/11/2026 — Kịch bản k6 và baseline local

- Bổ sung loadtest/scenarios/browse_load.js và loadtest/scenarios/main_flow.js.
- Ghi kết quả smoke test và tải duyệt sản phẩm trên Docker Desktop trong loadtest/results/.
- Lượt browse step ban đầu ghi nhận 1.214 HTTP requests, 0 lỗi, p95 58,24 ms và p99 75,91 ms; tải tối đa 10 VU.
- Kịch bản, kết quả local và kế hoạch metrics được nhập vào main qua PR #14 và PR #15.
- Giới hạn: các số liệu này kiểm tra luồng local, không chứng minh autoscaling hoặc hiệu năng AWS.

### Ngày 06/12/2026 — Xác nhận image và chạy lại browse load local

- Xác nhận image UI, Catalog, Cart, Checkout và Orders đều có tag 1.6.3 bằng docker inspect.
- Chạy browse_load.js với k6 v2.3.0 tới http://127.0.0.1:8888; tải 1 → 5 → 10 VU, thời lượng 2 phút 10,6 giây.
- Kết quả: 1.208 HTTP requests, throughput 9,2467 request/giây, 0 request lỗi, 2.416/2.416 checks đạt; p50 30,21 ms, p95 60,28 ms, p99 86,43 ms, tối đa 108,03 ms.
- Lưu summary JSON và báo cáo tại loadtest/results/local-browse-20261206-2351.json và loadtest/results/local-browse-20261206-2351.md.
- Commit 4a1e2f5 đã được push lên test/k6-smoke; trạng thái tạo/review PR chưa được xác nhận trong nhật ký này.
- Tag image đã được xác nhận; digest image chưa được ghi nhận.

### Ngày 20–21/12/2026 — Chuẩn bị observability, run sheet và kịch bản AWS (nhánh `obs/aws-experiment-prep`)

- Tạo mẫu CloudWatch dashboard tại `observability/cloudwatch-dashboard.json` và hướng dẫn import tại `observability/README.md` (bám theo tên tài nguyên trong `infra/terraform/`, giữ placeholder `<ALB_SUFFIX>`/`<TG_SUFFIX>` vì ALB đổi ARN mỗi khi bật/tắt `enable_runtime`; ghi chú rõ `containerInsights` đang đặt `"disabled"` trong `infra/terraform/ecs.tf`).
- Dọn định dạng Markdown và bổ sung tag `Retail Store v1.6.3` cho `loadtest/results/local-browse-20261206-2351.md`.
- Điền trước phần khung cố định của `loadtest/results/aws-experiment-run-sheet.md` (region `ap-southeast-1`, cluster/service/target group, thông số scaling mặc định cho `none`/`cpu`/`requests`, `k6 v2.3.0`, kịch bản `aws_step.js`).
- Bổ sung hai kịch bản k6 còn thiếu tại `loadtest/scenarios/aws_spike.js` và `loadtest/scenarios/aws_soak.js` (cùng quy ước `aws_step.js`, có `abortOnFail: false`).

### Ngày 23/12/2026 — Hoàn thành 5 lượt thí nghiệm AWS và bản nháp báo cáo D

- Nhóm đã chạy 5 lượt thí nghiệm autoscaling trên AWS ECS Fargate (`ap-southeast-1`, service `group14-capstone-ui`, image `1.6.3`, `k6 v2.4.0` chạy trong Fargate task) và 3 lượt calibration (`loadtest/results/calibration/`).
- Ngưỡng `requests` được A cập nhật trong `infra/terraform/autoscaling.tf` từ `1500` lên `9000` request/task/phút; đã đồng bộ lại `observability/cloudwatch-dashboard.json`, `observability/README.md` và `loadtest/results/aws-experiment-run-sheet.md`.
- Dữ liệu đã được gộp vào `loadtest/results/aws-summary.md`, `loadtest/report/data.js` (`index.html`), điền kín `loadtest/results/aws-experiment-run-sheet.md`, và tổng hợp trong `docs/report/d-observability-loadtest.md`.
- Kết quả nổi bật ở nhóm 120 VU: `requests-20261223-1419` có `T1−T0 = 336 s` và `T2−T0 = 431 s` (nhanh hơn `cpu-20261223-1334` lần lượt 23 s và 15 s); p95 k6 của `requests` là `304 ms` so với `704 ms` của `cpu`.

### Bằng chứng và giới hạn hiện tại

- Lượt chạy ngày 06/12 là baseline local trên Docker Desktop; 5 lượt ngày 23/12 là kết quả AWS thật (`loadtest/results/aws/`).
- `containerInsights` đang tắt trong `infra/terraform/ecs.tf`, nên số task được đối chiếu từ `tasks.csv` (sai số lấy mẫu ~10–15 s).
- Chưa quan sát được mốc scale-in `T4−T3` ở cả 3 lượt autoscaling (`cpu`, `requests`, `cpu-slowstart`).
- Lượt `cpu-slowstart-20261223-1519` thiếu mẫu `tasks.csv` ở phút `15:30`; chưa có ảnh chụp AWS Console/CloudWatch Alarms và chi phí thực tế từ AWS Billing.
- Chưa có số liệu build sau khi thêm Trivy, số liệu deploy thực tế (`elapsedSeconds`, `commitToHealthySeconds`) và số liệu diễn tập rollback từ C/A.

### Công việc tiếp theo của D

1. Chụp ảnh biểu đồ từ `loadtest/report/index.html` để chèn vào báo cáo và đồng bộ commit mới lên Git.
2. Phối hợp với A: xác nhận có chạy bổ sung đo scale-in (`T4−T3`) hay không, nhận ảnh CloudWatch/ECS Events và chi phí thực tế, hỗ trợ A cập nhật mục 3.2 & 5.2 trong `docs/report/a-ha-tang-autoscaling.md`.
3. Phối hợp với C/A: bổ sung thời gian build có Trivy, `commitToHealthySeconds` và thời gian rollback khi có lượt chạy/diễn tập thật.
