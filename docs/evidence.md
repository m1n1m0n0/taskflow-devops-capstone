# Evidence

Proof for each area of the assignment. Links lead to the live result on GitHub.
Pictures show what no longer exists once a command has finished.

| Area | Evidence |
| --- | --- |
| Repository | [Pull requests](https://github.com/m1n1m0n0/taskflow-devops-capstone/pulls?q=is%3Apr+is%3Amerged), [branches](https://github.com/m1n1m0n0/taskflow-devops-capstone/branches), [commits](https://github.com/m1n1m0n0/taskflow-devops-capstone/commits/main) |
| Application | [Code](../app/main.py), [tests](../tests/test_main.py), [page in the browser](#application) |
| CI/CD | [Workflow runs](https://github.com/m1n1m0n0/taskflow-devops-capstone/actions), [failed run](https://github.com/m1n1m0n0/taskflow-devops-capstone/actions/runs/50892465611) and [its fix](https://github.com/m1n1m0n0/taskflow-devops-capstone/pull/4), [release](#cicd) |
| DevSecOps | [SBOM and scan report of each release](https://github.com/m1n1m0n0/taskflow-devops-capstone/releases), [findings and fixes](../README.md#security-findings-and-remediation) |
| Containers | [Dockerfile](../Dockerfile), [published images](https://github.com/m1n1m0n0/taskflow-devops-capstone/pkgs/container/taskflow) |
| Kubernetes | [Manifests](../k8s), [scaling](#kubernetes) |
| Terraform | [Configuration](../infrastructure/main.tf), [apply and destroy](#terraform) |
| Monitoring | [Dashboard and logs](#monitoring) |
| Troubleshooting | [Failure and rollback](#failure-and-rollback), [all failure demos](failure-demos.md) |
| Real cloud | [AWS](#aws) |
| Packaging | [Helm chart](../charts/taskflow), [how to use it](../README.md#helm-chart) |

## Application

TaskFlow on AWS, opened in a browser:

![TaskFlow page at an AWS load balancer address](screenshots/aws-app-page.png)

## CI/CD

A release passes every check, waits for approval, is published and then tested on
Kubernetes:

![Release run with all checks green and the approval](screenshots/release-pipeline.png)

Moving a version to production needs a person's approval:

![Approved promotion to production](screenshots/production-approval.png)

The same version in all four environments. Staging and prod are simulated clouds:

![Four healthy environments on v1.2.1](screenshots/four-environments.png)

## Kubernetes

Scaled from two replicas to three:

![Three running pods after kubectl scale](screenshots/kubernetes-scaled-to-3.png)

## Terraform

Plan and apply:

![Terraform apply, 2 added](screenshots/terraform-apply.png)

Destroy:

![Terraform destroy, 2 destroyed](screenshots/terraform-destroy.png)

## Monitoring

Under load, the autoscaler goes from two pods to six and no request fails:

![Grafana dashboard with 6 pods and 0% failed requests](screenshots/grafana-autoscaling.png)

Pod logs, with Kubernetes health checks and Prometheus collecting metrics:

![Pod logs](screenshots/pod-logs.png)

## Failure and rollback

A wrong image tag. The new pod cannot start, and the old one keeps serving:

![ImagePullBackOff while the old pod runs](screenshots/failure-wrong-image-tag.png)

The rollback workflow puts an earlier release back, and Argo CD deploys it:

![Rollback workflow returning to v1.2.0](screenshots/rollback-workflow.png)

## AWS

A real EKS cluster, created for a demo on 22 December 2026 and deleted the same
day. Argo CD deployed the release to it:

![Argo CD with taskflow-aws healthy and synced](screenshots/aws-argocd.png)

Two machines, the pods, the database disk and the load balancer:

![kubectl output from the EKS cluster](screenshots/aws-kubectl.png)
