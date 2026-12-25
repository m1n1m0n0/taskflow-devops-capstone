# Each rule must catch a bad manifest, and a good one must pass every rule.
package main

good := {
	"kind": "Deployment",
	"metadata": {"name": "app", "namespace": "taskflow"},
	"spec": {"template": {"spec": {
		"securityContext": {"runAsNonRoot": true},
		"containers": [{
			"name": "app",
			"image": "ghcr.io/example/app:v1.0.0",
			"readinessProbe": {"httpGet": {"path": "/health"}},
			"resources": {"limits": {"memory": "256Mi"}},
			"env": [{"name": "PGPASSWORD", "valueFrom": {"secretKeyRef": {"name": "db"}}}],
		}],
	}}},
}

pod_path := "/spec/template/spec"

change(op, path, value) := json.patch(good, [{"op": op, "path": path, "value": value}])

remove(path) := json.patch(good, [{"op": "remove", "path": path}])

caught(manifest, text) if {
	some msg in deny with input as manifest
	contains(msg, text)
}

test_good_passes if count(deny) == 0 with input as good

test_root if caught(change("replace", concat("", [pod_path, "/securityContext/runAsNonRoot"]), false), "runAsNonRoot")

test_no_security_context if caught(remove(concat("", [pod_path, "/securityContext"])), "runAsNonRoot")

test_no_limit if caught(remove(concat("", [pod_path, "/containers/0/resources"])), "memory limit")

test_no_probe if caught(remove(concat("", [pod_path, "/containers/0/readinessProbe"])), "readiness probe")

test_bad_images if {
	every image in ["app", "app:latest", "localhost:5000/app"] {
		caught(change("replace", concat("", [pod_path, "/containers/0/image"]), image), "fixed version")
	}
}

test_digest_passes if {
	image := concat("", ["app@sha256:", "0000"])
	count(deny) == 0 with input as change("replace", concat("", [pod_path, "/containers/0/image"]), image)
}

test_replicas if caught(change("add", "/spec/replicas", 2), "autoscaler")

test_secret if caught({"kind": "Secret", "metadata": {"name": "x", "namespace": "taskflow"}}, "never stored in Git")

test_password_in_file if {
	env := [{"name": "PGPASSWORD", "value": "example"}]
	caught(change("replace", concat("", [pod_path, "/containers/0/env"]), env), "must come from a Secret")
}

test_wrong_namespace if caught(change("replace", "/metadata/namespace", "default"), "namespace taskflow")

# A CronJob keeps its pod one level deeper, and needs no readiness probe
cron(spec) := {
	"kind": "CronJob",
	"metadata": {"name": "job", "namespace": "taskflow"},
	"spec": {"jobTemplate": {"spec": {"template": {"spec": spec}}}},
}

test_good_cronjob if {
	spec := json.remove(good.spec.template.spec, ["/containers/0/readinessProbe"])
	count(deny) == 0 with input as cron(spec)
}

test_bad_cronjob if {
	bad := cron({"containers": [{"name": "job", "image": "app:latest"}]})
	caught(bad, "runAsNonRoot")
	caught(bad, "memory limit")
	caught(bad, "fixed version")
}
