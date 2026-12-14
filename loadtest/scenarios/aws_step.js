// Kịch bản tải bậc thang cho thí nghiệm autoscaling trên AWS.
// Chạy: k6 run -e BASE_URL=http://<alb-dns> -e RUN_ID=cpu-1 --summary-export loadtest/results/aws-cpu-1.json loadtest/scenarios/aws_step.js
// Tùy chỉnh: -e PEAK_VUS=40 -e HOLD=6m
import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE_URL = __ENV.BASE_URL;
const PEAK = Number(__ENV.PEAK_VUS || 40);
const HOLD = __ENV.HOLD || '6m';

if (!BASE_URL) {
  throw new Error('Thiếu BASE_URL, ví dụ -e BASE_URL=http://group14-alb-xxx.ap-southeast-1.elb.amazonaws.com');
}

export const options = {
  stages: [
    { duration: '1m', target: 5 },             // T0 trước đó: tải nền nhẹ
    { duration: '2m', target: PEAK },          // tăng tải (mốc T0 = lúc bắt đầu bậc này)
    { duration: HOLD, target: PEAK },          // giữ tải đỉnh để quan sát scale out
    { duration: '1m', target: 0 },             // giảm tải (mốc T3)
  ],
  summaryTrendStats: ['avg', 'min', 'med', 'max', 'p(90)', 'p(95)', 'p(99)'],
  // Chỉ ghi nhận, không dừng giữa chừng: baseline không autoscaling có thể lỗi nhiều, đó chính là dữ liệu cần đo.
  thresholds: {
    http_req_failed: [{ threshold: 'rate<0.05', abortOnFail: false }],
    http_req_duration: [{ threshold: 'p(95)<1000', abortOnFail: false }],
  },
  tags: { run_id: __ENV.RUN_ID || 'unnamed' },
};

export default function () {
  const catalog = http.get(`${BASE_URL}/catalog?page=1&size=6`, { tags: { name: 'catalog' } });
  check(catalog, { 'catalog 200': (r) => r.status === 200 });

  const link = catalog.body ? catalog.body.match(/href="\/catalog\/([^"/?]+)"/) : null;
  if (link) {
    const product = http.get(`${BASE_URL}/catalog/${link[1]}`, { tags: { name: 'product_detail' } });
    check(product, { 'product 200': (r) => r.status === 200 });
  }

  sleep(0.5);
}
