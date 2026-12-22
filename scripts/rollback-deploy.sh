#!/usr/bin/env bash
# Put an earlier release back in a checkout of the deploy branch.
# Usage: scripts/rollback-deploy.sh VERSION FOLDER   (the caller pushes)
set -euo pipefail
version="${1:?version}" dir="${2:?folder}"

if ! [[ "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "::error::'$version' is not a vX.Y.Z version"; exit 1
fi

# The release workflow names its commits "Deploy vX.Y.Z"
commit="$(git -C "$dir" log --format='%H %s' | awk -v s="Deploy $version" \
  'substr($0, 42) == s && !found { print $1; found = 1 }')"
if [ -z "$commit" ]; then
  echo "::error::$version was never deployed. These versions were:"
  git -C "$dir" log --format=%s | grep -E '^Deploy v' | sort -u
  exit 1
fi
if git -C "$dir" diff --quiet "$commit" HEAD; then
  echo "::error::$version is already the deployed version"; exit 1
fi

git -C "$dir" rm -r --quiet .
git -C "$dir" checkout --quiet "$commit" -- .
git -C "$dir" -c user.name='github-actions[bot]' \
  -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
  commit --quiet -m "Roll back to $version"
git -C "$dir" log -1 --stat --format='%h %s'
