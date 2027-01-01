#!/usr/bin/env bash
# Check that ramped rates and worker counts follow their schedule against a loopback fixture.
# Requires jq.
# Usage: bash tests/ramp.sh
set -euo pipefail

cleanup() {
  if [[ -n "$fixture_pid" ]]; then
    kill -TERM "$fixture_pid" 2>/dev/null || :
    wait "$fixture_pid" || :
  fi
  rm -rf -- "$scratch"
}

start_fixture() {
  ./dist/bloodload-fixture > "$scratch/address" &
  fixture_pid=$!
  for _ in {1..100}; do
    if [[ -s "$scratch/address" ]]; then
      break
    fi
    sleep 0.05
  done
  read -r address < "$scratch/address"
}

# A linear ramp from zero schedules a quarter of its requests in its first half.
verify_rate_ramp() {
  timeout 15 ./dist/bloodload attack -c 4 --rate-stage 1s:200 --rate-stage 500ms:200 --rate-stage 0:20 \
    --rate-stage 500ms:20 --report ndjson "$address/healthz" > "$scratch/rate.ndjson"
  jq -se '
    (.[-1].report) as $report
    | map(select(.kind == "result")) as $results
    | ($results | map(select(.start_ns < 500000000)) | length) as $early
    | ($report.stages | map(.scheduled)) == [100, 100, 0, 10]
      and $report.scheduled == 210
      and $report.attempts + $report.dropped == 210
      and $report.successes >= 190
      and $early >= 15 and $early <= 35
  ' "$scratch/rate.ndjson"
  ./dist/bloodload report "$scratch/rate.ndjson" > "$scratch/rate.txt"
  grep -Fq '0 to 200 req/s over 1.0 s' "$scratch/rate.txt"
  grep -Fq 'jump to 20 req/s' "$scratch/rate.txt"
}

verify_worker_ramp() {
  timeout 15 ./dist/bloodload attack -q 20 --worker-stage 500ms:6 --worker-stage 500ms:6 \
    --worker-stage 0:0 --worker-stage 400ms:0 --progress plain --report json "$address/healthz" \
    > "$scratch/workers.json" 2> "$scratch/workers.log"
  jq -e '
    .workers_peak == 6 and .errors == 0 and .stage_unit == "workers"
    and .elapsed_ns >= 1400000000
    and .stages[0].attempts < .stages[1].attempts
    and .stages[3].attempts == 0
  ' "$scratch/workers.json"
  grep -Eq 'stage [1-4]/4 at [0-9]+ workers' "$scratch/workers.log"
}

verify_scenario() {
  ./dist/bloodload check examples/ramp.toml
  sed -e "s|http://127.0.0.1:8080|$address|" -e 's/^duration_ms = .*/duration_ms = 300/' \
    examples/ramp.toml > "$scratch/ramp.toml"
  timeout 15 ./dist/bloodload run "$scratch/ramp.toml" --report json > "$scratch/scenario.json"
  jq -e '.passed and .scheduled == 123 and (.stages | length) == 3' "$scratch/scenario.json"
}

expect_usage_error() {
  local status=0
  ./dist/bloodload attack "$@" "$address/healthz" > "$scratch/rejected" 2> /dev/null || status=$?
  test "$status" -eq 2
  test ! -s "$scratch/rejected"
}

verify_invalid_stages() {
  expect_usage_error --rate-stage 1s:10 -n 5
  expect_usage_error --rate-stage 1s:10 --worker-stage 1s:2
  expect_usage_error --worker-stage 1s:241
  expect_usage_error --worker-stage 1s
}

main() {
  scratch="$(mktemp -d)"
  fixture_pid=
  trap cleanup EXIT
  start_fixture
  verify_rate_ramp
  verify_worker_ramp
  verify_scenario
  verify_invalid_stages
}

main "$@"
