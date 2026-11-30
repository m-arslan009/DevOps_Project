#!/usr/bin/env bash
# Dump the local Compose database into backups/.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

mkdir -p backups
stamp="$(date +%Y%m%d-%H%M%S)"
output="backups/taskboard-${stamp}.sql"

docker compose exec -T db sh -c '
  exec pg_dump -U "$POSTGRES_USER" --no-owner --no-privileges "$POSTGRES_DB"
' >"$output"

if [[ ! -s "$output" ]]; then
  echo "Backup file is empty: ${output}" >&2
  exit 1
fi

echo "Wrote ${output}"
