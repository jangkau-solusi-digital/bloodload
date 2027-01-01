#!/usr/bin/env bash
# Check HTTPS, client certificates, and HTTP/2 connection reuse against a counting loopback server.
# Requires node, openssl, jq, and curl.
# Usage: bash tests/tls.sh
set -euo pipefail

readonly REQUESTS=40
readonly WORKERS=4

cleanup() {
  if [[ -n "$server_pid" ]]; then
    kill -TERM "$server_pid" 2>/dev/null || :
    wait "$server_pid" 2>/dev/null || :
  fi
  rm -rf -- "$scratch"
}

issue_certificate() {
  local name=$1
  openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj /CN=localhost \
    -keyout "$scratch/$name-key.pem" -out "$scratch/$name.csr" 2> /dev/null
  openssl x509 -req -in "$scratch/$name.csr" -CA "$scratch/ca.pem" -CAkey "$scratch/ca-key.pem" \
    -CAcreateserial -days 1 -extfile "$scratch/names" -out "$scratch/$name.pem" 2> /dev/null
}

create_certificates() {
  printf 'subjectAltName=DNS:localhost,IP:127.0.0.1\n' > "$scratch/names"
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 \
    -subj '/CN=Bloodload test CA' -keyout "$scratch/ca-key.pem" -out "$scratch/ca.pem" 2> /dev/null
  issue_certificate server
  issue_certificate client
}

start_server() {
  node tests/tls-server.mjs "$scratch" > "$scratch/ports" &
  server_pid=$!
  for _ in {1..100}; do
    if [[ -s "$scratch/ports" ]]; then
      break
    fi
    sleep 0.05
  done
  read -r tls_port mtls_port h2c_port stats_port < "$scratch/ports"
}

run_attack() {
  timeout 20 ./dist/bloodload attack --report json "$@" > "$scratch/report.json"
}

attack() {
  run_attack -n "$REQUESTS" -c "$WORKERS" "$@"
}

# Applies a jq condition to the last report and the server's counters, then resets the counters.
expect() {
  local label=$1 condition=$2
  curl --fail --silent --show-error --max-time 5 "http://127.0.0.1:$stats_port" > "$scratch/stats.json"
  if ! jq -ne --argjson sent "$REQUESTS" --argjson workers "$WORKERS" \
    --slurpfile reports "$scratch/report.json" --slurpfile stats "$scratch/stats.json" \
    "\$reports[0] as \$report | \$stats[0] as \$server | $condition" > /dev/null; then
    printf 'FAIL %s: %s\n' "$label" "$condition" >&2
    cat "$scratch/report.json" "$scratch/stats.json" >&2
    return 1
  fi
  printf 'ok %s\n' "$label"
}

verify_reuse() {
  local reused="\$report.successes == \$sent and .requests == \$sent and .connections <= \$workers"
  attack --cacert "$scratch/ca.pem" "https://localhost:$tls_port/"
  expect 'HTTPS reuses connections' "\$server.tls | $reused and .http2 == 0"

  attack --cacert "$scratch/ca.pem" --http2 "https://localhost:$tls_port/"
  expect 'HTTP/2 over TLS reuses connections' "\$server.tls | $reused and .http2 == \$sent"

  attack --h2c -m POST -d hello "http://127.0.0.1:$h2c_port/"
  expect 'h2c reuses connections and sends bodies' \
    "\$server.h2c | $reused and .http2 == \$sent and .bodyBytes == 5 * \$sent"

  attack --cacert "$scratch/ca.pem" --no-keepalive "https://localhost:$tls_port/"
  expect 'disabled keep-alive opens a connection per request' \
    "\$report.successes == \$sent and \$server.tls.connections == \$sent"
}

verify_certificates() {
  attack --cacert "$scratch/ca.pem" --cert "$scratch/client.pem" --key "$scratch/client-key.pem" \
    --http2 "https://localhost:$mtls_port/"
  expect 'a client certificate is accepted' \
    "\$report.successes == \$sent and \$server.mtls.connections <= \$workers"

  attack --cacert "$scratch/ca.pem" "https://localhost:$mtls_port/"
  expect 'a missing client certificate is rejected' \
    "\$report.transport_errors == \$sent and \$server.mtls.requests == 0"

  local status=0
  attack --error-basis-points 0 "https://localhost:$tls_port/" || status=$?
  test "$status" -eq 1
  expect 'an unknown CA fails the error budget' \
    "\$report.transport_errors == \$sent and \$server.tls.requests == 0"
}

verify_scenario() {
  cat > "$scratch/session.toml" << EOF
url = "https://localhost:$tls_port/account"
requests = $REQUESTS
concurrency = $WORKERS
deadline_ms = 2000
p95_ms = 1000
error_basis_points = 0

[transport]
http2 = true
cacert = "$scratch/ca.pem"

[[setup]]
url = "https://localhost:$tls_port/login"
capture_cookies = true

[setup.capture_headers]
Authorization = "X-Session-Token"
EOF
  ./dist/bloodload check "$scratch/session.toml"
  timeout 20 ./dist/bloodload run "$scratch/session.toml" --report json > "$scratch/report.json"
  expect 'a TOML scenario logs in and runs over HTTP/2' \
    "\$report.passed and \$report.successes == \$sent and \$server.tls.http2 == \$sent + 1"
}

verify_overrides() {
  attack --insecure --host shop.example "https://127.0.0.1:$tls_port/"
  expect 'an insecure run sends the chosen host' \
    "\$report.successes == \$sent and \$server.tls.lastHost == \"shop.example\""
}

verify_failures() {
  printf 'GET http://127.0.0.1:%s/\nGET http://127.0.0.1:%s/drop\n' "$h2c_port" "$h2c_port" > "$scratch/targets"
  run_attack -n "$REQUESTS" -c 1 --h2c --targets "$scratch/targets"
  expect 'a dropped HTTP/2 request is not replayed' \
    "\$report.successes == \$sent / 2 and \$report.transport_errors == \$sent / 2 and \$server.h2c.requests == \$sent"

  run_attack -n 4 -c 2 -t 200ms --cacert "$scratch/ca.pem" --http2 "https://localhost:$tls_port/stall"
  expect 'a stalled HTTP/2 stream times out' "\$report.timeouts == 4 and \$server.tls.requests == 4"
}

main() {
  scratch="$(mktemp -d)"
  server_pid=
  trap cleanup EXIT
  create_certificates
  start_server
  verify_reuse
  verify_certificates
  verify_scenario
  verify_overrides
  verify_failures
}

main "$@"
