# Nhật ký thành viên C — CI/CD & DevSecOps

## Ngày 29/10/2026

### Đã thực hiện

- Clone repository aws-cloud-native-autoscaling-lab về máy Windows.
- Kiểm tra remote origin trỏ đúng repository của nhóm.
- Cấu hình tên và email dùng cho Git commit.
- Tạo và chuyển sang nhánh ci/bootstrap.

### Lỗi gặp phải và cách xử lý

1. Chạy git clone lần thứ hai báo thư mục đã tồn tại.
   - Nguyên nhân: lần clone đầu tiên đã thành công.
   - Xử lý: sử dụng thư mục đã clone và kiểm tra bằng git status.

2. Gõ nhầm cấu hình user.emial.
   - Nguyên nhân: sai chính tả tên cấu hình.
   - Xử lý: xóa cấu hình sai, đặt lại user.email và kiểm tra kết quả.

### Công việc đang thực hiện

- Bổ sung CODEOWNERS.
- Bổ sung mẫu Pull Request.
- Chuẩn bị PR đầu tiên để nhóm trưởng A review.

### Công việc tiếp theo

- Phối hợp với A kiểm tra quy định bảo vệ nhánh main.
- Nhận từ B đường dẫn Dockerfile, build context và lệnh build từng service.
- Thiết lập kiểm tra Terraform trong GitHub Actions.
- Chuẩn bị đề xuất Terraform cho GitHub Actions OIDC.
### Bổ sung workflow Terraform CI

- Tạo workflow .github/workflows/terraform-ci.yml.
- Workflow chạy khi có PR vào main và khi có push vào main.
- Dùng Terraform 1.17.1 trên GitHub-hosted runner Ubuntu.
- Kiểm tra định dạng bằng terraform fmt -check.
- Khởi tạo phục vụ validation bằng terraform init -backend=false.
- Kiểm tra cấu hình bằng terraform validate.
- Chỉ cấp quyền đọc nội dung repository cho workflow.

### Bằng chứng thực hiện

- Link Pull Request: https://github.com/ngocthuan-tech/aws-cloud-native-autoscaling-lab/pull/6
- Link GitHub Actions: https://github.com/ngocthuan-tech/aws-cloud-native-autoscaling-lab/actions/runs/40897467644
- Kết quả: Terraform CI thành công; kiểm tra định dạng, khởi tạo phục vụ validation và validate đều đạt.

### Lỗi CI và cách khắc phục

- Hiện tượng: validate thất bại vì checksum provider AWS không khớp lockfile trên runner Linux.
- Nguyên nhân: lockfile thiếu checksum dành cho linux_amd64.
- Xử lý: dùng Terraform providers lock bổ sung checksum cho Windows và Linux.
- Kết quả: giữ nguyên provider AWS 6.71.0 và chế độ lockfile readonly; CI chạy lại thành công.

### Trạng thái bàn giao

- PR #6 đã mở, CI đạt, đang chờ A review.
- Việc tiếp theo: nhận cấu hình build từ B và chuẩn bị đề xuất OIDC với A.

## Ngày 05/11/2026 — CI/CD đến lọc service và circuit breaker

- Đã xác minh PR #6 được A merge; nhánh công việc mới `ci/ecs-delivery` xuất phát từ main mới nhất khi bắt đầu.
- Chuẩn bị matrix build năm service, cache riêng, nguồn ứng dụng ghim SHA, OIDC publisher và reusable workflow deploy.
- Lọc đường dẫn từng service; main so với lần delivery thành công gần nhất để bao phủ thay đổi sau run lỗi; từ chối publish/deploy lại main cũ.
- Tag ECR theo commit, chạy lại tái dùng immutable tag, deploy bằng digest và kiểm tra đúng ECS revision.
- Đề xuất Terraform OIDC/IAM opt-in cùng module ECS service có circuit breaker + rollback. A review/apply, C không tạo tài nguyên AWS.
- Viết `docs/cicd-runbook.md` để A/B/D tiếp nhận bất đồng bộ và ADR ghi lý do quyết định.
- Gặp lỗi `mvnw: cannot execute` trong Docker build local do Git Windows checkout CRLF. Đổi wrapper ở clone kiểm thử về LF; thêm quy tắc LF cho source local của nhóm. Không sửa Dockerfile upstream để che lỗi môi trường.
- Bằng chứng kiểm tra và phần còn chờ AWS ghi tại `docs/evidence/2026-11-05-ci-delivery.md`.

