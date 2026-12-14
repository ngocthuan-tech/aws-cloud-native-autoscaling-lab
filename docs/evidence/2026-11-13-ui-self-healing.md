# Bằng chứng: triển khai ui lên ECS Fargate và thí nghiệm tự phục hồi (13/11/2026)

Người thực hiện: A. Region: `ap-southeast-1`. Code hạ tầng: PR #12 (`infra/alb-ui`), commit `c46ac06`. Giờ theo UTC+7.

## 1. Triển khai service ui

| Mục | Kết quả |
|---|---|
| Cấu hình | 1 task, 0,5 vCPU, 1 GB RAM, image `public.ecr.aws/aws-containers/retail-store-sample-ui:1.6.3` |
| Truy cập | Internet → ALB cổng 80 → task cổng 8080 (security group task chỉ nhận từ ALB) |
| Tạo service | 20:02 |
| Trang web phục vụ được | khoảng 20:06 |
| Trạng thái | Deployment thành công, target group 1 healthy |

`ui` chạy một mình, dùng dữ liệu giả lập có sẵn của ứng dụng vì chưa cấu hình địa chỉ các service catalog, cart, checkout, orders.

## 2. Thí nghiệm tự phục hồi (self-healing)

**Phương pháp:** script PowerShell gọi địa chỉ ALB mỗi 2 giây, ghi giờ và mã HTTP vào file CSV `docs/evidence/selfheal-20261113-*.csv`. Dừng thủ công task `1fe018ba982b438194008d654b4a708b` trên ECS console để giả lập task chết.

| Giai đoạn | Thời gian | Mã HTTP | Giải thích |
|---|---|---|---|
| Bình thường | đến 21:08:01 | 200 | Task cũ phục vụ |
| Gián đoạn pha 1 | 21:08:04 – 21:08:29 (~27 s) | 503 | Task cũ bị gỡ khỏi target group, ALB không còn đích khả dụng |
| Gián đoạn pha 2 | 21:08:31 – 21:08:58 (~28 s) | 502 | Task mới đã đăng ký nhưng ứng dụng Java chưa sẵn sàng nhận kết nối |
| Phục hồi | từ 21:09:00 | 200 | Task mới qua health check |

**Tổng thời gian gián đoạn (MTTR):** khoảng 59 giây, sai số ±2 giây do chu kỳ đo.

## 3. Kết luận

- ECS service scheduler tự phát hiện số task chạy thấp hơn desired count và tạo task thay thế, không cần người can thiệp. Đây là cơ chế *reconciliation loop*: hệ thống liên tục đưa trạng thái thực về trạng thái mong muốn.
- Với 1 task, hệ thống tự phục hồi nhưng vẫn gián đoạn khoảng 1 phút: một task là *single point of failure*.
- Pha 502 kéo dài ~28 giây phản ánh thời gian khởi động JVM. Thời gian này cũng cộng thẳng vào độ trễ scale out khi autoscaling (task mới phải khởi động xong mới nhận tải).
- Hướng cải thiện: chạy tối thiểu 2 task trên 2 Availability Zone (`ui_min_tasks = 2`). Khi một task chết, ALB chuyển hết lưu lượng sang task còn lại nên người dùng gần như không thấy gián đoạn; đánh đổi là chi phí gấp đôi lúc tải thấp.

## 4. Giới hạn

- Đo bằng một máy client, chu kỳ 2 giây.
- Chỉ thử với service `ui`, không có tải người dùng trong lúc thử.
- Hạ tầng đã tắt sau thí nghiệm (`terraform apply` với `enable_runtime = false`).

## 5. Tệp đi kèm

- `selfheal-20261113-*.csv`: dữ liệu thô từng lần gọi (giờ, mã HTTP).
- `images/` (nếu có): ảnh trang web qua ALB, bảng Tasks lúc task cũ Deactivating / task mới Pending, terminal 200 → 503 → 502 → 200.
