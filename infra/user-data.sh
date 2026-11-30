#!/bin/bash
# The runtime template renderer inserts infra/docker-compose.prod.yml here.
set -euo pipefail
umask 077
exec > >(tee /var/log/taskboard-bootstrap.log | logger -t taskboard) 2>&1

retry() {
  local attempt
  for attempt in 1 2 3 4 5; do
    if "$@"; then return 0; fi
    if (( attempt < 5 )); then sleep 10; fi
  done
  return 1
}

retry dnf install -y docker python3
systemctl enable --now docker
systemctl enable --now amazon-ssm-agent
mkdir -p /usr/libexec/docker/cli-plugins /opt/taskboard
chmod 700 /opt/taskboard
compose=/usr/libexec/docker/cli-plugins/docker-compose
retry curl -fsSL --max-time 60 -o "$compose" \
  https://github.com/docker/compose/releases/download/v2.32.4/docker-compose-linux-x86_64
printf '%s  %s\n' ed1917fb54db184192ea9d0717bcd59e3662ea79db48bff36d3475516c480a6b "$compose" | sha256sum --check --status
chmod 0755 "$compose"

metadata=http://169.254.169.254/latest
token="$(curl -fsS -X PUT "$metadata/api/token" -H 'X-aws-ec2-metadata-token-ttl-seconds: 300')"
read_metadata() {
  curl -fsS -H "X-aws-ec2-metadata-token: $token" "$metadata/meta-data/$1"
}
region="$(read_metadata placement/region)"
instance_id="$(read_metadata instance-id)"
export AWS_DEFAULT_REGION="$region"
account="$(retry aws sts get-caller-identity --query Account --output text)"
registry="$account.dkr.ecr.$region.amazonaws.com"

cd /opt/taskboard
release="$(retry aws ssm get-parameter --name /taskboard/backend/image-tag --query Parameter.Value --output text)"
retry aws secretsmanager get-secret-value --secret-id taskboard/db --query SecretString --output text > db.json
trap 'rm -f db.json; docker logout "$registry" >/dev/null 2>&1 || true' EXIT

python3 - "$region" "$registry" "$instance_id" "$release" <<'PY'
import json
import pathlib
import re
import sys

region, registry, instance_id, encoded_release = sys.argv[1:]
release = json.loads(encoded_release)
for service in ("backend", "frontend"):
    if not re.fullmatch(r"sha256:[0-9a-f]{64}", release[service]):
        raise ValueError("Invalid release digest")

secret = json.loads(pathlib.Path("db.json").read_text(encoding="utf-8"))
project = {
    "AWS_REGION": region,
    "LOG_STREAM": instance_id,
    **{f"{service.upper()}_IMAGE": f"{registry}/taskboard-{service}@{release[service]}"
       for service in ("backend", "frontend")},
}
backend = {
    "DB_HOST": secret["host"],
    "DB_PORT": secret["port"],
    "DB_USER": secret["username"],
    "DB_PASSWORD": secret["password"],
    "DB_NAME": secret.get("dbname") or "taskboard",
    "APP_VERSION": release["tag"],
}

for filename, values in ((".env", project), ("backend.env", backend)):
    if any("\r" in str(value) or "\n" in str(value) for value in values.values()):
        raise ValueError("Unexpected line break in runtime configuration")
    pathlib.Path(filename).write_text(
        "".join(f"{key}={value}\n" for key, value in values.items()),
        encoding="utf-8",
    )
PY
rm -f db.json

cat > compose.yaml <<'COMPOSE'
__TASKBOARD_COMPOSE__
COMPOSE

retry aws ecr get-login-password | docker login --username AWS --password-stdin "$registry"
retry docker compose pull
docker compose up --detach --wait --wait-timeout 240
echo "TaskBoard bootstrap finished."
