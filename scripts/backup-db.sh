#!/usr/bin/env bash
# Dump the local Compose database into backups/.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

mkdir -p backups
stamp="$(date +%Y%m%d-%H%M%S)"
output="backups/taskboard-${stamp}.sql"

docker compose exec -T db pg_dump -U taskboard --no-owner --no-privileges taskboard >"$output"

if [[ ! -s "$output" ]]; then
  echo "Backup file is empty: ${output}" >&2
  exit 1
fi

echo "Wrote ${output}"
