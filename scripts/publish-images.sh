#!/usr/bin/env bash
set -euo pipefail

archive_dir="${1:?Pass the verified archive directory}"
: "${ECR_REGISTRY:?}" "${FRONTEND_REPO:?}" "${BACKEND_REPO:?}" "${GITHUB_OUTPUT:?}"
[[ "${GITHUB_SHA:?}" =~ ^[0-9a-f]{40}$ ]]
version="$(node -p "require('./backend/package.json').version")"
[[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]
sha_tag="sha-$GITHUB_SHA"
version_tag="v$version-ci.g$GITHUB_SHA"

work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
auth="$work/auth.json"
aws ecr get-login-password | skopeo login --authfile "$auth" --username AWS --password-stdin "$ECR_REGISTRY"

publish() {
  local service="$1" repo="$2" directory="$work/$1" digest tag readback
  mkdir "$directory"
  skopeo copy --dest-compress --format v2s2 "docker-archive:$archive_dir/$service.tar" "dir:$directory"
  digest="sha256:$(sha256sum "$directory/manifest.json" | cut -d ' ' -f 1)"

  for tag in "$sha_tag" "$version_tag"; do
    if ! skopeo copy --preserve-digests --dest-authfile "$auth" "dir:$directory" \
      "docker://$ECR_REGISTRY/$repo:$tag"; then
      echo "Upload reported an error for $repo:$tag. Checking the immutable tag."
    fi
    readback="$(aws ecr describe-images --repository-name "$repo" \
      --image-ids "imageTag=$tag" --query 'imageDetails[0].imageDigest' --output text)"
    if [[ "$readback" != "$digest" ]]; then
      echo "Digest mismatch for $repo:$tag (expected $digest, found $readback)." >&2
      return 1
    fi
    printf '%s:%s %s\n' "$repo" "$tag" "$digest"
  done
  printf '%s=%s\n' "$service" "$digest" >> "$GITHUB_OUTPUT"
}

publish backend "$BACKEND_REPO"
publish frontend "$FRONTEND_REPO"
