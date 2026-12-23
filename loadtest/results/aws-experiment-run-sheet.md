# AWS Autoscaling Experiment Run Sheet

> Filled with verified data from `loadtest/results/aws-summary.md` and `loadtest/results/aws/*/meta.json` (executed 2026-12-23). Local Docker Desktop baseline results are tracked separately in `docs/metrics-plan.md` and `loadtest/results/local-browse-20261206-2351.md`.

## Experiment details

| Field | Value |
|---|---|
| Experiment / run IDs | `none-20261223-1453`, `cpu-20261223-1334`, `requests-20261223-1419` (120 VU); `none-20261223-1538`, `cpu-slowstart-20261223-1519` (240 VU) |
| Date / timezone | `2026-12-23` (`UTC+7`, from `13:37:47` to `15:58:59`) |
| AWS region | `ap-southeast-1` |
| Load generator host / network | Fargate task k6 inside AWS `ap-southeast-1` (`1 vCPU` for 120 VU runs; `2 vCPU` for 240 VU runs) |
| ALB listener | Group ALB HTTP `:80` (target group `group14-capstone-ui-tg`, removed when runtime stopped) |
| ECS cluster / service / target group | `group14-capstone-cluster` / `group14-capstone-ui` / `group14-capstone-ui-tg` |
| Application commit | `6031f8e` (`120 VU` runs); `2007398` (`240 VU` runs) |
| Image tag (`ui` on ECS) | `public.ecr.aws/aws-containers/retail-store-sample-ui:1.6.3` |
| k6 version | `k6 v2.4.0 (commit/dd9395906d, go1.27.3, linux/amd64)` |
| Scenario file | `loadtest/scenarios/aws_step.js` |
| VU stages, peak VUs, duration | 120 VU group: `PEAK_VUS=120`, `HOLD=8m`; 240 VU group: `PEAK_VUS=240`, `HOLD=12m` |
| Scale-in / runtime notes | `containerInsights` is `disabled` in `infra/terraform/ecs.tf`; task counts sourced from `tasks.csv` (~10–15 s polling) |

## Scaling configuration

Confirmed from `infra/terraform/autoscaling.tf` and each run's `meta.json`:

| Run ID | Policy (`ui_scaling_mode`) | Metric and target value | Min / max tasks | Cooldown (out / in) | Notes |
|---|---|---|---|---|---|
| `none-20261223-1453` | Baseline (`none`) | None | `1 / 1` | – | 120 VU / `8m`, load gen 1 vCPU |
| `none-20261223-1538` | Baseline (`none`) | None | `1 / 1` | – | 240 VU / `12m`, load gen 2 vCPU |
| `cpu-20261223-1334` | CPU (`cpu`) | `ECSServiceAverageCPUUtilization`, target `50%` | `1 / 4` | `60 s / 120 s` | 120 VU / `8m`, load gen 1 vCPU |
| `cpu-slowstart-20261223-1519` | CPU (`cpu`) + slow start `120 s` | `ECSServiceAverageCPUUtilization`, target `50%` | `1 / 4` | `60 s / 120 s` | 240 VU / `12m`, load gen 2 vCPU |
| `requests-20261223-1419` | ALB request count per target (`requests`) | `ALBRequestCountPerTarget`, target `9000` req/task/min | `1 / 4` | `60 s / 120 s` | 120 VU / `8m`, load gen 1 vCPU |

## Results by run

| Run ID | Policy | Peak VU / hold | Total req / RPS | Success RPS | k6 error rate | p50 / p95 / p99 (ms) | Peak / hold-avg CPU | ALB p95 avg / peak (ms) | ALB 5xx | Max tasks | T1−T0 (s) | T2−T0 (s) | T4−T3 | Evidence folder |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `none-20261223-1453` | `none` | 120 / 8m | 236,594 / 328.4 | 328.4 | 0% | 12 / 99 / 196 | 99.6% / 96.7% | 100 / 109 | n/a | 1 | n/a | n/a | n/a | `loadtest/results/aws/none-20261223-1453/` |
| `cpu-20261223-1334` | `cpu` | 120 / 8m | 150,117 / 208.4 | 208.4 | 0%* | 111 / 704 / 1,678 | 100% / 85% | 847 / 2,657 | 1 | 4 | 359 | 446 | chưa quan sát | `loadtest/results/aws/cpu-20261223-1334/` |
| `requests-20261223-1419` | `requests` | 120 / 8m | 195,435 / 271.4 | 271.4 | 0%* | 11 / 304 / 1,696 | 100% / 70.8% | 973 / 3,723 | 1 | 4 | 336 | 431 | chưa quan sát | `loadtest/results/aws/requests-20261223-1419/` |
| `none-20261223-1538` | `none` | 240 / 12m | 252,713 / 263.2 | 263.2 | 0%* | 494 / 1,108 / 1,403 | 100% / 99.9% | 1,154 / 1,217 | n/a | 1 | n/a | n/a | n/a | `loadtest/results/aws/none-20261223-1538/` |
| `cpu-slowstart-20261223-1519` | `cpu` + slow start 120 s | 240 / 12m | 399,545 / 416 | 416 | 0%* | 99 / 813 / 1,401 | 100% / 84.1% | 849 / 1,460 | 2 | 4 | 382 | 457 | chưa quan sát | `loadtest/results/aws/cpu-slowstart-20261223-1519/` |

