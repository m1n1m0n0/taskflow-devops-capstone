#!/usr/bin/env bash
# Prove that an image deploys, scales and rolls back on a throwaway cluster.
# Usage: scripts/k8s-verify.sh IMAGE   (uses the kind-kind context by default)
set -euo pipefail

image="${1:?usage: k8s-verify.sh IMAGE}"
context="${KUBE_CONTEXT:-kind-kind}"
k() { kubectl --context "$context" -n taskflow "$@"; }

diagnose() {
  echo "--- diagnostics"
  k get pods -o wide || true
  k describe pods | tail -40 || true
  k get events --sort-by=.metadata.creationTimestamp | tail -20 || true
}
trap diagnose ERR

health() {
  k port-forward service/taskflow-service 18080:80 >/dev/null 2>&1 &
  local pid=$! ok=1
  for _ in $(seq 1 15); do
    if curl -fsS http://127.0.0.1:18080/health; then ok=0; break; fi 2>/dev/null
    sleep 1
  done
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  return "$ok"
}

echo "== Deploy $image"
kubectl --context "$context" apply -f k8s/namespace.yaml
sed "s|image: ghcr.io/.*/taskflow:.*|image: $image|" k8s/deployment.yaml \
  | kubectl --context "$context" apply -f -
kubectl --context "$context" apply -f k8s/service.yaml -f k8s/networkpolicy.yaml
k rollout status deployment/taskflow --timeout=120s
health

echo "== Scale to 3"
k scale deployment/taskflow --replicas=3
k rollout status deployment/taskflow --timeout=120s
[ "$(k get deployment taskflow -o jsonpath='{.status.readyReplicas}')" = 3 ]

echo "== Rollback drill: release an image tag that does not exist"
k set image deployment/taskflow taskflow=ghcr.io/m1n1m0n0/taskflow:does-not-exist
if k rollout status deployment/taskflow --timeout=20s; then
  echo "FAIL: the bad release was reported as healthy"; exit 1
fi
k get pods
health # the old pods must still be serving
k rollout undo deployment/taskflow
k rollout status deployment/taskflow --timeout=120s
[ "$(k get deployment taskflow -o jsonpath='{.spec.template.spec.containers[0].image}')" = "$image" ]
health
echo "Kubernetes checks passed for $image"
