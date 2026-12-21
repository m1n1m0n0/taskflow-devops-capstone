#!/usr/bin/env bash
# Start an image locked down the way Kubernetes will run it, then check that
# it answers. Usage: scripts/smoke-test.sh taskflow:v1
set -euo pipefail

image="${1:?usage: smoke-test.sh IMAGE}"
name="taskflow-smoke-$$"
trap 'docker rm -f "$name" >/dev/null 2>&1 || true' EXIT

docker run -d --name "$name" -p 127.0.0.1::5000 \
  --read-only --cap-drop ALL --security-opt no-new-privileges "$image" >/dev/null
url="http://$(docker port "$name" 5000/tcp | head -1)"

ready=false
for _ in $(seq 1 20); do
  if curl -fsS "$url/health" >/dev/null 2>&1; then ready=true; break; fi
  sleep 1
done
if [ "$ready" != true ]; then
  echo "FAIL: /health did not answer"; docker logs "$name"; exit 1
fi

check() { # description, expected text, actual text
  if [[ "$3" == *"$2"* ]]; then echo "ok   $1"; else
    echo "FAIL $1: expected '$2', got '$3'"; docker logs "$name"; exit 1
  fi
}

check "health is healthy"      '"status":"healthy"' "$(curl -fsS "$url/health")"
check "home page renders"      "TaskFlow Management System" "$(curl -fsS "$url/")"
check "task can be created"    '"title":"Smoke test"' \
  "$(curl -fsS -X POST -H 'Content-Type: application/json' -d '{"title":"Smoke test"}' "$url/tasks")"
check "blank title gets 400"   "400" \
  "$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' -d '{}' "$url/tasks")"
check "runs as non-root"       "10001" "$(docker exec "$name" id -u)"
echo "Smoke test passed for $image"
