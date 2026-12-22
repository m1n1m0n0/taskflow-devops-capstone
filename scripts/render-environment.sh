#!/usr/bin/env bash
# Print the manifests of one environment: a release plus its differences.
# Usage: scripts/render-environment.sh qa|staging|prod [MANIFEST_FOLDER]
set -euo pipefail
name="${1:?environment}" manifests="${2:-k8s}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/base" "$work/$name"
cp "$manifests"/*.yaml "$work/base/"
{
  echo "resources:"
  (cd "$work/base" && printf -- '- %s\n' *.yaml)
} > "$work/kustomization.tmp"
mv "$work/kustomization.tmp" "$work/base/kustomization.yaml"
cp "environments/$name/kustomization.yaml" "$work/$name/"
kubectl kustomize "$work/$name"
