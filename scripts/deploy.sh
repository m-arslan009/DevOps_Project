#!/usr/bin/env bash
# Point the running fleet at IMAGE_TAG and roll the Auto Scaling group.
set -euo pipefail

if [[ -z "${AWS_REGION:-}" || -z "${IMAGE_TAG:-}" ]]; then
  echo "AWS_REGION and IMAGE_TAG are required." >&2
  exit 2
fi

if [[ ! "$IMAGE_TAG" =~ ^sha-[0-9a-f]{40}$ && ! "$IMAGE_TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "IMAGE_TAG must look like sha-<40 hex chars> or v1.2.3." >&2
  exit 2
fi

backend_repo="${BACKEND_REPO:-taskboard-backend}"
frontend_repo="${FRONTEND_REPO:-taskboard-frontend}"

aws ecr describe-images \
  --region "$AWS_REGION" \
  --repository-name "$backend_repo" \
  --image-ids "imageTag=${IMAGE_TAG}" >/dev/null
aws ecr describe-images \
  --region "$AWS_REGION" \
  --repository-name "$frontend_repo" \
  --image-ids "imageTag=${IMAGE_TAG}" >/dev/null

put_tag() {
  local name="$1"
  local value="$2"
  aws ssm put-parameter \
    --region "$AWS_REGION" \
    --name "$name" \
    --type String \
    --value "$value" \
    --overwrite >/dev/null
}

previous="$(aws ssm get-parameter \
  --region "$AWS_REGION" \
  --name /taskboard/backend/image-tag \
  --query Parameter.Value \
  --output text 2>/dev/null || true)"

if [[ -n "$previous" && "$previous" != "None" && "$previous" != "$IMAGE_TAG" ]]; then
  put_tag /taskboard/backend/previous-tag "$previous"
  put_tag /taskboard/frontend/previous-tag "$previous"
fi

put_tag /taskboard/backend/image-tag "$IMAGE_TAG"
put_tag /taskboard/frontend/image-tag "$IMAGE_TAG"
echo "Stored image tag ${IMAGE_TAG}"

if [[ -z "${ASG_NAME:-}" ]]; then
  echo "ASG_NAME is not set. Image tag is stored. Create the Auto Scaling group, then run this again."
  exit 0
fi

refresh_id="$(aws autoscaling start-instance-refresh \
  --region "$AWS_REGION" \
  --auto-scaling-group-name "$ASG_NAME" \
  --preferences MinHealthyPercentage=50,InstanceWarmup=180 \
  --query InstanceRefreshId \
  --output text)"
echo "Instance refresh ${refresh_id}"

deadline=$((SECONDS + 900))
while (( SECONDS < deadline )); do
  status="$(aws autoscaling describe-instance-refreshes \
    --region "$AWS_REGION" \
    --auto-scaling-group-name "$ASG_NAME" \
    --instance-refresh-ids "$refresh_id" \
    --query 'InstanceRefreshes[0].Status' \
    --output text)"
  echo "Refresh status: ${status}"
  case "$status" in
    Successful)
      exit 0
      ;;
    Failed | Cancelled | RollbackSuccessful | RollbackFailed)
      echo "Instance refresh finished with status ${status}" >&2
      exit 1
      ;;
  esac
  sleep 15
done

echo "Timed out waiting for instance refresh ${refresh_id}" >&2
exit 1
