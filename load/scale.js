import http from 'k6/http';
import { check, sleep } from 'k6';

export const options = {
  stages: [
    { duration: '1m', target: 30 },
    { duration: '3m', target: 30 },
    { duration: '1m', target: 0 },
  ],
};

export default function () {
  const base = __ENV.BASE_URL;
  const response = http.get(`${base}/health`);
  check(response, {
    'frontend health is 200': (result) => result.status === 200,
  });
  const api = http.get(`${base}/api/health`);
  check(api, {
    'backend health is 200': (result) => result.status === 200,
  });
  sleep(0.2);
}
