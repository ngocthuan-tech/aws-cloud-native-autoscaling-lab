# Đặc tả container ECS cho năm dịch vụ

**B · 23/12/2026 · Đối chiếu main `20a5560`**
Chỉ UI có [task definition](../infra/terraform/ecs-ui.tf) trong phạm vi thí nghiệm. Bốn dòng backend là yêu cầu tích hợp dựa trên [khảo sát Compose](SERVICES.md). Tất cả dùng TCP 8080 trong container. Không cấu hình cổng host 8888 của Compose cho ALB.

| Container | Nguồn build của CI | HTTP GET kiểm tra | Kết nối cần có |
| --- | --- | --- | --- |
| ui | [upstream](services/ui.json) | `/actuator/health` | ALB đến UI. Để trống các endpoint khi đo UI giả lập |
| catalog | [upstream](services/catalog.json) | `/health` | Dữ liệu seed chỉ đọc hoặc MySQL/MariaDB 3306. Chỉ nối OpenSearch khi bật tìm kiếm |
| cart | [upstream](services/cart.json) | `/actuator/health` | DynamoDB bằng task role. Tạo bảng trước và tắt tạo bảng khi khởi động |
| checkout | [local](src/checkout/Dockerfile) | `/health` | Redis dùng chung và endpoint Orders nội bộ |
| orders | [upstream](services/orders.json) | `/actuator/health` | PostgreSQL 5432. Chỉ cần RabbitMQ khi chọn provider đó |

## Khi chạy thí nghiệm UI

Terraform tham chiếu image công khai 1.6.3. Ghi task revision và image digest thực tế trước mỗi lượt để đối chiếu với [cấu hình dự kiến](../docs/report/b-app-container.md). Kiểm tra target trả 200 và trang danh mục có liên kết mở được trang sản phẩm. Ghi riêng thời điểm task chuyển sang RUNNING và khi ALB báo healthy. Dùng cùng cấu hình mỗi task và cùng kịch bản cho cả ba chính sách.

## Khi bổ sung backend

1. A cấp DNS nội bộ, quyền tối thiểu và secret qua cơ chế quản lý bí mật. Giữ backend trong mạng nội bộ. Không sao chép tên máy Compose hoặc khóa AWS local sang ECS.
2. B và C đối chiếu [biến môi trường theo provider](../docs/adr/0002-data-store.md). Với UI, kiểm tra bốn biến `RETAIL_UI_ENDPOINTS_*` bằng log nhận yêu cầu ở backend để phát hiện trường hợp còn chạy mock.
3. Xác nhận tài nguyên cho mỗi backend bằng đo tải trước khi áp dụng. Nếu dùng lệnh health trong container, kiểm tra image có công cụ tương ứng. Các đường dẫn trên chưa chứng minh mọi kết nối dữ liệu đều hoạt động.
4. Chạy phép thử đổi replica và đối chiếu từng dòng đơn trong ADR 0002. Ghi phiên bản, task nguồn/đích, mã hàng, số lượng, đơn giá, tổng dòng và kết quả sau khi thay task. Chỉ dùng dữ liệu giả.

## Bằng chứng local đã lưu

| Kịch bản | Request | Kiểm tra đạt | Giới hạn |
| --- | ---: | ---: | --- |
| [Giỏ hàng](../loadtest/results/local-cart-smoke.json) | 6 | 7/7 | Có sản phẩm trong giỏ trên giao diện |
| [Checkout](../loadtest/results/local-checkout-smoke.json) | 10 | 12/12 | [Kịch bản](../loadtest/scenarios/main_flow.js) kiểm tra HTTP 200 và chữ “Order placed”, chưa đọc lại đơn từ Orders |

Cả hai file ghi tỉ lệ lỗi HTTP bằng 0. Kết quả này không xác nhận đơn giá đã được lưu hoặc giỏ được chia sẻ giữa các task.
