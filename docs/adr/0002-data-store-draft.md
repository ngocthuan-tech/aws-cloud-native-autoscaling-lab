# ADR 0002 — Lựa chọn datastore phục vụ autoscaling

- **Trạng thái:** Proposed — đang khảo sát, chưa chốt phương án.
- **Người phụ trách:** B — App & Container.
- **Ngày cập nhật:** 19/11/2026.
- **Phạm vi:** UI, Catalog, Cart, Checkout, Orders.
- **Source:** https://github.com/aws-containers/retail-store-sample-app
- **Commit khảo sát:** `d7a380b843e0759e58754f74188ea18252a51415`.
- **Compose release đã khảo sát trước đây:** `v1.6.3`.
- **Repo nhóm:** https://github.com/ngocthuan-tech/aws-cloud-native-autoscaling-lab
- **ADR liên quan:** [0001 — Application delivery](0001-application-delivery.md).

## 1. Bối cảnh

Nhóm dự kiến triển khai ứng dụng Retail Store trên ECS Fargate và đánh giá autoscaling.

Khi số lượng task thay đổi, các request của cùng một người dùng có thể được xử lý bởi những replica khác nhau. Dữ liệu giỏ hàng, checkout và đơn hàng cần được quản lý để tránh mất hoặc không nhất quán khi chuyển replica hay thay thế task.

ADR này đánh giá ba hướng: in-memory, hybrid và backend dùng chung cho các service có dữ liệu. Phương án cụ thể chưa được chốt.

Theo ADR 0001, A phụ trách bootstrap hạ tầng, mạng, datastore và IAM; C phụ trách đưa image lên các service đã được cấu hình. B cần cung cấp yêu cầu ứng dụng và bằng chứng để A quyết định.

## 2. Nguồn và giới hạn bằng chứng

### 2.1. Đọc source ngày 19/11/2026

Đã xác nhận:

- `git rev-parse HEAD` khớp commit khảo sát.
- `git status --short` chỉ hiển thị `?? docker-compose.yaml`; không hiển thị thay đổi ở source được Git theo dõi.
- Đã đọc các file cấu hình và implementation của Cart, Checkout và phần persistence/messaging chính của Orders.
- Đã xác nhận file Compose release local đặt `RETAIL_CART_PERSISTENCE_DYNAMODB_CREATE_TABLE=true`.

Đường dẫn source trong tài liệu này được tính từ thư mục gốc repo upstream, tại commit nêu trên.

### 2.2. Quan sát local trước đây

Ngày 13/11/2026, source, Dockerfile và cấu hình Compose local đã được đối chiếu. Một số thử nghiệm riêng đã quan sát dữ liệu giữa hai replica và sau khi restart ứng dụng.

Lab và các file kết quả đã được dọn bỏ. Nội dung quan sát còn trong cuộc trò chuyện hỗ trợ; chưa có bộ bằng chứng thực nghiệm được lưu trong repo nhóm. Không coi các quan sát này là kết quả có thể tái kiểm tra độc lập từ repo.

Các quan sát trước đây gồm:

- Cart, Checkout và Orders ở chế độ in-memory không chia sẻ state giữa các replica thử nghiệm và mất state sau khi restart ứng dụng.
- Checkout dùng Redis và Orders dùng PostgreSQL đã chia sẻ dữ liệu trong các tình huống local được thử; dữ liệu còn sau restart ứng dụng.
- Cart bật tạo bảng đã làm mất dữ liệu khi khởi động lại hoặc khởi động replica khác. Khi bảng đã tồn tại và tắt cờ này, phép thử local đã giữ và chia sẻ được dữ liệu.
- Luồng UI với backend thật đã tạo đơn và xóa giỏ hàng, nhưng từng quan sát dữ liệu item của đơn không khớp sản phẩm/đơn giá mong đợi. Chưa xác định nguyên nhân.

Đây không phải bằng chứng kiểm thử AWS, tải đồng thời, restart database hoặc phục hồi broker.

### 2.3. Nguyên tắc diễn giải

Phải phân biệt:

