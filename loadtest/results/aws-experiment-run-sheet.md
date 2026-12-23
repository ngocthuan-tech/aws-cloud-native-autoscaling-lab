# AWS Autoscaling Experiment Run Sheet

> Pre-filled template with known defaults from `infra/terraform/` and `docs/experiment-runbook.md`. Do **not** run load against the group ALB until A confirms the target, limits, error threshold, and time window. Leave measured fields blank until actual AWS runs complete.

## Experiment details

| Field | Value |
|---|---|
| Experiment / run ID | *(e.g. `none-1`, `cpu-1`, `requests-1`)* |
| Start and end time, timezone | *(record UTC+7 and/or UTC consistently across all logs)* |
| AWS region | `ap-southeast-1` |
| Load generator host / network | *(Windows host, home network — Vietnam to `ap-southeast-1`, or update if changed)* |
| ALB URL / listener | *(fill from `terraform output alb_url` when `enable_runtime = true`; HTTP :80)* |
| ECS cluster / service / target group | `group14-capstone-cluster` / `group14-capstone-ui` / `group14-capstone-ui-tg` |
| Application commit | *(fill exact commit SHA at run time; note `main` synced at `20a5560` as of 2026-12-20)* |
| Image tag and digest (`ui` on ECS) | `public.ecr.aws/aws-containers/retail-store-sample-ui:1.6.3` *(digest: fill at run time)* |
| k6 version | `v2.3.0` *(confirm on load generator before run)* |
| Scenario file | `loadtest/scenarios/aws_step.js` |
| VU stages, peak VUs, duration, think time | `1m → 5 VUs` → `2m → PEAK_VUS` (default `40`) → `HOLD` (default `6m`) → `1m → 0 VUs`; `sleep(0.5)` |
| Test window and load limit approved by A | *(pending A confirmation)* |
| Stop condition agreed with A | *(pending A confirmation; `stop-runtime.ps1` after run)* |
| Agreed pass/fail thresholds | *(pending A confirmation — align `docs/metrics-plan.md` `rate<0.01` vs `aws_step.js` `rate<0.05` and `p(95)<1000ms`)* |

## Scaling configuration

Default values from `infra/terraform/autoscaling.tf` (confirm with A before running):

| Run ID | Policy (`ui_scaling_mode`) | Metric and target value | Min / max tasks | Cooldown (out / in) | Notes |
|---|---|---|---|---|---|
| | Baseline (`none`) | None | `1 / 1` | – | Reference capacity for 1 task |
| | CPU (`cpu`) | `ECSServiceAverageCPUUtilization`, target `50%` | `1 / 4` | `60 s / 120 s` | Target tracking |
| | ALB request count per target (`requests`) | `ALBRequestCountPerTarget`, target `1500` req/task/min | `1 / 4` | `60 s / 120 s` | Target tracking |

## Results by run

| Run ID | Policy | Total requests / request rate | Successful request rate | Errors: total, 4xx, 5xx, timeout | Error rate | p50 / p95 / p99 latency | Peak CPU / memory | Desired / running / pending tasks; max tasks | ALB response time / healthy targets | T1-T0 | T2-T0 | T4-T3 | Summary JSON / dashboard evidence |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| | Baseline (`none`) | | | | | | | | | – | – | – | |
| | CPU (`cpu`) | | | | | | | | | | | | |
| | ALB request count per target (`requests`) | | | | | | | | | | | | |

## Scale event timestamps

Use the same timezone for all timestamps. If a timestamp is estimated, record the source and method.

| Run ID | T0: load increase starts | T1: ECS scale event / desired count changes | T2: new task is healthy and receives traffic | T3: load decreases | T4: tasks return to baseline | Event source / notes |
|---|---|---|---|---|---|---|
| Baseline (`none`) | | – | – | | – | Fixed 1 task |
| CPU (`cpu`) | | | | | | |
| ALB request count per target (`requests`) | | | | | | |

## Comparison and conclusion

| Question | Finding |
|---|---|
| Baseline 1-task capacity (RPS before p95 / error spike) | |
| Which policy had lower p95 / p99 latency? | |
| Which policy had fewer errors? | |
| Which policy reached ready capacity sooner (`T1-T0`, `T2-T0`)? | |
| Scale-in time (`T4-T3`) and any drain errors | |
| Maximum task count, task-minutes, and estimated cost per run | |
| Differences between runs or environmental issues | |
| Conclusion and limitations | |

## Pre-run checklist

- [ ] A approved the ALB target, time window, VU/duration limits, stop conditions, and error threshold (`1%` vs `5%`).
- [ ] ECS service (`group14-capstone-ui`), target group (`group14-capstone-ui-tg`), image tag/digest, and scaling configuration are recorded.
- [ ] CloudWatch dashboard (`observability/cloudwatch-dashboard.json`) is imported with active `<ALB_SUFFIX>` / `<TG_SUFFIX>` and visible before the run (note whether `containerInsights` is enabled in `ecs.tf`).
- [ ] The service has returned to the agreed baseline (1 healthy task, HTTP 200) before starting.
- [ ] The same application version and k6 workload (`PEAK_VUS`, `HOLD`) are used for all three modes.
- [ ] The active policy (`ui_scaling_mode`) for this run is confirmed with A.

## Evidence checklist

- [ ] Raw run folders saved under `loadtest/results/aws/<mode>-<timestamp>/` (`meta.json`, `k6-summary.json`, `tasks.csv`, `ecs-events.json`, `cloudwatch.json`).
- [ ] CloudWatch dashboard screenshots saved with timestamps and `T0–T4` context (plus ECS Events and CloudWatch Alarms).
- [ ] Summary generated via `scripts/experiment/build-report.ps1` (`loadtest/results/aws-summary.md` and `loadtest/report/data.js`).
- [ ] Costs or cost estimate recorded from AWS Billing / agreed source.
- [ ] `scripts/experiment/stop-runtime.ps1` executed after the session (`terraform output alb_url` is `null`).
- [ ] Result is clearly labeled AWS; local Docker results are reported separately.
