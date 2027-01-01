#!/usr/bin/env bash
# Run the release binaries against a loopback fixture. Requires jq, curl, and util-linux script.
# Usage: bash tests/cli.sh
set -euo pipefail

cleanup() {
  if [[ -n "$metrics_pid" ]]; then
    kill -TERM "$metrics_pid" 2>/dev/null || :
    wait "$metrics_pid" || :
  fi
  if [[ -n "$fixture_pid" ]]; then
    kill -TERM "$fixture_pid" 2>/dev/null || :
    wait "$fixture_pid" || :
  fi
  rm -rf -- "$scratch"
}

start_fixture() {
  env -i PATH=/usr/bin:/bin ./dist/bloodload-fixture > "$scratch/address" &
  fixture_pid=$!
  for _ in {1..100}; do
    if [[ -s "$scratch/address" ]]; then
      break
    fi
    sleep 0.05
  done
  read -r address < "$scratch/address"
  test "$(curl --fail --silent --show-error --max-time 5 "$address/healthz")" = ok
}

verify_scenarios() {
  for name in health seeded-failure session; do
    sed "s|http://127.0.0.1:8080|$address|" "examples/$name.toml" > "$scratch/$name.toml"
  done

  ./dist/bloodload check "$scratch/health.toml"
  timeout 15 ./dist/bloodload run "$scratch/health.toml" --report json > "$scratch/health.json"
  jq -e '.schema_version == 1 and .passed and .attempts == 100 and .successes == 100' "$scratch/health.json"
  BLOODLOAD_DEMO_LOGIN=demo-login timeout 15 ./dist/bloodload run "$scratch/session.toml" --report json > "$scratch/session.json"
  jq -e ".passed and .attempts == 100 and .successes == 100" "$scratch/session.json"
  awk '$0 == "[[setup]]" { exit } { print }' "$scratch/session.toml" > "$scratch/no-session.toml"
  local setup_failed=0
  BLOODLOAD_DEMO_LOGIN=wrong timeout 15 ./dist/bloodload run "$scratch/session.toml" --report json > "$scratch/setup-failed.json" || setup_failed=$?
  test "$setup_failed" -eq 2
  test ! -s "$scratch/setup-failed.json"
  local unauthorized=0
  timeout 15 ./dist/bloodload run "$scratch/no-session.toml" --report json > "$scratch/unauthorized.json" || unauthorized=$?
  test "$unauthorized" -eq 1
  jq -e '.statuses | any(.status == 401 and .count == 100)' "$scratch/unauthorized.json"

  local status=0
  timeout 15 ./dist/bloodload run "$scratch/seeded-failure.toml" --report json > "$scratch/failure.json" || status=$?
  test "$status" -eq 1
  jq -e '
    .schema_version == 1 and (.passed | not) and .p95_passed and
    (.error_rate_passed | not) and .attempts == 100 and .latency_samples == 90 and
    .error_limit_basis_points == 500 and .error_rate_percent == 10 and
    .timeouts == 0 and .transport_errors == 0 and
    (.statuses | any(.status == 503 and .count == 10))
  ' "$scratch/failure.json"

  sed 's/^method = "GET"/method = "POST"/' "$scratch/health.toml" > "$scratch/post.toml"
  printf '\nbody = "test payload"\n' >> "$scratch/post.toml"
  timeout 15 ./dist/bloodload run "$scratch/post.toml"

  printf '\nunknown_field = true\n' >> "$scratch/health.toml"
  status=0
  ./dist/bloodload run "$scratch/health.toml" --report json > "$scratch/invalid.json" || status=$?
  test "$status" -eq 2
  test ! -s "$scratch/invalid.json"
}