*\*`aws-summary.md` rounds k6 error rate to `0 %`. In `loadtest/report/data.js`, `none-20261223-1538` has raw `failRate ≈ 3.96e-6`, and CloudWatch recorded 1–2 ALB 5xx responses during the autoscaling runs.*

## Scale event timestamps

All timestamps are in `UTC+7` (`meta.json` and `tasks.csv`, polling error ~10–15 s).

| Run ID | Started at | T0: load increase starts | T1−T0 (s) | T2−T0 (s) | T3: load decreases | Ended at | T4 (scale-in) | Notes |
|---|---|---|---|---|---|---|---|---|
| `none-20261223-1453` | `14:56:09` | `14:57:09` | – | – | `15:07:09` | `15:10:24` | – | Fixed 1 task |
| `cpu-20261223-1334` | `13:37:47` | `13:38:47` | `359` | `446` | `13:48:47` | `14:10:47` | chưa quan sát | Reached 4 healthy tasks at `13:49` |
| `requests-20261223-1419` | `14:20:52` | `14:21:52` | `336` | `431` | `14:31:52` | `14:53:55` | chưa quan sát | Reached 4 healthy tasks at `14:32` |
| `none-20261223-1538` | `15:40:42` | `15:41:42` | – | – | `15:55:42` | `15:58:59` | – | Fixed 1 task |
| `cpu-slowstart-20261223-1519` | `15:20:35` | `15:21:35` | `382` | `457` | `15:35:35` | `15:38:53` | chưa quan sát | Missing `tasks.csv` sample at minute `15:30` |

## Comparison and conclusion

| Question | Finding |
|---|---|
| Which 120 VU policy had lower p95 / p99 latency? | `requests` had lower p95 (`304 ms` vs `704 ms` for `cpu`); p99 was nearly tied (`1,696 ms` vs `1,678 ms`). `none` at 120 VU had p95 `99 ms` / p99 `196 ms` in this single run. |
| Which policy had fewer errors? | All runs stayed near `0%` k6 error rate; autoscaling runs logged `1–2` ALB 5xx responses during transition. |
| Which policy reacted and became healthy sooner (`T1−T0`, `T2−T0`)? | At 120 VU, `requests` triggered desired-count change `23 s` earlier (`336 s` vs `359 s`) and reached healthy capacity `15 s` earlier (`431 s` vs `446 s`) than `cpu` (within ~10–15 s polling resolution). |
| Scale-in time (`T4−T3`) | Not observed in any of the 3 autoscaling runs; longer post-load observation window required. |
| 240 VU slow start observation | `cpu-slowstart` achieved higher throughput (`416` vs `263.2` RPS) and lower p95 (`813` vs `1,108 ms`) than `none-20261223-1538`, but load-gen vCPU and slow start both changed compared to 120 VU runs. |
| Conclusion and limitations | Single run per mode; only `ui` with mock data ran on AWS; no `T4` scale-in observed; ALB Billing cost not yet attached. |

## Checklist

- [x] Raw run folders saved under `loadtest/results/aws/<mode>-<timestamp>/` (`meta.json`, `k6-summary.json`, `tasks.csv`, `ecs-events.json`, `cloudwatch.json`).
- [x] Summary generated via `scripts/experiment/build-report.ps1` (`loadtest/results/aws-summary.md` and `loadtest/report/data.js`).
- [x] Result clearly labeled AWS; local Docker results kept separate.
- [ ] CloudWatch dashboard screenshots, ECS Events, and Alarms saved with timestamps.
- [ ] Actual AWS Billing / cost estimate confirmed with A.
- [ ] Scale-in (`T4−T3`) follow-up run decision confirmed with A.
