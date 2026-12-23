#!/usr/bin/env bash
# Prove that the Helm chart installs, passes its test, upgrades and rolls back,
# in a namespace of its own that is removed afterwards.
# Usage: scripts/helm-verify.sh REPOSITORY TAG   (the kind-kind context by default)
set -euo pipefail

repository="${1:?usage: helm-verify.sh REPOSITORY TAG}"
tag="${2:?usage: helm-verify.sh REPOSITORY TAG}"
context="${KUBE_CONTEXT:-kind-kind}"
namespace=taskflow-helm-check
k() { kubectl --context "$context" -n "$namespace" "$@"; }
h() { helm --kube-context "$context" -n "$namespace" "$@"; }

k create namespace "$namespace" # stops here if it exists, so nothing is overwritten
cleanup() {
  local result=$?
  if [ "$result" != 0 ]; then
    k get pods -o wide || true
    k get events --sort-by=.metadata.creationTimestamp | tail -20 || true
  fi
  k delete namespace "$namespace" --wait=false
  exit "$result"
}
trap cleanup EXIT
k label namespace "$namespace" pod-security.kubernetes.io/enforce=restricted
k create secret generic taskflow-db --from-literal=password="$(openssl rand -hex 24)"

settings=(--set "image.repository=$repository" --set "image.tag=$tag"
  --set service.type=ClusterIP --wait --timeout 3m)
max_pods() { k get hpa taskflow -o jsonpath='{.spec.maxReplicas}'; }

echo "== Install and test"
h install taskflow charts/taskflow "${settings[@]}"
h test taskflow --logs

echo "== Upgrade: allow four pods"
h upgrade taskflow charts/taskflow "${settings[@]}" --set autoscaling.maxReplicas=4
[ "$(max_pods)" = 4 ]

echo "== Roll back to the first revision"
h rollback taskflow 1 --wait --timeout 3m
[ "$(max_pods)" = 6 ]
h test taskflow
h history taskflow
h uninstall taskflow --wait
echo "Helm checks passed for $repository:$tag"