## Ngày 08/11/2026 — Bổ sung TFLint

- Xác minh PR #9 đã được A merge ngày 06/11; các workflow Application delivery và Terraform CI của PR chạy thành công. Trạng thái chờ push/CI ghi ngày 05/11 là lịch sử, không còn là trạng thái hiện tại.
- Tạo nhánh `ci/terraform-lint` từ main `6388a02ec96a5549194eaaeedd208dea8cb78ceb`.
- Bổ sung TFLint 0.65.0, AWS ruleset 0.50.0, ghim action và checksum; cache plugin. Quét recursive dùng cùng config tuyệt đối cho mọi module.
- TFLint phát hiện module ECS thiếu AWS provider version constraint. Bổ sung `~> 6.0`, giữ nguyên lockfile/provider 6.71.0.
- Thử lỗi tĩnh có chủ đích trong module con ở thư mục tạm: phát hiện biến không dùng và instance type sai (exit 2); sửa rồi đạt (exit 0). Không tạo tài nguyên AWS.
- Terraform fmt/validate và 4 mock tests đạt; actionlint đạt. Hướng dẫn và giới hạn nằm ở `docs/terraform-checks.md`.
- Chưa làm Terraform plan/comment, chưa apply hoặc xác minh OIDC/ECS thật. Mọi thay đổi vẫn qua PR cho A duyệt.

## Ngày 21/11/2026 — kiểm tra bảo mật và số liệu build

- [Bảng thời gian build cho D](evidence/build-baseline.md) ghi thời gian từng job và thời gian thực của cả matrix.
- Gitleaks 8.30.1 quét lịch sử đến HEAD trước build. Lần thử local trên 24 commit trả về 0 phát hiện; mẫu token giả ngẫu nhiên trong thư mục tạm trả về 1 phát hiện. Log bật redaction.
- Khi matrix chọn UI, build nạp image linux/amd64 vào Docker trên runner. Trivy 0.76.2 quét đúng tag commit bằng Docker và trả exit 2 khi phát hiện CRITICAL. Nếu build thất bại, job publish phụ thuộc vào build sẽ dừng. A có thể yêu cầu check Delivery checks trong ruleset để chặn merge.
- Docker Desktop local chưa khởi động được. Phép thử độc lập dùng image public UI 1.6.3, digest sha256:e5936e5286f55bb6eb6c8bc1746a67b5c8890bf1cd3699795598856a9f0590a0. Trivy trả exit 2 cho hai phát hiện trên spring-webflux 6.2.19 (CVE-2026-47890 và CVE-2026-47892). B cần đối chiếu kết quả trên image do CI của nhóm build trước khi chọn dependency tương thích và chạy lại kiểm thử chức năng.
- Với một plan do A tạo, chạy `terraform show -json <planfile> | node scripts/terraform/plan-summary.mjs` từ gốc repo. Kiểm tra plan đã thành công trước đó. Script tạo bảng Markdown đếm hành động resource, gộp thay thế và bỏ qua no-op. Chỉ dán bảng vào PR. Các giá trị resource và output trong JSON gốc có thể chứa bí mật. Ba test dùng dữ liệu giả đã đạt. Xác thực đọc state và tự đăng comment còn chờ A.

## Ngày 27/11/2026 — bàn giao giữa kỳ

- Mở rộng Trivy tới từng image được chọn và digest ECR trước deploy. Thêm quét Terraform, cấu hình Dependabot và phép đo commit đến lúc ECS khỏe.
- Đề xuất role OIDC chỉ đọc và workflow cho A chạy plan đúng SHA của PR. Năm Terraform mock test đạt, gồm trust policy, quyền đọc và circuit breaker. Plan dùng state thật còn chờ A kích hoạt.
- Ghi kết quả quét UI, egress HTTPS còn mở, quy trình demo và cách lấy số liệu cho D ở [bản bàn giao giữa kỳ](report/ci-devsecops.md).
