#!/usr/bin/env bash
# Build the images, run unit checks, boot the local stack, and smoke-test it.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

if [[ -z "${POSTGRES_PASSWORD:-}" && ! -e .env ]]; then
  if ! command -v openssl >/dev/null 2>&1; then
    echo "Create .env from .env.example and set POSTGRES_PASSWORD." >&2
    exit 1
  fi
  password="$(openssl rand -hex 16)"
  umask 077
  cat > .env <<EOF
POSTGRES_USER=taskboard
POSTGRES_DB=taskboard
POSTGRES_PASSWORD=${password}
EOF
  echo "Wrote a local database password to .env"
fi

docker compose config --quiet

npm ci
npm run lint
npm run format:check
npm ci --prefix backend
npm test --prefix backend

docker compose build
docker compose up -d --wait
trap 'docker compose down' EXIT

./scripts/smoke-test.sh "http://127.0.0.1:8080"
echo "Local build and smoke test passed"
