# Phần trình bày của C ngày 17/12

## Bài nói khoảng ba phút

**0:00–0:35 · Mở PR #9.** “Em phụ trách con đường từ một thay đổi trong Git đến phiên bản ứng dụng trên ECS. Nhóm có năm service. Khi B sửa riêng checkout, workflow nhìn vào đường dẫn thay đổi để chọn checkout. Khi C sửa logic build chung, cả năm service đều được kiểm tra. Cách chọn này giúp mỗi PR nhận phản hồi tương ứng với phần code vừa thay đổi.” [PR thiết kế delivery](https://github.com/ngocthuan-tech/aws-cloud-native-autoscaling-lab/pull/9)

**0:35–1:10 · Mở thời gian từng job.** “Năm service build song song. Trong lần đo ngày 06/11, job đầu bắt đầu lúc 08:01:57 UTC và job cuối kết thúc lúc 08:05:39 UTC. Như vậy cả lượt build mất 3 phút 42 giây. Mốc này được đo trước khi thêm quét bảo mật. Muốn biết scanner làm tăng bao nhiêu thời gian, nhóm cần đo tiếp với cùng tập service và điều kiện cache tương đương.” [Bảng số liệu](../evidence/build-baseline.md)

**1:10–2:05 · Mở job checkout của PR #16.** “Build tạo được image, sau đó Trivy đọc các package thực sự có trong image. Ở checkout, scanner tìm thấy proxy-addr 2.0.7 và chỉ ra bản sửa 2.0.8. Ở cùng lượt chạy, catalog đạt, còn cart, orders và UI có phát hiện trong Spring. C có thể đưa B đúng tên thư viện, phiên bản và log để sửa. Bước Terraform cũng phát hiện task có thể mở kết nối HTTPS tới mọi địa chỉ. A cần xác định các đích task phải truy cập trước khi thu hẹp rule.” [Log checkout](https://github.com/ngocthuan-tech/aws-cloud-native-autoscaling-lab/actions/runs/45866770055/job/140071587311) · [Log Terraform](https://github.com/ngocthuan-tech/aws-cloud-native-autoscaling-lab/actions/runs/45866769983/job/140071499928)

**2:05–3:00 · Mở sơ đồ và phần số liệu còn thiếu.** “Sau khi A duyệt và merge, workflow trên main có thể nhận quyền AWS tạm thời qua OIDC. Tag chứa SHA giúp truy về commit. Digest xác định chính xác nội dung image mà ECS cần chạy. Pipeline đợi đúng task revision khỏe mới ghi nhận deploy thành công. Nếu ECS quay lại bản trước, lần phát hành mới vẫn được đánh dấu thất bại. Đến ngày 09/12, nhóm có số liệu build và quét thật. Thời gian deploy và rollback phải lấy từ buổi diễn tập AWS cùng A, với revision và mốc giờ cụ thể.” [Sơ đồ và bàn giao](ci-devsecops.md)

**Bằng chứng mới để mở ngay sau log đỏ của checkout.** Ngày 09/12, C đã build thử tại máy từ nhánh `ci/checkout-dependency`, commit `7fa7c20`. Nhóm dùng source checkout tại cùng SHA upstream, giữ license và chọn chế độ local của pipeline để khóa dependency. Sau khi nâng `proxy-addr` từ 2.0.7 lên 2.0.8, dữ liệu Trivy cập nhật còn báo CVE-2026-137199 ở `cross-spawn 7.0.6`. C nâng tiếp lên 7.1.2 theo phạm vi phiên bản sẵn có. Hai bộ kiểm thử tích hợp chạy với Redis và chế độ chaos đạt 12/12. Trivy 0.76.2 quét image Linux cuối với ngưỡng CRITICAL, trả mã 0 và ghi nhận 0 phát hiện mức này. Image ID là `sha256:ee3c50c2969a42d0df8ed8faa9a5bb8b287596d7b021dca920a5f0de6a45dbb8`. Bằng chứng này thuộc bản build local. PR #16 trên GitHub tại thời điểm kiểm tra vẫn ở `316cd06`.