- Restart ứng dụng với restart datastore.
- Chia sẻ dữ liệu với lưu trữ bền vững.
- Health thành công với dữ liệu nghiệp vụ đúng.
- Đọc source với kết quả thực nghiệm.
- Hai replica đọc chung dữ liệu với xử lý đúng các cập nhật đồng thời.
- Lưu đơn hàng với phát và xử lý thông điệp.

## 3. Hiện trạng và kết quả đọc source

### 3.1. Cart

**Các file đã đọc:**

- `src/cart/src/main/resources/application.yml`
- `src/cart/src/main/java/com/amazon/sample/carts/config/DynamoDBProperties.java`
- `src/cart/src/main/java/com/amazon/sample/carts/config/DynamoDBConfiguration.java`
- `src/cart/src/main/java/com/amazon/sample/carts/config/InMemoryConfiguration.java`
- `src/cart/src/main/java/com/amazon/sample/carts/services/DynamoDBCartService.java`
- `src/cart/src/main/java/com/amazon/sample/carts/services/InMemoryCartService.java`

#### Provider và cấu hình

- Provider mặc định là `in-memory`.
- Cấu hình DynamoDB mặc định có `create-table: false`, `table-name: Items`.
- `DynamoDBConfiguration` được chọn khi provider bằng `dynamodb`.
- Cờ tạo bảng và tên bảng được truyền từ `DynamoDBProperties` vào constructor của `DynamoDBCartService`.
- Khi có endpoint tùy chỉnh, code đặt endpoint override và region `US_WEST_2`. Cần kiểm tra cấu hình region/endpoint khi chuyển sang AWS Singapore.

#### In-memory

Mỗi `InMemoryCartService` tạo một `HashMap` riêng. Các thao tác giỏ hàng đọc/ghi trong map này.

Kết luận từ implementation: dữ liệu không được chia sẻ giữa các tiến trình và không có cơ chế lưu bền vững trong implementation này.

#### DynamoDB

Các thao tác đọc/ghi sử dụng bảng DynamoDB.

Hàm `init()` có `@PostConstruct`. Nếu `createTable=true`, code:

1. Gọi xóa bảng được cấu hình.
2. Bỏ qua lỗi bảng không tồn tại.
3. Tạo lại bảng và index `idx_global_customerId`.
4. Đợi bảng tồn tại.

Compose release local đang bật cờ này.

**Ảnh hưởng:** restart ứng dụng hoặc thêm replica có thể tác động đến bảng dùng chung và xóa dữ liệu nếu thao tác được phép thực hiện.

**Yêu cầu đề xuất:** chuẩn bị bảng/index ngoài vòng đời replica; đặt `createTable=false` cho các replica sử dụng bảng chung. Đây chưa phải thay đổi đã thực hiện trên AWS.

#### Điểm cần kiểm chứng

- Cập nhật số lượng sử dụng đọc → cộng trong Java → ghi lại; cần thử cập nhật đồng thời.
- Nhánh tạo item mới truyền giá trị `1`; cần đọc `DynamoItemEntity` để đối chiếu tham số số lượng.
- `item()` dùng `Optional.of(...)`; cần kiểm tra trường hợp item không tồn tại.
- Chưa chứng minh độ bền của DynamoDB Local qua restart datastore.

### 3.2. Checkout

**Các file đã đọc:**

- `src/checkout/src/config/configuration.ts`
- `src/checkout/src/checkout/checkout.module.ts`
- `src/checkout/src/checkout/checkout.service.ts`
- `src/checkout/src/checkout/repositories/InMemoryCheckoutRepository.ts`
- `src/checkout/src/checkout/repositories/RedisCheckoutRepository.ts`

#### Provider

Provider mặc định là `in-memory`.

Module chỉ chọn Redis khi provider bằng `redis`; các giá trị khác đi vào implementation in-memory. Cần kiểm tra giá trị triển khai để tránh vô tình chọn sai backend.

In-memory sử dụng `Map` riêng trong mỗi repository, không có cơ chế chia sẻ giữa các tiến trình.

