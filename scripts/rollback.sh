#!/usr/bin/env bash
# Roll the fleet back to a previous image tag.
# Usage: rollback.sh [image-tag]
# With no argument, the tag is read from /taskboard/backend/previous-tag.
set -euo pipefail

if [[ -z "${AWS_REGION:-}" ]]; then
  echo "AWS_REGION is required." >&2
  exit 2
fi

tag="${1:-}"
if [[ -z "$tag" ]]; then
  tag="$(aws ssm get-parameter \
    --region "$AWS_REGION" \
    --name /taskboard/backend/previous-tag \
    --query Parameter.Value \
    --output text)"
fi

if [[ -z "$tag" || "$tag" == "None" ]]; then
  echo "No image tag to roll back to." >&2
  exit 1
fi

echo "Rolling back to ${tag}"
export IMAGE_TAG="$tag"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "${script_dir}/deploy.sh"