## Demo cuối kỳ trong 4 phút

1. **Trước buổi demo.** A xác nhận main được bảo vệ, OIDC đã áp dụng, hai cờ publish/deploy và đích UI đã bật, có revision đang khỏe cùng URL ALB. B chuẩn bị PR thay đổi một dòng hiển thị trong nguồn UI local hoặc ghim manifest tới SHA upstream có khác biệt nhìn thấy được. Chạy trước để có log dự phòng vì riêng build từng mất 3 phút 42 giây.
2. **Phút 1.** Mở Files changed, chỉ ra manifest, commit và matrix chọn UI. Mở log checkout cũ, sau đó mở [PR #18 đã merge](https://github.com/ngocthuan-tech/aws-cloud-native-autoscaling-lab/pull/18). Giải thích cách sửa dependency và 12 test tích hợp.
3. **Phút 2.** Mở [ba ngoại lệ](../../ci/spring/.trivyignore), tên các service được áp dụng và phần kiểm chứng hết hạn trong [báo cáo](ci-devsecops.md). Giải thích rằng quét xanh khi có ngoại lệ vẫn đi kèm rủi ro. Chỉ ra kết quả kiểm tra autoscaling.tf.
4. **Phút 3.** Với PR đã xanh và A duyệt, A merge. Mở Actions trên main, đối chiếu SHA, digest ECR và revision trên ECS từ run đã hoàn tất. Nếu run mới còn chạy, ghi rõ lần demo dùng bằng chứng của run nào. Khi AWS chưa kích hoạt, mở workflow và trình bày các điều kiện còn thiếu.
5. **Phút 4.** B mở UI qua ALB, C trình bày elapsedSeconds và commitToHealthySeconds từ artifact khi đã có dữ liệu. Đối chiếu revision cũ và mới. Khi demo rollback, dùng bằng chứng từ buổi diễn tập theo [runbook](../cicd-runbook.md). Số đo ~59 giây của A thuộc thử nghiệm thay task bị dừng, cần đo riêng thời gian rollback revision lỗi.

## Câu hỏi phản biện

| Câu hỏi | Ý trả lời |
|---|---|
| Hết hạn thì ai bật lại kiểm tra? | Ở lần quét sau hạn, Trivy đánh giá lại CVE. Khi thử mốc quá khứ trên bản sao, cả ba image Java và rule mạng đều trả mã 2. |
| Vì sao vẫn chấp nhận egress 443? | Task cần ECR và CloudWatch Logs. Nhóm chấp nhận tạm rủi ro gửi dữ liệu ra ngoài để giới hạn chi phí lab và sẽ rà soát trước 31/01/2027. |
| Vì sao dùng OIDC? | AWS kiểm tra danh tính workflow rồi cấp phiên ngắn hạn theo role. Quyền publish và deploy tách riêng. |
| Làm sao biết ECS chạy đúng image? | Đối chiếu digest trong biên nhận ECR với image của container trong task revision vừa triển khai. |
| Nếu ECS tự rollback thì CI có xanh không? | Pipeline kiểm tra đúng revision mong đợi. Revision lỗi vẫn khiến lượt deploy thất bại dù service cũ đã phục hồi. |
| Mất bao lâu để phục hồi? | Ghi thời điểm lỗi đầu tiên, thời điểm revision tốt chạy đủ task và health check đạt. Chỉ báo con số khi có bằng chứng AWS. |
| Vì sao main có lần xanh mà chưa có số liệu deploy? | Mở danh sách job. Lượt main ngày 21/11 đã bỏ qua publish và deploy. [Run trên main](https://github.com/ngocthuan-tech/aws-cloud-native-autoscaling-lab/actions/runs/44867808861) |