#### Redis

- Ghi bằng `SET`, đọc bằng `GET`, xóa bằng `DEL`.
- Hàm ghi không truyền TTL.
- Nếu không có reader URL, dùng URL ghi cho cả đọc.
- Khi module bị hủy, code đóng kết nối Redis, không xóa dữ liệu.

Các replica có thể sử dụng backend Redis chung nếu được cấu hình phù hợp. Độ bền khi Redis restart phụ thuộc cấu hình datastore, chưa được chứng minh bởi code ứng dụng này.

#### Vòng đời checkout

- `update()` lưu trạng thái dưới khóa `customerId`.
- `get()` đọc và giải tuần tự hóa trạng thái.
- `submit()` đọc trạng thái, gọi tạo đơn, rồi xóa checkout sau khi lời gọi tạo đơn trả về thành công.

Trong các file đã đọc, chưa thấy cơ chế tự hết hạn cho checkout bỏ dở.

Nếu endpoint Orders có giá trị, module dùng `HttpOrdersService`; nếu trống, dùng `MockOrdersService`. Thành công khi dùng mock không chứng minh đơn hàng được lưu tại Orders.

#### Điểm cần kiểm chứng

- Chính sách dọn trạng thái checkout bỏ dở.
- Tính nhất quán nếu sử dụng endpoint đọc Redis riêng.
- Rủi ro gửi lại tạo đơn khi tạo đơn thành công nhưng xóa checkout thất bại.
- Cơ chế chống tạo đơn trùng của toàn luồng chưa được xác nhận.

### 3.3. Orders

**Các file đã đọc:**

- `src/orders/src/main/resources/application.yml`
- `src/orders/src/main/resources/application-prod.yml`
- `src/orders/src/main/java/com/amazon/sample/orders/config/DatabaseProperties.java`
- `src/orders/src/main/java/com/amazon/sample/orders/config/DataSourceConfig.java`
- `src/orders/src/main/java/com/amazon/sample/orders/config/PersistenceConfig.java`
- `src/orders/src/main/java/com/amazon/sample/orders/services/OrderService.java`
- `src/orders/src/main/java/com/amazon/sample/orders/repositories/OrderRepository.java`
- `src/orders/src/main/resources/db/migration/V1__Initial.sql`
- `src/orders/src/main/java/com/amazon/sample/orders/messaging/OrdersEventHandler.java`
- `src/orders/src/main/java/com/amazon/sample/orders/messaging/inmemory/InMemoryMessagingProvider.java`
- `src/orders/src/main/java/com/amazon/sample/orders/config/messaging/RabbitMQMessagingConfig.java`
- `src/orders/src/main/java/com/amazon/sample/orders/messaging/rabbitmq/RabbitMQMessagingProvider.java`

#### Persistence

- Provider mặc định là `in-memory`.
- Khi provider bằng `postgres`, `DataSourceConfig` tạo kết nối PostgreSQL qua Hikari.
- `OrderService.create()` gọi `repository.save()` trong hàm có `@Transactional`.
- Migration tạo ba bảng `orders`, `order_items`, `shipping_addresses` bằng `CREATE TABLE IF NOT EXISTS`; file migration này không có lệnh xóa bảng.
- Profile `prod` chỉ cấu hình graceful shutdown, không tự chọn PostgreSQL.

Kết quả tìm kiếm cho thấy `pom.xml` có H2 và Flyway. **Chưa đọc scope của H2**, nên cần bổ sung trước khi chốt mô tả cơ chế database in-memory.

#### Điểm lệch cấu hình

`DatabaseProperties` đọc thuộc tính trực tiếp dưới `retail.orders.persistence`:

- `endpoint`
- `name`
- `username`
- `password`

Trong khi `application.yml` đặt các trường dưới `persistence.postgres` và dùng `dbname`.

Cấu hình triển khai cần đối chiếu với binding thực tế trong code. Không sao chép nguyên cấu trúc YAML mẫu mà chưa xác nhận.

#### Messaging

Persistence provider và messaging provider là hai lựa chọn riêng.

