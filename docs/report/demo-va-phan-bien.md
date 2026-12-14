# Kịch bản demo và bộ câu hỏi phản biện (phần A)

## 1. Chuẩn bị trước buổi bảo vệ

**Ngày hôm trước**
- Chạy thử `scripts/experiment/demo.ps1` đúng như lúc bảo vệ, **quay màn hình** toàn bộ (Windows + Alt + R với Xbox Game Bar, hoặc OBS). Đây là video dự phòng nếu mạng hoặc AWS gặp sự cố.
- Chạy `stop-runtime.ps1` sau khi quay xong.

**Sáng ngày bảo vệ (trước giờ trình bày ít nhất 15 phút)**
```powershell
cd "<thư mục repo>"
Set-ExecutionPolicy -Scope Process Bypass
aws sts get-caller-identity
.\scripts\experiment\demo.ps1          # gõ yes khi terraform hỏi; dừng ở bước "Bấm Enter"
```
- Bố trí màn hình: trái là trang web cửa hàng (qua ALB), phải là cửa sổ `watch-scaling`, dưới là cửa sổ k6.
- Mở sẵn tab: ECS console → service `group14-capstone-ui` → tab **Events**; CloudWatch → **Alarms** (2 alarm `TargetTracking-...`); `loadtest/report/index.html` với kết quả thí nghiệm đầy đủ.

## 2. Kịch bản trình bày (~7 phút)

| Phút | Nói | Thao tác |
|---|---|---|
| 0:00 | "Hệ thống đang chạy 1 task ui sau ALB. Toàn bộ hạ tầng dựng bằng Terraform, một lệnh." | Chỉ trang web, cửa sổ theo dõi: desired 1, running 1 |
| 0:30 | "Bây giờ nhóm em giả lập người dùng tăng từ 5 lên 40 người dùng đồng thời." | Bấm **Enter** để chạy k6 |
| 1:00 | "Chính sách target tracking giữ CPU trung bình quanh 50 %. AWS cần 3 điểm dữ liệu 1 phút vượt ngưỡng mới ra quyết định, nên có độ trễ vài phút; đây là đánh đổi để tránh phản ứng với nhiễu." | Mở CloudWatch Alarms, chỉ alarm High |
| 1:30–3:00 | Trong lúc chờ: trình bày nhanh biểu đồ thí nghiệm đầy đủ (3 chế độ) | Chuyển sang `index.html` |
| ~3:00–4:30 | "Desired tăng lên 3. Task mới đang Pending, cần ~1 phút để JVM khởi động và qua health check, sau đó ALB mới chia tải." | Quay lại cửa sổ theo dõi, tab Events của ECS |
| 5:00 | "CPU đã giảm về gần mục tiêu, độ trễ ổn định lại." | Chỉ CPU trong cửa sổ theo dõi, p95 trong k6 |
| 6:00 | "Khi tải hết, sau khoảng 15 phút tải thấp hệ thống tự thu hẹp về 1 task. Kết quả đo scale-in nằm trong báo cáo." | Chỉ cột T4−T3 trong bảng kết quả |
| 6:30 | Kết: "Phần nhóm tự làm: hạ tầng Terraform, chính sách autoscaling, quy trình đo tự động và số liệu." | – |

**Nếu sự cố:** k6 lỗi mạng hoặc không scale trong 5 phút → nói "để tiết kiệm thời gian, nhóm em mở bản ghi của buổi chạy hôm qua" và chiếu video dự phòng.

**Sau buổi bảo vệ:** `.\scripts\experiment\stop-runtime.ps1` và kiểm tra `terraform output alb_url` là `null`.

## 3. Câu hỏi phản biện thường gặp

**1. Tại sao chọn ECS Fargate mà không phải EKS/Kubernetes?**
Đề tài cần autoscaling ở mức ứng dụng, không cần điều phối phức tạp. Fargate không phải quản lý node, autoscaling task có sẵn qua Application Auto Scaling. EKS thêm ~0,10 USD/giờ cho control plane, phải tự lo scale node (Cluster Autoscaler/Karpenter). Với nhóm 4 người trong 3 tháng và 200 USD, ECS cho phép tập trung vào thí nghiệm. Nguyên lý HPA của Kubernetes và target tracking của ECS là tương đương: vòng điều khiển theo chỉ số và mục tiêu.