verify_attack() {
  printf 'demo\n' > "$scratch/body"
  ./dist/bloodload attack -n 8 -c 2 -m POST -D "$scratch/body" \
    -a alice:demo -A text/plain -T application/octet-stream \
    -H 'X-Demo: one' -H 'X-Verify: two' --no-keepalive \
    --error-basis-points 0 --report json "$address/inspect" \
    > "$scratch/attack.json" 2> "$scratch/attack.err"
  jq -e '.attempts == 8 and .successes == 8 and .passed and .p95_limit_ns == null' "$scratch/attack.json"
  test ! -s "$scratch/attack.err"

  ./dist/bloodload attack -c 1 -q 20 -z 1500ms --progress plain --report json \
    "$address/healthz" > "$scratch/timed.json" 2> "$scratch/timed.err"
  jq -e '.attempts >= 1 and .attempts <= 31 and .elapsed_ns >= 1500000000 and .errors == 0' "$scratch/timed.json"
  if ! grep -Fq ' done |' "$scratch/timed.err"; then
    cat "$scratch/timed.err" >&2
    return 1
  fi
  if LC_ALL=C grep -q $'\x1b' "$scratch/timed.err"; then
    return 1
  fi

  ./dist/bloodload attack -n 3 --ascii --color never "$address/healthz" > "$scratch/summary"
  grep -Fq 'Latency (successful requests)' "$scratch/summary"
  if ! awk '/[|][[:space:]]+#+[[:space:]]+[0-9]+$/ { count += $NF } END { exit (count != 3) }' "$scratch/summary"; then
    cat "$scratch/summary" >&2
    return 1
  fi

  local status=0
  ./dist/bloodload attack -n 2 -z 1s "$address/healthz" > "$scratch/conflict" || status=$?
  test "$status" -eq 2
  test ! -s "$scratch/conflict"

  status=0
  ./dist/bloodload attack -n 2 --error-basis-points 0 "$address/missing" > "$scratch/failed" || status=$?
  test "$status" -eq 1
  grep -q '^FAIL error rate:' "$scratch/failed"
}

verify_terminal() {
  local script_version
  if ! script_version=$(script --version 2> /dev/null) || [[ "$script_version" != *util-linux* ]]; then
    printf 'Skipping terminal checks: they need util-linux script.\n'
    return
  fi
  local attack="./dist/bloodload attack -c 2 --error-basis-points 0 $address/healthz"
  env -u NO_COLOR TERM=xterm script -qefc "$attack -z 800ms -q 10" /dev/null > "$scratch/terminal"
  grep -aFq 'active' "$scratch/terminal"
  grep -aFq $'\x1b[32mPASS' "$scratch/terminal"
  grep -aFq '████' "$scratch/terminal"

  NO_COLOR=1 TERM=xterm script -qefc "$attack -n 2 --ascii --progress never" /dev/null > "$scratch/plain"
  if LC_ALL=C grep -aq $'\x1b' "$scratch/plain"; then
    return 1
  fi
  grep -Fq '#' "$scratch/plain"
}

verify_arrivals_and_reports() {
  printf 'GET %s/healthz\nGET %s/missing\n' "$address" "$address" |
    ./dist/bloodload attack --targets - -n 8 -c 2 --arrival-rate 20 --report ndjson > "$scratch/results.ndjson"
  jq -se '.[-1].report | .scheduled == 8 and .attempts + .dropped == 8' "$scratch/results.ndjson"
  jq -se 'map(select(.kind == "result")) | any(.target_index == 0 and .status == 200) and any(.target_index == 1 and .status == 404)' "$scratch/results.ndjson"
  ./dist/bloodload report "$scratch/results.ndjson" --report json > "$scratch/reread.json"
  jq -e '.attempts > 0 and .scheduled == 8' "$scratch/reread.json"
  ./dist/bloodload encode "$scratch/results.ndjson" > "$scratch/results.csv"
  grep -q '^sequence,target_index,start_ns,elapsed_ns,status,timed_out$' "$scratch/results.csv"
  ./dist/bloodload plot < "$scratch/results.ndjson" > "$scratch/results.html"
  grep -q 'Successful request latency over time' "$scratch/results.html"

  ./dist/bloodload attack "$address/slow" -n 25 -c 1 --arrival-rate 100 --report json > "$scratch/saturated.json"
  jq -e '.scheduled == 25 and .dropped > 0 and .attempts > 0 and .attempts + .dropped == 25' "$scratch/saturated.json"

  jq -nc --arg url "$address/inspect" '{
    method:"POST", url:$url, body:"ZGVtbwo=",
    header:{Authorization:["Basic YWxpY2U6ZGVtbw=="], "X-Demo":["one"],
      "X-Verify":["two"], Accept:["text/plain"], "Content-Type":["application/octet-stream"]}
    }' | ./dist/bloodload attack --targets - --format json -n 2 --report json > "$scratch/json-targets.json"
  jq -e '.attempts == 2 and .successes == 2' "$scratch/json-targets.json"
}