- Messaging mặc định là `in-memory`.
- `InMemoryMessagingProvider.publishEvent()` chỉ ghi log; implementation này không tạo hàng đợi hay lưu thông điệp.
- RabbitMQ provider gọi `convertAndSend()` tới `orders-exchange`.
- Queue `orders-orders-queue` được khai báo bằng `new Queue(..., false)`, tương ứng `durable=false`.

Vì vậy, không được coi cấu hình queue hiện tại là bảo đảm lưu thông điệp qua restart broker.

#### Quan hệ giữa lưu đơn và phát sự kiện

`OrderService` phát application event sau save. `OrdersEventHandler` nhận event bằng `@TransactionalEventListener`, mặc định ở pha `AFTER_COMMIT`, rồi gọi messaging provider.

Lưu đơn và gửi thông điệp không được chứng minh là một thao tác nguyên tử. Trong các file đã đọc chưa thấy cơ chế lưu sự kiện chờ gửi lại nếu gửi thất bại sau commit.

Tài liệu đối chiếu:

- [Spring TransactionalEventListener](https://docs.spring.io/spring-framework/docs/6.2.6/javadoc-api/org/springframework/transaction/event/TransactionalEventListener.html)
- [Spring AMQP Queue constructor](https://github.com/spring-projects/spring-amqp/blob/main/spring-amqp/src/main/java/org/springframework/amqp/core/Queue.java)

### 3.4. Catalog — chưa hoàn tất

Cần đọc:

- Cấu hình chọn provider.
- Implementation in-memory và MySQL.
- Dữ liệu seed và cách khởi tạo schema.
- Các thao tác có thể thay đổi danh mục.
- Quan hệ với search đang tắt.

Mục tiêu: xác định liệu Catalog in-memory có đáp ứng phạm vi demo trong phương án hybrid hay không. Chưa quyết định từ tên provider hoặc quan sát danh sách sản phẩm giống nhau.

### 3.5. UI — chưa hoàn tất

Cần đọc:

- Điều kiện chọn backend thật hoặc mock.
- Cách nhận diện người dùng/giỏ hàng.
- Session, cookie và state được giữ trong tiến trình.
- Hành vi khi đổi replica hoặc restart UI.

Chưa kết luận UI hoàn toàn stateless chỉ vì giao diện gọi các backend.

## 4. Các phương án cần so sánh

| Phương án | Nội dung sơ bộ | Vấn đề cần đánh giá |
|---|---|---|
| In-memory | Dùng các chế độ in-memory/mock phù hợp | Đơn giản nhưng state có thể mất hoặc khác nhau giữa replica; phạm vi đo tải phải ghi rõ |
| Hybrid | Dùng backend chung cho dữ liệu cần giữ; cân nhắc in-memory cho dữ liệu có thể tái tạo | Phải chỉ rõ từng service dùng gì; chưa đủ bằng chứng để chọn Catalog/UI |
| Backend đầy đủ | Backend ngoài tiến trình cho các service cần lưu dữ liệu; messaging được lựa chọn riêng | Chi phí, mạng, IAM, secrets, vận hành và kiểm chứng độ bền |

**Chưa hoàn tất bảng lựa chọn cụ thể cho từng service.**

Tiêu chí đánh giá:

- Tính đúng đắn khi đổi replica.
- Giữ dữ liệu khi thay thế task.
- Hành vi khi datastore hoặc broker gặp sự cố.
- Phù hợp workload đo autoscaling.
- Chi phí và công triển khai.
- Khả năng tái lập và kiểm chứng.

Không coi việc dùng backend chung là bằng chứng tự động đạt tính nhất quán hoặc độ bền.

## 5. Quyết định đề xuất

**Chưa chốt — chờ hoàn thành Catalog, UI và đánh giá các phương án.**

Các yêu cầu đã có cơ sở để đưa vào đề xuất:

1. Nếu cần giữ giỏ hàng/checkout/đơn hàng qua thay thế task, không chỉ dựa vào bộ nhớ riêng của từng replica.
2. Cart dùng bảng DynamoDB chung cần tách việc chuẩn bị bảng khỏi khởi động ứng dụng.
3. Checkout cần endpoint Orders thật nếu phạm vi kiểm thử bao gồm lưu đơn hàng.
4. Phải chọn persistence và messaging của Orders một cách độc lập.
5. Không tuyên bố độ bền thông điệp từ cấu hình RabbitMQ hiện tại.
6. A xem xét và phê duyệt phương án triển khai; chưa triển khai tài nguyên AWS từ ADR này.

## 6. Kiểm chứng còn thiếu

### Trước khi hoàn thiện đề xuất

- Đọc scope của dependency H2 trong Orders.
- Hoàn tất khảo sát Catalog và UI.
- Đối chiếu các provider, cấu hình datastore và storage trong Compose release bằng đầu ra đã loại bỏ secrets.
- Chốt phạm vi workload: chỉ browse hay gồm cart/checkout/orders.
- Xác định chính xác cấu hình từng service trong ba phương án.
- Nếu đưa chi phí vào quyết định, phải ghi nguồn, ngày và giả định; hiện chưa có ước tính được xác minh.

### Sau khi có phương án triển khai

- Ghi qua replica A, đọc qua replica B với cùng định danh.
- Restart/thay thế ứng dụng và kiểm tra dữ liệu.
- Kiểm tra riêng restart datastore; không suy ra từ restart ứng dụng.
- Kiểm tra dữ liệu đơn hàng thực tế, không chỉ HTTP 200 hoặc màn hình thành công.
- Thử cập nhật đồng thời và gửi lại yêu cầu tạo đơn.
- Nếu messaging nằm trong phạm vi: xác nhận producer, consumer, retry, độ bền và phục hồi.
- Trên AWS: kiểm tra discovery, endpoint, IAM, secrets, health, E2E và hành vi khi scale.

Các phép thử phải được xác định phạm vi trước, sử dụng dữ liệu giả và lưu bằng chứng có thể review. Không chạy thao tác xóa/tạo bảng trên dữ liệu cần giữ.

## 7. Bàn giao trách nhiệm

- **A:** Duyệt phương án; triển khai datastore, mạng, IAM, secrets và cấu hình ECS.
- **B:** Xác minh provider, cấu hình, persistence và luồng nghiệp vụ; cập nhật ADR.
- **C:** Build/publish/deploy image theo hợp đồng cấu hình đã thống nhất.
- **D:** Thiết kế workload, đo tải và autoscaling; phân biệt lỗi HTTP với sai dữ liệu nghiệp vụ.

## 8. Điểm tiếp tục cho buổi sau

### Đã hoàn thành trong buổi này

- Xác nhận commit source và trạng thái tracked files.
- Đọc Cart in-memory/DynamoDB, đặc biệt hành vi xóa/tạo bảng.
- Đọc Checkout in-memory/Redis và vòng đời tạo/xóa trạng thái.
- Đọc cấu hình PostgreSQL, lưu đơn, migration và messaging chính của Orders.
- Chưa chạy thêm container hoặc phép thử mới trong buổi đọc source này.

### Bước tiếp theo

Tại repo upstream, chạy PowerShell:

```powershell
Select-String -Path .\src\orders\pom.xml -Pattern '<artifactId>h2</artifactId>' -Context 3,5
git ls-files -- 'src/catalog/*.go' 'src/catalog/**/*.go'
git grep -n -i -E 'in-memory|inmemory|mysql|persistence|automigrate|drop table' -- src/catalog ':!src/catalog/go.sum'
```

Từ kết quả, chọn đúng file Catalog để đọc; sau đó khảo sát UI.

**Hướng dẫn tiếp tục:** đọc ADR này làm bối cảnh, không lặp lại toàn bộ khảo sát Cart/Checkout/Orders trừ khi cần giải quyết một điểm còn thiếu hoặc source thay đổi. Giữ các kết luận source tách biệt với quan sát lab cũ. Chưa đánh dấu ADR hoàn tất hoặc được phê duyệt.