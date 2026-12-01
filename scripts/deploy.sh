#!/usr/bin/env bash
set -euo pipefail

tag="${1:?Pass an immutable ECR release tag}"
if [[ "${RUNTIME_ENABLED:-}" != true && "${SEED_RELEASE:-}" != true ]]; then
  echo "Runtime is disabled. The published release is available for activation."
  exit 0
fi

: "${AWS_REGION:?}" "${ASG_NAME:?}" "${BACKEND_REPO:?}" "${FRONTEND_REPO:?}"
: "${EXPECTED_BACKEND:?}" "${EXPECTED_FRONTEND:?}"
if [[ ! "$tag" =~ ^sha-[0-9a-f]{40}$ && ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-ci\.g[0-9a-f]{40})?$ ]]; then
  echo "Invalid release tag." >&2
  exit 2
fi

desired=/taskboard/backend/image-tag
verified=/taskboard/backend/previous-tag
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

read_release() {
  local value
  if value="$(aws ssm get-parameter --name "$1" --query Parameter.Value --output text 2>&1)"; then
    printf '%s\n' "$value"
  elif [[ "$value" != *'(ParameterNotFound)'* ]]; then
    printf '%s\n' "$value" >&2
    return 1
  fi
}

put_release() {
  aws ssm put-parameter --name "$1" --type String --value "$2" --overwrite >/dev/null
}

digest_for() {
  aws ecr describe-images --repository-name "$1" --image-ids "imageTag=$tag" \
    --query 'imageDetails[0].imageDigest' --output text
}

backend="$(digest_for "$BACKEND_REPO")"
frontend="$(digest_for "$FRONTEND_REPO")"
[[ "$backend" =~ ^sha256:[0-9a-f]{64}$ && "$frontend" =~ ^sha256:[0-9a-f]{64}$ ]]
[[ "$backend" == "$EXPECTED_BACKEND" && "$frontend" == "$EXPECTED_FRONTEND" ]]
release="$(jq -cn --arg tag "$tag" --arg backend "$backend" --arg frontend "$frontend" \
  '{tag:$tag,backend:$backend,frontend:$frontend}')"

group="$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$ASG_NAME" \
  --query 'AutoScalingGroups[0]' --output json)"
previous="$(read_release "$verified")"
current="$(read_release "$desired")"

if [[ "${SEED_RELEASE:-}" == true ]]; then
  jq -e '.DesiredCapacity == 0 and .MinSize == 0 and .MaxSize == 0' <<< "$group" >/dev/null
  [[ -z "$previous" ]]
  put_release "$desired" "$release"
  echo "Seeded $tag for first launch. Capacity remains zero."
  exit 0
fi

: "${ALB_URL:?}"
jq -e '.HealthCheckType == "ELB" and .DesiredCapacity >= 2 and .MinSize >= 2 and (.TargetGroupARNs | length) == 2' \
  <<< "$group" >/dev/null

refresh_status() {
  aws autoscaling describe-instance-refreshes --auto-scaling-group-name "$ASG_NAME" \
    "$@" --query 'InstanceRefreshes[0].Status' --output text
}

wait_refresh() {
  local id="$1" deadline=$((SECONDS + 1200)) status
  while (( SECONDS < deadline )); do
    status="$(refresh_status --instance-refresh-ids "$id")" || return 1
    printf 'Instance refresh %s: %s\n' "$id" "$status"
    case "$status" in
      Successful) return 0 ;;
      Failed|Cancelled|RollbackSuccessful|RollbackFailed) return 1 ;;
    esac
    sleep 15
  done
  return 1
}

refresh() {
  local id
  id="$(aws autoscaling start-instance-refresh --auto-scaling-group-name "$ASG_NAME" \
    --preferences MinHealthyPercentage=100,MaxHealthyPercentage=150,InstanceWarmup=90,SkipMatching=false \
    --query InstanceRefreshId --output text)" || return 1
  wait_refresh "$id"
}

