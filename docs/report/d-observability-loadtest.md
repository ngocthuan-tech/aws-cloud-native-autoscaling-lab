# Phần D – Giám sát và kiểm thử tải

## 1. Mục tiêu và phạm vi

Phần này trình bày cách nhóm đo trải nghiệm người dùng, theo dõi tài nguyên và ghi nhận phản ứng autoscaling của service `ui` trên ECS Fargate. Kịch bản local kiểm tra luồng mua hàng và tải duyệt sản phẩm. Thí nghiệm AWS dùng tải duyệt chỉ đọc qua ALB của nhóm.

Các service nghiệp vụ còn lại chưa được triển khai đầy đủ trên ECS trong phạm vi thí nghiệm này. UI trên AWS dùng dữ liệu giả lập, vì vậy kết quả phản ánh năng lực của UI và đường đi qua ALB.

## 2. Phương pháp đo

Grafana k6 gửi request và ghi số lượng request, tỉ lệ lỗi, độ trễ p50, p95 và p99. `http_reqs` cho tổng lưu lượng, `http_req_failed` phản ánh lỗi HTTP theo cách phân loại của k6. Các check kiểm tra nội dung trang danh mục và chi tiết sản phẩm.

CloudWatch cung cấp CPU, memory và chỉ số ALB. Trạng thái desired, running, pending và số target healthy được ghi từ ECS và ALB theo chu kỳ khoảng 10–15 giây. Dữ liệu CloudWatch trong báo cáo có chu kỳ một phút. Container Insights được cấu hình tắt trong Terraform, nên số task được đối chiếu qua `tasks.csv`.

Các mốc được định nghĩa trong `docs/metrics-plan.md`. T0 là lúc bắt đầu tăng tải, T1 là lúc desired count tăng, T2 là lúc task mới healthy trên ALB, T3 là lúc bắt đầu giảm tải và T4 là lúc desired count trở về 1. Thời gian phản ứng là T1−T0, thời gian sẵn sàng là T2−T0 và thời gian thu hẹp là T4−T3.

## 3. Thiết kế thí nghiệm

Nhóm so sánh ba chế độ trên `ui` trong `ap-southeast-1`.

| Chế độ | Mục tiêu | Min/max task |
|---|---|---|
| `none` | Cố định một task | 1/1 |
| `cpu` | CPU trung bình 50% | 1/4 |
| `requests` | 9.000 request/task/phút, được A xác nhận | 1/4 |

Hai chính sách target tracking có cooldown scale-out 60 giây và scale-in 120 giây. Kịch bản `aws_step.js` tăng tải theo bậc. Máy tạo tải là Fargate trong cùng region. Lượt CPU có slow start 120 giây được ghi riêng vì điều kiện tải và máy tạo tải thay đổi.

Điều kiện và dữ liệu từng lượt nằm trong `loadtest/results/aws/`. Bảng tổng hợp lấy từ `loadtest/results/aws-summary.md`.

## 4. Kết quả

### 4.1. Trải nghiệm người dùng

| Lượt | VU đỉnh | Request/s | Lỗi k6 | p50 (ms) | p95 (ms) | p99 (ms) |
|---|---:|---:|---:|---:|---:|---:|
| `none-20261223-1453` | 120 | 328,4 | 0% | 12 | 99 | 196 |
| `cpu-20261223-1334` | 120 | 208,4 | 0% | 111 | 704 | 1.678 |
| `requests-20261223-1419` | 120 | 271,4 | 0% | 11 | 304 | 1.696 |
| `none-20261223-1538` | 240 | 263,2 | 0% | 494 | 1.108 | 1.403 |
| `cpu-slowstart-20261223-1519` | 240 | 416 | 0% | 99 | 813 | 1.401 |

Ở nhóm lượt 120 VU, chế độ request có p95 304 ms, thấp hơn 704 ms của CPU. Tuy nhiên p99 lần lượt là 1.696 và 1.678 ms. Lượt cố định một task đạt p95 99 ms trong cùng mức VU. Các số liệu này là kết quả từng lượt và chưa đủ để xếp hạng ổn định các chính sách.

*Ghi chú về tỉ lệ lỗi:* `aws-summary.md` làm tròn tỉ lệ lỗi k6 về `0%`. Trên dữ liệu thô, `none-20261223-1538` có `failRate` khoảng `3,96×10⁻⁶` trong `data.js`, và CloudWatch ghi nhận `1` lỗi 5xx phía ALB ở `cpu-20261223-1334`, `1` ở `requests-20261223-1419`, `2` ở `cpu-slowstart-20261223-1519` (riêng lượt này thiếu mẫu `tasks.csv` tại phút `15:30`).

### 4.2. Phản ứng autoscaling

| Lượt | Task tối đa | T1−T0 (giây) | T2−T0 (giây) | T4−T3 |
|---|---:|---:|---:|---|
| CPU, 120 VU | 4 | 359 | 446 | Chưa quan sát |
| Request, 120 VU | 4 | 336 | 431 | Chưa quan sát |
| CPU và slow start, 240 VU | 4 | 382 | 457 | Chưa quan sát |

Ở hai lượt 120 VU, chính sách request ghi nhận thay đổi desired sớm hơn 23 giây và task mới healthy sớm hơn 15 giây so với CPU. Sai số lấy mẫu trạng thái task khoảng 10–15 giây. Chưa có mốc T4 trong các lượt này nên chưa tính được thời gian scale-in.

Các lượt autoscaling có lúc p95 tại ALB tăng khi task mới bắt đầu healthy. Chỉ số k6 và ALB được tổng hợp theo cửa sổ khác nhau, do đó cần đối chiếu biểu đồ theo thời gian khi phân tích giai đoạn chuyển tiếp.

## 5. Giới hạn và hướng cải thiện

- Mỗi chế độ trong bảng có một lượt đo. Cần lặp lại cùng điều kiện để đánh giá độ biến thiên.
- Nhóm tải 240 VU có thay đổi máy tạo tải và slow start. Chưa thể quy toàn bộ chênh lệch cho slow start.
- Chưa quan sát được scale-in trong cửa sổ ghi nhận. Lần đo tiếp theo cần theo dõi lâu hơn sau khi giảm tải.
- Chỉ UI được thử trên AWS. Cần triển khai các service còn lại và dữ liệu dùng chung để đánh giá luồng nghiệp vụ đầy đủ.
- Nên bổ sung thời gian chạy thực tế, chi phí và ảnh CloudWatch vào báo cáo chung khi có bằng chứng đã xác nhận.

## 6. Bằng chứng

- [Bảng tổng hợp AWS](../../loadtest/results/aws-summary.md)
- [Dữ liệu từng lượt](../../loadtest/results/aws/)
- [Kế hoạch đo](../metrics-plan.md)
- [Dashboard CloudWatch](../../observability/cloudwatch-dashboard.json)
- [Biểu đồ kết quả](../../loadtest/report/index.html)
