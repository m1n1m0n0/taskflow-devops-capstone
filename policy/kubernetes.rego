# This project's own rules for k8s/*.yaml, checked by Conftest in CI.
# Checkov covers general good practice; these are decisions made here.
package main

services := {"Deployment", "StatefulSet"}

workloads := services | {"CronJob"}

pod := input.spec.template.spec if input.kind in services

pod := input.spec.jobTemplate.spec.template.spec if input.kind == "CronJob"

containers contains c if some c in pod.containers

name := sprintf("%s/%s", [input.kind, input.metadata.name])

deny contains msg if {
	input.kind in workloads
	not pod.securityContext.runAsNonRoot
	msg := sprintf("%s: must set runAsNonRoot, no container may run as root", [name])
}

deny contains msg if {
	some c in containers
	not c.resources.limits.memory
	msg := sprintf("%s: container %s needs a memory limit", [name, c.name])
}

deny contains msg if {
	input.kind in services # a job takes no traffic
	some c in containers
	not c.readinessProbe
	msg := sprintf("%s: container %s needs a readiness probe", [name, c.name])
}

deny contains msg if {
	some c in containers
	not versioned(c.image)
	msg := sprintf("%s: image %s needs a fixed version or digest", [name, c.image])
}

versioned(image) if contains(image, "@sha256:")

versioned(image) if {
	regex.match(`:[^/:@]+$`, image)
	not endswith(image, ":latest")
}

deny contains msg if {
	input.kind == "Deployment"
	input.spec.replicas
	msg := sprintf("%s: remove replicas, the autoscaler sets the pod count", [name])
}

deny contains msg if {
	input.kind == "Secret"
	msg := sprintf("%s: secrets are created in the cluster, never stored in Git", [name])
}

deny contains msg if {
	some c in containers
	some e in c.env
	regex.match(`(?i)(password|secret|token|key)$`, e.name)
	e.value
	msg := sprintf("%s: %s must come from a Secret, not from this file", [name, e.name])
}

deny contains msg if {
	input.kind != "Namespace"
	not object.get(input.metadata, "namespace", "") in {"taskflow", "taskflow-qa"}
	msg := sprintf("%s: must be in the namespace taskflow or taskflow-qa", [name])
}
