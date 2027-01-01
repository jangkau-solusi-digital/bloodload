import http from 'k6/http';

const { URL, METHOD, COUNT, WORKERS, RATE, SECONDS, BODY_BYTES } = __ENV;
const body = Number(BODY_BYTES) > 0 ? 'x'.repeat(Number(BODY_BYTES)) : null;
const params = { timeout: '5s', headers: body ? { 'Content-Type': 'text/plain' } : {} };

const closed = {
  executor: 'shared-iterations', vus: Number(WORKERS), iterations: Number(COUNT), maxDuration: '60s',
};
const open = {
  executor: 'constant-arrival-rate', rate: Number(RATE), timeUnit: '1s', duration: `${SECONDS}s`,
  preAllocatedVUs: Number(WORKERS),
};

export const options = {
  scenarios: { load: Number(RATE) > 0 ? open : closed },
  insecureSkipTLSVerify: true,
  maxRedirects: 0,
};

export default function () {
  http.request(METHOD, URL, body, params);
}

export function handleSummary(data) {
  return { stdout: JSON.stringify(data) };
}