**2. Tại sao CPU 50 % mà không phải 70–80 %?**
Task mới cần ~1 phút khởi động JVM, cộng ~3 phút chờ alarm. Trong khoảng đó các task hiện có phải gánh phần tải tăng thêm. Mục tiêu 50 % chừa gần gấp đôi khoảng trống. Mục tiêu cao hơn tiết kiệm hơn nhưng dễ quá tải lúc chờ scale.

**3. CPU hay request/task tốt hơn?**
Trả lời bằng số đo của nhóm (T1−T0, p95, tỉ lệ lỗi trong `aws-summary.md`). Về nguyên lý: request/task phản ứng sớm hơn vì là chỉ số đầu vào, còn CPU là chỉ số hệ quả; nhưng request/task chỉ chính xác khi các request tốn tài nguyên tương đương. CPU phản ánh đúng mức tải thật kể cả khi request nặng nhẹ khác nhau.

**4. Tại sao scale-in chậm hơn scale-out nhiều?**
Target tracking cần 15 điểm dữ liệu thấp liên tiếp mới giảm. Thiết kế bất đối xứng để tránh dao động (flapping): giảm vội rồi lại phải tăng, mỗi lần tăng lại mất vài phút khởi động.

**5. Hệ thống chịu tải tối đa bao nhiêu?**
Bằng năng lực 1 task (đo ở baseline) nhân 4 (max). Vượt mức đó hệ thống trả lỗi thay vì mở rộng thêm. Đây là giới hạn chi phí có chủ đích; muốn chịu tải hơn thì nâng `ui_max_tasks`.

**6. Edge case: nếu tải tăng đột ngột (spike) trong 10 giây?**
Target tracking không kịp vì cần ~3 phút. Giải pháp: nâng min task trước giờ cao điểm biết trước (scheduled scaling), giữ khoảng trống lớn hơn, hoặc dùng step scaling với ngưỡng thấp hơn.

**7. Task chết thì sao?**
ECS tự thay task (đã đo: gián đoạn ~59 giây với 1 task). Với 2 task trên 2 AZ, ALB dồn tải sang task còn lại, gần như không gián đoạn.

**8. Task ở public subnet có IP công khai, có an toàn không?**
Security group của task chỉ nhận lưu lượng từ security group của ALB, nên không truy cập trực tiếp được từ Internet. IP công khai chỉ để kéo image và gửi log vì không có NAT Gateway (tiết kiệm ~45 USD/tháng). Môi trường thật sẽ dùng private subnet và VPC endpoint.

**9. Phần nào nhóm tự làm, phần nào có sẵn?**
Ứng dụng retail-store là workload tham chiếu của AWS (giống các nghiên cứu dùng DeathStarBench, TrainTicket). Nhóm tự làm: toàn bộ Terraform (VPC, ALB, ECS, IAM, autoscaling), CI/CD và kiểm tra bảo mật, quy trình đo tự động, thí nghiệm và phân tích.

**10. Làm sao chắc số liệu không bị sửa tay?**
Số liệu thô (`tasks.csv`, `k6-summary.json`, `cloudwatch.json`, `ecs-events.json`) do script tự sinh và lưu theo từng lượt kèm commit, image và thời điểm. Bảng tổng hợp sinh lại được bằng `build-report.ps1`.

**11. Chi phí của đồ án?**
Ghi con số thật từ AWS Billing (Cost Explorer) trước buổi bảo vệ. Runtime chỉ bật khi làm việc; khoảng 0,05–0,15 USD/giờ tuỳ số task.

**12. Liên hệ lý thuyết hệ phân tán?**
Autoscaling là bài toán *elasticity*; target tracking là vòng điều khiển phản hồi; ECS scheduler duy trì trạng thái mong muốn (*reconciliation*); ALB health check là *failure detector* với đánh đổi giữa phát hiện nhanh và báo nhầm; nhiều task sau ALB là nhân bản không trạng thái (*stateless replication*) nên scale ngang được.
