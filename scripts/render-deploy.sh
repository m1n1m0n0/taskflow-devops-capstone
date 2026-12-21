#!/usr/bin/env bash
# Write the manifests of one release, with its image filled in, to a folder.
# Usage: scripts/render-deploy.sh IMAGE VERSION FOLDER
set -euo pipefail
image="${1:?image}" version="${2:?version}" out="${3:?folder}"

rm -rf "$out/k8s"
mkdir -p "$out/k8s"
cp k8s/*.yaml "$out/k8s/"
sed -i "s|image: ghcr.io/.*/taskflow:.*|image: $image|" "$out/k8s/deployment.yaml"
grep -qF "image: $image" "$out/k8s/deployment.yaml"
cat > "$out/README.md" <<TEXT
# TaskFlow $version

What Argo CD runs on the cluster. The release workflow writes this branch, so
do not edit it by hand. To go back to the previous release, revert the last
commit.
TEXT
