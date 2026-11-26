# CI/CD và DevSecOps của nhóm 14

Bàn giao của C ngày 27/11/2026 cho mốc báo cáo 17/12. Các thay đổi trên nhánh `ci/security-checks` áp dụng chung sau khi A duyệt và merge. [PR #16](https://github.com/ngocthuan-tech/aws-cloud-native-autoscaling-lab/pull/16)

## Từ commit đến ECS

```text
PR → Gitleaks → chọn service theo file thay đổi → build song song → Trivy trên từng image
PR → Terraform fmt → TFLint → validate → mock test → kiểm tra IaC
A duyệt SHA của PR hạ tầng → chạy plan đọc state → bảng số lượng thay đổi trên PR
A merge → main build và quét → OIDC → ECR → quét lại digest → ECS rolling deployment
                                                        └→ chỉ giao digest đạt kiểm tra
ECS hoàn tất đúng revision → lưu thời gian và revision cho D
ECS rollback → giữ bản khỏe trước đó và đánh dấu lần deploy thất bại
```

Mỗi service dùng tag chứa SHA để truy ngược về commit nhóm. ECS dùng digest để xác định đúng nội dung đã quét, kể cả khi chạy lại một lần publish. Cache tăng tốc build. B thay đổi source hoặc manifest của một service thì matrix chọn service đó. Khi sửa logic CI dùng chung, matrix kiểm tra cả năm. Xem [quy tắc lọc và cấu hình đích ECS](../cicd-runbook.md).

## Quyết định nhóm có thể áp dụng ngay sau review

| Phạm vi | Quy ước | Người thực hiện |
|---|---|---|
| Git | Làm trên nhánh theo vai trò, ghi cách tái kiểm tra trong PR, yêu cầu A duyệt. Đề xuất A đặt `Delivery checks` và `Terraform checks` thành required trên main. | Tác giả và A |
| Code và image | Gitleaks quét lịch sử commit có thể truy cập từ HEAD. Trivy chặn build khi có CRITICAL trên bất kỳ image được chọn. Image publish phải qua lần quét digest trước khi được giao cho ECS. | C duy trì pipeline, B kiểm tra dependency |
| Hạ tầng | Trivy chặn HIGH và CRITICAL trong Terraform. A kiểm tra plan và ảnh hưởng lưu lượng trước khi apply. | C chuẩn bị PR, A duyệt |
| Dependency | Dependabot đề xuất cập nhật GitHub Actions và Terraform hàng tuần khi cấu hình vào main. Các dependency nằm trong source upstream được ghim theo SHA của từng service và cần B kiểm tra khi nâng. | C và B |
| Quyền AWS | PR thông thường chạy kiểm tra tĩnh. OIDC cấp phiên ngắn hạn cho build, deploy hoặc plan theo trust policy riêng, giảm nhu cầu lưu và xoay vòng access key. Role build thao tác trên ECR nhóm, role deploy giới hạn ECS service và PassRole, role plan đọc state và metadata. | A duyệt và cấp role |
| Báo cáo | Mỗi con số đi kèm service, commit, run URL và cách đo. Ghi riêng kết quả mock, kết quả CI và quan sát AWS. | C bàn giao D |

### Hai phát hiện cần xử lý

- **UI.** Trivy báo hai CRITICAL trên `spring-webflux 6.2.19`. B kiểm tra dependency tree của UI, chọn bản upstream đã vá hoặc một bộ Spring Boot/Cloud tương thích, build lại và thử luồng duyệt sản phẩm, giỏ hàng, checkout. Gắn link job quét đúng image ở commit đã sửa vào PR. Nhánh Spring 6.2 có bản sửa theo kênh hỗ trợ thương mại; chuyển dòng major cần kiểm thử tương thích. [CVE-2026-47890](https://spring.io/security/cve-2026-47890/) và [CVE-2026-47892](https://spring.io/security/cve-2026-47892/)
- **Mạng.** Quét Terraform ban đầu có 2 HIGH và 2 CRITICAL. Thay đổi trong PR tắt cấp IP public mặc định của subnet, giới hạn ALB đến SG task trên cổng ứng dụng và thu hẹp egress của task. Còn 1 CRITICAL `AWS-0104` do HTTPS từ task vẫn có đích `0.0.0.0/0`. A đối chiếu endpoint thực tế cho image pull, log, datastore và dịch vụ ngoài trước khi siết tiếp. Nếu chọn đường riêng, lập plan cho ECR API/DKR, S3 và CloudWatch Logs theo nhu cầu, duyệt chi phí và thử image pull cùng log trước khi bỏ đường hiện tại. A kiểm tra cả các workload đang dùng subnet và cổng datastore riêng trước khi apply thay đổi mạng.

## Chạy Terraform plan có kiểm soát

1. A review và merge workflow vào main. Trong Settings → Environments tạo `terraform-plan`, giới hạn deployment branches ở đúng `main`. Giới hạn nhánh là điều kiện cần vì OIDC subject của role chứa tên environment.
2. A kiểm tra backend và role trong `infra/terraform/github-plan.tf`, bật `github_actions_enabled` và `enable_reviewed_plan` trong cấu hình của A. A xem plan rồi apply bằng quyền của A.
3. Đặt repository variable `TF_PLAN_ENABLED=true`, environment variable `TF_PLAN_ROLE_ARN` bằng output `github_plan_role_arn`, environment secret `TF_PLAN_VARS_JSON` bằng object JSON chứa đúng input thật của môi trường. Giá trị mặc định có thể làm plan khác hạ tầng thực.
4. Với PR hạ tầng đang mở vào main, A review mã ở đúng SHA, gồm provider, module, nguồn tải và chương trình bên ngoài có thể chạy lúc plan. State có thể chứa bí mật. Vào Actions → Reviewed Terraform plan → Run workflow, chọn main, nhập số PR và đủ 40 ký tự SHA đã duyệt. Chọn thời điểm không có apply đang chạy vì plan dùng quyền chỉ đọc và không khóa state.
5. Workflow kiểm tra PR và SHA, dùng role đọc để plan và đăng số lượng thao tác vào PR. Khi có commit mới, review và chạy lại. Nếu thiếu quyền đọc, A đối chiếu API và tài nguyên cụ thể. A kiểm tra plan mới tại thời điểm apply. File plan, state và tfvars không dùng làm artifact.

## Số liệu giữa kỳ và kịch bản demo

- **Build.** Baseline ngày 06/11 có năm job chạy song song trong **3 phút 42 giây**, tính từ lúc job đầu bắt đầu đến khi job cuối kết thúc. Lần đo này có trước khi thêm scanner. D dùng cùng phương pháp để so với run sau khi thêm Trivy. [Số liệu từng service](../evidence/build-baseline.md)
- **Deploy.** Trong artifact deployment của service có trạng thái `completed`, D lấy `elapsedSeconds` cho lần triển khai, `committedAt`, `observedHealthyAt` và `commitToHealthySeconds` cho thời gian từ commit đến lần pipeline quan sát ECS khỏe. Mốc đầu là thời gian committer của SHA chạy trên main. Polling tạo độ trễ quan sát. Ghi run URL, service và revision kèm theo.
- **Demo.** B sửa một dòng hiển thị trong source UI đã cấu hình hoặc nâng manifest đến SHA có thay đổi nhìn thấy được. Chạy PR → kiểm tra diff và matrix → A duyệt và merge khi xanh → theo dõi publish/deploy trên main. C đối chiếu digest ECR với task definition. B mở ALB và kiểm tra thay đổi. D ghi các mốc trên. Điều kiện trước demo là UI đã qua scanner, A đã bật hai cờ AWS và có đích ECS khỏe trong cấu hình.
- **Rollback.** A/C chọn một service thử có revision tốt đã hoàn tất. Ghi revision, digest, UTC trước thử; theo dõi ECS Events đến lúc ECS quay về revision tốt, đủ task và B kiểm tra chức năng. Nếu tự động phục hồi thất bại, A xác minh ARN revision tốt đã ghi, vào ECS → service thử → Update service, chọn đúng revision đó và kiểm tra lại deployment, task, target health. D tính thời gian từ lỗi quan sát đầu tiên đến khi phục hồi và lưu bằng chứng. [Checklist diễn tập](../cicd-runbook.md)

**Dữ liệu còn thiếu cho báo cáo** gồm comment plan thật, digest image đầu tiên trên ECR có kết quả quét, deployment thành công trên ECS, số giây commit đến khỏe và số giây rollback của buổi diễn tập. Tại thời điểm bàn giao, danh sách đích CD trong Git đang tắt cả năm service. Mỗi dòng được xác nhận bằng run, artifact hoặc sự kiện AWS của chính nhóm.
