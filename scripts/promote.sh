#!/usr/bin/env bash
# Put a release in one environment. It must have been in the one before it.
# Usage: scripts/promote.sh VERSION qa|staging|prod DEPLOY_FOLDER ENV_FOLDER
#   DEPLOY_FOLDER  checkout of the "deploy" branch (what dev runs)
#   ENV_FOLDER     checkout of the "environments" branch (the caller pushes)
set -euo pipefail
version="${1:?version}" name="${2:?environment}" deploy="${3:?folder}" envs="${4:?folder}"
fail() { echo "::error::$*"; exit 1; }

[[ "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "'$version' is not a vX.Y.Z version"
case "$name" in
  qa) before=dev ;;
  staging) before=qa ;;
  prod) before=staging ;;
  *) fail "'$name' is not qa, staging or prod" ;;
esac

find_commit() { # FOLDER SUBJECT: the newest commit with exactly this subject
  git -C "$1" log --format='%H %s' 2>/dev/null \
    | awk -v s="$2" 'substr($0, 42) == s && !found { print $1; found = 1 }'
}

# The release workflow deploys to dev and names its commits "Deploy vX.Y.Z"
release="$(find_commit "$deploy" "Deploy $version")"
[ -n "$release" ] || fail "$version was never deployed to dev"
if [ "$before" != dev ] && [ -z "$(find_commit "$envs" "$before: $version")" ]; then
  fail "$version was never in $before, so it cannot go to $name"
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git -C "$deploy" archive "$release" k8s | tar -x -C "$work"
mkdir -p "$envs/$name"
scripts/render-environment.sh "$name" "$work/k8s" > "$envs/$name/taskflow.yaml"
cat > "$envs/README.md" <<TEXT
# TaskFlow environments

What Argo CD runs in QA, staging and production. The promotion workflow writes
this branch, so do not edit it by hand.
TEXT

git -C "$envs" add --all
git -C "$envs" diff --cached --quiet && fail "$name already runs $version"
git -C "$envs" -c user.name='github-actions[bot]' \
  -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
  commit --quiet -m "$name: $version"
git -C "$envs" log -1 --stat --format='%h %s'
