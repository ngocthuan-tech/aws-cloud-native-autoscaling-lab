# ADR 0002 — Dữ liệu khi thay đổi số lượng task

- **Trạng thái** — Proposed, chờ A duyệt
- **Người đề xuất** — Hoàng Công Thọ, B · 23/12/2026
- **Liên quan** — [ADR 0001](0001-application-delivery.md) · [Báo cáo B](../report/b-app-container.md) · [Khảo sát ban đầu](https://github.com/ngocthuan-tech/aws-cloud-native-autoscaling-lab/blob/46b274ee16000a6a72d5ada6e5e0ef6ed8d98fe8/docs/adr/0002-data-store-draft.md)

## Quyết định đề xuất

Giữ UI ở chế độ giả lập cho ba lượt đo duyệt sản phẩm trên ECS. Giữ nguyên image, tài nguyên mỗi task và kịch bản tải giữa các lượt. Chỉ thay đổi chính sách scale. [Task UI hiện hành](../../infra/terraform/ecs-ui.tf) phù hợp phạm vi này vì không truyền endpoint backend. Không cần cấp thêm datastore cho phép đo đó.

Nếu phạm vi chuyển sang mua hàng nhiều replica, dùng backend chung cho dữ liệu thay đổi theo người dùng. Trước khi công nhận kết quả, phải xác nhận cùng một giỏ và đơn hàng qua các task khác nhau. Một phiên được định tuyến cố định về một task có thể che khuất lỗi mất dữ liệu khi task bị thay thế.

## So sánh phương án

| Phương án | Cách bố trí | Đánh đổi và phạm vi |
| --- | --- | --- |
| Giả lập tại UI | Dữ liệu mẫu và trạng thái mock trong từng tiến trình | Ít phụ thuộc, dễ lặp lại phép đo duyệt trang. Không bảo đảm giữ giỏ qua task |
| Kết hợp | UI gọi backend thật, Catalog dùng cùng bộ seed chỉ đọc, Cart dùng DynamoDB, Checkout dùng Redis, Orders dùng PostgreSQL | Phù hợp thử giao dịch khi danh mục cố định. Cần đồng bộ phiên bản seed và xác minh đơn hàng |
| Backend đầy đủ | Như phương án kết hợp, thêm MySQL/MariaDB chung cho Catalog và RabbitMQ nếu đo xử lý sự kiện | Hỗ trợ danh mục thay đổi và kiểm thử consumer. Cần quản lý thêm kết nối, secret, phục hồi và tải ở từng backend |

Ưu tiên phương án kết hợp cho đợt thử mua hàng đầu tiên. Chuyển sang danh mục chung khi có thao tác cập nhật sản phẩm. Bổ sung broker khi yêu cầu có xử lý bất đồng bộ. Việc chọn kho chung chưa bảo đảm xử lý đúng cập nhật đồng thời.

## Yêu cầu theo dịch vụ

Đối chiếu [mã upstream được ghim](https://github.com/aws-containers/retail-store-sample-app/tree/d7a380b843e0759e58754f74188ea18252a51415/src) với [manifest từng dịch vụ](../../app/services). Riêng Checkout dùng mã trong repo nhóm. Các biến dưới đây là yêu cầu cấu hình khi mở rộng, chưa phải xác nhận đã cấp tài nguyên AWS.

| Dịch vụ | Kết quả đọc mã | Cấu hình và điều kiện vận hành |
| --- | --- | --- |
| UI | `SessionIDUtil` dùng cookie `SESSIONID` và header `X-Session-ID`. `MockCartsService` và `MockCheckoutService` dùng HashMap riêng trong tiến trình | Cấu hình đủ `RETAIL_UI_ENDPOINTS_CARTS`, `RETAIL_UI_ENDPOINTS_CATALOG`, `RETAIL_UI_ENDPOINTS_CHECKOUT`, `RETAIL_UI_ENDPOINTS_ORDERS`. Kiểm tra request thực sự đến backend |
| Catalog | [repository.go](https://github.com/aws-containers/retail-store-sample-app/blob/d7a380b843e0759e58754f74188ea18252a51415/src/catalog/repository/repository.go) dùng SQLite trong bộ nhớ ở chế độ in-memory. Dữ liệu seed không đồng bộ thay đổi giữa task | Chỉ dùng seed cố định cho đọc. Khi có ghi, đặt `RETAIL_CATALOG_PERSISTENCE_PROVIDER=mysql` và `RETAIL_CATALOG_PERSISTENCE_ENDPOINT` trỏ kho chung |
| Cart | In-memory dùng HashMap. Khi bật tạo bảng, [DynamoDBCartService](https://github.com/aws-containers/retail-store-sample-app/blob/d7a380b843e0759e58754f74188ea18252a51415/src/cart/src/main/java/com/amazon/sample/carts/services/DynamoDBCartService.java#L77-L86) thử xóa rồi tạo lại bảng lúc khởi động | A tạo bảng trước. Đặt `RETAIL_CART_PERSISTENCE_PROVIDER=dynamodb` và `RETAIL_CART_PERSISTENCE_DYNAMODB_CREATE_TABLE=false`. Không cấp quyền xóa bảng cho task |
| Checkout | [Redis repository](../../app/src/checkout/src/checkout/repositories/RedisCheckoutRepository.ts) dùng GET, SET, DEL. SET không đặt TTL. [submit](../../app/src/checkout/src/checkout/checkout.service.ts#L103-L112) gọi tạo đơn rồi mới xóa checkout | Đặt `RETAIL_CHECKOUT_PERSISTENCE_PROVIDER=redis`, cấp `RETAIL_CHECKOUT_PERSISTENCE_REDIS_URL` và `RETAIL_CHECKOUT_ENDPOINTS_ORDERS`. Quy định cách dọn checkout bỏ dở và thử tình huống gửi lại |
| Orders | [H2 có scope runtime](https://github.com/aws-containers/retail-store-sample-app/blob/d7a380b843e0759e58754f74188ea18252a51415/src/orders/pom.xml#L158-L159). Persistence độc lập với messaging. Provider messaging trong bộ nhớ chỉ ghi log | Đề xuất `RETAIL_ORDERS_PERSISTENCE_PROVIDER=postgres`. Xác minh kết nối và migration thật vì cấu trúc thuộc tính PostgreSQL trong mã và YAML mẫu khác nhau. Chọn `RETAIL_ORDERS_MESSAGING_PROVIDER` riêng |

Khi dùng RabbitMQ, cấu hình đã khảo sát khai báo queue không bền và phát sự kiện sau khi commit dữ liệu. Đơn có thể tồn tại dù consumer chưa nhận sự kiện. Cần kiểm tra độc lập việc lưu đơn, giao thông điệp và xử lý lại.

## Nghiệm thu khi có môi trường giao dịch

Dùng dữ liệu giả, ghi phiên bản image, thời điểm, task xử lý và mã tương quan đã ẩn thông tin phiên. Xác định task từ log hoặc gọi riêng từng replica trong môi trường thử. Hai request qua ALB chưa đủ để chứng minh đã đổi task.

| Phép thử | Thao tác | Tiêu chí đạt |
| --- | --- | --- |
| Chia sẻ và cách ly | Thêm hai sản phẩm qua task 1, đọc cùng phiên qua task 2, kiểm tra thêm một phiên khác | Đúng mã, số lượng, đơn giá. Phiên khác không thấy giỏ này |
| Thay task | Tạo checkout, thay task ứng dụng, đọc lại bằng cùng định danh | Giỏ và checkout còn đúng. Đánh giá restart datastore ở lượt riêng |
| Tạo đơn | Gửi checkout và truy vấn lại đơn từ Orders | Mã hàng, giá, số lượng và tổng khớp dữ liệu đầu vào. Checkout đã được dọn sau thành công |
| Gửi lại và ghi đồng thời | Mô phỏng mất phản hồi sau khi tạo đơn, gửi lại, đồng thời thử hai cập nhật giỏ | Không tạo đơn trùng hoặc mất cập nhật ngoài quy tắc nghiệp vụ. Ghi nhận lỗi nếu chưa có cơ chế bảo đảm |

Trong lab cũ, B từng thấy item của đơn lệch so với sản phẩm mong đợi dù giao diện báo thành công. Lab đã dọn và chưa lưu đủ bằng chứng để tái kiểm tra. Đây là lý do ưu tiên đối chiếu từng dòng hàng. Các phép thử trong bảng chưa có kết quả nghiệm thu AWS.

A duyệt phạm vi, mạng, IAM và kho dữ liệu. B xác minh cấu hình cùng dữ liệu nghiệp vụ. C cung cấp phiên bản image và cấu hình giao nhận. D tách lỗi nội dung khỏi lỗi HTTP khi tổng hợp kết quả. Xem lại ADR khi đổi workload, thay provider hoặc bắt đầu đo nhiều dịch vụ cùng lúc.
