// Kịch bản tải tăng đột ngột (spike) cho thí nghiệm autoscaling trên AWS.
// Chạy: k6 run -e BASE_URL=http://<alb-dns> -e RUN_ID=cpu-spike-1 --summary-export loadtest/results/aws-cpu-spike-1.json loadtest/scenarios/aws_spike.js
// Tùy chỉnh: -e BASE_VUS=5 -e PEAK_VUS=40 -e HOLD=3m
import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE_URL = __ENV.BASE_URL;
const BASE_VUS = Number(__ENV.BASE_VUS || 5);
const PEAK_VUS = Number(__ENV.PEAK_VUS || 40);
const HOLD = __ENV.HOLD || '3m';

if (!BASE_URL) {
  throw new Error('Thiếu BASE_URL, ví dụ -e BASE_URL=http://group14-alb-xxx.ap-southeast-1.elb.amazonaws.com');
}

export const options = {
  stages: [
    { duration: '1m', target: BASE_VUS },  // tải nền trước spike
    { duration: '10s', target: PEAK_VUS }, // tăng đột ngột (mốc T0 = lúc bắt đầu bậc này)
    { duration: HOLD, target: PEAK_VUS },  // giữ đỉnh ngắn để quan sát phản ứng scale-out
    { duration: '10s', target: BASE_VUS }, // giảm đột ngột về nền (mốc T3)
    { duration: '1m', target: 0 },         // kết thúc
  ],
  summaryTrendStats: ['avg', 'min', 'med', 'max', 'p(90)', 'p(95)', 'p(99)'],
  // Chỉ ghi nhận, không dừng giữa chừng để thu đủ số liệu độ trễ đuôi và lỗi trong lúc spike.
  thresholds: {
    http_req_failed: [{ threshold: 'rate<0.05', abortOnFail: false }],
    http_req_duration: [{ threshold: 'p(95)<1000', abortOnFail: false }],
  },
  tags: {
    run_id: __ENV.RUN_ID || 'unnamed',
    scenario: 'spike',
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
