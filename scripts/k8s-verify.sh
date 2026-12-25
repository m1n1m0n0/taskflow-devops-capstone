#!/usr/bin/env bash
# Prove that an image deploys, keeps its data, restores a backup, scales and rolls
# back on a throwaway cluster. Needs PowerShell (pwsh) for scripts/backup.ps1.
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

forward() { # run a command while the Service is reachable on localhost:18080
  k port-forward service/taskflow-service 18080:80 >/dev/null 2>&1 &
  local pid=$! result=0
  for _ in $(seq 1 15); do
    curl -fsS -o /dev/null http://127.0.0.1:18080/health 2>/dev/null && break
    sleep 1
  done
  "$@" || result=$?
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  return "$result"
}
health() { forward curl -fsS http://127.0.0.1:18080/health; }
db_health() { forward curl -fsS http://127.0.0.1:18080/health/db; }
tasks() { forward curl -fsS http://127.0.0.1:18080/tasks; }
add_task() {
  forward curl -fsS -X POST -H 'Content-Type: application/json' \
    -d "{\"title\":\"$1\"}" http://127.0.0.1:18080/tasks
}

echo "== Deploy $image"
kubectl --context "$context" apply -f k8s/namespace.yaml
if ! k get secret taskflow-db >/dev/null 2>&1; then
  password="$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')"
  printf '{"apiVersion":"v1","kind":"Secret","metadata":{"name":"taskflow-db"},"stringData":{"password":"%s"}}' \
    "$password" | k create -f -
fi
kubectl --context "$context" apply -f k8s/backup.yaml -f k8s/postgres.yaml
k rollout status statefulset/postgres --timeout=120s
sed "s|image: ghcr.io/.*/taskflow:.*|image: $image|" k8s/deployment.yaml \
  | kubectl --context "$context" apply -f -
kubectl --context "$context" apply -f k8s/service.yaml -f k8s/networkpolicy.yaml -f k8s/hpa.yaml
k rollout status deployment/taskflow --timeout=120s
health
db_health
forward curl -fsS http://127.0.0.1:18080/metrics | grep "^taskflow_store_up 1"

echo "== Data survives new app pods and a database restart"
marker="Persist-$RANDOM$RANDOM"
id="$(add_task "$marker" | sed 's/.*"id": *\([0-9]*\).*/\1/')"
k delete pod -l app=taskflow --wait=false
k delete pod postgres-0
k rollout status statefulset/postgres --timeout=120s
k rollout status deployment/taskflow --timeout=120s
[[ "$(tasks)" == *"$marker"* ]]
echo "Task $marker is still there"

echo "== Backup and restore"
backup() { pwsh -NoProfile -File scripts/backup.ps1 "$@" -Context "$context"; }
backup run
copy="$(backup list | head -1 | tr -d '\r')"
forward curl -fsS -X DELETE "http://127.0.0.1:18080/tasks/$id"
[[ "$(tasks)" != *"$marker"* ]] # it is really gone
add_task "After-the-backup"
backup restore -File "$copy" -Yes
[[ "$(tasks)" == *"$marker"* ]]
[[ "$(tasks)" != *"After-the-backup"* ]] # the state of the copy, nothing newer
add_task "After-the-restore" # new tasks still get a free number
[ "$(backup list | wc -l)" = 2 ]
echo "Task $marker is back"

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