verify_vegeta_results() {
  ./dist/bloodload encode --to vegeta-json "$scratch/results.ndjson" > "$scratch/vegeta.json"
  jq -se 'length > 0 and all(.[]; .method == "GET" and (.timestamp | startswith("20")) and .latency > 0)' "$scratch/vegeta.json"
  ./dist/bloodload report --from-format vegeta-json --report json "$scratch/vegeta.json" > "$scratch/vegeta-report.json"
  jq -se '.[0].attempts == .[1].attempts and .[0].statuses == .[1].statuses' "$scratch/vegeta-report.json" "$scratch/reread.json"

  jq -nc --arg url "$address/healthz" '{
    attack:"demo", seq:42, code:200, timestamp:"2026-07-31T15:04:05.123456789Z",
    latency:1234567, bytes_out:10, bytes_in:2, error:"", body:"b2s=",
    method:"GET", url:$url, headers:{"Content-Type":["text/plain"]}
  }' > "$scratch/vegeta-original.json"
  ./dist/bloodload encode --from-format vegeta-json --to ndjson "$scratch/vegeta-original.json" > "$scratch/vegeta-native.ndjson"
  ./dist/bloodload encode --to vegeta-json "$scratch/vegeta-native.ndjson" > "$scratch/vegeta-reencoded.json"
  jq -se '.[0] == .[1]' "$scratch/vegeta-original.json" "$scratch/vegeta-reencoded.json"

  jq -c '.code = 503 | .error = "503 Service Unavailable"' "$scratch/vegeta-original.json" |
    ./dist/bloodload report --from-format vegeta-json --report json |
    jq -e '.successes == 0 and .transport_errors == 0 and .statuses == [{"status":503,"count":1}]'
}

