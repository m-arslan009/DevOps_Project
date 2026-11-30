#!/usr/bin/env bash
set -euo pipefail

tag="${1:?Pass an immutable ECR release tag}"
[[ "${RUNTIME_ENABLED:-}" == true ]]
if [[ "$tag" =~ ^sha-([0-9a-f]{40})$ || "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+-ci\.g([0-9a-f]{40})$ ]]; then
  commit="${BASH_REMATCH[1]}"
else
  echo "Use a SHA or semantic version tag issued by the publishing workflow." >&2
  exit 2
fi

# Only accept releases recorded by stage 11 on a protected main push.
: "${GITHUB_REPOSITORY:?}" "${GH_TOKEN:?}"
runs="$(gh run list --repo "$GITHUB_REPOSITORY" --workflow ci.yml --branch main --event push \
  --commit "$commit" --limit 20 --json databaseId --jq '.[].databaseId')"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
for run in $runs; do
  success="$(gh api --paginate "repos/$GITHUB_REPOSITORY/actions/runs/$run/jobs?filter=all" \
    --jq '.jobs[] | select(.conclusion == "success" and (.name | endswith("11 Push image"))) | .id')"
  [[ -n "$success" ]] || continue
  artifacts="$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$run/artifacts?per_page=100" \
    --jq '.artifacts | map(select(.expired == false)) | sort_by(.id) | reverse | .[].name')"
  while IFS= read -r artifact; do
    [[ "$artifact" == "published-$commit-"* ]] || continue
    gh run download "$run" --repo "$GITHUB_REPOSITORY" --name "$artifact" --dir "$work"
    break 2
  done <<< "$artifacts"
done

if [[ ! -f "$work/published.json" ]]; then
  echo "No unexpired stage 11 release record for $tag." >&2
  exit 1
fi

jq -e --arg commit "$commit" --arg tag "$tag" \
  '.commit == $commit and ($tag == ("sha-" + $commit) or $tag == .semantic)' \
  "$work/published.json" >/dev/null
EXPECTED_BACKEND="$(jq -er '.backend | select(test("^sha256:[a-f0-9]{64}$"))' "$work/published.json")"
EXPECTED_FRONTEND="$(jq -er '.frontend | select(test("^sha256:[a-f0-9]{64}$"))' "$work/published.json")"
export EXPECTED_BACKEND EXPECTED_FRONTEND

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bash "$script_dir/deploy.sh" "$tag"