verify_fleet() {
  local report ids target healthy online
  report="$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$ASG_NAME" \
    --query 'AutoScalingGroups[0]' --output json)" || return 1
  ids="$(jq -ce '[.Instances[] | select(.LifecycleState == "InService" and .HealthStatus == "Healthy") | .InstanceId]
    | sort | select(length >= 2)' <<< "$report")" || return 1
  while IFS= read -r target; do
    healthy="$(aws elbv2 describe-target-health --target-group-arn "$target" \
      --query "TargetHealthDescriptions[?TargetHealth.State=='healthy'].Target.Id" --output json)" || return 1
    jq -e --argjson ids "$ids" 'sort == $ids' <<< "$healthy" >/dev/null || return 1
  done < <(jq -r '.TargetGroupARNs[]' <<< "$report")
  online="$(aws ssm describe-instance-information \
    --filters "Key=InstanceIds,Values=$(jq -r 'join(",")' <<< "$ids")" \
    --query "InstanceInformationList[?PingStatus=='Online'].InstanceId" --output json)" || return 1
  jq -e --argjson ids "$ids" 'sort == $ids' <<< "$online" >/dev/null
}

smoke() {
  local expected="$1" body attempt
  for attempt in {1..24}; do
    if verify_fleet; then break; fi
    if (( attempt == 24 )); then return 1; fi
    sleep 15
  done
  SMOKE_RETRIES=5 bash "$script_dir/smoke-test.sh" "$ALB_URL" || return 1
  body="$(curl -fsS --max-time 15 "$ALB_URL/api/version")" || return 1
  jq -e --arg expected "$expected" '.version == $expected' <<< "$body" >/dev/null
}

if [[ "${ROLLBACK_DRILL:-}" == true ]]; then
  if [[ -z "$previous" || "$current" != "$previous" ]] ||
    ! jq -e --arg backend "$backend" --arg frontend "$frontend" \
      '.backend != $backend or .frontend != $frontend' <<< "$previous" >/dev/null; then
    echo "The rollback drill requires a verified baseline and a different published image pair." >&2
    exit 2
  fi
fi

case "$(refresh_status)" in
  Pending|InProgress|Cancelling|RollbackInProgress|Baking)
    echo "An ASG refresh is already active. Wait for it before retrying." >&2
    exit 1 ;;
esac

if [[ -z "$previous" && "$current" == "$release" ]]; then
  echo "Verifying the seeded first deployment."
  if smoke "$tag"; then
    put_release "$verified" "$release"
    exit 0
  fi
  echo "First deployment failed. No verified release is available for rollback." >&2
  exit 1
fi

if [[ "$current" == "$release" && "$previous" == "$release" ]] && smoke "$tag"; then
  echo "Release is already verified."
  exit 0
fi

verify_candidate() {
  smoke "$tag" || return 1
  if [[ "${ROLLBACK_DRILL:-}" == true ]]; then
    echo "Controlled smoke-check failure after successful candidate health checks." >&2
    return 1
  fi
}

put_release "$desired" "$release"
if refresh && verify_candidate && put_release "$verified" "$release"; then
  echo "Verified deployment of $tag."
  exit 0
fi

if [[ -z "$previous" ]]; then
  echo "Deployment failed. No previously verified release is available for rollback." >&2
  exit 1
fi

echo "Restoring the last verified release." >&2
put_release "$desired" "$previous"
case "$(refresh_status)" in
  Pending|InProgress|Baking)
    aws autoscaling cancel-instance-refresh --auto-scaling-group-name "$ASG_NAME" >/dev/null ;;
esac
deadline=$((SECONDS + 90))
while (( SECONDS < deadline )); do
  case "$(refresh_status)" in
    Pending|InProgress|Cancelling|RollbackInProgress|Baking) sleep 5 ;;
    *) break ;;
  esac
done
previous_tag="$(jq -er '.tag' <<< "$previous")"
if refresh && smoke "$previous_tag"; then
  echo "Verified restoration of $previous_tag." >&2
else
  echo "Rollback could not be verified. Inspect ASG and target health." >&2
fi
exit 1
