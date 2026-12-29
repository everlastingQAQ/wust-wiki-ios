#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
before=${1:-}
head=${2:-HEAD}
if [[ -z "$before" || "$before" =~ ^0+$ ]]; then
  range="$head"
elif git rev-parse --verify --quiet --end-of-options "$before^{commit}" >/dev/null; then
  range="$before..$head"
else
  echo "Base unavailable after history rewrite. Checking all reachable commits." >&2
  range="$head"
fi
git rev-parse --verify --end-of-options "$head^{commit}" >/dev/null
commits=$(git rev-list "$range")
for commit in $commits; do
  trailers=$(git show -s --format=%B "$commit" | git interpret-trailers --parse)
  if grep -Eiq '^co-authored-by:.*(claude|codex|gpt|openai|anthropic|gemini|copilot|cursor|bot|[^[:alnum:]]ai([^[:alnum:]]|$))' <<< "$trailers"; then
    echo "Disallowed automated co-author in ${commit:0:12}" >&2
    exit 1
  fi
done
echo "Commit trailers OK ($range)"