verify_transport_controls() {
  local port=${address##*:}
  ./dist/bloodload attack "http://bloodload.test:$port/healthz" -n 2 -c 2 \
    --resolve "bloodload.test:$port:127.0.0.1" --report json > "$scratch/curl-resolve.json"
  jq -e '.attempts == 2 and .successes == 2' "$scratch/curl-resolve.json"

  ./dist/bloodload attack "$address/inspect" -n 2 -m POST -a alice:demo \
    -A text/plain -T application/octet-stream -H 'X-Demo: one' -H 'X-Verify: two' \
    -D "$scratch/body" --compressed --report json > "$scratch/curl-post.json"
  jq -e '.attempts == 2 and .successes == 2' "$scratch/curl-post.json"

  local rejected=0
  ./dist/bloodload attack "$address/healthz" -n 1 --redirects 1 -H 'X-Token: demo' \
    > "$scratch/curl-redirect.txt" 2> "$scratch/curl-redirect.log" || rejected=$?
  test "$rejected" -eq 2
  grep -Fq 'redirects require GET or HEAD without custom headers' "$scratch/curl-redirect.log"
}

verify_interrupt() {
  local status=0
  timeout --signal=INT --preserve-status 1 ./dist/bloodload attack -z 1m -c 2 -q 20 --report json \
    "$address/healthz" > "$scratch/interrupted.json" 2> "$scratch/interrupted.log" || status=$?
  test "$status" -eq 130
  jq -e '.interrupted and .attempts > 10 and .errors == 0 and .elapsed_ns < 2000000000' "$scratch/interrupted.json"
  grep -Fq 'press Ctrl+C again' "$scratch/interrupted.log"

  status=0
  timeout --signal=INT --preserve-status 1 ./dist/bloodload attack --arrival-rate 20 -z 1m \
    "$address/healthz" --report json > "$scratch/interrupted.json" 2> /dev/null || status=$?
  test "$status" -eq 130
  jq -e '.scheduled < 40 and .dropped <= 2' "$scratch/interrupted.json"
}

verify_hey_and_vegeta_options() {
  ./dist/bloodload attack -n 3 --arrival-rate 300/1m "$address/healthz" --report json > "$scratch/per-minute.json"
  jq -e '.scheduled == 3 and .attempts == 3 and .elapsed_ns >= 400000000' "$scratch/per-minute.json"

  ./dist/bloodload attack -n 300 -c 150 "$address/healthz" --report json > "$scratch/many.json"
  jq -e '.successes == 300 and .workers_peak == 150 and .bytes_in == 900' "$scratch/many.json"

  ./dist/bloodload attack -n 2 -m POST -d hello --host api.test --local-address 127.0.0.1 \
    --connect-to "api.test:80:127.0.0.1:${address##*:}" http://api.test/healthz --report json > "$scratch/connect.json"
  jq -e '.successes == 2 and .bytes_out == 10' "$scratch/connect.json"

  ./dist/bloodload report --buckets '[0,1ms,1s]' "$scratch/results.ndjson" > "$scratch/buckets.txt"
  grep -Eq '0\.000 - 1\.000 ms \|.*%\)' "$scratch/buckets.txt"
  ./dist/bloodload report --report hdr "$scratch/results.ndjson" > "$scratch/hdr.txt"
  grep -Fq 'Value(ms)  Percentile' "$scratch/hdr.txt"
  ./dist/bloodload plot --title 'A <b> run' "$scratch/results.ndjson" > "$scratch/titled.html"
  grep -Fq '<h1>A &lt;b&gt; run</h1>' "$scratch/titled.html"
}

verify_growth_and_metrics() {
  ./dist/bloodload attack "$address/slow" -z 1800ms -c 1 --arrival-rate 100 \
    --max-workers 4 --prometheus-port 0 --report json > "$scratch/growth.json" 2> "$scratch/metrics.log" &
  metrics_pid=$!
  local endpoint=
  for _ in {1..40}; do
    endpoint="$(awk '/^Prometheus metrics at / { print $4; exit }' "$scratch/metrics.log")"
    if [[ -n "$endpoint" ]]; then break; fi
    sleep 0.05
  done
  [[ "$endpoint" == http://127.0.0.1:*/metrics ]]

  for _ in {1..30}; do
    curl --fail --silent --show-error --max-time 2 "$endpoint" > "$scratch/scrape.txt"
    if grep -q '^bloodload_workers 4$' "$scratch/scrape.txt" &&
       grep -Eq '^bloodload_requests_completed_total [1-9][0-9]*$' "$scratch/scrape.txt"; then
      break
    fi
    sleep 0.05
  done
  grep -q '^bloodload_workers 4$' "$scratch/scrape.txt"
  grep -Eq '^bloodload_requests_completed_total [1-9][0-9]*$' "$scratch/scrape.txt"
  grep -Eq '^bloodload_success_latency_seconds_count [1-9][0-9]*$' "$scratch/scrape.txt"
  grep -q '^bloodload_success_latency_seconds_bucket{le="+Inf"}' "$scratch/scrape.txt"
  grep -Eq '^bloodload_arrivals_dropped_total [1-9][0-9]*$' "$scratch/scrape.txt"
  wait "$metrics_pid"
  metrics_pid=
  jq -e '.workers_peak == 4 and .attempts > 0 and .dropped > 0 and .attempts + .dropped == .scheduled' "$scratch/growth.json"
  if curl --fail --silent --max-time 1 "$endpoint" > /dev/null; then return 1; fi

  ./dist/bloodload attack "$address/healthz" -n 3 -c 1 --arrival-rate 4 --max-workers 4 \
    --report json > "$scratch/no-growth.json"
  jq -e '.workers_peak == 1 and .dropped == 0 and .attempts == 3' "$scratch/no-growth.json"
}

main() {
  scratch="$(mktemp -d)"
  fixture_pid=
  metrics_pid=
  trap cleanup EXIT
  start_fixture
  verify_scenarios
  verify_attack
  verify_terminal
  verify_arrivals_and_reports
  verify_vegeta_results
  verify_transport_controls
  verify_interrupt
  verify_hey_and_vegeta_options
  verify_growth_and_metrics
}

main "$@"
