# AWS Autoscaling Experiment Run Sheet

> Blank template. Fill one row per run. Do not run load against the group ALB until A confirms the target, limits, and time window.

## Experiment details

| Field | Value |
|---|---|
| Experiment / run ID | |
| Start and end time, timezone | |
| AWS region | ap-southeast-1 |
| Load generator host / network | |
| ALB URL / listener | |
| ECS cluster / service / target group | |
| Application commit | |
| UI, Catalog, Cart, Checkout, Orders image tags and digests | |
| k6 version | |
| Scenario file | |
| VU stages, peak VUs, duration, think time | |
| Test window and load limit approved by A | |
| Stop condition agreed with A | |
| Agreed pass/fail thresholds | |

## Scaling configuration

| Run ID | Policy | Metric and target value | Min / max tasks | Cooldown | Notes |
|---|---|---|---|---|---|
| | CPU | | | | |
| | ALB request count per target | | | | |

## Results by run

| Run ID | Policy | Total requests / request rate | Successful request rate | Errors: total, 4xx, 5xx, timeout | Error rate | p50 / p95 / p99 latency | Peak CPU / memory | Desired / running / pending tasks; max tasks | ALB response time / healthy targets | T1-T0 | T2-T0 | T4-T3 | Summary JSON / dashboard evidence |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| | CPU | | | | | | | | | | | | |
| | ALB request count per target | | | | | | | | | | | | |

## Scale event timestamps

Use the same timezone for all timestamps. If a timestamp is estimated, record the source and method.

| Run ID | T0: load increase starts | T1: ECS scale event / desired count changes | T2: new task is healthy and receives traffic | T3: load decreases | T4: tasks return to baseline | Event source / notes |
|---|---|---|---|---|---|---|
| CPU | | | | | | |
| ALB request count per target | | | | | | |

## Comparison and conclusion

| Question | Finding |
|---|---|
| Which policy had lower p95 / p99 latency? | |
| Which policy had fewer errors? | |
| Which policy reached ready capacity sooner? | |
| Maximum task count and estimated cost per run | |
| Differences between runs or environmental issues | |
| Conclusion and limitations | |

## Pre-run checklist

- [ ] A approved the ALB target, time window, VU/duration limits, and stop conditions.
- [ ] ECS service, target group, image version, and scaling configuration are recorded.
- [ ] CloudWatch metrics and dashboard are visible before the run.
- [ ] The service has returned to the agreed baseline before starting.
- [ ] The same application version and k6 workload are used for both policies.
- [ ] The active policy for this run is confirmed with A.

## Evidence checklist

- [ ] k6 summary JSON saved with a unique run ID.
- [ ] CloudWatch dashboard evidence saved with timestamps.
- [ ] ECS scale events and task counts recorded.
- [ ] Costs or cost estimate recorded from the agreed source.
- [ ] Result is clearly labeled AWS; local Docker results are reported separately.
