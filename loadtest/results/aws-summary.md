# Kết quả thí nghiệm autoscaling trên AWS (service ui)

> Tệp này do `scripts/experiment/build-report.ps1` tự tạo từ `loadtest/results/aws/`. Không sửa tay; chạy lại script sau mỗi lượt.

## Điều kiện chạy

| Lượt | Chế độ | Bắt đầu | Tải đỉnh / giữ | min / max task | Mục tiêu | Image | Commit |
|---|---|---|---|---|---|---|---|
| none-20261223-1453 | Không autoscaling (baseline) | 2026-12-23T14:56:09+07:00 | 120 VU / 8m | 1 / 1 (cố định) | - | `public.ecr.aws/aws-containers/retail-store-sample-ui:1.6.3` | `6031f8e` |
| cpu-20261223-1334 | Target tracking theo CPU | 2026-12-23T13:37:47+07:00 | 120 VU / 8m | 1 / 4 | CPU 50 % | `public.ecr.aws/aws-containers/retail-store-sample-ui:1.6.3` | `6031f8e` |
| requests-20261223-1419 | Target tracking theo request/task (ALB) | 2026-12-23T14:20:52+07:00 | 120 VU / 8m | 1 / 4 | 9000 request/task/phút | `public.ecr.aws/aws-containers/retail-store-sample-ui:1.6.3` | `6031f8e` |

## Phía người dùng (k6)

| Lượt | Tổng request | Request/s | Request thành công/s | Tỉ lệ lỗi | p50 (ms) | p95 (ms) | p99 (ms) |
|---|---|---|---|---|---|---|---|
| none-20261223-1453 | 236594 | 328.4 | 328.4 | 0 % | 12 | 99 | 196 |
| cpu-20261223-1334 | 150117 | 208.4 | 208.4 | 0 % | 111 | 704 | 1678 |
| requests-20261223-1419 | 195435 | 271.4 | 271.4 | 0 % | 11 | 304 | 1696 |

## Phía hệ thống và autoscaling

| Lượt | CPU TB lúc giữ đỉnh | CPU đỉnh (1 phút) | p95 tại ALB: TB / cao nhất (ms) | Request/phút đỉnh (ALB) | 5xx ALB / target | Task tối đa | T1−T0 (s) | T2−T0 (s) | T4−T3 (s) |
|---|---|---|---|---|---|---|---|---|---|
| none-20261223-1453 | 96.7 % | 99.6 % | 100 / 109 | 24646 | n/a / n/a | 1 | n/a | n/a | n/a |
| cpu-20261223-1334 | 85 % | 100 % | 847 / 2657 | 17262 | 1 / n/a | 4 | 359 | 446 | chưa quan sát |
| requests-20261223-1419 | 70.8 % | 100 % | 973 / 3723 | 24641 | 1 / n/a | 4 | 336 | 431 | chưa quan sát |

**Định nghĩa mốc** (theo `docs/metrics-plan.md`): T0 = bắt đầu tăng tải, T1 = ECS tăng desired count, T2 = task mới healthy trên ALB, T3 = bắt đầu giảm tải, T4 = desired count về 1.

**Giới hạn:** trạng thái task lấy mẫu khoảng 10–15 giây một lần nên T1/T2/T4 sai số cỡ đó; số liệu CloudWatch theo chu kỳ 1 phút; máy tạo tải: Fargate task k6 trong AWS (ap-southeast-1, 1 vCPU); mỗi chế độ chạy 1 lượt.

## Diễn biến theo phút

### none-20261223-1453

| Giờ | Desired | Healthy | CPU | Request/phút | p95 tại ALB (ms) |
|---|---|---|---|---|---|
| 14:57 | 1 | 1 | 17.6 % | 5844 | 3 |
| 14:58 | 1 | 1 | 70.9 % | 18936 | 40 |
| 14:59 | 1 | 1 | 99.2 % | 23942 | 101 |
| 15:00 | 1 | 1 | 99.1 % | 24204 | 99 |
| 15:01 | 1 | 1 | 98.6 % | 24646 | 99 |
| 15:02 | 1 | 1 | 99.2 % | 24093 | 101 |
| 15:03 | 1 | 1 | 99.1 % | 23691 | 109 |
| 15:04 | 1 | 1 | 99.4 % | 24271 | 100 |
| 15:05 | 1 | 1 | 99.4 % | 24227 | 100 |
| 15:06 | 1 | 1 | 99.2 % | 24213 | 101 |
| 15:07 | 1 | 1 | 79.9 % | 17686 | 89 |
| 15:08 | 1 | 1 | 5.5 % | 404 | 3 |

### cpu-20261223-1334

| Giờ | Desired | Healthy | CPU | Request/phút | p95 tại ALB (ms) |
|---|---|---|---|---|---|
| 13:38 | 1 | 1 | 6.6 % | 1094 | 5 |
| 13:39 | 1 | 1 | 65.6 % | 10594 | 37 |
| 13:40 | 1 | 1 | 99 % | 16120 | 304 |
| 13:41 | 1 | 1 | 99.9 % | 16912 | 378 |
| 13:42 | 1 | 1 | 99.8 % | 17262 | 316 |
| 13:43 | 1 | 1 | 99.1 % | 16679 | 399 |
| 13:44 | 2 | 1 | 99.7 % | 16748 | 383 |
| 13:45 | 2 | 1 | 83.2 % | 16093 | 408 |
| 13:46 | 2 | 2 | 59.4 % | 7455 | 2657 |
| 13:47 | 4 | 2 | 73.3 % | 11964 | 1246 |
| 13:48 | 4 | 3 | 65.8 % | 12752 | 990 |
| 13:49 | 4 | 4 | 50.3 % | 6397 | 473 |
| 13:50 | 4 | 4 | 1.3 % | 0 | n/a |

### requests-20261223-1419

| Giờ | Desired | Healthy | CPU | Request/phút | p95 tại ALB (ms) |
|---|---|---|---|---|---|
| 14:21 | 1 | 1 | 9.4 % | 814 | 5 |
| 14:22 | 1 | 1 | 63.4 % | 9096 | 89 |
| 14:23 | 1 | 1 | 90 % | 21473 | 96 |
| 14:24 | 1 | 1 | 99.5 % | 21999 | 217 |
| 14:25 | 1 | 1 | 98.8 % | 23906 | 106 |
| 14:26 | 1 | 1 | 98.6 % | 23612 | 171 |
| 14:27 | 2 | 1 | 49.3 % | 24641 | 100 |
| 14:28 | 3 | 1 | 59.1 % | 24632 | 100 |
| 14:29 | 3 | 2 | 56.8 % | 6253 | 3723 |
| 14:30 | 3 | 3 | 57 % | 11333 | 2654 |
| 14:31 | 4 | 3 | 47.3 % | 18494 | 710 |
| 14:32 | 4 | 4 | 61.6 % | 9152 | 220 |
| 14:33 | 4 | 4 | 5.8 % | 1 | 5 |

Biểu đồ: mở `loadtest/report/index.html` bằng trình duyệt.
