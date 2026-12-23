# B — Ứng dụng và container trong thí nghiệm autoscaling

**Nhóm 14 · Hoàng Công Thọ · 23/12/2026**
Cấu hình đối chiếu tại [main 20a5560](https://github.com/ngocthuan-tech/aws-cloud-native-autoscaling-lab/tree/20a5560).

## 1. Thí nghiệm đo thành phần nào?

Nhóm dùng AWS Retail Store Sample App để khảo sát cách một dịch vụ web đáp ứng khi tải tăng. Ở môi trường local, nhóm khảo sát năm dịch vụ và các kho dữ liệu phụ trợ. Trong thí nghiệm ECS Fargate, nhóm giới hạn đối tượng scale ở UI. ALB chuyển yêu cầu tới các task UI. Do cấu hình task không khai báo địa chỉ backend, UI dùng dữ liệu giả lập để hiển thị sản phẩm.

[Kịch bản k6](../../loadtest/scenarios/aws_step.js) yêu cầu `/catalog?page=1&size=6`, sau đó mở trang chi tiết nếu tìm được liên kết sản phẩm. Cả hai đường dẫn đều đi qua UI. Vì vậy, khi so sánh ba chế độ cố định một task, scale theo CPU và scale theo số request trên mỗi target, kết quả phản ánh khả năng phục vụ trang của UI. Chúng không đo năng lực ghi đơn hàng hay thông lượng của cơ sở dữ liệu. Cần đối chiếu số request chi tiết sản phẩm giữa các lượt vì trang danh mục trả 200 vẫn có thể thiếu liên kết.

## 2. Hợp đồng của năm container

Các dịch vụ dưới đây dùng HTTP ở cổng nội bộ 8080 theo cấu hình đã khảo sát. Trong Compose, trình duyệt truy cập UI qua cổng 8888 của máy chủ. Các tên dịch vụ và cổng dữ liệu trong [đặc tả local](../../app/SERVICES.md) chỉ áp dụng cho mạng Compose.

| Dịch vụ | Runtime | Đường dẫn kiểm tra sức khỏe | Vai trò và phụ thuộc khi chạy đủ backend |
| --- | --- | --- | --- |
| UI | Java 21 | `/actuator/health` | Hiển thị sản phẩm, điều phối Catalog, Cart, Checkout và Orders |
| Catalog | Go | `/health` | Đọc sản phẩm từ MariaDB qua provider MySQL. OpenSearch là tùy chọn |
| Cart | Java 21 | `/actuator/health` | Lưu giỏ hàng theo định danh qua DynamoDB |
| Checkout | Node.js, TypeScript | `/health` | Lưu bước thanh toán trong Redis và gọi Orders khi khách xác nhận |
| Orders | Java 21 | `/actuator/health` | Ghi đơn vào PostgreSQL. Có thể phát sự kiện qua RabbitMQ |

Xem [sơ đồ phụ thuộc](../diagrams/service-dependency.md). Khi triển khai thêm backend, A cần cấp địa chỉ nội bộ và quyền truy cập, B kiểm tra biến cấu hình theo [ADR 0002](../adr/0002-data-store.md), C ánh xạ image vào task definition. Bốn backend chưa có thông số CPU và bộ nhớ được kiểm chứng trên ECS.

## 3. Từ image đến task UI

| Thuộc tính | Giá trị trong Terraform |
| --- | --- |
| Image | `public.ecr.aws/aws-containers/retail-store-sample-ui:1.6.3` |
| Nền tảng | Fargate, Linux x86_64, mạng `awsvpc` |
| Mỗi task | 0,5 vCPU, 1.024 MiB RAM, TCP 8080 mặc định |
| Kiểm tra trong container | `curl -sf http://localhost:8080/actuator/health` mỗi 15 giây, timeout 5 giây, 3 lần thử, thời gian khởi động 60 giây |
| ALB | Kiểm tra `/actuator/health`, yêu cầu HTTP 200 |
| Nhật ký | CloudWatch Logs, nhóm `/ecs/<project>/ui`, giữ 7 ngày |

Nguồn cấu hình gồm [task UI](../../infra/terraform/ecs-ui.tf), [cổng](../../infra/terraform/security.tf) và [ALB](../../infra/terraform/alb.tf). Khi scale out, task mới cần khởi động JVM và vượt qua kiểm tra sức khỏe trước khi nhận tải. Vì vậy cần ghi riêng thời điểm tăng số task mong muốn và thời điểm target mới khỏe. [Lần thử tự phục hồi ngày 13/11](../evidence/2026-11-13-ui-self-healing.md) ghi nhận gián đoạn khoảng 59 giây khi dừng task duy nhất. Phép thử này đo việc thay thế task bị dừng, khác với thêm task khi các task cũ còn phục vụ.

## 4. Bằng chứng kiểm thử và giới hạn

| Bằng chứng | Kết quả | Phạm vi kết luận |
| --- | --- | --- |
| [k6 local ngày 06/12](../../loadtest/results/local-browse-20261206-2351.md) | 1 → 5 → 10 VU, 1.208 request, 0 lỗi HTTP, p95 60,28 ms | Duyệt sản phẩm trên Docker Desktop. Không dùng làm baseline AWS |
| [CI thử ngoại lệ UI của B](https://github.com/ngocthuan-tech/aws-cloud-native-autoscaling-lab/actions/runs/47502031213/job/145618035520) | Trivy ghi nhận CVE-2026-47890 và CVE-2026-47892 ở trạng thái `ignored` trên Spring WebFlux | Bước quét UI đạt sau miễn trừ. Dependency vẫn cần đánh giá nâng cấp |
| [CI main 20a5560](https://github.com/ngocthuan-tech/aws-cloud-native-autoscaling-lab/actions/runs/49968659882) | Cả năm job build đạt. Publish và deploy bị bỏ qua | Chưa chứng minh image do CI tạo đã chạy trên ECS |

[Manifest UI](../../app/services/ui.json) ghim mã upstream, còn [Checkout](../../app/services/checkout.json) dùng [mã trong repo](../../app/src/checkout). Chính sách đã merge dùng [danh sách Spring](../../ci/spring/.trivyignore) cho UI, Cart và Orders đến 31/01/2027 theo [PR #16](https://github.com/ngocthuan-tech/aws-cloud-native-autoscaling-lab/pull/16). Kết quả quét image CI không xác định thành phần của image công khai mà Terraform tham chiếu.

## 5. Điều kiện để mở rộng sang luồng mua hàng

Giả sử khách thêm sản phẩm qua task thứ nhất rồi mở giỏ qua task thứ hai. Với UI giả lập, mỗi tiến trình giữ một bản giỏ riêng. Dù trình duyệt gửi lại cùng mã phiên, task thứ hai có thể trả giỏ trống. HTTP 200 vẫn có thể đi kèm dữ liệu sai.

Muốn đánh giá luồng mua hàng khi scale, nhóm cần nối UI tới backend thật, dùng kho chung và đối chiếu mã sản phẩm, số lượng, đơn giá và mã đơn trước và sau khi thay task. [ADR 0002](../adr/0002-data-store.md) quy định cách kiểm tra. Trong phạm vi báo cáo hiện tại, chỉ dùng kết quả duyệt trang để so sánh chính sách UI. Số liệu AWS cần lấy từ các lượt chạy cùng cấu hình theo [quy trình thí nghiệm](../experiment-runbook.md).
