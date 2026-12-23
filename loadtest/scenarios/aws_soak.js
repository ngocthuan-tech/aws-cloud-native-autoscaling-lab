// Kịch bản tải ổn định kéo dài (soak) để kiểm tra độ ổn định, rò rỉ bộ nhớ và hành vi autoscaling.
// Chạy: k6 run -e BASE_URL=http://<alb-dns> -e RUN_ID=cpu-soak-1 --summary-export loadtest/results/aws-cpu-soak-1.json loadtest/scenarios/aws_soak.js
// Tùy chỉnh: -e SOAK_VUS=15 -e HOLD=15m
import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE_URL = __ENV.BASE_URL;
const SOAK_VUS = Number(__ENV.SOAK_VUS || 15);
const HOLD = __ENV.HOLD || '15m';

if (!BASE_URL) {
  throw new Error('Thiếu BASE_URL, ví dụ -e BASE_URL=http://group14-alb-xxx.ap-southeast-1.elb.amazonaws.com');
}

export const options = {
  stages: [
    { duration: '2m', target: SOAK_VUS }, // tăng dần lên mức tải ổn định (mốc T0)
    { duration: HOLD, target: SOAK_VUS }, // giữ tải kéo dài
    { duration: '1m', target: 0 },        // hạ tải (mốc T3)
  ],
  summaryTrendStats: ['avg', 'min', 'med', 'max', 'p(90)', 'p(95)', 'p(99)'],
  // Chỉ ghi nhận, không dừng giữa chừng để thấy xu hướng độ trễ/lỗi suốt thời gian chạy.
  thresholds: {
    http_req_failed: [{ threshold: 'rate<0.05', abortOnFail: false }],
    http_req_duration: [{ threshold: 'p(95)<1000', abortOnFail: false }],
  },
  tags: {
    run_id: __ENV.RUN_ID || 'unnamed',
    scenario: 'soak',
  },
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
