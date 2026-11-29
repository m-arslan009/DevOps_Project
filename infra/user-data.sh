#!/bin/bash
# Launch-template user data. Paste this whole file into the template.
# Line endings must be LF. The script installs Docker, reads the image tag
# and the database secret, then starts the same compose file as
# infra/docker-compose.prod.yml.
set -euo pipefail
umask 077
exec > >(tee /var/log/taskboard-bootstrap.log | logger -t taskboard) 2>&1
echo "Taskboard bootstrap started"

dnf install -y docker python3 amazon-cloudwatch-agent
systemctl enable --now docker
mkdir -p /usr/libexec/docker/cli-plugins
curl -fsSL -o /usr/libexec/docker/cli-plugins/docker-compose \
  https://github.com/docker/compose/releases/download/v2.32.4/docker-compose-linux-x86_64
chmod 0755 /usr/libexec/docker/cli-plugins/docker-compose

token="$(curl -fsS -X PUT "http://169.254.169.254/latest/api/token" \
  -H "X-aws-ec2-metadata-token-ttl-seconds: 21600")"
region="$(curl -fsS -H "X-aws-ec2-metadata-token: ${token}" \
  http://169.254.169.254/latest/meta-data/placement/region)"
instance_id="$(curl -fsS -H "X-aws-ec2-metadata-token: ${token}" \
  http://169.254.169.254/latest/meta-data/instance-id)"
account="$(aws sts get-caller-identity --query Account --output text)"

aws ecr get-login-password --region "$region" \
  | docker login --username AWS --password-stdin "${account}.dkr.ecr.${region}.amazonaws.com"

back_tag="$(aws ssm get-parameter --region "$region" \
  --name /taskboard/backend/image-tag --query Parameter.Value --output text)"
front_tag="$(aws ssm get-parameter --region "$region" \
  --name /taskboard/frontend/image-tag --query Parameter.Value --output text)"

mkdir -p /opt/taskboard
chmod 700 /opt/taskboard
aws secretsmanager get-secret-value --region "$region" --secret-id taskboard/db \
  --query SecretString --output text > /opt/taskboard/db.json
chmod 600 /opt/taskboard/db.json

python3 - "$region" "$account" "$back_tag" "$front_tag" "$instance_id" <<'PY'
import json
import sys

region, account, back_tag, front_tag, instance_id = sys.argv[1:]
secret = json.load(open("/opt/taskboard/db.json", encoding="utf-8"))
username = secret.get("username") or secret["user"]
database = secret.get("dbname") or secret.get("database") or "taskboard"
project_env = "\n".join(
    [
        f"AWS_REGION={region}",
        f"LOG_STREAM={instance_id}",
        f"BACKEND_IMAGE={account}.dkr.ecr.{region}.amazonaws.com/taskboard-backend:{back_tag}",
        f"FRONTEND_IMAGE={account}.dkr.ecr.{region}.amazonaws.com/taskboard-frontend:{front_tag}",
        "",
    ]
)
backend_env = "\n".join(
    [
        f"DB_HOST={secret['host']}",
        f"DB_PORT={secret.get('port', 5432)}",
        f"DB_USER={username}",
        f"DB_PASSWORD={secret['password']}",
        f"DB_NAME={database}",
        f"APP_VERSION={back_tag}",
        f"GIT_SHA={back_tag}",
        "",
    ]
)
with open("/opt/taskboard/.env", "w", encoding="utf-8") as handle:
    handle.write(project_env)
with open("/opt/taskboard/backend.env", "w", encoding="utf-8") as handle:
    handle.write(backend_env)
PY
rm -f /opt/taskboard/db.json
chmod 600 /opt/taskboard/.env /opt/taskboard/backend.env

cat > /opt/taskboard/compose.yaml <<'EOF'
name: taskboard

services:
  backend:
    image: ${BACKEND_IMAGE:?set BACKEND_IMAGE}
    restart: unless-stopped
    env_file:
      - path: ./backend.env
        format: raw
    environment:
      PORT: "3000"
      DB_SSL: "true"
    ports:
      - "3000:3000"
    logging:
      driver: awslogs
      options:
        awslogs-region: ${AWS_REGION:?set AWS_REGION}
        awslogs-group: /taskboard/backend
        awslogs-stream: ${LOG_STREAM:?set LOG_STREAM}
        awslogs-create-group: "true"
    healthcheck:
      test:
        [
          "CMD",
          "node",
          "-e",
          "fetch('http://127.0.0.1:3000/ready').then((r)=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))",
        ]
      interval: 15s
      timeout: 5s
      retries: 8
      start_period: 20s

  frontend:
    image: ${FRONTEND_IMAGE:?set FRONTEND_IMAGE}
    restart: unless-stopped
    depends_on:
      backend:
        condition: service_healthy
    ports:
      - "8080:8080"
    logging:
      driver: awslogs
      options:
        awslogs-region: ${AWS_REGION:?set AWS_REGION}
        awslogs-group: /taskboard/frontend
        awslogs-stream: ${LOG_STREAM:?set LOG_STREAM}
        awslogs-create-group: "true"
    healthcheck:
      test: ["CMD", "wget", "-q", "-O", "-", "http://127.0.0.1:8080/health"]
      interval: 15s
      timeout: 5s
      retries: 5
      start_period: 5s
EOF

mkdir -p /opt/aws/amazon-cloudwatch-agent/etc
cat > /opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json <<'EOF'
{
  "metrics": {
    "append_dimensions": {
      "AutoScalingGroupName": "${aws:AutoScalingGroupName}",
      "InstanceId": "${aws:InstanceId}"
    },
    "metrics_collected": {
      "mem": {
        "measurement": ["mem_used_percent"],
        "metrics_collection_interval": 60
      }
    }
  }
}
EOF

/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
  -a fetch-config -m ec2 -s \
  -c file:/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json

cd /opt/taskboard
attempt=1
until docker compose --env-file /opt/taskboard/.env -f /opt/taskboard/compose.yaml up -d; do
  if (( attempt >= 5 )); then
    echo "docker compose failed" >&2
    exit 1
  fi
  attempt=$((attempt + 1))
  sleep 15
done

echo "Taskboard bootstrap finished"
