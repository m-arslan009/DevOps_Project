#!/usr/bin/env bash
# Post-deploy smoke test. Usage: smoke-test.sh <base-url>
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: smoke-test.sh <base-url>" >&2
  exit 2
fi

base="${1%/}"
retries="${SMOKE_RETRIES:-1}"

require_ok() {
  local url="$1"
  local pattern="$2"
  local body
  body="$(curl -fsS --retry 3 --retry-delay 2 --retry-all-errors "$url")"
  if ! printf '%s' "$body" | grep -q "$pattern"; then
    echo "Unexpected response from ${url}: ${body}" >&2
    return 1
  fi
}

run_once() {
  echo "Checking ${base}/health"
  require_ok "${base}/health" '"service":"frontend"'

  echo "Checking ${base}/api/health"
  require_ok "${base}/api/health" '"service":"backend"'

  local title created id
  title="smoke-$(date +%s)"
  echo "Creating task ${title}"
  created="$(curl -fsS --retry 3 --retry-delay 2 --retry-all-errors \
    -X POST "${base}/api/tasks" \
    -H 'content-type: application/json' \
    --data "{\"title\":\"${title}\"}")"
  if ! printf '%s' "$created" | grep -q "$title"; then
    echo "Create task failed: ${created}" >&2
    return 1
  fi

  id="$(printf '%s' "$created" | sed -n 's/.*"id":[[:space:]]*\([0-9][0-9]*\).*/\1/p')"
  if [[ -z "$id" ]]; then
    echo "Could not read task id from ${created}" >&2
    return 1
  fi

  echo "Deleting task ${id}"
  curl -fsS -X DELETE "${base}/api/tasks/${id}" -o /dev/null
  echo "Smoke test passed against ${base}"
}

attempt=1
while true; do
  set +e
  (
    set -euo pipefail
    run_once
  )
  status=$?
  set -e
  if (( status == 0 )); then
    exit 0
  fi
  if (( attempt >= retries )); then
    echo "Smoke test failed after ${attempt} attempt(s)." >&2
    exit 1
  fi
  echo "Smoke test attempt ${attempt} failed. Retrying." >&2
  attempt=$((attempt + 1))
  sleep 15
done
